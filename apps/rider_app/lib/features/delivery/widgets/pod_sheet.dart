import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';

part 'handover_mode.dart';

enum _PodSheetMode { handover, cancel }

enum _PodSubmitState { idle, submitting }

/// Doorstep Handover & Stop Cancellation sheet with explicit state machines.
class PodSheet extends StatefulWidget {
  const PodSheet({
    super.key,
    required this.stop,
    required this.api,
    required this.onSuccess,
    this.onCancelled,
  });

  final Map<String, dynamic> stop;
  final ApiClient api;
  final VoidCallback onSuccess;
  final VoidCallback? onCancelled;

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
  _PodSubmitState _submitState = _PodSubmitState.idle;
  String _cancelReason = 'CUSTOMER_UNREACHABLE';
  String? _errorMessage;

  bool get _isOfflineCustomer => widget.stop['is_offline_customer'] == true;

  @override
  void initState() {
    super.initState();
    final qty =
        widget.stop['quantity'] is int ? widget.stop['quantity'] as int : 1;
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
    _cashController.text =
        amountDue > 0 ? formatPaiseForInput(amountDue) : '0';
  }

  @override
  void dispose() {
    _otpController.dispose();
    _cancelOtpController.dispose();
    _cashController.dispose();
    super.dispose();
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
    final requiresCash = (mode == HandoverMode.monthEndDues ||
            mode == HandoverMode.standardCod) &&
        amountDue > 0;
    if (requiresCash && !_cashReceived && !_unpaidToday) {
      setState(
        () => _errorMessage =
            'Confirm cash collected OR mark "Customer did not pay today"',
      );
      return;
    }
    final parsedPaise = _cashController.text.trim().isEmpty
        ? 0
        : parseRupeesToPaise(_cashController.text);
    if (requiresCash && _cashReceived && !_unpaidToday && parsedPaise == null) {
      setState(
        () => _errorMessage = 'Enter a valid rupee amount (up to 2 decimals)',
      );
      return;
    }
    final cashPaise = (requiresCash && _cashReceived && !_unpaidToday)
        ? (parsedPaise ?? 0)
        : 0;
    if (requiresCash && _cashReceived && !_unpaidToday && cashPaise > amountDue) {
      setState(
        () => _errorMessage =
            'Cash collected cannot exceed ${formatInr(amountDue)}',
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final busy = _submitState == _PodSubmitState.submitting;

    return AppSheet(
      title: _sheetMode == _PodSheetMode.handover
          ? 'Doorstep handover'
          : 'Cancel stop',
      onClose: busy ? null : () => Navigator.of(context).pop(),
      child: AnimatedSwitcher(
        duration: reduceMotion ? Duration.zero : AppMotion.normal,
        switchInCurve: AppMotion.easeOut,
        switchOutCurve: AppMotion.easeOut,
        child: _sheetMode == _PodSheetMode.handover
            ? _buildHandoverView(busy: busy, reduceMotion: reduceMotion)
            : _buildCancelView(busy: busy, reduceMotion: reduceMotion),
      ),
    );
  }

  Widget _buildHandoverView({
    required bool busy,
    required bool reduceMotion,
  }) {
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
                icon: Icons.call_rounded,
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
                  const Icon(
                    Icons.location_on_rounded,
                    size: 16,
                    color: ShodashaTheme.blue,
                  ),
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
              'Offline customer — no OTP required',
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
                borderSide: const BorderSide(color: ShodashaTheme.blue, width: 2),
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
              Row(
                children: [
                  IconButton(
                    onPressed: !busy && _emptiesCount > 0
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _emptiesCount--);
                          }
                        : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    color: ShodashaTheme.ink,
                  ),
                  AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    switchInCurve: AppMotion.easeOut,
                    switchOutCurve: AppMotion.easeOut,
                    child: SizedBox(
                      key: ValueKey(_emptiesCount),
                      width: 28,
                      child: Text(
                        '$_emptiesCount',
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.ink,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: !busy && _emptiesCount < _maxEmpties
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _emptiesCount++);
                          }
                        : null,
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    color: ShodashaTheme.blue,
                  ),
                ],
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
                Icon(
                  Icons.check_circle_outline_rounded,
                  color: ShodashaTheme.successDark,
                  size: 20,
                ),
                SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Text(
                    'Paid Online (₹0 Cash) — Verify OTP only',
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
                const Icon(
                  Icons.calendar_month_rounded,
                  color: ShodashaTheme.blueDark,
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stop['is_advance_paid'] == true
                            ? 'Advance paid'
                            : 'Monthly plan',
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.blueDark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      const Text(
                        'Do NOT collect daily cash — ₹0 due today',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                    ],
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
              final orderDue =
                  (stop['order_amount_due'] as num?)?.toInt() ?? 0;
              final pastDues =
                  (stop['past_dues'] as num?)?.toInt() ?? 0;
              final parsedCash = _cashController.text.trim().isEmpty
                  ? 0
                  : parseRupeesToPaise(_cashController.text);
              final invalidFormat = _cashReceived && !_unpaidToday && parsedCash == null;
              final overCap = _cashReceived && !_unpaidToday && (invalidFormat || (parsedCash ?? 0) > amountDue);
              final titleText = isMonthlyDues && orderDue > 0 && pastDues > 0
                  ? 'Collect ${formatInr(amountDue)} (${formatInr(orderDue)} + ${formatInr(pastDues)} dues)'
                  : isMonthlyDues
                      ? 'Collect ${formatInr(amountDue)} Dues'
                      : 'Collect ${formatInr(amountDue)} Cash';
              return Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.warningTint.withValues(alpha: 0.45),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(color: ShodashaTheme.warning, width: 1.5),
                ),
                child: Column(
                  children: [
                    Row(
                      children: [
                        Checkbox(
                          value: _cashReceived && !_unpaidToday,
                          activeColor: ShodashaTheme.warningDark,
                          onChanged: busy
                              ? null
                              : (v) => setState(() {
                                    _cashReceived = v ?? false;
                                    if (_cashReceived) {
                                      _unpaidToday = false;
                                      if (_cashController.text.trim().isEmpty ||
                                          _cashController.text.trim() == '0') {
                                        _cashController.text =
                                            formatPaiseForInput(amountDue);
                                      }
                                    }
                                  }),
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
                                  fontFeatures: [FontFeature.tabularFigures()],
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
                    if (_cashReceived && !_unpaidToday) ...[
                      const SizedBox(height: 8),
                      TextField(
                        controller: _cashController,
                        enabled: !busy,
                        keyboardType: const TextInputType.numberWithOptions(decimal: true),
                        maxLength: 9,
                        inputFormatters: [
                          FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?$')),
                          LengthLimitingTextInputFormatter(9),
                        ],
                        onChanged: (_) => setState(() => _errorMessage = null),
                        style: const TextStyle(
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                        decoration: InputDecoration(
                          labelText: 'Cash collected (₹)',
                          prefixText: '₹ ',
                          helperText: 'Max ${formatInr(amountDue)}',
                          errorText: invalidFormat
                              ? 'Enter a valid rupee amount (up to 2 decimals)'
                              : overCap
                                  ? 'Cannot exceed ${formatInr(amountDue)}'
                                  : null,
                          counterText: '',
                          isDense: true,
                        ),
                      ),
                    ],
                    if (!isMonthlyDues) ...[
                      const Divider(height: 12),
                      Material(
                        type: MaterialType.transparency,
                        child: SwitchListTile.adaptive(
                          contentPadding: EdgeInsets.zero,
                          value: _unpaidToday,
                          title: const Text(
                            'Customer did not pay today',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
                          ),
                          subtitle: const Text(
                            'Adds amount to customer dues (Udhaar)',
                            style: TextStyle(fontSize: 11.5, color: ShodashaTheme.muted),
                          ),
                          onChanged: busy
                              ? null
                              : (v) => setState(() {
                                    _unpaidToday = v;
                                    if (v) _cashReceived = false;
                                  }),
                        ),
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
            onPressed: busy ? null : () => _openRiderPaymentDaysSheet(context),
            icon: const Icon(Icons.event_repeat_rounded, size: 18),
            label: const Text('Mark Days Paid (Weekly / Monthly)'),
          ),
        ],

        AnimatedSize(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: AppMotion.easeOut,
          child: _errorMessage != null
              ? _errorBanner(_errorMessage!)
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: AppSpacing.xl),

        AppGradientButton(
          label: 'Verify & Complete',
          icon: Icons.verified_rounded,
          busy: busy,
          onTap: busy ? null : _submitHandover,
        ),
        const SizedBox(height: AppSpacing.sm),
        Center(
          child: TextButton.icon(
            onPressed: busy
                ? null
                : () => setState(() {
                      _sheetMode = _PodSheetMode.cancel;
                      _errorMessage = null;
                    }),
            style: TextButton.styleFrom(
              minimumSize: const Size(48, 48),
              foregroundColor: ShodashaTheme.danger,
            ),
            icon: const Icon(Icons.cancel_outlined, size: 17),
            label: const Text(
              'Cancel stop instead',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildCancelView({
    required bool busy,
    required bool reduceMotion,
  }) {
    return Column(
      key: const ValueKey('pod_cancel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const Text(
          'Ask your vendor for the 4-digit cancellation OTP before cancelling this stop.',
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
              : (v) => setState(
                    () => _cancelReason = v ?? 'CUSTOMER_UNREACHABLE',
                  ),
        ),
        AnimatedSize(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: AppMotion.easeOut,
          child: _errorMessage != null
              ? _errorBanner(_errorMessage!)
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: AppSpacing.xl),
        AppButton(
          label: busy ? 'Cancelling…' : 'Confirm Cancel',
          kind: AppButtonKind.danger,
          busy: busy,
          onPressed: busy ? null : _submitCancel,
        ),
        const SizedBox(height: AppSpacing.sm),
        Center(
          child: TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                      _sheetMode = _PodSheetMode.handover;
                      _errorMessage = null;
                    }),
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
            const Icon(
              Icons.error_outline_rounded,
              color: ShodashaTheme.dangerDark,
              size: 18,
            ),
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

  Future<void> _openRiderPaymentDaysSheet(BuildContext ctx) async {
    final customerId = (widget.stop['customer_id'] ?? '').toString();
    if (customerId.isEmpty) return;
    final dailyRatePaise = (widget.stop['daily_rate_paise'] as num?)?.toInt() ??
        (widget.stop['order_amount_due'] as num?)?.toInt() ??
        (widget.stop['order_amount'] as num?)?.toInt() ??
        0;
    final pastDuesPaise = (widget.stop['past_dues'] as num?)?.toInt() ?? 0;
    var settleDues = true;
    final daysCtrl = TextEditingController(text: '7');
    final cashCtrl = TextEditingController(
      text: dailyRatePaise > 0
          ? formatPaiseForInput(dailyRatePaise * 7 + pastDuesPaise)
          : '',
    );
    String? sheetError;
    var busy = false;
    await showAppSheet<void>(
      context: ctx,
      builder: (sCtx) => StatefulBuilder(
        builder: (sCtx, setS) {
          final daysPaid = int.tryParse(daysCtrl.text.trim()) ?? 0;
          final daysInvalid = daysPaid < 0 || daysPaid > 365;
          final maxPaise =
              daysPaid * dailyRatePaise + (settleDues ? pastDuesPaise : 0);
          final parsedCash = parseRupeesToPaise(cashCtrl.text);
          final cashInvalid = cashCtrl.text.trim().isEmpty || parsedCash == null;
          final cashPaise = parsedCash ?? 0;
          final zeroForDays = daysPaid > 0 && cashPaise <= 0;
          final overCap = cashInvalid || daysInvalid || zeroForDays || (maxPaise > 0 && cashPaise > maxPaise);
          return AppSheet(
          title: 'Mark days paid',
          onClose: () => Navigator.of(sCtx).pop(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: daysCtrl,
                      keyboardType: TextInputType.number,
                      maxLength: 3,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      onChanged: (v) {
                        final d = (int.tryParse(v.trim()) ?? 0).clamp(0, 365);
                        setS(() {
                          if (dailyRatePaise > 0) {
                            cashCtrl.text = formatPaiseForInput(
                              d * dailyRatePaise + (settleDues ? pastDuesPaise : 0),
                            );
                          }
                          sheetError = null;
                        });
                      },
                      decoration: InputDecoration(
                        labelText: 'Days paid',
                        counterText: '',
                        errorText: daysInvalid ? '0–365 days' : null,
                      ),
                    ),
                  ),
                  const SizedBox(width: AppSpacing.md),
                  Expanded(
                    child: TextField(
                      controller: cashCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      inputFormatters: [FilteringTextInputFormatter.allow(RegExp(r'^\d{0,6}(\.\d{0,2})?$'))],
                      onChanged: (_) => setS(() => sheetError = null),
                      decoration: InputDecoration(
                        labelText: 'Cash received (₹)',
                        prefixText: '₹ ',
                        helperText: maxPaise > 0
                            ? 'Max ${formatInr(maxPaise)}'
                            : null,
                        errorText: cashInvalid
                            ? 'Enter valid cash amount'
                            : zeroForDays
                                ? 'Cash required for >0 days'
                                : (maxPaise > 0 && cashPaise > maxPaise)
                                    ? 'Max ${formatInr(maxPaise)}'
                                    : null,
                      ),
                    ),
                  ),
                ],
              ),
              SwitchListTile.adaptive(
                contentPadding: EdgeInsets.zero,
                value: settleDues,
                title: const Text('Also clear pending dues?', style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                onChanged: (v) => setS(() {
                  settleDues = v;
                  if (dailyRatePaise > 0) {
                    cashCtrl.text = formatPaiseForInput(
                      daysPaid.clamp(0, 365) * dailyRatePaise + (settleDues ? pastDuesPaise : 0),
                    );
                  }
                  sheetError = null;
                }),
              ),
              if (sheetError != null) ...[
                const SizedBox(height: AppSpacing.sm),
                Text(
                  sheetError!,
                  style: const TextStyle(color: ShodashaTheme.danger, fontSize: 12.5, fontWeight: FontWeight.w600),
                ),
              ],
              const SizedBox(height: AppSpacing.md),
              AppGradientButton(
                label: 'Save payment',
                busy: busy,
                enabled: !busy && !overCap,
                onTap: busy || overCap
                    ? null
                    : () async {
                        setS(() {
                          busy = true;
                          sheetError = null;
                        });
                        try {
                          await widget.api.recordPaymentDays(
                            customerId: customerId,
                            daysPaid: daysPaid,
                            cashPaise: cashPaise,
                            settleDues: settleDues,
                          );
                          if (sCtx.mounted) Navigator.of(sCtx).pop();
                          if (mounted) {
                            showAppToast(context, 'Payment days recorded', tone: AppToastTone.success);
                          }
                        } catch (e) {
                          if (sCtx.mounted) {
                            setS(() {
                              busy = false;
                              sheetError = e is ApiException
                                  ? e.message
                                  : 'Could not save payment';
                            });
                          }
                        }
                      },
              ),
            ],
          ),
        );
        },
      ),
    );
    daysCtrl.dispose();
    cashCtrl.dispose();
  }
}
