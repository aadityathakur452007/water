// S6 — Subscriptions tab: list + due strip + pause/resume/skip/cancel.
//
// Ported from apps/user_app_legacy_flutter/features/subscriptions with the
// donor card/pill grammar (white plan cards on the slate ground, real status
// pills only) and the v1 money laws:
//   • every amount comes from `GET /subscriptions`, `GET /billing/dues`, or
//     `POST /subscriptions/estimate` — no client math, no fake Rs 0;
//   • green only on the dues money CTA; plan management is teal;
//   • status is never invented: Canceled wins over Paused, Active otherwise.
// Dues payment itself is the Wallet slice (S7): the strip routes through
// [SubscriptionScreen.onOpenWallet] instead of posting an intent here.
// States.md: skeleton → empty (teaches the plan builder) → error + retry;
// stale list with a refresh warning; every mutation pending/success/failure.

import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';

import '../../core/api_client.dart';
import '../../shared/ui/app_card.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

import '../household/household.dart';
import 'plan_builder_sheet.dart';
import 'subscription_controller.dart';

part 'widgets/subscription_cards.dart';
part 'widgets/subscription_sheets.dart';

/// Subscriptions tab body. Shell wiring: pass the ONE authenticated
/// [ApiClient] (ADR-112) and, optionally, a callback that switches the shell
/// to the Wallet tab for dues payment.
class SubscriptionScreen extends StatefulWidget {
  const SubscriptionScreen({
    super.key,
    required this.api,
    this.household,
    this.onOpenWallet,
    this.onSignIn,
    this.onAddAddress,
  });

  final ApiClient api;
  final HouseholdController? household;

  /// Nullable cross-feature seam (hard law: no cross-feature imports).
  final VoidCallback? onOpenWallet;
  final VoidCallback? onSignIn;
  final VoidCallback? onAddAddress;

  @override
  State<SubscriptionScreen> createState() => _SubscriptionScreenState();
}

class _SubscriptionScreenState extends State<SubscriptionScreen> {
  late final SubscriptionController _controller;
  bool? _otpRequired;
  bool _otpSaving = false;

  @override
  void initState() {
    super.initState();
    _controller = SubscriptionController(api: widget.api);
    if (widget.api.hasToken) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && widget.api.hasToken) {
          _controller.load();
          _loadOtpPref();
        }
      });
    }
  }

  Future<void> _loadOtpPref() async {
    try {
      final res = await widget.api.me();
      final u = res['user'] is Map ? res['user'] as Map : res;
      if (!mounted) return;
      final val = u['require_delivery_otp'];
      if (val is bool) {
        setState(() => _otpRequired = val);
      } else {
        setState(() => _otpRequired = true);
      }
    } catch (_) {}
  }

  Future<void> _toggleOtpPref(bool next) async {
    if (_otpSaving) return;
    final prev = _otpRequired ?? true;
    setState(() {
      _otpRequired = next;
      _otpSaving = true;
    });
    try {
      await widget.api.patchMe({'require_delivery_otp': next});
      if (!mounted) return;
      _showMessage(
        next ? 'Delivery OTP enabled' : 'Delivery OTP turned off',
        tone: AppToastTone.success,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _otpRequired = prev);
      _showMessage('Could not update OTP preference', tone: AppToastTone.error);
    } finally {
      if (mounted) setState(() => _otpSaving = false);
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  String _copy(String keyOrText) => subStrings[keyOrText] ?? keyOrText;

  void _showMessage(String message, {AppToastTone tone = AppToastTone.info}) {
    showAppToast(context, message, tone: tone);
  }

  Future<void> _openBuilder() async {
    final res = await showPlanBuilderSheet(
      context,
      api: widget.api,
      onSignIn: widget.onSignIn,
      onAddAddress: widget.onAddAddress,
    );
    if (res == null || !mounted) return;
    if (widget.api.hasToken) {
      await _controller.load();
    }
  }

  /// One prepaid top-up: server intent → UPI app → poll the plan until the
  /// webhook confirms. Never claims active while billing_status is pending.
  Future<void> _startTopUp(String subId) async {
    final res = await _controller.topUp(subId);
    if (!mounted || res == null) return;
    if (res.containsKey('error')) {
      _showMessage(res['error'].toString(), tone: AppToastTone.error);
      return;
    }
    final link = (res['link'] ?? '').toString();
    final ref = (res['provider_ref'] ?? '').toString();
    final charge = res['charge'];
    final amount = charge is Map ? (charge['amount'] as num?)?.toInt() : null;
    if (link.isEmpty) {
      _showMessage(subStrings['topupFailed']!, tone: AppToastTone.error);
      return;
    }
    var launched = false;
    try {
      launched = await launchUrl(
        Uri.parse(link),
        mode: LaunchMode.externalApplication,
      );
    } catch (_) {
      launched = false;
    }
    if (!mounted) return;
    final active = await showAppSheet<bool>(
      context: context,
      isDismissible: false,
      enableDrag: false,
      expandable: false,
      builder: (_) => _TopUpDialog(
        link: link,
        reference: ref,
        amountPaise: amount,
        launched: launched,
        onCheck: () => _controller.confirmTopUp(subId),
      ),
    );
    if (!mounted) return;
    await _controller.load();
    if (!mounted) return;
    _showMessage(
      _copy(active == true ? 'topupConfirmed' : 'planStartedPrepaid'),
      tone: active == true ? AppToastTone.success : AppToastTone.info,
    );
  }

  Future<void> _pauseSheet(SubscriptionEntry sub) async {
    final picked = await showAppSheet<String>(
      context: context,
      builder: (_) => const _PauseSheet(),
    );
    if (picked == null || !mounted) return;
    final parts = picked.split('|');
    if (parts.length != 2) return;
    final error = await _controller.pause(sub.id, parts[0], parts[1]);
    if (!mounted) return;
    _showMessage(
      _copy(error ?? 'saved'),
      tone: error == null ? AppToastTone.success : AppToastTone.error,
    );
  }

  Future<void> _resumeSheet(SubscriptionEntry sub) async {
    final first = DateTime.now().add(const Duration(days: 2)); // ≥24h guard
    final picked = await showDatePicker(
      context: context,
      initialDate: first,
      firstDate: first,
      lastDate: DateTime.now().add(const Duration(days: 365)),
      helpText: subStrings['resumeNote'],
    );
    if (picked == null || !mounted) return;
    final error = await _controller.resume(sub.id, ApiClient.dateOnly(picked));
    if (!mounted) return;
    _showMessage(
      _copy(error ?? 'saved'),
      tone: error == null ? AppToastTone.success : AppToastTone.error,
    );
  }

  Future<void> _skipToday(SubscriptionEntry sub) async {
    final confirmed = await showConfirmSheet(
      context: context,
      title: subStrings['skipConfirmTitle']!,
      message: subStrings['skipConfirmBody']!,
      confirmLabel: subStrings['skipConfirm']!,
      cancelLabel: subStrings['skipKeep']!,
    );
    if (confirmed != true || !mounted) return;
    final error = await _controller.skipToday(sub.id);
    if (!mounted) return;
    if (error == 'lateSkip') {
      await showAppDialog<void>(
        context: context,
        title: subStrings['lateSkipTitle']!,
        message:
            '${subStrings['lateSkipBody']}$kSupportPhone'
            '${subStrings['lateSkipTail']}',
        actions: [
          AppDialogAction<void>(label: subStrings['ok']!, isDefault: true),
        ],
      );
      return;
    }
    _showMessage(
      _copy(error ?? 'saved'),
      tone: error == null ? AppToastTone.success : AppToastTone.error,
    );
  }

  Future<void> _payDues() async {
    final res = await _controller.payDues();
    if (!mounted || res == null) return;
    if (res.containsKey('error')) {
      _showMessage(res['error'].toString(), tone: AppToastTone.error);
      return;
    }
    final req = res['request'];
    final code = req is Map ? (req['verification_code'] ?? '').toString() : '';
    final amt = req is Map
        ? (req['requested_amount_paise'] as num?)?.toInt()
        : _controller.duesPaise;
    await showAppDialog<void>(
      context: context,
      title: 'Cash pickup requested',
      message:
          'Your delivery rider has been notified to collect ${amt != null ? rupeesLabel(amt) : 'your dues'} in cash.'
          '${code.isNotEmpty ? '\n\nShare 4-digit settlement code: $code when paying your rider.' : ''}',
      actions: [
        if (widget.onOpenWallet != null)
          AppDialogAction<void>(
            label: subStrings['wallet']!,
            onPressed: () => widget.onOpenWallet!(),
          ),
        AppDialogAction<void>(label: subStrings['ok']!, isDefault: true),
      ],
    );
  }

  Future<void> _cancelSheet(SubscriptionEntry sub) async {
    final picked = await showAppSheet<Map<String, String>>(
      context: context,
      builder: (_) => _CancelSheet(heldJars: _controller.heldJars),
    );
    if (picked == null || !mounted) return;
    final outcome = await _controller.cancelSubscription(
      sub.id,
      picked['reason'] ?? '',
      picked['upi_id'] ?? '',
      settleLostJars: picked['settle_lost_jars'] == 'true',
    );
    if (!mounted) return;
    if (outcome == null) {
      _showMessage(subStrings['loadFailed']!, tone: AppToastTone.error);
      return;
    }
    if (outcome.containsKey('error')) {
      _showMessage(outcome['error'].toString(), tone: AppToastTone.error);
      return;
    }
    final message = (outcome['message'] ?? '').toString();
    final totalDues = (outcome['total_dues_paise'] as num?)?.toInt() ?? 0;
    final postedDues =
        (outcome['unpaid_dues_posted_paise'] as num?)?.toInt() ?? 0;
    final effectiveDues = totalDues > 0 ? totalDues : postedDues;
    final lostCharge = (outcome['lost_jars_charge_paise'] as num?)?.toInt() ?? 0;
    final jars = (outcome['jars_to_return'] as num?)?.toInt();
    await showAppSheet<void>(
      context: context,
      builder: (ctx) => AppSheet(
        title: subStrings['cancelDone']!,
        onClose: () => Navigator.of(ctx).pop(),
        footer: AppButton(
          label: subStrings['ok']!,
          skyBlue: true,
          onPressed: () => Navigator.of(ctx).pop(),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              message.isNotEmpty ? message : subStrings['cancelDoneBody']!,
              style: const TextStyle(fontSize: 13.5, height: 1.4),
            ),
            if (effectiveDues > 0) ...[
              const SizedBox(height: 12),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.warningTintOf(ctx),
                  borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
                  border: Border.all(
                    color: ShodashaTheme.warningInkOf(ctx).withValues(
                      alpha: 0.4,
                    ),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Amount to be collected: ${rupeesLabel(effectiveDues)}',
                      style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: ShodashaTheme.warningInkOf(ctx),
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      'Our delivery partner will collect this Cash on Delivery amount at your doorstep.',
                      style: TextStyle(
                        fontSize: 12,
                        color: ShodashaTheme.inkOf(ctx),
                      ),
                    ),
                  ],
                ),
              ),
            ],
            if (lostCharge > 0) ...[
              const SizedBox(height: 10),
              Text(
                'Unreturned jar settlement added: ${rupeesLabel(lostCharge)}',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
            if (jars != null && jars > 0) ...[
              const SizedBox(height: 10),
              Text(
                'Empty jars to return: $jars',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: ShodashaTheme.bgOf(context),
      body: Stack(
        children: [
          const SkyWaterBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              children: [
                SkyWaterPageHeader(
                  title: subStrings['title']!,
                  trailing: !widget.api.hasToken
                      ? null
                      : ListenableBuilder(
                          listenable: _controller,
                          builder: (context, _) => WaterBubbleIconButton(
                            icon: Icons.refresh_rounded,
                            tooltip: subStrings['refresh']!,
                            onPressed: _controller.busy ? null : _controller.load,
                          ),
                        ),
                ),
                Expanded(
                  child: !widget.api.hasToken
                      ? ListView(
                          padding: EdgeInsets.fromLTRB(
                            AppGrid.page,
                            AppGrid.x1,
                            AppGrid.page,
                            MediaQuery.viewPaddingOf(context).bottom + 92,
                          ),
                          children: [
                            _EmptyState(onBuild: _openBuilder),
                            if (widget.onSignIn != null) ...[
                              const SizedBox(height: AppGrid.x2),
                              AppButton(
                                label: 'Sign in',
                                kind: AppButtonKind.secondary,
                                onPressed: widget.onSignIn,
                              ),
                            ],
                          ],
                        )
                      : ListenableBuilder(
                    listenable: Listenable.merge([
                      _controller,
                      if (widget.household != null) widget.household!,
                    ]),
                    builder: (context, _) {
                      final hhState = widget.household?.state;
                      final canManagePlans = hhState?.canManagePlans ?? true;
                      final canSkipPlan = hhState?.canSkipPlan ?? true;
                      final isPendingInvite = hhState?.isPendingInvite ?? false;
                      if (isPendingInvite) {
                        return Padding(
                          padding: const EdgeInsets.all(AppGrid.page),
                          child: CapabilityLockedBanner(
                            title: 'Household invite pending',
                            message: householdStrings['plansLocked']!,
                            roleLabel: hhState?.role.displayLabel,
                          ),
                        );
                      }
                      final c = _controller;
                      if (c.status == SubStatus.loading && c.items.isEmpty) {
                        return const Padding(
                          padding: EdgeInsets.symmetric(
                            horizontal: AppGrid.page,
                          ),
                          child: _SubsSkeleton(),
                        );
                      }
                      if (c.status == SubStatus.error && c.items.isEmpty) {
                        return _ErrorState(
                          message: c.errorMessage ?? subStrings['loadFailed']!,
                          onRetry: c.load,
                        );
                      }
                      return RefreshIndicator(
                        onRefresh: c.load,
                        child: Scrollbar(
                          child: ListView(
                            physics: const AlwaysScrollableScrollPhysics(),
                            padding: EdgeInsets.fromLTRB(
                              AppGrid.page,
                              0,
                              AppGrid.page,
                              MediaQuery.viewPaddingOf(context).bottom + 92,
                            ),
                            children: [
                              if (c.busy)
                                Padding(
                                  padding: const EdgeInsets.only(bottom: 12),
                                  child: LinearProgressIndicator(
                                    minHeight: 2,
                                    color: ShodashaTheme.blueAccentOf(context),
                                    backgroundColor:
                                        ShodashaTheme.softBlueTintOf(context),
                                  ),
                                ),
                              if (c.status == SubStatus.error &&
                                  c.items.isNotEmpty) ...[
                                _StaleBanner(onRetry: c.load),
                                const SizedBox(height: 12),
                              ],
                              if (!canManagePlans && hhState != null) ...[
                                CapabilityLockedBanner(
                                  title: 'Head-managed plans',
                                  message: householdStrings['plansLocked']!,
                                  roleLabel: hhState.role.displayLabel,
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (canManagePlans && _otpRequired != null) ...[
                                AppCard(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: AppSpacing.md,
                                    vertical: 4,
                                  ),
                                  child: SwitchListTile.adaptive(
                                    contentPadding: EdgeInsets.zero,
                                    secondary: Icon(
                                      Icons.verified_user_outlined,
                                      color: ShodashaTheme.blueAccentOf(context),
                                    ),
                                    title: Text(
                                      'Delivery OTP',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: ShodashaTheme.inkOf(context),
                                      ),
                                    ),
                                    subtitle: Text(
                                      _otpRequired!
                                          ? 'Verify deliveries with 4-digit OTP'
                                          : 'Deliver directly without OTP',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ShodashaTheme.mutedOf(context),
                                      ),
                                    ),
                                    value: _otpRequired!,
                                    activeTrackColor: ShodashaTheme.blue,
                                    onChanged: _otpSaving ? null : _toggleOtpPref,
                                  ),
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (canManagePlans && c.duesPaise != null) ...[
                                _DuesStrip(
                                  duesPaise: c.duesPaise!,
                                  activeRequestCode: c.activeDuesRequestCode,
                                  activeRequestAmountPaise:
                                      c.activeDuesRequestAmountPaise,
                                  busy: c.busy,
                                  onPay: _payDues,
                                  onCancelRequest: c.cancelDuesPickup,
                                  onOpenWallet: widget.onOpenWallet,
                                ),
                                const SizedBox(height: 12),
                              ],
                              if (c.items.isEmpty)
                                canManagePlans
                                    ? _EmptyState(onBuild: _openBuilder)
                                    : AppCard(
                                        child: Text(
                                          'No active delivery plan for this household.',
                                          style: TextStyle(
                                            fontSize: 14,
                                            color: ShodashaTheme.mutedOf(
                                              context,
                                            ),
                                          ),
                                        ),
                                      )
                              else ...[
                                for (final sub in c.items) ...[
                                  _PlanCard(
                                    sub: sub,
                                    busy: c.busy,
                                    canManage: canManagePlans,
                                    canSkip: canSkipPlan,
                                    onTopUp: () => _startTopUp(sub.id),
                                    onPause: () => _pauseSheet(sub),
                                    onResume: () => _resumeSheet(sub),
                                    onSkip: () => _skipToday(sub),
                                    onCancel: () => _cancelSheet(sub),
                                  ),
                                  const SizedBox(height: AppSpacing.md),
                                ],
                                if (canManagePlans &&
                                    !c.items.any((s) => !s.canceled))
                                  AppGradientButton(
                                    label: subStrings['buildPlan']!,
                                    icon: Icons.add_rounded,
                                    enabled: !c.busy,
                                    onTap: _openBuilder,
                                  )
                                else if (canManagePlans)
                                  Padding(
                                    padding: const EdgeInsets.symmetric(
                                      vertical: 4,
                                    ),
                                    child: Text(
                                      'You can have 1 active plan at a time. Cancel your current plan to start a new one.',
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: ShodashaTheme.mutedOf(context),
                                      ),
                                    ),
                                  ),
                              ],
                            ],
                          ),
                        ),
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// First-load skeleton (legacy Phase 9 rhythm — no bare spinner).
