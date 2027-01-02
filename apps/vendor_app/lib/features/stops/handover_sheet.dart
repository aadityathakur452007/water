// Handover sheet: Unified 2-step doorstep completion modal with explicit
// _HandoverStep state machine, emerald glass badges, and gated transitions.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import '../sync/sync_controller.dart';
import 'stops_controller.dart';

enum _HandoverStep { bottlesAndCash, customerOtp }

class HandoverSheet extends StatefulWidget {
  const HandoverSheet({
    super.key,
    required this.controller,
    required this.stopId,
    required this.fullsExp,
    required this.emptiesExp,
    this.jarsHeld,
    this.outbox,
    this.collectPaise = 0,
    this.orderDuePaise,
    this.pastDuesPaise = 0,
    this.paymentMode = 'cod',
    this.isSubscription = false,
    this.isAdvancePaid = false,
    this.isOfflineCustomer = false,
    this.otpRequired,
    this.tripleAlreadyDone = false,
    this.onCompleted,
    this.onDeliveredDetail,
  });

  final StopsController controller;
  final String stopId;
  final int fullsExp;
  final int emptiesExp;
  final int? jarsHeld;
  final SyncController? outbox;
  final int collectPaise;
  final int? orderDuePaise;
  final int pastDuesPaise;
  final String paymentMode;
  final bool isSubscription;
  final bool isAdvancePaid;
  final bool isOfflineCustomer;
  final bool? otpRequired;
  final bool tripleAlreadyDone;
  final VoidCallback? onCompleted;
  final void Function(int fullsGiven, int emptiesCount, int cashPaise)?
      onDeliveredDetail;

  bool get effectiveOtpRequired => otpRequired ?? !isOfflineCustomer;

  @override
  State<HandoverSheet> createState() => _HandoverSheetState();
}

class _HandoverSheetState extends State<HandoverSheet> {
  late _HandoverStep _step;

  // Step 1 state
  late int _fulls;
  late int _empties;
  late final int _maxEmpties;
  int _caps = 0;
  int _damaged = 0;
  String _damageReason = 'cracked';
  late final TextEditingController _cash;

  // Step 2 state
  final TextEditingController _otp = TextEditingController();
  bool _sealOk = true;
  bool _submitting = false;
  bool _completed = false;
  String? _errorMessage;

  bool get _allowCashCollection =>
      !widget.isAdvancePaid &&
      (widget.paymentMode.toLowerCase() == 'cod' || widget.isSubscription) &&
      widget.collectPaise > 0;

  int get _maxCashRupees => widget.collectPaise ~/ 100;

  @override
  void initState() {
    super.initState();
    _step = widget.tripleAlreadyDone
        ? _HandoverStep.customerOtp
        : _HandoverStep.bottlesAndCash;
    _fulls = widget.fullsExp;
    final held = widget.jarsHeld ?? 0;
    final baseCap = held > widget.fullsExp ? held : widget.fullsExp;
    _maxEmpties = baseCap < 0 ? 0 : baseCap;
    _empties = widget.emptiesExp.clamp(0, _maxEmpties);

    final initialCash =
        (_allowCashCollection && widget.collectPaise > 0)
            ? _maxCashRupees.toString()
            : '0';
    _cash = TextEditingController(text: initialCash);
  }

  @override
  void dispose() {
    _cash.dispose();
    _otp.dispose();
    super.dispose();
  }

  int _rs(TextEditingController t) => int.tryParse(t.text.trim()) ?? 0;

  Future<Position?> _position() async {
    try {
      final perm = await Geolocator.checkPermission();
      if (perm != LocationPermission.whileInUse &&
          perm != LocationPermission.always) {
        return null;
      }
      return await Geolocator.getLastKnownPosition();
    } catch (_) {
      return null;
    }
  }

  Widget _stepper(
    String label,
    int value,
    ValueChanged<int> onChanged, {
    int? maxValue,
    Color? color,
  }) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final atMax = maxValue != null && value >= maxValue;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              style: TextStyle(
                fontWeight: FontWeight.w600,
                fontSize: 14,
                color: color ?? ShodashaTheme.inkOf(context),
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded),
            iconSize: 30,
            color: value > 0
                ? ShodashaTheme.inkSecondaryOf(context)
                : ShodashaTheme.borderOf(context),
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: value > 0
                ? () {
                    HapticFeedback.selectionClick();
                    onChanged(value - 1);
                  }
                : null,
          ),
          SizedBox(
            width: 38,
            child: AnimatedSwitcher(
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 140),
              transitionBuilder: (child, anim) =>
                  FadeTransition(opacity: anim, child: child),
              child: Text(
                '$value',
                key: ValueKey(value),
                textAlign: TextAlign.center,
                style: const TextStyle(
                  fontSize: 18,
                  fontWeight: FontWeight.w700,
                  fontFeatures: [FontFeature.tabularFigures()],
                ),
              ),
            ),
          ),
          IconButton(
            icon: Icon(
              Icons.add_circle_outline_rounded,
              color: atMax
                  ? ShodashaTheme.mutedOf(context)
                  : (color ?? ShodashaTheme.successInkOf(context)),
            ),
            iconSize: 30,
            constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
            onPressed: atMax
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    onChanged(value + 1);
                  },
          ),
        ],
      ),
    );
  }

  Future<void> _submitHandover() async {
    if (_submitting || _completed) return;
    final c = widget.controller;
    final otpStr = _otp.text.trim();
    if (widget.effectiveOtpRequired && otpStr.length < 4) {
      setState(
        () => _errorMessage = 'Enter the 4-digit delivery OTP from customer',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final rawCashPaise = _allowCashCollection ? (_rs(_cash) * 100) : 0;
      final cashPaise = rawCashPaise;
      final pos = await _position();
      final podBody = buildPodBody(
        deliveryOtp: otpStr,
        emptiesCount: _empties,
        cashPaise: cashPaise,
        sealOk: _sealOk,
        lat: pos?.latitude,
        lng: pos?.longitude,
        fullsGiven: widget.tripleAlreadyDone ? null : _fulls,
        damagedEmpties: widget.tripleAlreadyDone ? null : _damaged,
        capsMissing: widget.tripleAlreadyDone ? null : _caps,
        emptyCondition: (!widget.tripleAlreadyDone && _damaged > 0)
            ? _damageReason
            : null,
      );

      final podOk = await c.completePod(
        stopId: widget.stopId,
        deliveryOtp: otpStr,
        emptiesCount: _empties,
        cashPaise: cashPaise,
        sealOk: _sealOk,
        lat: pos?.latitude,
        lng: pos?.longitude,
        fullsGiven: widget.tripleAlreadyDone ? null : _fulls,
        damagedEmpties: widget.tripleAlreadyDone ? null : _damaged,
        capsMissing: widget.tripleAlreadyDone ? null : _caps,
        emptyCondition: (!widget.tripleAlreadyDone && _damaged > 0)
            ? _damageReason
            : null,
      );

      if (!podOk && c.lastWasNetwork && widget.outbox != null) {
        await widget.outbox!.enqueuePod(
          stopId: widget.stopId,
          pod: podBody,
          cashAmountPaise: cashPaise,
        );
      }

      if (mounted) {
        if (podOk || (c.lastWasNetwork && widget.outbox != null)) {
          setState(() {
            _submitting = false;
            _completed = true;
          });
          widget.onCompleted?.call();
          final deliveredFulls =
              widget.tripleAlreadyDone ? widget.fullsExp : _fulls;
          Navigator.of(context).pop();
          widget.onDeliveredDetail?.call(
            deliveredFulls,
            _empties,
            cashPaise,
          );
        } else {
          setState(
            () => _errorMessage =
                c.notice ?? 'Delivery completion failed. Please verify OTP.',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(() => _errorMessage = friendlyErrorText(e));
      }
    } finally {
      if (mounted) {
        setState(() => _submitting = false);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    final capRs = capChargeRs(_caps);
    final reduceMotion = MediaQuery.disableAnimationsOf(context);

    return AppSheet(
      title: _step == _HandoverStep.bottlesAndCash
          ? 'Doorstep handover (1/2)'
          : 'Customer OTP (2/2)',
      onClose: (_submitting || _completed)
          ? null
          : () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: ShodashaTheme.successTintOf(context),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: ShodashaTheme.successInkOf(
                      context,
                    ).withValues(alpha: 0.25),
                  ),
                ),
                child: Text(
                  _step == _HandoverStep.bottlesAndCash
                      ? 'Step 1 of 2 · Bottles'
                      : 'Step 2 of 2 · Verify',
                  style: TextStyle(
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.successInkOf(context),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  vtr(
                    'उम्मीद: ${widget.fullsExp} भरे • ${widget.emptiesExp} खाली',
                    '${widget.fullsExp} full · ${widget.emptiesExp} empty',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12.5,
                    fontFeatures: const [FontFeature.tabularFigures()],
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ),
            ],
          ),
          if (widget.isAdvancePaid) ...[
            const SizedBox(height: 6),
            Text(
              'Advance paid · No cash at door',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.successInkOf(context),
              ),
            ),
          ] else if (widget.isSubscription) ...[
            const SizedBox(height: 6),
            Text(
              vtr(
                'मासिक प्लान · दरवाज़े पर कैश नहीं लेना है',
                'Monthly plan · No cash at door',
              ),
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.successInkOf(context),
              ),
            ),
          ] else if (_allowCashCollection && widget.collectPaise > 0) ...[
            const SizedBox(height: 6),
            Text(
              widget.pastDuesPaise > 0 && (widget.orderDuePaise ?? 0) > 0
                  ? '${widget.paymentMode.toUpperCase()} · ${vtr('रुपये लें', 'Collect')} ${rupees(widget.collectPaise)} (${rupees(widget.orderDuePaise!)} + ${rupees(widget.pastDuesPaise)} dues)'
                  : '${widget.paymentMode.toUpperCase()} · ${vtr('रुपये लें', 'Collect')} ${rupees(widget.collectPaise)}',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                fontFeatures: const [FontFeature.tabularFigures()],
                color: ShodashaTheme.successInkOf(context),
              ),
            ),
          ],
          const Divider(height: 24),
          AnimatedSwitcher(
            duration: reduceMotion ? Duration.zero : AppMotion.normal,
            switchInCurve: AppMotion.easeOut,
            switchOutCurve: AppMotion.easeOut,
            child: _step == _HandoverStep.bottlesAndCash
                ? _buildStepOne(capRs)
                : _buildStepTwo(c),
          ),
        ],
      ),
    );
  }

  Widget _buildStepOne(int capRs) {
    return Column(
      key: const ValueKey('step1'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _stepper(
          vtr('जार दिए (भरे)', 'Delivered Jars (Full)'),
          _fulls,
          (v) => setState(() => _fulls = v.clamp(0, widget.fullsExp)),
          maxValue: widget.fullsExp,
        ),
        if (_maxEmpties > 0) ...[
          _stepper(
            vtr('खाली वापस लिए', 'Empty Jars Returned'),
            _empties,
            (v) => setState(() {
              _empties = v.clamp(0, _maxEmpties);
              if (_damaged > _empties) _damaged = _empties;
              if (_caps > _empties) _caps = _empties;
            }),
            maxValue: _maxEmpties,
          ),
          if (_empties > 0) ...[
            _stepper(
              vtr('टूटा या खराब जार ($_damaged)', 'Damaged jar ($_damaged)'),
              _damaged,
              (v) => setState(() => _damaged = v.clamp(0, _empties)),
              maxValue: _empties,
              color: ShodashaTheme.warningInkOf(context),
            ),
            AnimatedSize(
              duration: MediaQuery.disableAnimationsOf(context)
                  ? Duration.zero
                  : const Duration(milliseconds: 180),
              curve: AppMotion.easeOut,
              alignment: Alignment.topCenter,
              child: _damaged > 0
                  ? Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: DropdownButtonFormField<String>(
                        initialValue: _damageReason,
                        decoration: InputDecoration(
                          labelText: vtr('खराबी की वजह', 'Damage reason'),
                          isDense: true,
                        ),
                        items: [
                          DropdownMenuItem(
                            value: 'cracked',
                            child: Text(vtr('फूटा हुआ', 'Cracked')),
                          ),
                          DropdownMenuItem(
                            value: 'leaking',
                            child: Text(vtr('छेद/लीक', 'Leaking')),
                          ),
                          DropdownMenuItem(
                            value: 'dirty_oil',
                            child: Text(
                              vtr('गंदा या तेल लगा', 'Contaminated / Dirty'),
                            ),
                          ),
                          DropdownMenuItem(
                            value: 'broken_neck',
                            child: Text(vtr('गर्दन टूटी हुई', 'Broken neck')),
                          ),
                        ],
                        onChanged: (v) =>
                            setState(() => _damageReason = v ?? 'cracked'),
                      ),
                    )
                  : const SizedBox.shrink(),
            ),
            _stepper(
              vtr(
                'बिना ढक्कन ($_caps × ₹3 = ₹$capRs)',
                'Missing cap ($_caps × ₹3 = ₹$capRs)',
              ),
              _caps,
              (v) => setState(() => _caps = v.clamp(0, _empties)),
              maxValue: _empties,
            ),
          ],
        ] else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(
              vtr(
                'पहला ऑर्डर — कोई खाली जार वापस नहीं लेना है',
                'First-time order — 0 empty jars to collect',
              ),
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
          ),
        if (_allowCashCollection) ...[
          const SizedBox(height: 10),
          TextField(
            controller: _cash,
            keyboardType: TextInputType.number,
            maxLength: 6,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(6),
            ],
            onChanged: (_) => setState(() {}),
            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
            decoration: InputDecoration(
              labelText: vtr('कैश लिया (₹)', 'Cash received (₹)'),
              prefixText: '₹ ',
              helperText:
                  'Bill ${rupees(widget.collectPaise)} · enter 0 for udhaar; extra goes to advance',
              counterText: '',
              isDense: true,
            ),
          ),
        ],
        const SizedBox(height: 20),
        AppGradientButton(
          label: vtr('आगे: कस्टमर OTP', 'Next: Customer OTP'),
          icon: Icons.arrow_forward_rounded,
          onTap: () => setState(() => _step = _HandoverStep.customerOtp),
        ),
      ],
    );
  }

  Widget _buildStepTwo(StopsController c) {
    return Column(
      key: const ValueKey('step2'),
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: ShodashaTheme.successTintOf(context),
            border: Border.all(
              color: ShodashaTheme.successInkOf(context).withValues(alpha: 0.25),
            ),
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceAround,
            children: [
              _RecapStat(label: vtr('जार', 'Jars'), value: '$_fulls'),
              _RecapStat(label: vtr('खाली', 'Empties'), value: '$_empties'),
              if (widget.isSubscription)
                _RecapStat(
                  label: vtr('बिलिंग', 'Billing'),
                  value: vtr('मासिक', 'Monthly'),
                  highlight: true,
                )
              else if (_allowCashCollection)
                _RecapStat(
                  label: vtr('रकम', 'Collected'),
                  value: rupees(_rs(_cash) * 100),
                  highlight: true,
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (!widget.effectiveOtpRequired)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTintOf(context),
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
            child: Text(
              widget.isOfflineCustomer
                  ? 'Offline customer — no OTP required. Tap Complete Delivery below.'
                  : 'Customer chose direct delivery — no OTP required. Tap Complete Delivery below.',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.inkOf(context),
              ),
            ),
          )
        else
          TextField(
            controller: _otp,
            keyboardType: TextInputType.number,
            maxLength: 4,
            autofocus: true,
            inputFormatters: [
              FilteringTextInputFormatter.digitsOnly,
              LengthLimitingTextInputFormatter(4),
            ],
            style: const TextStyle(
              fontSize: 18,
              fontWeight: FontWeight.w700,
              letterSpacing: 4,
              fontFeatures: [FontFeature.tabularFigures()],
            ),
            decoration: InputDecoration(
              labelText: vtr('कस्टमर डिलीवरी OTP', 'Customer Delivery OTP'),
              hintText: vtr('4 अंकों का OTP दर्ज करें', 'Enter 4-digit OTP'),
              counterText: '',
              prefixIcon: const Icon(Icons.pin_outlined),
            ),
            onChanged: (_) => setState(() {}),
          ),
        const SizedBox(height: 8),
        CheckboxListTile(
          contentPadding: EdgeInsets.zero,
          title: Text(vtr('सील ठीक है', 'Seal intact')),
          value: _sealOk,
          activeColor: ShodashaTheme.successInkOf(context),
          onChanged: (v) => setState(() => _sealOk = v ?? true),
        ),
        AnimatedSize(
          duration: MediaQuery.disableAnimationsOf(context)
              ? Duration.zero
              : const Duration(milliseconds: 180),
          curve: AppMotion.easeOut,
          alignment: Alignment.topCenter,
          child: _errorMessage != null
              ? Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: ShodashaTheme.dangerTintOf(context),
                      borderRadius:
                          BorderRadius.circular(ShodashaTheme.radiusSm),
                      border: Border.all(
                        color: ShodashaTheme.dangerInkOf(
                          context,
                        ).withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Icons.error_outline_rounded,
                          color: ShodashaTheme.dangerInkOf(context),
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: TextStyle(
                              color: ShodashaTheme.dangerInkOf(context),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                )
              : const SizedBox.shrink(),
        ),
        const SizedBox(height: 16),
        Row(
          children: [
            if (!widget.tripleAlreadyDone) ...[
              Expanded(
                flex: 1,
                child: AppButton(
                  label: vtr('पीछे', 'Back'),
                  kind: AppButtonKind.secondary,
                  onPressed: (_submitting || _completed || c.submitting)
                      ? null
                      : () => setState(
                            () => _step = _HandoverStep.bottlesAndCash,
                          ),
                ),
              ),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: 2,
              child: AppGradientButton(
                label: vtr('डिलीवरी पूरी करें', 'Complete Delivery'),
                busy: _submitting || c.submitting,
                success: _completed,
                busyLabel: vtr('पूरा हो रहा है…', 'Completing…'),
                successLabel: vtr('सत्यापित', 'Verified'),
                enabled: (widget.isOfflineCustomer ||
                        _otp.text.trim().length >= 4) &&
                    !_submitting &&
                    !_completed &&
                    !c.submitting,
                icon: Icons.check_rounded,
                onTap: _submitHandover,
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _RecapStat extends StatelessWidget {
  const _RecapStat({
    required this.label,
    required this.value,
    this.highlight = false,
  });

  final String label;
  final String value;
  final bool highlight;

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Text(
          label,
          style: TextStyle(
            fontSize: 11.5,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: highlight
                ? ShodashaTheme.successInkOf(context)
                : ShodashaTheme.inkOf(context),
          ),
        ),
      ],
    );
  }
}
