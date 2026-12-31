// S6 — Plan builder: 2-step server estimate -> create (one idempotent submit).
//
// Explicit enum-driven state machines (_PlanBuilderPhase, _AsyncListState,
// _EstimateState, _PlanSchedule) with shared AppGradientButton and gated
// ease-out motion.

import 'dart:async' show Timer, unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../shared/audio/confirm_sound.dart';
import 'subscription_controller.dart';
import '../booking/booking_controller.dart' show CatalogRates;
part 'widgets/plan_builder_cards.dart';

const Curve _kEaseOut = Cubic(0.23, 1.0, 0.32, 1.0);

enum _PlanBuilderPhase {
  signedOut,
  selectJars,
  confirmPlan,
  submitting,
  success,
}

enum _AsyncListState { loading, error, empty, ready }

enum _EstimateState { loading, error, ready }

enum _PlanSchedule {
  daily('daily', 'Daily', 'Daily', '~30 deliveries / mo'),
  alternate(
    'alternate',
    'Alternate days',
    'Alternate days',
    '~15 deliveries / mo',
  );

  const _PlanSchedule(this.apiValue, this.title, this.shortLabel, this.hint);

  final String apiValue;
  final String title;
  final String shortLabel;
  final String hint;
}

/// Opens the 2-step plan builder; resolves with the server create response (or null).
Future<Map<String, dynamic>?> showPlanBuilderSheet(
  BuildContext context, {
  required ApiClient api,
  VoidCallback? onSignIn,
  VoidCallback? onAddAddress,
}) => showAppSheet<Map<String, dynamic>>(
  context: context,
  isDismissible: false,
  enableDrag: false,
  initialLarge: true,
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
  int _maxQty = 10;
  bool _isOffice = false;
  static const String _skuMix = 'container';
  static const String _billing = 'monthly_postpaid';
  static const String _payment = 'cod';
  static const _damagePrefKey = 'shodasha.damage_agreement_v1';

  late _PlanBuilderPhase _phase;
  _PlanSchedule _schedule = _PlanSchedule.daily;
  CatalogRates? _rates;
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
  Timer? _estDebounce;

  String? _error;
  Map<String, dynamic>? _createdResult;

  @override
  void dispose() {
    _estDebounce?.cancel();
    super.dispose();
  }

  static const _planPreviewDraftId = 'customer.plan_preview';

  @override
  void initState() {
    super.initState();
    _phase = _PlanBuilderPhase.selectJars;
    _loadDamageAcceptance();
    _loadCatalogSupport();
    _restorePlanPreview();
    if (widget.api.hasToken) {
      _loadAddresses();
      _refreshEstimate();
    } else {
      _estimateState = _EstimateState.ready;
    }
  }

  Future<void> _restorePlanPreview() async {
    final saved = await FormDraftStore.read(_planPreviewDraftId);
    if (!mounted || saved == null) return;
    setState(() {
      if (saved['schedule'] == 'alternate') {
        _schedule = _PlanSchedule.alternate;
      } else if (saved['schedule'] == 'daily') {
        _schedule = _PlanSchedule.daily;
      }
      if (saved['qty'] is int) {
        _qty = (saved['qty'] as int).clamp(1, _maxQty);
      }
    });
    if (widget.api.hasToken) unawaited(_refreshEstimate());
  }

  void _savePlanPreview() {
    unawaited(
      FormDraftStore.write(_planPreviewDraftId, {
        'schedule': _schedule.apiValue,
        'qty': _qty,
      }),
    );
  }

  Future<void> _loadCatalogSupport() async {
    try {
      final raw = await widget.api.catalogFresh();
      final parsed = CatalogRates.fromCatalog(raw);
      Map<String, dynamic>? allow;
      if (widget.api.hasToken) {
        try {
          allow = await widget.api.dailyAllowance();
        } catch (_) {}
      }
      if (!mounted) return;
      final isOffice = allow?['is_office'] == true;
      final lim = (allow?['daily_limit'] as num?)?.toInt() ?? 10;
      setState(() {
        _rates = parsed;
        _isOffice = isOffice;
        _maxQty = isOffice ? lim.clamp(1, 100) : 10;
        if (_qty > _maxQty) _qty = _maxQty;
      });
    } catch (_) {}
  }

  String _unitPriceLabel() {
    final p = _rates?.containerPaise;
    return p == null ? 'Loading…' : '${formatInr(p)} / jar';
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
        skuMix: _skuMix,
        scheduleType: _schedule.apiValue,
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
      if (widget.api.hasToken) {
        _estimate = null;
        _estimateState = _EstimateState.loading;
      }
      _estimateError = null;
      _idemKey = const Uuid().v4();
    });
    _savePlanPreview();
    if (widget.api.hasToken) {
      _estDebounce?.cancel();
      _estDebounce = Timer(const Duration(milliseconds: 180), () {
        if (mounted) _refreshEstimate();
      });
    }
  }

  void _setSchedule(_PlanSchedule next) {
    if (next == _schedule) return;
    HapticFeedback.selectionClick();
    setState(() {
      _schedule = next;
      if (widget.api.hasToken) {
        _estimate = null;
        _estimateState = _EstimateState.loading;
      }
      _estimateError = null;
      _idemKey = const Uuid().v4();
    });
    _savePlanPreview();
    if (widget.api.hasToken) {
      _estDebounce?.cancel();
      _estDebounce = Timer(const Duration(milliseconds: 180), () {
        if (mounted) _refreshEstimate();
      });
    }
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
        skuMix: _skuMix,
        window: '',
        scheduleType: _schedule.apiValue,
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
      unawaited(FormDraftStore.clear(_planPreviewDraftId));
      unawaited(ConfirmSound.play());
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

    return PopScope(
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
                        color: ShodashaTheme.borderOf(context),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                  ),
                  const SizedBox(height: 12),
                  _headerRow(reduceMotion),
                  const SizedBox(height: 12),
                  Text(
                    title,
                    style: TextStyle(
                      fontSize: 21,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.35,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  const SizedBox(height: 4),
                  Text(
                    subtitle,
                    style: TextStyle(
                      fontSize: 13,
                      color: ShodashaTheme.mutedOf(context),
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
                        final forward = _phase != _PlanBuilderPhase.selectJars;
                        final slide = Tween<Offset>(
                          begin: Offset(forward ? 0.05 : -0.05, 0),
                          end: Offset.zero,
                        ).animate(anim);
                        return FadeTransition(
                          opacity: anim,
                          child: SlideTransition(position: slide, child: child),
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
            color: ShodashaTheme.inkOf(context),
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
            color: ShodashaTheme.inkOf(context),
            onPressed: isSubmitting
                ? null
                : () => _goToPhase(_PlanBuilderPhase.selectJars),
          ),
          const SizedBox(width: 8),
        ],
        Expanded(
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                decoration: BoxDecoration(
                  color: ShodashaTheme.bgOf(context),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  'Step $stepNum of 2',
                  style: TextStyle(
                    fontSize: 11,
                    fontWeight: FontWeight.w600,
                    color: ShodashaTheme.inkOf(context),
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
          color: ShodashaTheme.inkOf(context),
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
            color: ShodashaTheme.blueAccentOf(context),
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
            color: stepNum >= 2
                ? ShodashaTheme.blueAccentOf(context)
                : ShodashaTheme.borderOf(context),
          ),
        ),
      ),
    ],
  );

  Widget _stepOne(bool reduceMotion) {
    final int? monthlyApprox = _estimate?.monthlyEstimatePaise;

    return KeyedSubtree(
      key: const ValueKey('plan-step-1'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Delivery schedule'),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < _PlanSchedule.values.length; i++) ...[
                if (i > 0) const SizedBox(width: 10),
                Expanded(
                  child: _SkuOptionCard(
                    title: _PlanSchedule.values[i].title,
                    price: _PlanSchedule.values[i].hint,
                    selected: _schedule == _PlanSchedule.values[i],
                    reduceMotion: reduceMotion,
                    onTap: () => _setSchedule(_PlanSchedule.values[i]),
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
                      Text(
                        '20L Water Container · ${_unitPriceLabel()}',
                        style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w700,
                          color: ShodashaTheme.inkOf(context),
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 2),
                      Text(
                        _isOffice && _maxQty > 10
                            ? '${_schedule == _PlanSchedule.alternate ? 'Alternate day' : 'Daily'} · Office limit $_maxQty jars'
                            : (_schedule == _PlanSchedule.alternate
                                  ? 'Delivered every alternate day'
                                  : 'Delivered every morning'),
                        style: TextStyle(
                          fontSize: 12,
                          color: ShodashaTheme.mutedOf(context),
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
                    color: _qty > 1
                        ? ShodashaTheme.blueAccentOf(context)
                        : ShodashaTheme.mutedOf(context),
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
                      style: TextStyle(
                        fontSize: 19,
                        fontWeight: FontWeight.w800,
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
                  tooltip: subStrings['addJar'],
                  onPressed: _qty < _maxQty ? () => _setQty(1) : null,
                  icon: Icon(
                    Icons.add_circle_outline_rounded,
                    color: _qty < _maxQty
                        ? ShodashaTheme.blueAccentOf(context)
                        : ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          Builder(
            builder: (context) {
              final guestMode = !widget.api.hasToken;
              final unitPaise = _rates?.containerPaise;
              final cycles = _schedule == _PlanSchedule.daily ? 30 : 15;
              final previewMonthly = unitPaise != null
                  ? unitPaise * _qty * cycles
                  : null;
              final previewLabel = guestMode
                  ? (previewMonthly != null
                        ? '~${formatInr(previewMonthly)} / month · ${_schedule.shortLabel}'
                        : '${_schedule.shortLabel} · ${_schedule.hint}')
                  : ((_estimateState == _EstimateState.ready &&
                            monthlyApprox != null)
                        ? '~${formatInr(monthlyApprox)} / month · ${_schedule.shortLabel}'
                        : (_estimateState == _EstimateState.error
                              ? (_estimateError ??
                                    subStrings['estimateFailed']!)
                              : 'Updating price…'));

              return Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.blueTintOf(context),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: ShodashaTheme.borderOf(context)),
                ),
                child: Row(
                  children: [
                    Expanded(
                      child: AnimatedOpacity(
                        opacity: 1.0,
                        duration: reduceMotion
                            ? Duration.zero
                            : const Duration(milliseconds: 140),
                        child: Text(
                          previewLabel,
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: (!guestMode &&
                                    _estimateState == _EstimateState.error)
                                ? ShodashaTheme.dangerInkOf(context)
                                : ShodashaTheme.inkOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: ShodashaTheme.surfaceOf(context),
                        borderRadius: BorderRadius.circular(999),
                      ),
                      child: Text(
                        '${subStrings['billPostpaid']!} · ${subStrings['payCod']!}',
                        style: TextStyle(
                          fontSize: 11,
                          fontWeight: FontWeight.w600,
                          color: ShodashaTheme.blueAccentOf(context),
                        ),
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
          const SizedBox(height: 18),
          if (!widget.api.hasToken)
            AppGradientButton(
              label: 'Sign in to activate this plan',
              icon: Icons.login_rounded,
              onTap: () {
                _savePlanPreview();
                _signIn();
              },
            )
          else
            AppGradientButton(
              label: _estimateState == _EstimateState.loading
                  ? 'Updating price…'
                  : 'Continue',
              icon: Icons.arrow_forward_rounded,
              enabled:
                  _estimateState == _EstimateState.ready && _estimate != null,
              onTap:
                  (_estimateState == _EstimateState.ready && _estimate != null)
                  ? () => _goToPhase(_PlanBuilderPhase.confirmPlan)
                  : null,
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
            success: _phase == _PlanBuilderPhase.success,
            busyLabel: 'Creating plan…',
            successLabel: 'Plan created',
            successHaptic: false,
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
                '$_qty × 20L Water Container · ${_schedule.shortLabel}. '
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
    style: TextStyle(
      fontSize: 13,
      fontWeight: FontWeight.w600,
      color: ShodashaTheme.mutedOf(context),
    ),
  );

  Widget _addressSection(bool reduceMotion, bool isSubmitting) {
    final isDark = ShodashaTheme.isDark(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return switch (_addressState) {
      _AsyncListState.loading => _addressSkeleton(reduceMotion),
      _AsyncListState.error => Row(
        children: [
          Expanded(
            child: Text(
              _addressError ?? subStrings['loadFailed']!,
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.mutedOf(context),
              ),
            ),
          ),
          TextButton(
            onPressed: _loadAddresses,
            style: TextButton.styleFrom(foregroundColor: accent),
            child: Text(subStrings['retry']!),
          ),
        ],
      ),
      _AsyncListState.empty => DecoratedBox(
        decoration: BoxDecoration(
          gradient: LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: isDark
                ? [ShodashaTheme.blueTintDark, ShodashaTheme.surfaceDark]
                : const [Color(0xFFE0F2FE), Color(0xFFFFFFFF)],
          ),
          border: Border.all(
            color: accent.withValues(alpha: 0.35),
            width: 1.2,
          ),
          borderRadius: BorderRadius.circular(16),
          boxShadow: [
            BoxShadow(
              color: accent.withValues(alpha: 0.08),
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
                  color: ShodashaTheme.surfaceElevatedOf(context),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: accent.withValues(alpha: 0.35)),
                ),
                child: Icon(
                  Icons.location_on_outlined,
                  size: 18,
                  color: accent,
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'No saved address',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      widget.onAddAddress != null
                          ? 'Add a delivery address to continue.'
                          : subStrings['noAddress']!,
                      style: TextStyle(
                        fontSize: 12.5,
                        height: 1.35,
                        color: ShodashaTheme.mutedOf(context),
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
        color: ShodashaTheme.skeletonOf(context),
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
      ),
    );
    if (reduceMotion) return box;
    return const ShimmerSkeleton(
      height: ShodashaTheme.minTarget,
      radius: ShodashaTheme.radius,
    );
  }

  Widget _estimateCard() {
    final accent = ShodashaTheme.blueAccentOf(context);
    return _DoubleBezelCard(
      outerTint: ShodashaTheme.blueTintOf(context),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Icons.receipt_long_outlined,
                size: 18,
                color: accent,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  'Monthly estimate',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              Text(
                '$_qty × 20L Container · ${_schedule.shortLabel}',
                style: TextStyle(
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                  color: accent,
                ),
              ),
            ],
          ),
          ...switch (_estimateState) {
            _EstimateState.loading => [
              Padding(
                padding: const EdgeInsets.only(top: 10),
                child: LinearProgressIndicator(
                  minHeight: 2,
                  color: accent,
                  backgroundColor: ShodashaTheme.softBlueTintOf(context),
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
                style: TextButton.styleFrom(foregroundColor: accent),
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
                _estimate!.monthlyEstimatePaise != null
                    ? (_schedule == _PlanSchedule.alternate
                          ? 'Estimated monthly bill (15 deliveries)'
                          : 'Estimated monthly bill (30 days)')
                    : 'First delivery',
                _estimate!.monthlyEstimatePaise ?? _estimate!.totalPaise,
              ),
              const SizedBox(height: 6),
              Text(
                subStrings['billPostpaidNote']!,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.35,
                  color: ShodashaTheme.mutedOf(context),
                ),
              ),
            ],
          },
        ],
      ),
    );
  }

  Widget _totalRow(String label, int paise) => Row(
    mainAxisAlignment: MainAxisAlignment.spaceBetween,
    children: [
      Expanded(
        child: Text(
          label,
          style: TextStyle(
            fontSize: 13,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.inkOf(context),
          ),
        ),
      ),
      Text(
        formatInr(paise),
        style: TextStyle(
          fontSize: 19,
          fontWeight: FontWeight.w800,
          letterSpacing: -0.3,
          color: ShodashaTheme.inkOf(context),
          fontFeatures: const [FontFeature.tabularFigures()],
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
            style: TextStyle(
              fontSize: 12.5,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
        ),
        Text(
          formatInr(paise),
          style: TextStyle(
            fontSize: 12.5,
            fontWeight: FontWeight.w700,
            color: ShodashaTheme.inkOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    ),
  );

  Widget _damageAgreementCard(bool isSubmitting) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(
      color: _agreedToDamage
          ? ShodashaTheme.softBlueTintOf(context)
          : ShodashaTheme.surfaceElevatedOf(context),
      border: Border.all(
        color: _agreedToDamage
            ? ShodashaTheme.blueAccentOf(context)
            : ShodashaTheme.borderOf(context),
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
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'I agree to pay ₹650 if the jar is damaged or lost.',
                  style: TextStyle(
                    fontSize: 13,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.inkOf(context),
                    height: 1.3,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  '20L water jars are reusable assets delivered without advance deposit. You agree to return jars in good condition.',
                  style: TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.mutedOf(context),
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
