import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';

part 'handover_mode.dart';

enum _PodSheetMode { handover, cancel, paymentDays }

enum _PodSubmitState { idle, submitting }

/// Doorstep Handover & Stop Cancellation sheet with explicit state machines.
class PodSheet extends StatefulWidget {
  const PodSheet({
    super.key,
    required this.stop,
    required this.api,
    required this.onSuccess,
    this.onCancelled,
    this.onSuccessDetail,
  });

  final Map<String, dynamic> stop;
  final ApiClient api;
  final VoidCallback onSuccess;
  final VoidCallback? onCancelled;

  /// Optional (cashPaise, empties) detail for accurate success toasts.
  final void Function(int cashPaise, int empties)? onSuccessDetail;

  @override
  State<PodSheet> createState() => _PodSheetState();
}

class _PodSheetState extends State<PodSheet> {
  final _otpController = TextEditingController();
  final _cancelOtpController = TextEditingController();
  final _cashController = TextEditingController();
  late int _emptiesCount;
  late final int _maxEmpties;
  bool _cashReceived = false;
  bool _unpaidToday = false;
  _PodSheetMode _sheetMode = _PodSheetMode.handover;
  int _stepDirection = 1;
  _PodSubmitState _submitState = _PodSubmitState.idle;
  String _cancelReason = 'CUSTOMER_UNREACHABLE';
  String? _errorMessage;

  // In-sheet payment-days mode state (replaces stacked nested sheet).
  final _pdDaysCtrl = TextEditingController(text: '7');
  final _pdCashCtrl = TextEditingController();
  bool _pdSettleDues = true;
  bool _pdBusy = false;
  String? _pdError;

  bool get _isOfflineCustomer => widget.stop['is_offline_customer'] == true;

  @override
  void initState() {
    super.initState();
    final qty = widget.stop['quantity'] is int
        ? widget.stop['quantity'] as int
        : 1;
    final jarsHeld = widget.stop['jars_held'] as int?;
    final serverMax = widget.stop['max_empties'] as int?;
    if (serverMax != null) {
      _maxEmpties = serverMax < 0 ? 0 : serverMax;
    } else if (jarsHeld != null) {
      _maxEmpties = jarsHeld > qty ? jarsHeld : qty;
    } else {
      final exp = widget.stop['empties_expected'] as int? ?? qty;
      _maxEmpties = exp > qty ? exp : qty;
    }
    final expected = widget.stop['empties_expected'] as int? ?? _maxEmpties;
    _emptiesCount = expected.clamp(0, _maxEmpties);
    final amountDue = (widget.stop['amount_due'] as num?)?.toInt() ?? 0;
    _cashController.text = amountDue > 0 ? '${amountDue ~/ 100}' : '0';
  }

  @override
  void dispose() {
    _otpController.dispose();
    _cancelOtpController.dispose();
    _cashController.dispose();
    _pdDaysCtrl.dispose();
    _pdCashCtrl.dispose();
    super.dispose();
  }

  int get _pdDailyRatePaise =>
      (widget.stop['daily_rate_paise'] as num?)?.toInt() ??
      (widget.stop['order_amount_due'] as num?)?.toInt() ??
      (widget.stop['order_amount'] as num?)?.toInt() ??
      0;

  int get _pdPastDuesPaise => (widget.stop['past_dues'] as num?)?.toInt() ?? 0;

  /// Recalculates payment-days cash from [days] and [settleDues].
  /// Shared by the days field and the settle-dues switch so toggling the
  /// switch never leaves a stale cash amount.
  void _recalcCash(int days, bool settleDues) {
    if (_pdDailyRatePaise > 0) {
      _pdCashCtrl.text =
          '${(days * _pdDailyRatePaise + (settleDues ? _pdPastDuesPaise : 0)) ~/ 100}';
    }
  }

  void _toggleCashReceived(bool next, int amountDue) {
    setState(() {
      _cashReceived = next;
      if (_cashReceived) {
        _unpaidToday = false;
        if (_cashController.text.trim().isEmpty ||
            _cashController.text.trim() == '0') {
          _cashController.text = '${amountDue ~/ 100}';
        }
      }
    });
  }

  void _switchMode(_PodSheetMode mode) {
    setState(() {
      _stepDirection = mode.index >= _sheetMode.index ? 1 : -1;
      _sheetMode = mode;
      _errorMessage = null;
    });
  }

  void _openPaymentDays() {
    _pdDaysCtrl.text = '7';
    _pdSettleDues = true;
    _recalcCash(7, true);
    setState(() {
      _pdBusy = false;
      _pdError = null;
    });
    _switchMode(_PodSheetMode.paymentDays);
  }

  Future<void> _savePaymentDays() async {
    if (_pdBusy) return;
    final daysPaid = int.tryParse(_pdDaysCtrl.text.trim()) ?? 0;
    final cashRs = int.tryParse(_pdCashCtrl.text.trim()) ?? 0;
    final maxPaise =
        daysPaid * _pdDailyRatePaise + (_pdSettleDues ? _pdPastDuesPaise : 0);
    if (maxPaise > 0 && cashRs * 100 > maxPaise) {
      setState(() => _pdError = 'Max ₹${maxPaise ~/ 100}');
      return;
    }
    setState(() {
      _pdBusy = true;
      _pdError = null;
    });
    try {
      await widget.api.recordPaymentDays(
        customerId: (widget.stop['customer_id'] ?? '').toString(),
        daysPaid: daysPaid,
        cashPaise: cashRs * 100,
        settleDues: _pdSettleDues,
      );
      if (!mounted) return;
      // Toast from this (parent) context before popping the whole sheet so
      // it never renders behind a still-mounted PodSheet footer.
      showAppToast(
        context,
        'Payment days recorded',
        tone: AppToastTone.success,
      );
      Navigator.of(context).pop();
    } catch (e) {
      if (mounted) {
        setState(() {
          _pdBusy = false;
          _pdError = e is ApiException ? e.message : 'Could not save payment';
        });
      }
    }
  }

  Future<void> _makeCall(String phone) async {
    final digits = phone.replaceAll(RegExp(r'\D'), '');
    if (digits.isEmpty) return;
    final dialTarget = digits.length == 10 ? '+91$digits' : '+$digits';
    final uri = Uri.parse('tel:$dialTarget');
    if (await canLaunchUrl(uri)) {
      await launchUrl(uri);
    }
  }

  Future<void> _submitHandover() async {
    if (_submitState == _PodSubmitState.submitting) return;
    final otp = _otpController.text.trim();
    if (!_isOfflineCustomer && otp.length < 4) {
      setState(
        () => _errorMessage = 'Enter the 4-digit delivery OTP from customer',
      );
      return;
    }

    final mode = resolveHandoverMode(widget.stop);
    final amountDue = (widget.stop['amount_due'] as num?)?.toInt() ?? 0;
    final requiresCash =
        (mode == HandoverMode.monthEndDues ||
            mode == HandoverMode.standardCod) &&
        amountDue > 0;
    if (requiresCash && !_cashReceived && !_unpaidToday) {
      setState(
        () => _errorMessage =
            'Confirm cash collected OR mark "Customer did not pay today"',
      );
      return;
    }
    final cashEnteredRs = int.tryParse(_cashController.text.trim()) ?? 0;
    final cashPaise = (requiresCash && _cashReceived && !_unpaidToday)
        ? cashEnteredRs * 100
        : 0;
    if (requiresCash &&
        _cashReceived &&
        !_unpaidToday &&
        cashPaise > amountDue) {
      setState(
        () => _errorMessage =
            'Cash collected cannot exceed ₹${(amountDue / 100).toStringAsFixed(0)}',
      );
      return;
    }

    setState(() {
      _submitState = _PodSubmitState.submitting;
      _errorMessage = null;
    });

    try {
      await widget.api.completeDelivery(
        stopId: widget.stop['id'].toString(),
        deliveryOtp: otp,
        emptiesCount: _emptiesCount,
        cash: cashPaise,
        unpaidToday: requiresCash && _unpaidToday,
      );
      if (mounted) {
        Navigator.of(context).pop();
        widget.onSuccess();
        widget.onSuccessDetail?.call(cashPaise, _emptiesCount);
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitState = _PodSubmitState.idle;
          _errorMessage = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _submitCancel() async {
    if (_submitState == _PodSubmitState.submitting) return;
    final otp = _cancelOtpController.text.trim();
    if (otp.length < 4) {
      setState(
        () => _errorMessage = 'Enter the 4-digit cancellation OTP from vendor',
      );
      return;
    }

    setState(() {
      _submitState = _PodSubmitState.submitting;
      _errorMessage = null;
    });

    try {
      await widget.api.cancelDelivery(
        stopId: widget.stop['id'].toString(),
        cancelOtp: otp,
        reason: _cancelReason,
      );
      if (mounted) {
        Navigator.of(context).pop();
        widget.onCancelled?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitState = _PodSubmitState.idle;
          _errorMessage = e is ApiException
              ? e.message
              : e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final busy = _submitState == _PodSubmitState.submitting;
    final mode = resolveHandoverMode(widget.stop);
    final amountDue = (widget.stop['amount_due'] as num?)?.toInt() ?? 0;
    final requiresCash =
        (mode == HandoverMode.monthEndDues ||
            mode == HandoverMode.standardCod) &&
        amountDue > 0;

    final pdDays = int.tryParse(_pdDaysCtrl.text.trim()) ?? 0;
    final pdMaxPaise =
        pdDays * _pdDailyRatePaise + (_pdSettleDues ? _pdPastDuesPaise : 0);
    final pdCashRs = int.tryParse(_pdCashCtrl.text.trim()) ?? 0;
    final pdOverCap = pdMaxPaise > 0 && (pdCashRs * 100) > pdMaxPaise;

    return AppSheet(
      title: switch (_sheetMode) {
        _PodSheetMode.handover => 'Doorstep handover',
        _PodSheetMode.cancel => 'Cancel stop',
        _PodSheetMode.paymentDays => 'Mark days paid',
      },
      onClose: busy || _pdBusy ? null : () => Navigator.of(context).pop(),
      footer: switch (_sheetMode) {
        _PodSheetMode.handover => AppGradientButton(
          label: 'Verify & Complete',
          icon: AppIcons.shield,
          tone: requiresCash ? AppGlassTone.green : AppGlassTone.blue,
          busy: busy,
          onTap: busy ? null : _submitHandover,
        ),
        _PodSheetMode.cancel => AppGradientButton(
          label: 'Confirm Cancel',
          icon: AppIcons.ban,
          tone: AppGlassTone.red,
          busy: busy,
          onTap: busy ? null : _submitCancel,
        ),
        _PodSheetMode.paymentDays => AppGradientButton(
          label: 'Save payment',
          icon: AppIcons.money,
          tone: AppGlassTone.green,
          busy: _pdBusy,
          enabled: !_pdBusy && !pdOverCap,
          onTap: _pdBusy || pdOverCap ? null : _savePaymentDays,
        ),
      },
      child: AppStepContainer(
        stepKey: _sheetMode,
        direction: _stepDirection,
        child: switch (_sheetMode) {
          _PodSheetMode.handover => _buildHandoverView(busy: busy),
          _PodSheetMode.cancel => _buildCancelView(busy: busy),
          _PodSheetMode.paymentDays => _buildPaymentDaysView(),
        },
      ),
    );
  }

  Widget _buildHandoverView({required bool busy}) {
    final stop = widget.stop;
    final customerName = stop['customer_name']?.toString() ?? 'Customer';
    final phone = stop['customer_phone']?.toString() ?? '';
    final qty = stop['quantity']?.toString() ?? '1';
    final address = (stop['address'] as Map<String, dynamic>?) ?? {};
    final formattedAddress =
        address['formatted']?.toString() ?? 'Delivery address';
    final landmark = address['landmark']?.toString() ?? '';
    final hasLift = address['has_lift'] == true;
    final mode = resolveHandoverMode(stop);
    final isSubscription = mode == HandoverMode.dailySubscription;
    final isMonthlyDues = mode == HandoverMode.monthEndDues;
    final isCod = mode == HandoverMode.standardCod;
    final amountDue = stop['amount_due'] as int? ?? 0;

    return Column(
      key: const ValueKey('pod_handover'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // Customer Header + Quantity Pill
        Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    customerName,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  if (phone.isNotEmpty) ...[
                    const SizedBox(height: 2),
                    Text(
                      phone,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: ShodashaTheme.blueTint,
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$qty × 20L Cane',
                style: const TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.blueDark,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
            if (phone.isNotEmpty) ...[
              const SizedBox(width: 6),
              SkyBubbleIconButton(
                icon: AppIcons.phone,
                color: InkHues.green,
                tooltip: 'Call customer',
                size: 38,
                iconSize: 18,
                onPressed: () => _makeCall(phone),
              ),
            ],
          ],
        ),
        const SizedBox(height: AppSpacing.md),

        // Delivery Address Card
        LiquidGlassCard(
          tinted: true,
          padding: const EdgeInsets.all(AppSpacing.md),
          borderRadius: ShodashaTheme.radiusSm,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const AppIcon(AppIcons.mapPin, size: 16, color: InkHues.blue),
                  const SizedBox(width: AppSpacing.xs),
                  Expanded(
                    child: Text(
                      formattedAddress,
                      style: const TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                        color: ShodashaTheme.ink,
                        height: 1.35,
                      ),
                    ),
                  ),
                ],
              ),
              if (landmark.isNotEmpty) ...[
                const SizedBox(height: 4),
                Padding(
                  padding: const EdgeInsets.only(left: 20),
                  child: Text(
                    'Landmark: $landmark',
                    style: const TextStyle(
                      fontSize: 12,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ),
              ],
              const SizedBox(height: 6),
              Padding(
                padding: const EdgeInsets.only(left: 20),
                child: Row(
                  children: [
                    Icon(
                      hasLift ? Icons.elevator_rounded : Icons.stairs_rounded,
                      size: 14,
                      color: hasLift
                          ? ShodashaTheme.successDark
                          : ShodashaTheme.warningDark,
                    ),
                    const SizedBox(width: 4),
                    Text(
                      hasLift ? 'Lift Available' : 'No Lift (Stairs)',
                      style: TextStyle(
                        fontSize: 11.5,
                        fontWeight: FontWeight.w700,
                        color: hasLift
                            ? ShodashaTheme.successDark
                            : ShodashaTheme.warningDark,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.lg),

        // OTP Input (bypassed for offline/uneducated vendor-added customers)
        if (_isOfflineCustomer) ...[
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTint,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
            child: const Text(
              'Offline customer · No OTP required',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blueDark,
              ),
            ),
          ),
        ] else ...[
          const Text(
            'Customer Delivery OTP',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.ink,
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          TextField(
            controller: _otpController,
            enabled: !busy,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textInputAction: TextInputAction.done,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 10,
              color: ShodashaTheme.ink,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            onChanged: (_) {
              if (_errorMessage != null) setState(() => _errorMessage = null);
            },
            decoration: InputDecoration(
              counterText: '',
              hintText: '• • • •',
              hintStyle: const TextStyle(
                fontSize: 24,
                color: ShodashaTheme.border,
                letterSpacing: 10,
              ),
              filled: true,
              fillColor: ShodashaTheme.bg,
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: const BorderSide(color: ShodashaTheme.border),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: const BorderSide(color: ShodashaTheme.border),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: const BorderSide(
                  color: ShodashaTheme.blue,
                  width: 2,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),

        // Empty Canes Collected Stepper
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: ShodashaTheme.bg,
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            border: Border.all(color: ShodashaTheme.border),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Empty Canes Collected',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    Text(
                      _maxEmpties == 0
                          ? 'No empty jars to collect'
                          : (stop['jars_held'] is int &&
                                (stop['jars_held'] as int) > 0)
                          ? '${stop['jars_held']} with customer • max $_maxEmpties'
                          : 'Doorstep bottle return (max $_maxEmpties)',
                      style: const TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.muted,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              AppStepper(
                value: _emptiesCount,
                min: 0,
                max: _maxEmpties,
                semanticLabel: 'Empty canes collected',
                onChanged: busy
                    ? null
                    : (v) => setState(() => _emptiesCount = v),
              ),
            ],
          ),
        ),

        // Prepaid Online Notice
        if (mode == HandoverMode.prepaid) ...[
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.successTint,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(
                color: ShodashaTheme.success.withValues(alpha: 0.35),
              ),
            ),
            child: const Row(
              children: [
                AppIcon(AppIcons.checkCircle, color: InkHues.green, size: 20),
                SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Paid online · ₹0 cash',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.successDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Subscription Notice
        if (isSubscription && !isMonthlyDues) ...[
          const SizedBox(height: AppSpacing.md),
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTint,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(
                color: ShodashaTheme.blue.withValues(alpha: 0.3),
              ),
            ),
            child: Row(
              children: [
                const AppIcon(AppIcons.calendar, color: InkHues.blue, size: 20),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    stop['is_advance_paid'] == true
                        ? 'Advance paid · ₹0 due today'
                        : 'Monthly plan · ₹0 due today',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.blueDark,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],

        // Month-End Dues or Standard COD Cash Collection + Bounded Input
        if ((isMonthlyDues || (!isSubscription && isCod)) && amountDue > 0) ...[
          const SizedBox(height: AppSpacing.md),
          Builder(
            builder: (context) {
              final orderDue = (stop['order_amount_due'] as num?)?.toInt() ?? 0;
              final pastDues = (stop['past_dues'] as num?)?.toInt() ?? 0;
              final cashRs = int.tryParse(_cashController.text.trim()) ?? 0;
              final overCap =
                  _cashReceived && !_unpaidToday && (cashRs * 100) > amountDue;
              final titleText = isMonthlyDues && orderDue > 0 && pastDues > 0
                  ? 'Collect ₹${(amountDue / 100).toStringAsFixed(0)} (₹${(orderDue / 100).toStringAsFixed(0)} + ₹${(pastDues / 100).toStringAsFixed(0)} dues)'
                  : isMonthlyDues
                  ? 'Collect ₹${(amountDue / 100).toStringAsFixed(0)} Dues'
                  : 'Collect ₹${(amountDue / 100).toStringAsFixed(0)} Cash';
              return Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.warningTint.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(color: ShodashaTheme.warning, width: 1.5),
                ),
                child: Column(
                  children: [
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: busy
                          ? null
                          : () => _toggleCashReceived(
                              !(_cashReceived && !_unpaidToday),
                              amountDue,
                            ),
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(
                          minHeight: ShodashaTheme.minTarget,
                        ),
                        child: Row(
                          children: [
                            Checkbox(
                              value: _cashReceived && !_unpaidToday,
                              activeColor: ShodashaTheme.warningDark,
                              onChanged: busy
                                  ? null
                                  : (v) => _toggleCashReceived(
                                      v ?? false,
                                      amountDue,
                                    ),
                            ),
                            const SizedBox(width: AppSpacing.xs),
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    titleText,
                                    style: const TextStyle(
                                      fontSize: 14,
                                      fontWeight: FontWeight.w700,
                                      color: ShodashaTheme.ink,
                                      fontFeatures: [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const Text(
                                    'Confirm exact or partial cash received in hand',
                                    style: TextStyle(
                                      fontSize: 11.5,
                                      color: ShodashaTheme.muted,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                    AppReveal(
                      visible: _cashReceived && !_unpaidToday,
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: TextField(
                          controller: _cashController,
                          enabled: !busy,
                          keyboardType: TextInputType.number,
                          maxLength: 6,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(6),
                          ],
                          onChanged: (_) =>
                              setState(() => _errorMessage = null),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            labelText: 'Cash collected (₹)',
                            prefixText: '₹ ',
                            helperText: 'Max ₹${amountDue ~/ 100}',
                            errorText: overCap
                                ? 'Cannot exceed ₹${amountDue ~/ 100}'
                                : null,
                            counterText: '',
                            isDense: true,
                          ),
                        ),
                      ),
                    ),
                    if (!isMonthlyDues) ...[
                      const Divider(height: 12),
                      Row(
                        children: [
                          const Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  'Customer did not pay today',
                                  style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                                Text(
                                  'Adds amount to customer dues (Udhaar)',
                                  style: TextStyle(
                                    fontSize: 11.5,
                                    color: ShodashaTheme.muted,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          AppSwitch(
                            value: _unpaidToday,
                            semanticLabel: 'Customer did not pay today',
                            onChanged: busy
                                ? null
                                : (v) => setState(() {
                                    _unpaidToday = v;
                                    if (v) _cashReceived = false;
                                  }),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
        ],

        if ((stop['customer_id'] ?? '').toString().isNotEmpty) ...[
          const SizedBox(height: AppSpacing.sm),
          OutlinedButton.icon(
            onPressed: busy ? null : _openPaymentDays,
            icon: const AppIcon(
              AppIcons.calendar,
              size: 18,
              color: InkHues.blue,
            ),
            label: const Text('Mark Days Paid (Weekly / Monthly)'),
          ),
        ],

        AppReveal(
          visible: _errorMessage != null,
          child: _errorBanner(_errorMessage ?? ''),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton.icon(
            onPressed: busy ? null : () => _switchMode(_PodSheetMode.cancel),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: ShodashaTheme.danger,
            ),
            icon: const AppIcon(AppIcons.ban, size: 17, color: InkHues.red),
            label: const Text(
              'Cancel stop instead',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCancelView({required bool busy}) {
    return Column(
      key: const ValueKey('pod_cancel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Enter vendor 4-digit cancel OTP',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: ShodashaTheme.inkSecondary,
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        TextField(
          controller: _cancelOtpController,
          enabled: !busy,
          keyboardType: TextInputType.number,
          maxLength: 4,
          inputFormatters: [
            FilteringTextInputFormatter.digitsOnly,
            LengthLimitingTextInputFormatter(4),
          ],
          onChanged: (_) {
            if (_errorMessage != null) setState(() => _errorMessage = null);
          },
          decoration: InputDecoration(
            labelText: 'Cancellation OTP (4-digit)',
            hintText: 'Enter OTP from vendor',
            counterText: '',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        DropdownButtonFormField<String>(
          initialValue: _cancelReason,
          decoration: InputDecoration(
            labelText: 'Reason',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
          ),
          items: const [
            DropdownMenuItem(
              value: 'CUSTOMER_UNREACHABLE',
              child: Text('Customer unreachable'),
            ),
            DropdownMenuItem(
              value: 'DOOR_LOCKED',
              child: Text('Door locked / no one home'),
            ),
            DropdownMenuItem(
              value: 'CUSTOMER_REFUSED',
              child: Text('Customer refused order'),
            ),
            DropdownMenuItem(
              value: 'INCORRECT_ADDRESS',
              child: Text('Incorrect address / not found'),
            ),
          ],
          onChanged: busy
              ? null
              : (v) =>
                    setState(() => _cancelReason = v ?? 'CUSTOMER_UNREACHABLE'),
        ),
        AppReveal(
          visible: _errorMessage != null,
          child: _errorBanner(_errorMessage ?? ''),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton(
            onPressed: busy ? null : () => _switchMode(_PodSheetMode.handover),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: ShodashaTheme.muted,
            ),
            child: const Text(
              'Back to handover',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _errorBanner(String message) {
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTint,
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          border: Border.all(
            color: ShodashaTheme.danger.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            const AppIcon(AppIcons.error, color: InkHues.red, size: 18),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: const TextStyle(
                  color: ShodashaTheme.dangerDark,
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPaymentDaysView() {
    final daysPaid = int.tryParse(_pdDaysCtrl.text.trim()) ?? 0;
    final maxPaise =
        daysPaid * _pdDailyRatePaise + (_pdSettleDues ? _pdPastDuesPaise : 0);
    final cashRs = int.tryParse(_pdCashCtrl.text.trim()) ?? 0;
    final overCap = maxPaise > 0 && (cashRs * 100) > maxPaise;
    return Column(
      key: const ValueKey('pod_payment_days'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: TextField(
                controller: _pdDaysCtrl,
                enabled: !_pdBusy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (v) {
                  final d = int.tryParse(v.trim()) ?? 0;
                  setState(() {
                    _recalcCash(d, _pdSettleDues);
                    _pdError = null;
                  });
                },
                decoration: const InputDecoration(labelText: 'Days paid'),
              ),
            ),
            const SizedBox(width: AppSpacing.md),
            Expanded(
              child: TextField(
                controller: _pdCashCtrl,
                enabled: !_pdBusy,
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                onChanged: (_) => setState(() => _pdError = null),
                decoration: InputDecoration(
                  labelText: 'Cash received (₹)',
                  prefixText: '₹ ',
                  helperText: maxPaise > 0 ? 'Max ₹${maxPaise ~/ 100}' : null,
                  errorText: overCap ? 'Max ₹${maxPaise ~/ 100}' : null,
                ),
              ),
            ),
          ],
        ),
        Row(
          children: [
            const Expanded(
              child: Text(
                'Also clear pending dues?',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            AppSwitch(
              value: _pdSettleDues,
              semanticLabel: 'Also clear pending dues',
              onChanged: _pdBusy
                  ? null
                  : (v) => setState(() {
                      _pdSettleDues = v;
                      _recalcCash(
                        int.tryParse(_pdDaysCtrl.text.trim()) ?? 0,
                        v,
                      );
                      _pdError = null;
                    }),
            ),
          ],
        ),
        AppReveal(
          visible: _pdError != null,
          child: Padding(
            padding: const EdgeInsets.only(top: AppSpacing.sm),
            child: Text(
              _pdError ?? '',
              style: const TextStyle(
                color: ShodashaTheme.danger,
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.md),
        Center(
          child: TextButton(
            onPressed: _pdBusy
                ? null
                : () => _switchMode(_PodSheetMode.handover),
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            child: const Text(
              'Back to handover',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }
}
