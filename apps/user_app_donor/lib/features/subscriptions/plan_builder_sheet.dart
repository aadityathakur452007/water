// S6 — Plan builder: 2-step server estimate -> create (one idempotent submit).
//
// Explicit enum-driven state machines (_PlanBuilderPhase, _AsyncListState,
// _EstimateState, _PlanSku) with shared AppGradientButton and gated
// ease-out motion.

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
import '../../shared/ui/app_gradient_button.dart';
import '../../shared/ui/app_icon_button.dart';
import 'subscription_controller.dart';

const Curve _kEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

enum _PlanBuilderPhase { signedOut, selectJars, confirmPlan, submitting, success }

enum _AsyncListState { loading, error, empty, ready }

enum _EstimateState { loading, error, ready }

enum _PlanSku {
  refill('refill', '20L Refill', '₹28 / jar', 'Refill', 2800),
  container('container', '20L + New Jar', '₹30 / jar', 'New Jar', 3000);

  const _PlanSku(
    this.apiValue,
    this.title,
    this.priceLabel,
    this.shortLabel,
    this.unitPaise,
  );

  final String apiValue;
  final String title;
  final String priceLabel;
  final String shortLabel;
  final int unitPaise;
}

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

  late _PlanBuilderPhase _phase;
  _PlanSku _sku = _PlanSku.refill;
  int _qty = 1;
  bool _agreedToDamage = false;
  bool _alreadyAcceptedDamage = false;

  String _idemKey = const Uuid().v4();

  _AsyncListState _addressState = _AsyncListState.loading;
  List<({String id, String label, String pincode})> _addresses = const [];
  String? _addressId;
  String? _addressError;

  _EstimateState _estimateState = _EstimateState.loading;
  SubscriptionEstimate? _estimate;
  String? _estimateError;
  int _estimateSeq = 0;

  String? _error;
  Map<String, dynamic>? _createdResult;

  @override
  void initState() {
    super.initState();
    _phase = widget.api.hasToken
        ? _PlanBuilderPhase.selectJars
        : _PlanBuilderPhase.signedOut;
    _loadDamageAcceptance();
    if (_phase != _PlanBuilderPhase.signedOut) {
      _loadAddresses();
      _refreshEstimate();
    }
  }

  void _signIn() {
    Navigator.of(context).pop();
    widget.onSignIn?.call();
  }

  void _addAddress() {
    Navigator.of(context).pop();
    widget.onAddAddress?.call();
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
    setState(() {
      _addressState = _AsyncListState.loading;
      _addressError = null;
    });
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
        _addressState = parsed.isEmpty
            ? _AsyncListState.empty
            : _AsyncListState.ready;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _addressState = _AsyncListState.error;
        _addressError = e.isOffline
            ? subStrings['offline']
            : e.isServerError
            ? 'Server problem — retry in a moment.'
            : subStrings['loadFailed'];
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _addressState = _AsyncListState.error;
        _addressError = subStrings['loadFailed'];
      });
    }
  }

  Future<void> _refreshEstimate() async {
    if (_phase == _PlanBuilderPhase.signedOut) return;
    final seq = ++_estimateSeq;
    setState(() {
      _estimateState = _EstimateState.loading;
      _estimateError = null;
    });
    try {
      final raw = await widget.api.subscriptionEstimate(
        qty: _qty,
        skuMix: _sku.apiValue,
        scheduleType: _schedule,
      );
      final estimate = SubscriptionEstimate.fromApi(raw);
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _estimate = estimate;
        _estimateState = _EstimateState.ready;
      });
    } on ApiException catch (e) {
      if (!mounted || seq != _estimateSeq) return;
      setState(() {
        _estimate = null;
        _estimateState = _EstimateState.error;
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
        _estimateState = _EstimateState.error;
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

  void _setSku(_PlanSku next) {
    if (next == _sku) return;
    HapticFeedback.selectionClick();
    setState(() {
      _sku = next;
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

  void _goToPhase(_PlanBuilderPhase next) {
    if (_phase == _PlanBuilderPhase.submitting ||
        _phase == _PlanBuilderPhase.success) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _phase = next;
      _error = null;
    });
  }

  Future<void> _submit() async {
    final addressId = _addressId;
    if (addressId == null ||
        _phase != _PlanBuilderPhase.confirmPlan ||
        _estimateState != _EstimateState.ready ||
        _estimate == null) {
      return;
    }
    setState(() {
      _phase = _PlanBuilderPhase.submitting;
      _error = null;
    });
    try {
      final res = await widget.api.createSubscription(
        addressId: addressId,
        qty: _qty,
        skuMix: _sku.apiValue,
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
        _createdResult = res;
        _phase = _PlanBuilderPhase.success;
      });
    } on ApiException catch (e) {
      if (!mounted) return;
      setState(() {
        _phase = _PlanBuilderPhase.confirmPlan;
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
        _phase = _PlanBuilderPhase.confirmPlan;
        _error = subStrings['createFailed'];
      });
    }
  }

  bool get _canSubmit =>
      _phase == _PlanBuilderPhase.confirmPlan &&
      _addressState == _AsyncListState.ready &&
      _addressId != null &&
      _estimateState == _EstimateState.ready &&
      _estimate != null &&
      _qty > 0 &&
      _agreedToDamage;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final bottomInset = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPad = MediaQuery.viewPaddingOf(context).bottom;
    final isSubmitting = _phase == _PlanBuilderPhase.submitting;

    final (title, subtitle) = switch (_phase) {
      _PlanBuilderPhase.signedOut => (
        subStrings['planTitle']!,
        'Sign in to start a daily delivery plan.',
      ),
      _PlanBuilderPhase.selectJars => (
        subStrings['planTitle']!,
        'Choose your 20L jar type and daily quantity.',
      ),
      _PlanBuilderPhase.confirmPlan || _PlanBuilderPhase.submitting => (
        'Confirm your plan',
        'Check your delivery address and monthly estimate.',
      ),
      _PlanBuilderPhase.success => (
        'Plan activated',
        'Your daily water delivery starts from tomorrow morning.',
      ),
    };

    return ShadTheme(
      data: ShadThemeData(
        colorScheme: const ShadBlueColorScheme.light(),
        brightness: Brightness.light,
      ),
      child: PopScope(
        canPop: !isSubmitting,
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
                    title,
                    style: const TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.35,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: const TextStyle(
                      fontSize: 13,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                  const SizedBox(height: 16),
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
                        final forward =
                            _phase != _PlanBuilderPhase.selectJars;
                        final slide = Tween<Offset>(
                          begin: Offset(forward ? 0.05 : -0.05, 0),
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
                      child: switch (_phase) {
                        _PlanBuilderPhase.signedOut => _SignedOutNote(
                          onSignIn: widget.onSignIn == null ? null : _signIn,
                        ),
                        _PlanBuilderPhase.selectJars => _stepOne(reduceMotion),
                        _PlanBuilderPhase.confirmPlan ||
                        _PlanBuilderPhase.submitting => _stepTwo(reduceMotion),
                        _PlanBuilderPhase.success => _successStep(),
                      },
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
    final isSubmitting = _phase == _PlanBuilderPhase.submitting;
    if (_phase == _PlanBuilderPhase.success ||
        _phase == _PlanBuilderPhase.signedOut) {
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

    final stepNum = _phase == _PlanBuilderPhase.selectJars ? 1 : 2;
    return Row(
      children: [
        if (stepNum == 2) ...[
          AppIconButton(
            icon: Icons.arrow_back_rounded,
            tooltip: 'Back',
            color: ShodashaTheme.ink,
            onPressed: isSubmitting
                ? null
                : () => _goToPhase(_PlanBuilderPhase.selectJars),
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
          onPressed: isSubmitting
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
    final monthlyApprox =
        _estimate?.monthlyEstimatePaise ?? (_qty * _sku.unitPaise * 30);

    return KeyedSubtree(
      key: const ValueKey('plan-step-1'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Choose jar type'),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < _PlanSku.values.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _SkuOptionCard(
                    title: _PlanSku.values[i].title,
                    price: _PlanSku.values[i].priceLabel,
                    selected: _sku == _PlanSku.values[i],
                    reduceMotion: reduceMotion,
                    onTap: () => _setSku(_PlanSku.values[i]),
                  ),
                ),
              ],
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
                        _sku == _PlanSku.container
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
                  onPressed: _qty > 1 ? () => _setQty(-1) : null,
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
                  onPressed: _qty < _maxQty ? () => _setQty(1) : null,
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
                  child: AnimatedOpacity(
                    opacity: _estimateState == _EstimateState.loading
                        ? 0.55
                        : 1.0,
                    duration: reduceMotion
                        ? Duration.zero
                        : const Duration(milliseconds: 140),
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
          AppGradientButton(
            label: 'Continue',
            icon: Icons.arrow_forward_rounded,
            onTap: () => _goToPhase(_PlanBuilderPhase.confirmPlan),
          ),
        ],
      ),
    );
  }

  Widget _stepTwo(bool reduceMotion) {
    final isSubmitting = _phase == _PlanBuilderPhase.submitting;
    return KeyedSubtree(
      key: const ValueKey('plan-step-2'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Delivery address'),
          const SizedBox(height: 8),
          _addressSection(reduceMotion, isSubmitting),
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
            _damageAgreementCard(isSubmitting),
          ],
          const SizedBox(height: 18),
          AppGradientButton(
            label: subStrings['startPlan']!,
            icon: Icons.check_rounded,
            busy: isSubmitting,
            enabled: _canSubmit,
            onTap: _canSubmit ? _submit : null,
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
                '$_qty × ${_sku.title} daily. '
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

  Widget _addressSection(bool reduceMotion, bool isSubmitting) {
    return switch (_addressState) {
      _AsyncListState.loading => _addressSkeleton(reduceMotion),
      _AsyncListState.error => Row(
        children: [
          Expanded(
            child: Text(
              _addressError ?? subStrings['loadFailed']!,
              style: const TextStyle(fontSize: 12.5, color: ShodashaTheme.muted),
            ),
          ),
          TextButton(
            onPressed: _loadAddresses,
            style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
            child: Text(subStrings['retry']!),
          ),
        ],
      ),
      _AsyncListState.empty => DecoratedBox(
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
      ),
      _AsyncListState.ready => DropdownButtonFormField<String>(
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
        onChanged: isSubmitting
            ? null
            : (v) {
                if (v != null) _setAddress(v);
              },
      ),
    };
  }

  Widget _addressSkeleton(bool reduceMotion) {
    final box = Container(
      height: ShodashaTheme.minTarget,
      decoration: BoxDecoration(
        color: const Color(0xFFE0F2FE),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
    );
    if (reduceMotion) return box;
    return box
        .animate(onPlay: (c) => c.repeat())
        .shimmer(duration: 1200.ms, color: Colors.white.withValues(alpha: 0.7));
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
              '$_qty × ${_sku.shortLabel} · Daily',
              style: const TextStyle(
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.blue,
              ),
            ),
          ],
        ),
        ...switch (_estimateState) {
          _EstimateState.loading => const [
            Padding(
              padding: EdgeInsets.only(top: 10),
              child: LinearProgressIndicator(
                minHeight: 2,
                color: ShodashaTheme.blue,
                backgroundColor: Color(0xFFEFF6FF),
              ),
            ),
          ],
          _EstimateState.error => [
            const SizedBox(height: 8),
            _SemanticAlertCard.error(
              message: _estimateError ?? subStrings['estimateFailed']!,
            ),
            TextButton(
              onPressed: _refreshEstimate,
              style: TextButton.styleFrom(foregroundColor: ShodashaTheme.blue),
              child: Text(subStrings['retry']!),
            ),
          ],
          _EstimateState.ready => [
            const SizedBox(height: 10),
            if (_estimate?.waterBillPaise != null)
              _estimateRow('Water per delivery', _estimate!.waterBillPaise!),
            if ((_estimate?.depositDuePaise ?? 0) > 0)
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
        },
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

  Widget _damageAgreementCard(bool isSubmitting) => Container(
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
      onTap: isSubmitting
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
              onChanged: isSubmitting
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
