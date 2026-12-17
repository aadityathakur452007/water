// S6 — Plan builder: 2-step server estimate -> create (one idempotent submit).
//
// Explicit enum-driven state machines (_PlanBuilderPhase, _AsyncListState,
// _EstimateState, _PlanSku) with shared AppGradientButton and gated
// ease-out motion.

import 'dart:async' show unawaited;

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'subscription_controller.dart';
import '../booking/booking_controller.dart' show CatalogRates;
part 'widgets/plan_builder_cards.dart';

enum _PlanBuilderPhase { signedOut, selectJars, confirmPlan, submitting }

enum _AsyncListState { loading, error, empty, ready }

enum _EstimateState { loading, error, ready }

enum _PlanSku {
  refill('refill', '20L Refill', 'Refill'),
  container('container', '20L + New Jar', 'New Jar');

  const _PlanSku(
    this.apiValue,
    this.title,
    this.shortLabel,
  );

  final String apiValue;
  final String title;
  final String shortLabel;
}

/// Opens the 2-step plan builder; pops immediately on success with the server
/// create response and optionally displays a compact Dew confirmation toast.
Future<Map<String, dynamic>?> showPlanBuilderSheet(
  BuildContext context, {
  required ApiClient api,
  VoidCallback? onSignIn,
  VoidCallback? onAddAddress,
  bool showSuccessToast = true,
}) async {
  final res = await showAppSheet<Map<String, dynamic>>(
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
  if (res != null && showSuccessToast && context.mounted) {
    showAppToast(
      context,
      'Monthly delivery plan created',
      tone: AppToastTone.success,
    );
  }
  return res;
}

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
  CatalogRates? _rates;
  bool _supportsRefill = true;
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
  final GlobalKey _addressMenuKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _phase = widget.api.hasToken
        ? _PlanBuilderPhase.selectJars
        : _PlanBuilderPhase.signedOut;
    _loadDamageAcceptance();
    if (_phase != _PlanBuilderPhase.signedOut) {
      _loadCatalogSupport();
      _loadAddresses();
      _refreshEstimate();
    }
  }

  Future<void> _loadCatalogSupport() async {
    try {
      final raw = await widget.api.catalog();
      final parsed = CatalogRates.fromCatalog(raw);
      if (!mounted) return;
      setState(() {
        _rates = parsed;
        _supportsRefill = parsed.supportsRefill;
        if (!parsed.supportsRefill) {
          _sku = _PlanSku.container;
        }
      });
      if (!parsed.supportsRefill) {
        unawaited(_refreshEstimate());
      }
    } catch (_) {}
  }

  int? _unitPaiseFor(_PlanSku sku) {
    final r = _rates;
    if (r == null) return null;
    return sku == _PlanSku.container ? r.containerPaise : r.refillPaise;
  }

  String _priceLabelFor(_PlanSku sku) {
    final p = _unitPaiseFor(sku);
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
    if (_phase == _PlanBuilderPhase.submitting) {
      return;
    }
    HapticFeedback.selectionClick();
    setState(() {
      _direction = next == _PlanBuilderPhase.confirmPlan ? 1 : -1;
      _phase = next;
      _error = null;
    });
  }

  int _direction = 1;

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
      Navigator.of(context).pop(res);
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
    };

    final Widget? footer = switch (_phase) {
      _PlanBuilderPhase.signedOut => null,
      _PlanBuilderPhase.selectJars => AppGradientButton(
        label: 'Continue',
        icon: AppIcons.forward,
        onTap: () => _goToPhase(_PlanBuilderPhase.confirmPlan),
      ),
      _PlanBuilderPhase.confirmPlan || _PlanBuilderPhase.submitting => Row(
        children: [
          Expanded(
            child: AppButton(
              label: 'Back',
              kind: AppButtonKind.secondary,
              onPressed: isSubmitting
                  ? null
                  : () => _goToPhase(_PlanBuilderPhase.selectJars),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            flex: 2,
            child: AppGradientButton(
              label: subStrings['startPlan']!,
              icon: AppIcons.check,
              busy: isSubmitting,
              enabled: _canSubmit,
              onTap: _canSubmit ? _submit : null,
            ),
          ),
        ],
      ),
    };

    return PopScope(
      canPop: !isSubmitting,
      child: AppSheet(
        title: title,
        showHandle: true,
        initialLarge: true,
        onClose: isSubmitting ? null : () => Navigator.of(context).pop(),
        footer: footer,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (_phase != _PlanBuilderPhase.signedOut) ...[
              DewPipeline(
                stages: const [
                  DewStage(id: 'plan', label: 'Plan', icon: AppIcons.droplet),
                  DewStage(
                    id: 'confirm',
                    label: 'Confirm',
                    icon: AppIcons.checkCircle,
                  ),
                ],
                at: _phase == _PlanBuilderPhase.selectJars ? 0 : 1,
                working: isSubmitting,
              ),
              const SizedBox(height: 12),
            ],
            Text(
              subtitle,
              style: const TextStyle(
                fontSize: 13,
                color: ShodashaTheme.muted,
              ),
            ),
            const SizedBox(height: 16),
            AppStepContainer(
              stepKey: switch (_phase) {
                _PlanBuilderPhase.signedOut => 'signedOut',
                _PlanBuilderPhase.selectJars => 'step1',
                _PlanBuilderPhase.confirmPlan ||
                _PlanBuilderPhase.submitting => 'step2',
              },
              direction: _direction,
              child: switch (_phase) {
                _PlanBuilderPhase.signedOut => _SignedOutNote(
                  onSignIn: widget.onSignIn == null ? null : _signIn,
                ),
                _PlanBuilderPhase.selectJars => _stepOne(reduceMotion),
                _PlanBuilderPhase.confirmPlan ||
                _PlanBuilderPhase.submitting => _stepTwo(reduceMotion),
              },
            ),
          ],
        ),
      ),
    );
  }

  Widget _stepOne(bool reduceMotion) {
    final unitPaise = _unitPaiseFor(_sku);
    final int? monthlyApprox =
        _estimate?.monthlyEstimatePaise ??
        (unitPaise != null ? _qty * unitPaise * 30 : null);

    return KeyedSubtree(
      key: const ValueKey('plan-step-1'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _sectionLabel('Choose jar type'),
          const SizedBox(height: 8),
          Row(
            children: [
              for (var i = 0; i < _PlanSku.values.length; i++)
                if (_supportsRefill || _PlanSku.values[i] != _PlanSku.refill) ...[
                  if (_supportsRefill && i > 0) const SizedBox(width: 10),
                  Expanded(
                    child: _SkuOptionCard(
                      title: _PlanSku.values[i].title,
                      price: _priceLabelFor(_PlanSku.values[i]),
                      selected: _sku == _PlanSku.values[i],
                      reduceMotion: reduceMotion,
                      onTap: () => _setSku(_PlanSku.values[i]),
                    ),
                  ),
                ],
            ],
          ),
          if (!_supportsRefill) ...[
            const SizedBox(height: 6),
            const Text(
              'Your assigned vendor supplies 20L + New Jar only.',
              style: TextStyle(fontSize: 12, color: ShodashaTheme.muted),
            ),
          ],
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
                const SizedBox(width: 8),
                AppStepper(
                  value: _qty,
                  min: 1,
                  max: _maxQty,
                  onChanged: (next) => _setQty(next - _qty),
                ),
              ],
            ),
          ),
          const SizedBox(height: 14),
          InkSurface(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Wrap(
              alignment: WrapAlignment.spaceBetween,
              crossAxisAlignment: WrapCrossAlignment.center,
              spacing: 8,
              runSpacing: 8,
              children: [
                AnimatedOpacity(
                  opacity: _estimateState == _EstimateState.loading ? 0.55 : 1.0,
                  duration: AppMotion.responsive(context, AppMotion.fast),
                  child: monthlyApprox != null
                      ? Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Text(
                              '~',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: ShodashaTheme.ink,
                              ),
                            ),
                            DewFlow(
                              value: monthlyApprox,
                              format: (v) => formatInr(v.toInt()),
                              style: const TextStyle(
                                fontSize: 14,
                                fontWeight: FontWeight.w800,
                                color: ShodashaTheme.ink,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                            const Text(
                              ' / month · Daily',
                              style: TextStyle(
                                fontSize: 13.5,
                                fontWeight: FontWeight.w700,
                                color: ShodashaTheme.ink,
                              ),
                            ),
                          ],
                        )
                      : const Text(
                          'Fetching price…',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                ),
                DewPillBadge(
                  label: '${subStrings['billPostpaid']!} · ${subStrings['payCod']!}',
                  tone: AppGlassTone.white,
                  compact: true,
                ),
              ],
            ),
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
          AppReveal(
            visible: _error != null,
            child: Padding(
              padding: const EdgeInsets.only(top: 12),
              child: _SemanticAlertCard.error(message: _error ?? ''),
            ),
          ),
          if (!_alreadyAcceptedDamage) ...[
            const SizedBox(height: 12),
            _damageAgreementCard(isSubmitting),
          ],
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
      _AsyncListState.empty => InkSurface(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(
          children: [
            const InkSurface(
              padding: EdgeInsets.all(8),
              borderRadius: BorderRadius.all(Radius.circular(10)),
              child: AppIcon(
                AppIcons.mapPin,
                size: 18,
                color: InkHues.blue,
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
              AppButton(
                label: 'Add',
                expand: false,
                height: 48,
                onPressed: _addAddress,
              ),
            ],
          ],
        ),
      ),
      _AsyncListState.ready => Builder(
        builder: (btnCtx) {
          final current = _addresses.firstWhere(
            (a) => a.id == _addressId,
            orElse: () => _addresses.first,
          );
          final label = current.pincode.isEmpty
              ? current.label
              : '${current.label} · ${current.pincode}';
          return InkSurface(
            key: _addressMenuKey,
            borderRadius: BorderRadius.circular(12),
            child: InkWell(
              borderRadius: BorderRadius.circular(12),
              onTap: isSubmitting || _addresses.length <= 1
                  ? null
                  : () async {
                      final picked = await showInkPopover<String>(
                        context: btnCtx,
                        anchorKey: _addressMenuKey,
                        options: [
                          for (final a in _addresses)
                            InkMenuOption(
                              value: a.id,
                              label: a.pincode.isEmpty
                                  ? a.label
                                  : '${a.label} · ${a.pincode}',
                              icon: AppIcons.mapPin,
                              iconColor: InkHues.blue,
                              selected: a.id == _addressId,
                            ),
                        ],
                      );
                      if (picked != null && mounted) _setAddress(picked);
                    },
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 12,
                  ),
                  child: Row(
                    children: [
                      const AppIcon(
                        AppIcons.mapPin,
                        size: 18,
                        color: InkHues.blue,
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          label,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ),
                      if (_addresses.length > 1)
                        const AppIcon(
                          AppIcons.chevronDown,
                          size: 18,
                          color: ShodashaTheme.muted,
                        ),
                    ],
                  ),
                ),
              ),
            ),
          );
        },
      ),
    };
  }

  Widget _addressSkeleton(bool reduceMotion) => const ShimmerSkeleton(
    height: ShodashaTheme.minTarget,
    borderRadius: 12,
  );

  Widget _estimateCard() => _DoubleBezelCard(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            const AppIcon(
              AppIcons.orders,
              size: 18,
              color: InkHues.blue,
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

