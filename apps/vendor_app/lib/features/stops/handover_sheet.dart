// Handover sheet: Unified 2-step doorstep completion modal with explicit
// _HandoverStep state machine, emerald glass badges, and gated transitions.

import 'dart:async';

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
    this.tripleAlreadyDone = false,
    this.onCompleted,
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
  final bool tripleAlreadyDone;
  final VoidCallback? onCompleted;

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
  final FocusNode _otpFocus = FocusNode();
  Timer? _otpFocusTimer;
  bool _sealOk = true;
  bool _unpaidToday = false;
  bool _submitting = false;
  String? _errorMessage;

  bool get _allowCashCollection =>
      !widget.isAdvancePaid &&
      (widget.paymentMode.toLowerCase() == 'cod' || widget.isSubscription) &&
      widget.collectPaise > 0;

  int get _maxCashRupees => widget.collectPaise ~/ 100;

  bool get _cashExceedsCap =>
      _allowCashCollection &&
      !_unpaidToday &&
      (_rs(_cash) * 100) > widget.collectPaise;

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

    final initialCash = (_allowCashCollection && widget.collectPaise > 0)
            ? _maxCashRupees.toString()
            : '0';
    _cash = TextEditingController(text: initialCash);
    if (_step == _HandoverStep.customerOtp) {
      WidgetsBinding.instance.addPostFrameCallback((_) => _requestOtpFocus());
    }
  }

  void _requestOtpFocus() {
    if (!mounted || _step != _HandoverStep.customerOtp) return;
    if (MediaQuery.disableAnimationsOf(context)) {
      _otpFocus.requestFocus();
      return;
    }
    // Wait for the step transition to settle before focusing.
    _otpFocusTimer?.cancel();
    _otpFocusTimer = Timer(AppMotion.normal, () {
      if (mounted) _otpFocus.requestFocus();
    });
  }

  @override
  void dispose() {
    _otpFocusTimer?.cancel();
    _cash.dispose();
    _otp.dispose();
    _otpFocus.dispose();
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
                color: color ?? ShodashaTheme.ink,
              ),
            ),
          ),
          IconButton(
            icon: const Icon(Icons.remove_circle_outline_rounded),
            iconSize: 30,
            color: value > 0
                ? ShodashaTheme.inkSecondary
                : ShodashaTheme.border,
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
            child: Center(
              child: DewFlow(
                value: value,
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
                  ? ShodashaTheme.muted
                  : (color ?? ShodashaTheme.blue),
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
    if (_submitting) return;
    final c = widget.controller;
    final otpStr = _otp.text.trim();
    if (!widget.isOfflineCustomer && otpStr.length < 4) {
      setState(
        () => _errorMessage = 'Enter the 4-digit delivery OTP from customer',
      );
      return;
    }
    if (_cashExceedsCap) {
      setState(
        () => _errorMessage =
            'Cash collected cannot exceed ${rupees(widget.collectPaise)}',
      );
      return;
    }
    setState(() {
      _submitting = true;
      _errorMessage = null;
    });

    try {
      final rawCashPaise = (_allowCashCollection && !_unpaidToday)
          ? (_rs(_cash) * 100).clamp(0, widget.collectPaise)
          : 0;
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
        unpaidToday: _allowCashCollection && _unpaidToday,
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
        unpaidToday: _allowCashCollection && _unpaidToday,
      );

      var queuedOffline = false;
      if (!podOk && c.lastWasNetwork && widget.outbox != null) {
        await widget.outbox!.enqueuePod(
          stopId: widget.stopId,
          pod: podBody,
          cashAmountPaise: cashPaise,
        );
        queuedOffline = true;
      }

      if (mounted) {
        if (podOk || queuedOffline) {
          if (queuedOffline) {
            showAppToast(
              context,
              'Saved offline · Ready to sync',
              tone: AppToastTone.info,
            );
          }
          widget.onCompleted?.call();
          Navigator.of(context).pop();
        } else {
          setState(
            () => _errorMessage =
                c.notice ?? 'Delivery completion failed. Please verify OTP.',
          );
        }
      }
    } catch (e) {
      if (mounted) {
        setState(
          () => _errorMessage = e.toString().replaceFirst('Exception: ', ''),
        );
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

    return AppSheet(
      title: _step == _HandoverStep.bottlesAndCash
          ? 'Doorstep handover (1/2)'
          : 'Customer OTP (2/2)',
      onClose: () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          DewPipeline(
            at: _step == _HandoverStep.bottlesAndCash ? 1 : 2,
            stages: const [
              DewStage(
                id: 'bottles',
                label: 'Bottles',
                icon: AppIcons.droplet,
                detail: 'Step 1 of 2',
              ),
              DewStage(
                id: 'verify',
                label: 'Verify',
                icon: AppIcons.shield,
                detail: 'Step 2 of 2',
                ),
            ],
              ),
          const SizedBox(height: 6),
          Text(
                  vtr(
                    'उम्मीद: ${widget.fullsExp} भरे • ${widget.emptiesExp} खाली',
                    '${widget.fullsExp} full · ${widget.emptiesExp} empty',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 12.5,
                    fontFeatures: [FontFeature.tabularFigures()],
                    color: ShodashaTheme.muted,
                  ),
                ),
          if (widget.isAdvancePaid) ...[
            const SizedBox(height: 6),
            const Text(
              'Advance paid · No cash at door',
              style: TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blueDark,
              ),
            ),
          ] else if (widget.isSubscription) ...[
            const SizedBox(height: 6),
            Text(
              vtr(
                'मासिक प्लान · दरवाज़े पर कैश नहीं लेना है',
                'Monthly plan · No cash at door',
              ),
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                color: ShodashaTheme.blueDark,
              ),
            ),
          ] else if (_allowCashCollection && widget.collectPaise > 0) ...[
            const SizedBox(height: 6),
            Text(
              widget.pastDuesPaise > 0 && (widget.orderDuePaise ?? 0) > 0
                  ? '${widget.paymentMode.toUpperCase()} · ${vtr('रुपये लें', 'Collect')} ${rupees(widget.collectPaise)} (${rupees(widget.orderDuePaise!)} + ${rupees(widget.pastDuesPaise)} dues)'
                  : '${widget.paymentMode.toUpperCase()} · ${vtr('रुपये लें', 'Collect')} ${rupees(widget.collectPaise)}',
              style: const TextStyle(
                fontSize: 13.5,
                fontWeight: FontWeight.w700,
                fontFeatures: [FontFeature.tabularFigures()],
                color: ShodashaTheme.blueDark,
              ),
            ),
          ],
          const Divider(height: 24),
          AppStepContainer(
            stepKey: _step,
            direction: _step == _HandoverStep.customerOtp ? 1 : -1,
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
              color: ShodashaTheme.warning,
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
              style: const TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.muted,
              ),
            ),
          ),
        if (_allowCashCollection) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              const Expanded(
                child: Text(
              'Customer did not pay today (Udhaar)',
              style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600),
            ),
              ),
              AppSwitch(
                value: _unpaidToday,
                semanticLabel: 'Customer did not pay today (Udhaar)',
            onChanged: (v) => setState(() {
              _unpaidToday = v;
              if (v) _cash.text = '0';
            }),
          ),
            ],
          ),
          AppReveal(
            visible: !_unpaidToday,
            child: TextField(
              controller: _cash,
              keyboardType: TextInputType.number,
              maxLength: 6,
              inputFormatters: [
                FilteringTextInputFormatter.digitsOnly,
                LengthLimitingTextInputFormatter(6),
              ],
              onChanged: (_) => setState(() {}),
              style: const TextStyle(
                fontFeatures: [FontFeature.tabularFigures()],
              ),
              decoration: InputDecoration(
                labelText: vtr('कैश लिया (₹)', 'Cash Collected (₹)'),
                helperText:
                    'Max ${rupees(widget.collectPaise)} (cannot exceed DB bill + dues)',
                errorText: _cashExceedsCap
                    ? 'Cannot exceed ${rupees(widget.collectPaise)}'
                    : null,
                counterText: '',
                isDense: true,
              ),
            ),
          ),
        ],
        const SizedBox(height: 20),
        AppGradientButton(
          label: vtr('आगे: कस्टमर OTP', 'Next: Customer OTP'),
          icon: Icons.arrow_forward_rounded,
          enabled: !_cashExceedsCap,
          onTap: _cashExceedsCap
              ? null
              : () {
                  setState(() => _step = _HandoverStep.customerOtp);
                  WidgetsBinding.instance.addPostFrameCallback(
                    (_) => _requestOtpFocus(),
                  );
                },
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
            color: ShodashaTheme.blueTint,
            border: Border.all(
              color: ShodashaTheme.blue.withValues(alpha: 0.25),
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
                  value: _unpaidToday ? 'Udhaar' : rupees(_rs(_cash) * 100),
                  highlight: true,
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (widget.isOfflineCustomer)
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTint,
              borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            ),
            child: const Text(
              'Offline customer — no OTP required. Tap Complete Delivery below.',
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.ink,
              ),
            ),
          )
        else
          TextField(
            controller: _otp,
            focusNode: _otpFocus,
            keyboardType: TextInputType.number,
            maxLength: 4,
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
          activeColor: ShodashaTheme.blue,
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
                      color: ShodashaTheme.dangerTint,
                      borderRadius: BorderRadius.circular(
                        ShodashaTheme.radiusSm,
                      ),
                      border: Border.all(
                        color: ShodashaTheme.danger.withValues(alpha: 0.3),
                      ),
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.error_outline_rounded,
                          color: ShodashaTheme.danger,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: Text(
                            _errorMessage!,
                            style: const TextStyle(
                              color: ShodashaTheme.danger,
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
                  onPressed: (_submitting || c.submitting)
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
                label: (_submitting || c.submitting)
                    ? vtr('पूरा हो रहा है…', 'Completing…')
                    : vtr('डिलीवरी पूरी करें', 'Complete Delivery'),
                busy: _submitting || c.submitting,
                enabled:
                    (widget.isOfflineCustomer ||
                        _otp.text.trim().length >= 4) &&
                    !_cashExceedsCap &&
                    !_submitting &&
                    !c.submitting,
                icon: Icons.check_rounded,
                tone: AppGlassTone.green,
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
          style: const TextStyle(fontSize: 11.5, color: ShodashaTheme.muted),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          style: TextStyle(
            fontWeight: FontWeight.w700,
            fontSize: 16,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: highlight ? ShodashaTheme.blueDark : ShodashaTheme.ink,
          ),
        ),
      ],
    );
  }
}
