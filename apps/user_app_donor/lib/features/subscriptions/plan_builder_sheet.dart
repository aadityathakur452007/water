// S6 — Plan builder: 2-step server estimate -> create (one idempotent submit).
//
// Daily monthly-postpaid COD delivery only (no alternate-day rhythm).
// Uses shadcn_ui alerts/badges, Double-Bezel card hierarchy, and gated
// ease-out motion (AnimatedSwitcher + AnimatedSize).

import 'dart:async' show unawaited;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shadcn_ui/shadcn_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import '../../core/money.dart';
import '../../core/theme.dart';
import '../../shared/ui/app_button.dart';
import '../../shared/ui/app_icon_button.dart';
import 'subscription_controller.dart';

const Curve _kEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

/// Opens the 2-step plan builder; resolves with the server create response (or null).
Future<Map<String, dynamic>?> showPlanBuilderSheet(
  BuildContext context, {
  required ApiClient api,
  VoidCallback? onSignIn,
  VoidCallback? onAddAddress,
}) => showModalBottomSheet<Map<String, dynamic>>(
  context: context,
  isScrollControlled: true,
  useSafeArea: true,
  isDismissible: false,
  enableDrag: false,
  backgroundColor: ShodashaTheme.surface,
  shape: const RoundedRectangleBorder(
    borderRadius: BorderRadius.vertical(
      top: Radius.circular(ShodashaTheme.radiusSheet),
    ),
  ),
  builder: (_) => PlanBuilderSheet(
    api: api,
    onSignIn: onSignIn,
    onAddAddress: onAddAddress,
  ),
);

class PlanBuilderSheet extends StatefulWidget {
  const PlanBuilderSheet({
    super.key,
    required this.api,
    this.onSignIn,
    this.onAddAddress,
  });

  final ApiClient api;
  final VoidCallback? onSignIn;
  final VoidCallback? onAddAddress;

  @override
  State<PlanBuilderSheet> createState() => _PlanBuilderSheetState();
}

class _PlanBuilderSheetState extends State<PlanBuilderSheet> {
  static const int _maxQty = 10;
  static const String _schedule = 'daily';
  static const String _billing = 'monthly_postpaid';
  static const String _payment = 'cod';
  static const _damagePrefKey = 'shodasha.damage_agreement_v1';

  int _step = 0; // 0 = Jars & quantity, 1 = Address & confirm
  int _qty = 1;
  String _skuMix = 'refill';
  bool _agreedToDamage = false;
  bool _alreadyAcceptedDamage = false;

  String _idemKey = const Uuid().v4();

  List<({String id, String label, String pincode})> _addresses = const [];
  String? _addressId;
  bool _loadingAddresses = true;
  String? _addressError;

  SubscriptionEstimate? _estimate;
  bool _estimateLoading = false;
  String? _estimateError;
  int _estimateSeq = 0;

  bool _submitting = false;
  String? _error;
  Map<String, dynamic>? _createdResult;

  bool get _signedOut => !widget.api.hasToken;

  void _signIn() {
    Navigator.of(context).pop();
    widget.onSignIn?.call();
  }

  void _addAddress() {
    Navigator.of(context).pop();
    widget.onAddAddress?.call();
  }

  @override
  void initState() {
    super.initState();
    _loadDamageAcceptance();
    if (!_signedOut) {
      _loadAddresses();
      _refreshEstimate();
    }
  }

  Future<void> _loadDamageAcceptance() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      if (prefs.getBool(_damagePrefKey) == true && mounted) {
        setState(() {
          _agreedToDamage = true;
          _alreadyAcceptedDamage = true;
        });
      }
    } catch (_) {}
  }

  Future<void> _loadAddresses() async {
    try {
      final raw = await widget.api.listAddresses();
      if (!mounted) return;
      final parsed = <({String id, String label, String pincode})>[];
      for (final a in raw.whereType<Map>()) {
        final j = Map<String, dynamic>.from(a);
        final id = (j['id'] ?? '').toString();
        if (id.isEmpty) continue;
        parsed.add((
          id: id,
          label: addressLabelOf(j),
          pincode: (j['pincode'] ?? '').toString(),
        ));
      }
      setState(() {
        _addresses = parsed;
        _addressId = parsed.isEmpty ? null : parsed.first.id;
        _loadingAddresses = false;
        _addressError = null;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingAddresses = false;
        _addressError = e.isOffline
            ? subStrings['offline']
            : e.isServerError
            ? 'Server problem — retry in a moment.'
            : subStrings['loadFailed'];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _loadingAddresses = false;
        _addressError = subStrings['loadFailed'];
      });
    }
  }

  Future<void> _refreshEstimate() async {
    if (_signedOut) return;
    final seq = ++_estimateSeq;
    setState(() {
      _estimateLoading = true;
      _estimateError = null;
    });
    try {
      final raw = await widget.api.subscriptionEstimate(
        qty: _qty,
        skuMix: _skuMix,
        scheduleType: _schedule,
      );
      final estimate = SubscriptionEstimate.fromApi(raw);
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _estimate = estimate;
        _estimateLoading = false;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _estimate = null;
        _estimateLoading = false;
        _estimateError = e.isOffline
            ? subStrings['offline']
            : e.isServerError
            ? 'Server problem — retry in a moment.'
            : subStrings['estimateFailed'];
      });
    } catch (_) {
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _estimate = null;
        _estimateLoading = false;
        _estimateError = subStrings['estimateFailed'];
      });
    }
  }

  void _setQty(int delta) {
    final next = _qty + delta;
    if (next < 1 || next > _maxQty) return;
    HapticFeedback.selectionClick();
    setState(() {
      _qty = next;
      _idemKey = const Uuid().v4();
    });
    _refreshEstimate();
  }

  void _setSkuMix(String value) {
    if (value == _skuMix) return;
    HapticFeedback.selectionClick();
    setState(() {
      _skuMix = value;
      _idemKey = const Uuid().v4();
    });
    _refreshEstimate();
  }

  void _setAddress(String value) {
    if (value == _addressId) return;
    setState(() {
      _addressId = value;
      _idemKey = const Uuid().v4();
    });
  }

  void _goToStep(int next) {
    if (_submitting || _createdResult != null) return;
    HapticFeedback.selectionClick();
    setState(() {
      _step = next;
      _error = null;
    });
  }

  Future<void> _submit() async {
    final addressId = _addressId;
    if (addressId == null || _submitting || _estimate == null) return;
    setState(() {
      _submitting = true;
      _error = null;
    });
    try {
      final res = await widget.api.createSubscription(
        addressId: addressId,
        qty: _qty,
        skuMix: _skuMix,
        window: '',
        scheduleType: _schedule,
        recurrence: '',
        billingMode: _billing,
        paymentMethod: _payment,
        idempotencyKey: _idemKey,
      );
      if (!mounted) return;
      unawaited(
        SharedPreferences.getInstance()
            .then((prefs) => prefs.setBool(_damagePrefKey, true))
            .catchError((_) => false),
      );
      HapticFeedback.mediumImpact();
      setState(() {
        _submitting = false;
        _createdResult = res;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        if (e.code == 'PAYLOAD_MISMATCH') {
          _idemKey = const Uuid().v4();
          _error = subStrings['payloadMismatch'];
        } else if (e.isOffline) {
          _error = subStrings['offline'];
        } else if (e.isServerError) {
          _error = 'Server problem — retry in a moment.';
        } else if (e.statusCode == 401) {
          _error = subStrings['signedOutPlan'];
        } else {
          _error = e.message.isNotEmpty
              ? e.message
              : subStrings['createFailed'];
        }
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = subStrings['createFailed'];
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final canSubmit =
        !_signedOut &&
        _addressId != null &&
        !_submitting &&
        _createdResult == null &&
        _estimate != null &&
        !_estimateLoading &&
        _estimateError == null &&
        _qty > 0 &&
        _agreedToDamage;

    return ShadTheme(
      data: ShadThemeData(
        colorScheme: const ShadBlueColorScheme.light(),
        brightness: Brightness.light,
      ),
      child: PopScope(
        canPop: !_submitting,
        child: Padding(
          padding: EdgeInsets.only(bottom: bottomInset),
          child: ConstrainedBox(
            constraints: BoxConstraints(
              maxHeight: MediaQuery.sizeOf(context).height * 0.90,
            ),
            child: SingleChildScrollView(
              keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
              padding: EdgeInsets.fromLTRB(
                20,
                12,
                20,
                bottomPad > 20 ? bottomPad : 20,
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Center(
                    child: Container(
                      width: 36,
                      height: 4,
                      decoration: BoxDecoration(
                        color: ShodashaTheme.border,
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _headerRow(reduceMotion),
                  const SizedBox(height: 12),
                  Text(
                    _createdResult != null
                        ? 'Plan activated'
                        : _step == 0
                        ? subStrings['planTitle']!
                        : 'Confirm your plan',
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.35,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    _createdResult != null
                        ? 'Your daily water delivery starts from tomorrow morning.'
                        : _step == 0
                        ? 'Choose your 20L jar type and daily quantity.'
                        : 'Check your delivery address and monthly estimate.',
                    style: const TextStyle(
                      fontSize: 13,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                  const SizedBox(height: 16),
                  if (_signedOut)
                    _SignedOutNote(
                      onSignIn: widget.onSignIn == null ? null : _signIn,
                    )
                  else
                    AnimatedSize(
                      duration: reduceMotion
                          ? Duration.zero
                          : const Duration(milliseconds: 220),
                      curve: _kEaseOut,
                      alignment: Alignment.topCenter,
                      child: AnimatedSwitcher(
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 220),
                        switchInCurve: _kEaseOut,
                        switchOutCurve: _kEaseOut,
                        transitionBuilder: (child, anim) {
                          if (reduceMotion) return child;
                          final slide = Tween<Offset>(
                            begin: Offset(_step == 1 ? 0.05 : -0.05, 0),
                            end: Offset.zero,
                          ).animate(anim);
                          return FadeTransition(
                            opacity: anim,
                            child: SlideTransition(
                              position: slide,
                              child: child,
                            ),
                          );
                        },
                        child: _createdResult != null
                            ? _successStep()
                            : _step == 0
                            ? _stepOne(reduceMotion)
                            : _stepTwo(canSubmit, reduceMotion),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _headerRow(bool reduceMotion) {
    if (_createdResult != null) {
      return Row(
        mainAxisAlignment: MainAxisAlignment.end,
        children: [
          AppIconButton(
            icon: Icons.close_rounded,
            tooltip: subStrings['close']!,
            color: ShodashaTheme.ink,
            onPressed: () => Navigator.of(context).pop(_createdResult),
          ),
        ],
      );
    }
    final stepNum = _step + 1;
    return Row(
      children: [
        if (_step == 1) ...[
          AppIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            color: ShodashaTheme.ink,
            onPressed: _submitting ? null : () => _goToStep(0),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Row(
            children: [
              ShadBadge.secondary(
                child: Text(
                  'Step $stepNum of 2',
                  style: const TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              Expanded(child: _progressTrack(stepNum, reduceMotion)),
            ],
          ),
        ),
        const SizedBox(width: 8),
        AppIconButton(
          icon: Icons.close_rounded,
          tooltip: subStrings['close']!,
          color: ShodashaTheme.ink,
          onPressed: _submitting
              ? null
              : () => Navigator.of(context).pop(_createdResult),
        ),
      ],
    );
  }

  Widget _progressTrack(int stepNum, bool reduceMotion) => Row(
    children: [
      Expanded(
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: _kEaseOut,
          height: 4,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            color: ShodashaTheme.blue,
          ),
        ),
      ),
      const SizedBox(width: 6),
      Expanded(
        child: AnimatedContainer(
          duration: reduceMotion
              ? Duration.zero
              : const Duration(milliseconds: 220),
          curve: _kEaseOut,
          height: 4,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            color: stepNum >= 2 ? ShodashaTheme.blue : const Color(0xFFE2E8F0),
          ),
        ),
      ),
    ],
  );

  Widget _stepOne(bool reduceMotion) {
    final unitPaise = _skuMix == 'container' ? 3000 : 2800;
    final monthlyApprox = _estimate?.monthlyEstimatePaise ?? (_qty * unitPaise * 30);

    return KeyedSubtree(
      key: const ValueKey('plan-step-1'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Choose jar type'),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: _SkuOptionCard(
                  title: '20L Refill',
                  price: '₹28 / jar',
                  selected: _skuMix == 'refill',
                  reduceMotion: reduceMotion,
                  onTap: _submitting ? null : () => _setSkuMix('refill'),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: _SkuOptionCard(
                  title: '20L + New Jar',
                  price: '₹30 / jar',
                  selected: _skuMix == 'container',
                  reduceMotion: reduceMotion,
                  onTap: _submitting ? null : () => _setSkuMix('container'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 16),
          _sectionLabel('Jars per delivery'),
          const SizedBox(height: 8),
          _DoubleBezelCard(
            child: Row(
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      const Text(
                        'Daily quantity',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.ink,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _skuMix == 'container'
                            ? '20L water + food-grade container'
                            : '20L RO + UV refill jar',
                        style: const TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.muted,
                        ),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: subStrings['removeJar'],
                  onPressed: !_submitting && _qty > 1 ? () => _setQty(-1) : null,
                  icon: Icon(
                    Icons.remove_circle_outline_rounded,
                    color: _qty > 1 ? ShodashaTheme.blue : ShodashaTheme.border,
                  ),
                ),
                SizedBox(
                  width: 34,
                  child: AnimatedSwitcher(
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
                    switchInCurve: _kEaseOut,
                    switchOutCurve: _kEaseOut,
                    transitionBuilder: (child, anim) {
                      if (reduceMotion) return child;
                      return FadeTransition(
                        opacity: anim,
                        child: SlideTransition(
                          position: Tween<Offset>(
                            begin: const Offset(0, 0.22),
                            end: Offset.zero,
                          ).animate(anim),
                          child: child,
                        ),
                      );
                    },
                    child: Text(
                      '$_qty',
                      key: ValueKey(_qty),
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
                        color: ShodashaTheme.ink,
                        fontFeatures: [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
                IconButton(
                  constraints: const BoxConstraints(
                    minWidth: ShodashaTheme.minTarget,
                    minHeight: ShodashaTheme.minTarget,
                  ),
                  tooltip: subStrings['addJar'],
                  onPressed:
                      !_submitting && _qty < _maxQty ? () => _setQty(1) : null,
                  icon: Icon(
                    Icons.add_circle_outline_rounded,
                    color: _qty < _maxQty
                        ? ShodashaTheme.blue
                        : ShodashaTheme.border,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            decoration: BoxDecoration(
              color: const Color(0xFFEFF6FF),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: const Color(0xFFBAE6FD)),
            ),
            child: Row(
              children: [
                Expanded(
                  child: Text(
                    '~${formatInr(monthlyApprox)} / month · Daily',
                    style: const TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: ShodashaTheme.ink,
                      fontFeatures: [FontFeature.tabularFigures()],
                    ),
                  ),
                ),
                ShadBadge.secondary(
                  child: Text(
                    '${subStrings['billPostpaid']!} · ${subStrings['payCod']!}',
                    style: const TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: ShodashaTheme.blue,
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 18),
          _IslandGradientButton(
            label: 'Continue',
            icon: Icons.arrow_forward_rounded,
            reduceMotion: reduceMotion,
            onTap: () => _goToStep(1),
          ),
        ],
      ),
    );
  }

  Widget _stepTwo(bool canSubmit, bool reduceMotion) {
    return KeyedSubtree(
      key: const ValueKey('plan-step-2'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Delivery address'),
          const SizedBox(height: 8),
          _addressSection(),
          const SizedBox(height: 16),
          _estimateCard(),
          AnimatedSize(
            duration: reduceMotion
                ? Duration.zero
                : const Duration(milliseconds: 180),
            curve: _kEaseOut,
            child: _error == null
                ? const SizedBox.shrink()
                : Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: _SemanticAlertCard.error(message: _error!),
                  ),
          ),
          if (!_alreadyAcceptedDamage) ...[
            const SizedBox(height: 12),
            _damageAgreementCard(),
          ],
          const SizedBox(height: 18),
          _IslandGradientButton(
            label: subStrings['startPlan']!,
            icon: Icons.check_rounded,
            busy: _submitting,
            enabled: canSubmit,
            reduceMotion: reduceMotion,
            onTap: canSubmit ? _submit : null,
          ),
        ],
      ),
    );
  }

  Widget _successStep() {
    return KeyedSubtree(
      key: const ValueKey('plan-step-success'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _SemanticAlertCard.success(
            title: 'Monthly delivery plan created',
            message:
                '$_qty × ${_skuMix == 'container' ? '20L + New Jar' : '20L Refill'} daily. '
                'No payment is needed now — dues are collected via cash at month end.',
          ),
          const SizedBox(height: 18),
          AppButton(
            label: 'Done',
            skyBlue: true,
            onPressed: () => Navigator.of(context).pop(_createdResult),
          ),
        ],
      ),
    );
  }

  Widget _sectionLabel(String text) => Text(
    text,
    style: const TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: ShodashaTheme.muted,
    ),
  );

  Widget _addressSection() {
    if (_loadingAddresses) {
      return Container(
        height: ShodashaTheme.minTarget,
        decoration: BoxDecoration(
          color: const Color(0xFFEFF6FF),
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
      );
    }
    if (_addressError != null) {
      return Row(
        children: [
          Expanded(
            child: Text(
              _addressError!,
              style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
            ),
          ),
          TextButton(
            onPressed: () {
              setState(() {
                _loadingAddresses = true;
                _addressError = null;
              });
              _loadAddresses();
            },
            style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
            child: Text(subStrings['retry']!),
          ),
        ],
      );
    }
    if (_addresses.isEmpty) {
      return DecoratedBox(
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          ),
          border: Border.all(color: const Color(0xFFBAE6FD), width: 1.2),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.08),
              blurRadius: 12,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          child: Row(
            children: [
              Container(
                width: 34,
                height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.9),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFBAE6FD)),
                ),
                child: const Icon(
                  Icons.location_on_outlined,
                  size: 18,
                  color: ShodashaTheme.blue,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Text(
                      'No saved address',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.onAddAddress != null
                          ? 'Add a delivery address to continue.'
                          : subStrings['noAddress']!,
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
              if (widget.onAddAddress != null) ...[
                const SizedBox(width: 10),
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: _addAddress,
                  child: Container(
                    constraints: const BoxConstraints(minHeight: 40),
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      gradient: const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [Color(0xFF0EA5E9), ShodashaTheme.blue],
                      ),
                      borderRadius: BorderRadius.circular(999),
                    ),
                    alignment: Alignment.center,
                    child: const Text(
                      'Add',
                      style: TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w700,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }
    return DropdownButtonFormField<String>(
      initialValue: _addressId,
      isExpanded: true,
      decoration: const InputDecoration(
        contentPadding: EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      ),
      items: [
        for (final a in _addresses)
          DropdownMenuItem(
            value: a.id,
            child: Text(
              a.pincode.isEmpty ? a.label : '${a.label} • ${a.pincode}',
              overflow: TextOverflow.ellipsis,
            ),
          ),
      ],
      onChanged: _submitting
          ? null
          : (v) {
              if (v != null) _setAddress(v);
            },
    );
  }

  Widget _estimateCard() => _DoubleBezelCard(
    outerTint: const Color(0xFFE0F2FE),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const Icon(
              Icons.receipt_long_outlined,
              size: 18,
              color: ShodashaTheme.blue,
            ),
            const SizedBox(width: 8),
            const Expanded(
              child: Text(
                'Monthly estimate',
                style: TextStyle(
                  fontSize: 14,
                  fontWeight: FontWeight.w700,
                  color: ShodashaTheme.ink,
                ),
              ),
            ),
            Text(
              '$_qty × ${_skuMix == 'container' ? 'New Jar' : 'Refill'} · Daily',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.blue,
              ),
            ),
          ],
        ),
        if (_estimateLoading)
          const Padding(
            padding: EdgeInsets.only(top: 10),
            child: LinearProgressIndicator(
              minHeight: 2,
              color: ShodashaTheme.blue,
              backgroundColor: Color(0xFFEFF6FF),
            ),
          )
        else if (_estimateError != null) ...[
          const SizedBox(height: 8),
          _SemanticAlertCard.error(message: _estimateError!),
          TextButton(
            onPressed: _refreshEstimate,
            style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
            child: Text(subStrings['retry']!),
          ),
        ] else if (_estimate != null) ...[
          const SizedBox(height: 10),
          if (_estimate!.waterBillPaise != null)
            _estimateRow('Water per delivery', _estimate!.waterBillPaise!),
          if ((_estimate!.depositDuePaise ?? 0) > 0)
            _estimateRow(
              subStrings['estimateDeposit']!,
              _estimate!.depositDuePaise!,
            ),
          const Divider(height: 16),
          _totalRow(
            'Estimated monthly bill (30 days)',
            _estimate!.monthlyEstimatePaise ?? _estimate!.totalPaise,
          ),
          const SizedBox(height: 6),
          Text(
            subStrings['billPostpaidNote']!,
            style: const TextStyle(
              fontSize: 11.5,
              height: 1.35,
              color: ShodashaTheme.muted,
            ),
          ),
        ],
      ],
    ),
  );

  Widget _totalRow(String label, int paise) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Expanded(
        child: Text(
          label,
          style: const TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.ink,
          ),
        ),
      ),
      Text(
        formatInr(paise),
        style: const TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
          color: ShodashaTheme.ink,
          fontFeatures: [FontFeature.tabularFigures()],
        ),
      ),
    ],
  );

  Widget _estimateRow(String label, int paise) => Padding(
    padding: const EdgeInsets.only(bottom: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: const TextStyle(fontSize: 12.5, color: ShodashaTheme.muted),
          ),
        ),
        Text(
          formatInr(paise),
          style: const TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.ink,
            fontFeatures: [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Widget _damageAgreementCard() => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _agreedToDamage ? const Color(0xFFEFF6FF) : ShodashaTheme.surface,
      border: Border.all(
        color: _agreedToDamage ? ShodashaTheme.blue : ShodashaTheme.border,
        width: _agreedToDamage ? 1.5 : 1.0,
      ),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
    ),
    child: InkWell(
      onTap: _submitting
          ? null
          : () => setState(() => _agreedToDamage = !_agreedToDamage),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            height: 24,
            width: 24,
            child: Checkbox(
              value: _agreedToDamage,
              activeColor: ShodashaTheme.blue,
              onChanged: _submitting
                  ? null
                  : (val) => setState(() => _agreedToDamage = val ?? false),
            ),
          ),
          const SizedBox(width: 10),
          const Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'I agree to pay ₹650 if the jar is damaged or lost.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                    height: 1.3,
                  ),
                ),
                SizedBox(height: 4),
                Text(
                  '20L water jars are reusable assets delivered without advance deposit. You agree to return jars in good condition.',
                  style: TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.muted,
                    height: 1.35,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}

class _DoubleBezelCard extends StatelessWidget {
  const _DoubleBezelCard({
    required this.child,
    this.outerTint = const Color(0xFFF1F5F9),
  });

  final Widget child;
  final Color outerTint;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(5),
      decoration: BoxDecoration(
        color: outerTint.withValues(alpha: 0.72),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.9),
          width: 1,
        ),
      ),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(17),
          border: Border.all(color: const Color(0xFFE2E8F0)),
          boxShadow: [
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.06),
              blurRadius: 14,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: child,
      ),
    );
  }
}

class _SkuOptionCard extends StatelessWidget {
  const _SkuOptionCard({
    required this.title,
    required this.price,
    required this.selected,
    required this.reduceMotion,
    required this.onTap,
  });

  final String title;
  final String price;
  final bool selected;
  final bool reduceMotion;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: reduceMotion
            ? Duration.zero
            : const Duration(milliseconds: 180),
        curve: _kEaseOut,
        constraints: const BoxConstraints(minHeight: 72),
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: selected ? const Color(0xFFEFF6FF) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(
            color: selected ? ShodashaTheme.blue : ShodashaTheme.border,
            width: selected ? 1.5 : 1.0,
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    title,
                    style: TextStyle(
                      fontSize: 13.5,
                      fontWeight: FontWeight.w700,
                      color: selected ? ShodashaTheme.blue : ShodashaTheme.ink,
                    ),
                  ),
                ),
                if (selected)
                  const Icon(
                    Icons.check_circle_rounded,
                    size: 16,
                    color: ShodashaTheme.blue,
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              price,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SemanticAlertCard extends StatelessWidget {
  const _SemanticAlertCard._({
    required this.isError,
    required this.message,
    this.title,
  });

  factory _SemanticAlertCard.error({required String message}) =>
      _SemanticAlertCard._(isError: true, message: message);

  factory _SemanticAlertCard.success({
    required String title,
    required String message,
  }) => _SemanticAlertCard._(isError: false, title: title, message: message);

  final bool isError;
  final String? title;
  final String message;

  @override
  Widget build(BuildContext context) {
    final gradientColors = isError
        ? const [Color(0xFFFEF2F2), Color(0xFFFFFFFF)]
        : const [Color(0xFFE0F2FE), Color(0xFFFFFFFF)];
    final borderColor =
        isError ? const Color(0xFFFECACA) : const Color(0xFFBAE6FD);
    final iconBg =
        isError ? const Color(0xFFFEE2E2) : ShodashaTheme.greenTint;
    final iconColor =
        isError ? ShodashaTheme.danger : ShodashaTheme.greenDark;
    final titleColor = isError ? ShodashaTheme.danger : ShodashaTheme.ink;
    final bodyColor = isError ? ShodashaTheme.danger : ShodashaTheme.muted;
    final icon = isError
        ? Icons.error_outline_rounded
        : Icons.check_circle_rounded;

    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: gradientColors,
        ),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: borderColor, width: 1.2),
        boxShadow: [
          BoxShadow(
            color: (isError ? ShodashaTheme.danger : ShodashaTheme.blue)
                .withValues(alpha: 0.08),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Container(
              width: 32,
              height: 32,
              decoration: BoxDecoration(
                color: iconBg,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon, size: 18, color: iconColor),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (title != null) ...[
                    Text(
                      title!,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        color: titleColor,
                      ),
                    ),
                    const SizedBox(height: 2),
                  ],
                  Text(
                    message,
                    style: TextStyle(
                      fontSize: 13,
                      height: 1.4,
                      fontWeight:
                          title == null ? FontWeight.w600 : FontWeight.w400,
                      color: bodyColor,
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _IslandGradientButton extends StatefulWidget {
  const _IslandGradientButton({
    required this.label,
    required this.icon,
    required this.reduceMotion,
    required this.onTap,
    this.busy = false,
    this.enabled = true,
  });

  final String label;
  final IconData icon;
  final bool reduceMotion;
  final VoidCallback? onTap;
  final bool busy;
  final bool enabled;

  @override
  State<_IslandGradientButton> createState() => _IslandGradientButtonState();
}

class _IslandGradientButtonState extends State<_IslandGradientButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final interactive = widget.enabled && !widget.busy && widget.onTap != null;
    return Semantics(
      button: true,
      enabled: interactive,
      label: widget.label,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: interactive
              ? (_) => setState(() => _pressed = true)
              : null,
          onPointerUp: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          onPointerCancel: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: interactive
                ? () {
                    HapticFeedback.lightImpact();
                    widget.onTap!();
                  }
                : null,
            child: AnimatedScale(
              scale: _pressed && !widget.reduceMotion ? 0.97 : 1.0,
              duration: Duration(milliseconds: _pressed ? 100 : 180),
              curve: _kEaseOut,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 52),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(999),
                    gradient: interactive
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [Color(0xFF0EA5E9), ShodashaTheme.blue],
                          )
                        : null,
                    color: interactive ? null : ShodashaTheme.border,
                    boxShadow: interactive
                        ? [
                            BoxShadow(
                              color: ShodashaTheme.blue.withValues(alpha: 0.24),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ]
                        : null,
                  ),
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(22, 8, 8, 8),
                    child: Row(
                      children: [
                        Expanded(
                          child: Center(
                            child: widget.busy
                                ? const SizedBox(
                                    width: 20,
                                    height: 20,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: Colors.white,
                                    ),
                                  )
                                : Text(
                                    widget.label,
                                    style: TextStyle(
                                      fontSize: 15.5,
                                      fontWeight: FontWeight.w700,
                                      color: interactive
                                          ? Colors.white
                                          : ShodashaTheme.muted,
                                    ),
                                  ),
                          ),
                        ),
                        Container(
                          width: 36,
                          height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: interactive
                                ? Colors.white.withValues(alpha: 0.18)
                                : Colors.white.withValues(alpha: 0.5),
                          ),
                          child: Icon(
                            widget.icon,
                            size: 18,
                            color: interactive
                                ? Colors.white
                                : ShodashaTheme.muted,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SignedOutNote extends StatelessWidget {
  const _SignedOutNote({this.onSignIn});

  final VoidCallback? onSignIn;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: ShodashaTheme.surface,
      border: Border.all(color: ShodashaTheme.border),
      borderRadius: BorderRadius.circular(ShodashaTheme.radius),
    ),
    child: Row(
      children: [
        const Icon(Icons.lock_outline, size: 18, color: ShodashaTheme.muted),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            subStrings['signedOutPlan']!,
            style: const TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w600,
              color: ShodashaTheme.ink,
            ),
          ),
        ),
        if (onSignIn != null)
          TextButton(
            onPressed: onSignIn,
            style: TextButton.styleFrom(
              foregroundColor: ShodashaTheme.blue,
            ),
            child: const Text('Sign in'),
          ),
      ],
    ),
  );
}
