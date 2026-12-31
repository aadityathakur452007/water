import 'dart:async' show unawaited;
import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show DraftDebouncer, FormDraftStore, newIdempotencyKey;
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../../core/api_client.dart';
import '../../sync/rider_sync_controller.dart';

part 'handover_mode.dart';

enum _PodSheetMode { handover, fail, cancel }

enum _PodSubmitState { idle, submitting, success }

/// Doorstep Handover, Failure & Stop Cancellation sheet with explicit state machines.
class PodSheet extends StatefulWidget {
  const PodSheet({
    super.key,
    required this.stop,
    required this.api,
    required this.onSuccess,
    this.syncController,
    this.onFailed,
    this.onCancelled,
    this.onQueuedOffline,
    this.onSuccessDetail,
  });

  final Map<String, dynamic> stop;
  final ApiClient api;
  final VoidCallback onSuccess;
  final RiderSyncController? syncController;
  final VoidCallback? onFailed;
  final VoidCallback? onCancelled;
  final VoidCallback? onQueuedOffline;
  final void Function(int cashPaise, int empties)? onSuccessDetail;

  @override
  State<PodSheet> createState() => _PodSheetState();
}

class _PodSheetState extends State<PodSheet> {
  final _otpController = TextEditingController();
  final _cancelOtpController = TextEditingController();
  final _cashController = TextEditingController();
  final _failNoteController = TextEditingController();
  final _draft = DraftDebouncer();
  late final String _draftId = 'rider.pod.${widget.stop['id']}';
  late final String _idemKey = newIdempotencyKey();
  late int _emptiesCount;
  late int _fullsCount;
  late final int _expectedQty;
  late final int _maxEmpties;
  int _damagedEmpties = 0;
  String _emptyCondition = 'cracked';
  int _capsMissing = 0;
  bool _sealOk = true;
  late final int _maxCashRs;
  _PodSheetMode _sheetMode = _PodSheetMode.handover;
  _PodSubmitState _submitState = _PodSubmitState.idle;
  String _failReason = 'CUSTOMER_UNREACHABLE';
  String _cancelReason = 'CUSTOMER_UNREACHABLE';
  String? _errorMessage;

  bool get _isOfflineCustomer => widget.stop['is_offline_customer'] == true;
  int get _maxCapsMissing => math.max(0, _emptiesCount - _damagedEmpties);

  @override
  void initState() {
    super.initState();
    final qty = widget.stop['quantity'] is int
        ? widget.stop['quantity'] as int
        : 1;
    _expectedQty = qty < 0 ? 0 : qty;
    _fullsCount = _expectedQty;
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
    final dueRs = (amountDue / 100).round();
    _maxCashRs = math.min(9999, dueRs + 500);
    _cashController.text = amountDue > 0 ? '${amountDue ~/ 100}' : '0';
    _cashController.addListener(_saveDraftSoon);
    _failNoteController.addListener(_saveDraftSoon);
    _restoreDraft();
  }

  Future<void> _restoreDraft() async {
    final saved = await FormDraftStore.read(_draftId);
    if (!mounted || saved == null) return;
    setState(() {
      if (saved['cash'] is String && (saved['cash'] as String).isNotEmpty) {
        _cashController.text = saved['cash'] as String;
      }
      if (saved['fulls'] is int) {
        _fullsCount = (saved['fulls'] as int).clamp(0, _expectedQty);
      }
      if (saved['empties'] is int) {
        _emptiesCount = (saved['empties'] as int).clamp(0, _maxEmpties);
      }
      if (saved['damaged'] is int) {
        _damagedEmpties = (saved['damaged'] as int).clamp(0, _emptiesCount);
      }
      if (saved['caps'] is int) {
        _capsMissing = (saved['caps'] as int).clamp(0, _maxCapsMissing);
      }
      if (saved['seal_ok'] is bool) _sealOk = saved['seal_ok'] as bool;
      if (saved['fail_reason'] is String &&
          (saved['fail_reason'] as String).isNotEmpty) {
        _failReason = saved['fail_reason'] as String;
      }
      if (saved['fail_note'] is String) {
        _failNoteController.text = saved['fail_note'] as String;
      }
    });
  }

  void _saveDraftSoon() {
    _draft.schedule(() {
      unawaited(
        FormDraftStore.write(_draftId, {
          'cash': _cashController.text,
          'fulls': _fullsCount,
          'empties': _emptiesCount,
          'damaged': _damagedEmpties,
          'caps': _capsMissing,
          'seal_ok': _sealOk,
          'fail_reason': _failReason,
          'fail_note': _failNoteController.text,
        }),
      );
    });
  }

  @override
  void dispose() {
    _draft.dispose();
    _cashController.removeListener(_saveDraftSoon);
    _failNoteController.removeListener(_saveDraftSoon);
    _otpController.dispose();
    _cancelOtpController.dispose();
    _cashController.dispose();
    _failNoteController.dispose();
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
    final collectCash =
        mode == HandoverMode.monthEndDues || mode == HandoverMode.standardCod;
    final cashEnteredRs = int.tryParse(_cashController.text.trim()) ?? 0;
    if (collectCash && cashEnteredRs > _maxCashRs) {
      setState(
        () => _errorMessage =
            'Cash cannot exceed ₹$_maxCashRs (due + max ₹500 advance)',
      );
      return;
    }
    final cashPaise = collectCash ? cashEnteredRs * 100 : 0;

    setState(() {
      _submitState = _PodSubmitState.submitting;
      _errorMessage = null;
    });

    try {
      await widget.api.completeDelivery(
        stopId: widget.stop['id'].toString(),
        deliveryOtp: otp,
        emptiesCount: _emptiesCount,
        fullsGiven: _fullsCount,
        cash: cashPaise,
        damagedEmpties: _damagedEmpties,
        capsMissing: _capsMissing,
        emptyCondition: _damagedEmpties > 0 ? _emptyCondition : null,
        sealOk: _sealOk,
        idempotencyKey: _idemKey,
      );
      if (mounted) {
        unawaited(FormDraftStore.clear(_draftId));
        setState(() => _submitState = _PodSubmitState.success);
        Navigator.of(context).pop();
        widget.onSuccess();
        widget.onSuccessDetail?.call(cashPaise, _emptiesCount);
      }
    } catch (e) {
      if (e is ApiException && e.isNetwork && widget.syncController != null) {
        await widget.syncController!.enqueuePod(
          stopId: widget.stop['id'].toString(),
          idempotencyKey: _idemKey,
          cashAmountPaise: cashPaise,
          pod: {
            'delivery_otp': otp,
            'empties_count': _emptiesCount,
            'cash': cashPaise,
            'fulls_given': _fullsCount,
            'damaged_empties': _damagedEmpties,
            'caps_missing': _capsMissing,
            if (_damagedEmpties > 0) 'empty_condition': _emptyCondition,
            'seal_ok': _sealOk,
          },
        );
        if (mounted) {
          unawaited(FormDraftStore.clear(_draftId));
          Navigator.of(context).pop();
          widget.onQueuedOffline?.call();
        }
        return;
      }
      if (mounted) {
        setState(() {
          _submitState = _PodSubmitState.idle;
          _errorMessage = friendlyErrorText(e);
        });
      }
    }
  }

  Future<void> _submitFail() async {
    if (_submitState == _PodSubmitState.submitting) return;
    setState(() {
      _submitState = _PodSubmitState.submitting;
      _errorMessage = null;
    });
    try {
      await widget.api.failDelivery(
        stopId: widget.stop['id'].toString(),
        reasonCode: _failReason,
        note: _failNoteController.text.trim(),
      );
      if (mounted) {
        unawaited(FormDraftStore.clear(_draftId));
        Navigator.of(context).pop();
        widget.onFailed?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitState = _PodSubmitState.idle;
          _errorMessage = friendlyErrorText(e);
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
        unawaited(FormDraftStore.clear(_draftId));
        Navigator.of(context).pop();
        widget.onCancelled?.call();
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _submitState = _PodSubmitState.idle;
          _errorMessage = friendlyErrorText(e);
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final busy = _submitState == _PodSubmitState.submitting;
    final succeeded = _submitState == _PodSubmitState.success;

    return AppSheet(
      title: switch (_sheetMode) {
        _PodSheetMode.handover => 'Doorstep handover',
        _PodSheetMode.fail => 'Mark stop failed',
        _PodSheetMode.cancel => 'Cancel stop',
      },
      onClose: (busy || succeeded) ? null : () => Navigator.of(context).pop(),
      footer: switch (_sheetMode) {
        _PodSheetMode.handover => AppGradientButton(
          label: 'Verify & Complete',
          icon: Icons.verified_rounded,
          busy: busy,
          success: succeeded,
          busyLabel: 'Verifying…',
          successLabel: 'Verified',
          onTap: (busy || succeeded) ? null : _submitHandover,
        ),
        _PodSheetMode.fail => AppButton(
          label: 'Confirm Failed',
          kind: AppButtonKind.danger,
          busy: busy,
          busyLabel: 'Saving…',
          onPressed: busy ? null : _submitFail,
        ),
        _PodSheetMode.cancel => AppButton(
          label: 'Confirm Cancel',
          kind: AppButtonKind.danger,
          busy: busy,
          busyLabel: 'Cancelling…',
          onPressed: busy ? null : _submitCancel,
        ),
      },
      child: AnimatedSwitcher(
        duration: reduceMotion ? Duration.zero : AppMotion.normal,
        switchInCurve: AppMotion.easeOut,
        switchOutCurve: AppMotion.easeOut,
        child: switch (_sheetMode) {
          _PodSheetMode.handover => _buildHandoverView(
            busy: busy,
            reduceMotion: reduceMotion,
          ),
          _PodSheetMode.fail => _buildFailView(
            busy: busy,
            reduceMotion: reduceMotion,
          ),
          _PodSheetMode.cancel => _buildCancelView(
            busy: busy,
            reduceMotion: reduceMotion,
          ),
        },
      ),
    );
  }

  Widget _buildHandoverView({required bool busy, required bool reduceMotion}) {
    final stop = widget.stop;
    final customerName = stop['customer_name']?.toString() ?? 'Customer';
    final phone = stop['customer_phone']?.toString() ?? '';
    final qty = stop['quantity']?.toString() ?? '1';
    final address = (stop['address'] as Map<String, dynamic>?) ?? {};
    final formattedAddress =
        address['formatted']?.toString() ?? 'Delivery address';
    final landmark = address['landmark']?.toString() ?? '';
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
        // Customer Header + Quantity Pill (no raw phone number clutter)
        Row(
          children: [
            Expanded(
              child: Text(
                customerName,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
            ),
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: ShodashaTheme.blueTintOf(context),
                borderRadius: BorderRadius.circular(999),
              ),
              child: Text(
                '$qty × 20L Jar',
                style: TextStyle(
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.blueAccentOf(context),
                  fontFeatures: const [FontFeature.tabularFigures()],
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
        const SizedBox(height: AppSpacing.sm),

        // Concise Location + Landmark line (avoids repeating whole stop card)
        Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.only(top: 2),
              child: Icon(
                Icons.location_on_rounded,
                size: 16,
                color: ShodashaTheme.blueAccentOf(context),
              ),
            ),
            const SizedBox(width: AppSpacing.xs),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    formattedAddress,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.inkSecondaryOf(context),
                      height: 1.35,
                    ),
                  ),
                  if (landmark.isNotEmpty)
                    Text(
                      'Landmark: $landmark',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                ],
              ),
            ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),

        // OTP Input (bypassed for offline/uneducated vendor-added customers)
        if (_isOfflineCustomer) ...[
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
            child: Text(
              'Offline customer — no OTP required',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blueAccentOf(context),
              ),
            ),
          ),
        ] else ...[
          Text(
            'Customer Delivery OTP',
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w700,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.xs),
          TextField(
            controller: _otpController,
            enabled: !busy,
            keyboardType: TextInputType.number,
            maxLength: 4,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _submitHandover(),
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            textAlign: TextAlign.center,
            style: TextStyle(
              fontSize: 28,
              fontWeight: FontWeight.w700,
              letterSpacing: 10,
              color: ShodashaTheme.inkOf(context),
              fontFeatures: const [FontFeature.tabularFigures()],
            ),
            onChanged: (_) {
              if (_errorMessage != null) setState(() => _errorMessage = null);
            },
            decoration: InputDecoration(
              counterText: '',
              hintText: '• • • •',
              hintStyle: TextStyle(
                fontSize: 24,
                color: ShodashaTheme.mutedOf(context),
                letterSpacing: 10,
              ),
              filled: true,
              fillColor: ShodashaTheme.bgOf(context),
              border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: BorderSide(color: ShodashaTheme.borderOf(context)),
              ),
              enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: BorderSide(color: ShodashaTheme.borderOf(context)),
              ),
              focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                borderSide: BorderSide(
                  color: ShodashaTheme.blueAccentOf(context),
                  width: 2,
                ),
              ),
              contentPadding: const EdgeInsets.symmetric(vertical: 14),
            ),
          ),
        ],
        const SizedBox(height: AppSpacing.md),

        // Jars delivered (capped to ordered quantity) + Empty Canes Collected
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: ShodashaTheme.bgOf(context),
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            border: Border.all(color: ShodashaTheme.borderOf(context)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Jars delivered',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    Text(
                      'Ordered $_expectedQty × 20L • extra jars need a new order',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.mutedOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: !busy && _fullsCount > 0
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _fullsCount--);
                          }
                        : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    color: ShodashaTheme.inkOf(context),
                  ),
                  SizedBox(
                    width: 28,
                    child: Text(
                      '$_fullsCount',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: !busy && _fullsCount < _expectedQty
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _fullsCount++);
                          }
                        : null,
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: AppSpacing.md),

        // Empty Canes Collected Stepper
        Container(
          padding: const EdgeInsets.all(AppSpacing.md),
          decoration: BoxDecoration(
            color: ShodashaTheme.bgOf(context),
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            border: Border.all(color: ShodashaTheme.borderOf(context)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Empty Canes Collected',
                      style: TextStyle(
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    Text(
                      _maxEmpties == 0
                          ? 'No empty jars to collect'
                          : (stop['jars_held'] is int &&
                                (stop['jars_held'] as int) > 0)
                          ? '${stop['jars_held']} with customer • max $_maxEmpties'
                          : 'Doorstep bottle return (max $_maxEmpties)',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.mutedOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ],
                ),
              ),
              Row(
                children: [
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: !busy && _emptiesCount > 0
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() {
                              _emptiesCount--;
                              _damagedEmpties = _damagedEmpties.clamp(
                                0,
                                _emptiesCount,
                              );
                              _capsMissing = _capsMissing.clamp(
                                0,
                                _maxCapsMissing,
                              );
                            });
                          }
                        : null,
                    icon: const Icon(Icons.remove_circle_outline_rounded),
                    color: ShodashaTheme.inkOf(context),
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
                        style: TextStyle(
                          fontSize: 18,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.inkOf(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                    ),
                  ),
                  IconButton(
                    constraints: const BoxConstraints(
                      minWidth: ShodashaTheme.minTarget,
                      minHeight: ShodashaTheme.minTarget,
                    ),
                    onPressed: !busy && _emptiesCount < _maxEmpties
                        ? () {
                            HapticFeedback.selectionClick();
                            setState(() => _emptiesCount++);
                          }
                        : null,
                    icon: const Icon(Icons.add_circle_outline_rounded),
                    color: ShodashaTheme.blueAccentOf(context),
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
              color: ShodashaTheme.blueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(
                color: ShodashaTheme.blueAccentOf(context).withValues(alpha: 0.35),
              ),
            ),
            child: Row(
              children: [
                Icon(
                  Icons.calendar_month_rounded,
                  color: ShodashaTheme.blueAccentOf(context),
                  size: 20,
                ),
                const SizedBox(width: AppSpacing.sm),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        stop['is_advance_paid'] == true
                            ? 'Advance paid · ₹0 due today'
                            : 'Monthly plan · ₹0 due today',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.blueAccentOf(context),
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        'Do NOT collect daily cash',
                        style: TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        ],

        // Cash received (backend derives order -> dues -> advance credit)
        if ((isMonthlyDues || (!isSubscription && isCod)) && amountDue > 0) ...[
          const SizedBox(height: AppSpacing.md),
          Builder(
            builder: (context) {
              final orderDue = (stop['order_amount_due'] as num?)?.toInt() ?? 0;
              final pastDues = (stop['past_dues'] as num?)?.toInt() ?? 0;
              final titleText = isMonthlyDues && orderDue > 0 && pastDues > 0
                  ? 'Collect ₹${(amountDue / 100).toStringAsFixed(0)} (₹${(orderDue / 100).toStringAsFixed(0)} + ₹${(pastDues / 100).toStringAsFixed(0)} dues)'
                  : 'Collect ₹${(amountDue / 100).toStringAsFixed(0)}';
              return Container(
                padding: const EdgeInsets.all(AppSpacing.md),
                decoration: BoxDecoration(
                  color: ShodashaTheme.warningTintOf(context),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(
                    color: ShodashaTheme.warningInkOf(context),
                    width: 1.5,
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      titleText,
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Enter ₹0 if unpaid (added to dues); extra goes to advance.',
                      style: TextStyle(
                        fontSize: 11.5,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Builder(
                      builder: (context) {
                        final enteredRs =
                            int.tryParse(_cashController.text.trim()) ?? 0;
                        final overMax = enteredRs > _maxCashRs;
                        return TextField(
                          controller: _cashController,
                          enabled: !busy,
                          keyboardType: TextInputType.number,
                          maxLength: 4,
                          inputFormatters: [
                            FilteringTextInputFormatter.digitsOnly,
                            LengthLimitingTextInputFormatter(4),
                          ],
                          onChanged: (_) =>
                              setState(() => _errorMessage = null),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                          decoration: InputDecoration(
                            labelText: 'Cash received (₹)',
                            prefixText: '₹ ',
                            counterText: '',
                            isDense: true,
                            helperText:
                                'Max ₹$_maxCashRs (includes ₹500 advance cap)',
                            errorText: overMax
                                ? 'Cannot exceed ₹$_maxCashRs (due + ₹500 advance)'
                                : null,
                          ),
                        );
                      },
                    ),
                  ],
                ),
              );
            },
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
        const SizedBox(height: AppSpacing.md),
        // Empty jar condition + seal check
        if (_emptiesCount > 0) ...[
          Container(
            padding: const EdgeInsets.all(AppSpacing.md),
            decoration: BoxDecoration(
              color: ShodashaTheme.bgOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              border: Border.all(color: ShodashaTheme.borderOf(context)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Damaged empties',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                            ),
                          ),
                          Text(
                            '₹650/jar billed to dues on damage',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ShodashaTheme.mutedOf(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          constraints: const BoxConstraints(
                            minWidth: ShodashaTheme.minTarget,
                            minHeight: ShodashaTheme.minTarget,
                          ),
                          onPressed: !busy && _damagedEmpties > 0
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _damagedEmpties--;
                                    _capsMissing = _capsMissing.clamp(
                                      0,
                                      _maxCapsMissing,
                                    );
                                  });
                                }
                              : null,
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                          color: ShodashaTheme.inkOf(context),
                        ),
                        SizedBox(
                          width: 28,
                          child: Text(
                            '$_damagedEmpties',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          constraints: const BoxConstraints(
                            minWidth: ShodashaTheme.minTarget,
                            minHeight: ShodashaTheme.minTarget,
                          ),
                          onPressed: !busy && _damagedEmpties < _emptiesCount
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setState(() {
                                    _damagedEmpties++;
                                    _capsMissing = _capsMissing.clamp(
                                      0,
                                      _maxCapsMissing,
                                    );
                                  });
                                }
                              : null,
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          color: ShodashaTheme.dangerInkOf(context),
                        ),
                      ],
                    ),
                  ],
                ),
                if (_damagedEmpties > 0) ...[
                  const SizedBox(height: AppSpacing.xs),
                  Wrap(
                    spacing: 8,
                    children: [
                      ChoiceChip(
                        label: const Text('Cracked'),
                        selected: _emptyCondition == 'cracked',
                        onSelected: busy
                            ? null
                            : (_) =>
                                  setState(() => _emptyCondition = 'cracked'),
                      ),
                      ChoiceChip(
                        label: const Text('Contaminated'),
                        selected: _emptyCondition == 'contaminated',
                        onSelected: busy
                            ? null
                            : (_) => setState(
                                () => _emptyCondition = 'contaminated',
                              ),
                      ),
                    ],
                  ),
                ],
                const Divider(height: AppSpacing.lg),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Caps missing',
                            style: TextStyle(
                              fontSize: 13.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                            ),
                          ),
                          Text(
                            '₹3/cap on intact empties (max $_maxCapsMissing)',
                            style: TextStyle(
                              fontSize: 11.5,
                              color: ShodashaTheme.mutedOf(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                    ),
                    Row(
                      children: [
                        IconButton(
                          constraints: const BoxConstraints(
                            minWidth: ShodashaTheme.minTarget,
                            minHeight: ShodashaTheme.minTarget,
                          ),
                          onPressed: !busy && _capsMissing > 0
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _capsMissing--);
                                }
                              : null,
                          icon: const Icon(Icons.remove_circle_outline_rounded),
                          color: ShodashaTheme.inkOf(context),
                        ),
                        SizedBox(
                          width: 28,
                          child: Text(
                            '$_capsMissing',
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              fontSize: 18,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.inkOf(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ),
                        IconButton(
                          constraints: const BoxConstraints(
                            minWidth: ShodashaTheme.minTarget,
                            minHeight: ShodashaTheme.minTarget,
                          ),
                          onPressed: !busy && _capsMissing < _maxCapsMissing
                              ? () {
                                  HapticFeedback.selectionClick();
                                  setState(() => _capsMissing++);
                                }
                              : null,
                          icon: const Icon(Icons.add_circle_outline_rounded),
                          color: ShodashaTheme.blueAccentOf(context),
                        ),
                      ],
                    ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(height: AppSpacing.md),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          value: _sealOk,
          onChanged: busy ? null : (v) => setState(() => _sealOk = v),
          title: Text(
            'Delivered jar seals intact',
            style: TextStyle(
              fontSize: 13.5,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.inkOf(context),
            ),
          ),
        ),
        const SizedBox(height: AppSpacing.sm),

        Wrap(
          alignment: WrapAlignment.center,
          spacing: AppSpacing.md,
          children: [
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      _sheetMode = _PodSheetMode.fail;
                      _errorMessage = null;
                    }),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: ShodashaTheme.warningInkOf(context),
              ),
              icon: const Icon(Icons.report_problem_outlined, size: 17),
              label: const Text(
                'Mark failed',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
            TextButton.icon(
              onPressed: busy
                  ? null
                  : () => setState(() {
                      _sheetMode = _PodSheetMode.cancel;
                      _errorMessage = null;
                    }),
              style: TextButton.styleFrom(
                minimumSize: const Size(48, 48),
                foregroundColor: ShodashaTheme.dangerInkOf(context),
              ),
              icon: const Icon(Icons.cancel_outlined, size: 17),
              label: const Text(
                'Cancel stop instead',
                style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildFailView({required bool busy, required bool reduceMotion}) {
    const reasons = [
      ('CUSTOMER_UNREACHABLE', 'Customer unreachable'),
      ('ADDRESS_NOT_FOUND', 'Address not found'),
      ('REFUSED', 'Refused'),
      ('SHOP_CLOSED', 'Shop closed'),
    ];
    return Column(
      key: const ValueKey('fail'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Select why delivery could not be completed. You will stay on this online screen to record the failure.',
          style: TextStyle(fontSize: 13.5, color: ShodashaTheme.mutedOf(context)),
        ),
        const SizedBox(height: AppSpacing.md),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            for (final (code, label) in reasons)
              ChoiceChip(
                label: Text(label),
                selected: _failReason == code,
                onSelected: busy
                    ? null
                    : (_) => setState(() => _failReason = code),
              ),
          ],
        ),
        const SizedBox(height: AppSpacing.md),
        TextField(
          controller: _failNoteController,
          enabled: !busy,
          maxLines: 2,
          maxLength: 200,
          decoration: InputDecoration(
            labelText: 'Note (optional)',
            hintText: 'Add landmark or callback note',
            border: OutlineInputBorder(
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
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
        const SizedBox(height: AppSpacing.md),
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
              foregroundColor: ShodashaTheme.mutedOf(context),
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

  Widget _buildCancelView({required bool busy, required bool reduceMotion}) {
    return Column(
      key: const ValueKey('pod_cancel'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Ask your vendor for the 4-digit cancellation OTP before cancelling this stop.',
          style: TextStyle(
            fontSize: 14,
            height: 1.45,
            color: ShodashaTheme.inkSecondaryOf(context),
          ),
        ),
        const SizedBox(height: AppSpacing.lg),
        TextField(
          controller: _cancelOtpController,
          enabled: !busy,
          keyboardType: TextInputType.number,
          maxLength: 4,
          textInputAction: TextInputAction.done,
          onSubmitted: (_) => _submitCancel(),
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
        AnimatedSize(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: AppMotion.easeOut,
          child: _errorMessage != null
              ? _errorBanner(_errorMessage!)
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: AppSpacing.md),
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
              foregroundColor: ShodashaTheme.mutedOf(context),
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
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    return Padding(
      padding: const EdgeInsets.only(top: AppSpacing.md),
      child: Container(
        padding: const EdgeInsets.all(AppSpacing.md),
        decoration: BoxDecoration(
          color: ShodashaTheme.dangerTintOf(context),
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          border: Border.all(
            color: dangerInk.withValues(alpha: 0.3),
          ),
        ),
        child: Row(
          children: [
            Icon(
              Icons.error_outline_rounded,
              color: dangerInk,
              size: 18,
            ),
            const SizedBox(width: AppSpacing.sm),
            Expanded(
              child: Text(
                message,
                style: TextStyle(
                  color: dangerInk,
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
}
