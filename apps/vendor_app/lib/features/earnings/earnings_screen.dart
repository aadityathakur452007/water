// Earnings screen: emerald liquid-glass commission & custody summary.

import 'package:material_ui/material_ui.dart';
import 'package:flutter/scheduler.dart';

import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import '../../core/vendor_locale.dart';
import 'earnings_controller.dart';

class EarningsScreen extends StatefulWidget {
  const EarningsScreen({super.key, required this.controller});

  final EarningsController controller;

  @override
  State<EarningsScreen> createState() => _EarningsScreenState();
}

class _EarningsScreenState extends State<EarningsScreen> {
  final ScrollController _scrollCtrl = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_onChange);
    widget.controller.load();
  }

  void _onChange() {
    if (!mounted) return;
    if (WidgetsBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) setState(() {});
      });
    } else {
      setState(() {});
    }
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onChange);
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: ShodashaTheme.bg,
      body: Stack(
        children: [
          const EmeraldGlassBackdrop(height: 240),
          SafeArea(
            bottom: false,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                VendorPageHeader(
                  title: vtr('कमाई', 'Earnings'),
                  trailing: EmeraldBubbleIconButton(
                    icon: Icons.refresh_rounded,
                    tooltip: 'Refresh',
                    onPressed: () => c.load(),
                  ),
                ),
                Expanded(child: _body(c)),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _body(EarningsController c) {
    if (c.state == EarningsState.loading) {
      return ListView(
        padding: const EdgeInsets.fromLTRB(24, 4, 24, 116),
        children: const [
          ShimmerSkeleton(height: 132, radius: 22),
          SizedBox(height: 14),
          ShimmerSkeleton(height: 164, radius: 22),
        ],
      );
    }
    if (c.state == EarningsState.error || c.state == EarningsState.offline) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 24, 24, 116),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const LiquidGlassIcon(
                icon: Icons.cloud_off_rounded,
                size: 60,
                iconSize: 28,
                color: ShodashaTheme.muted,
              ),
              const SizedBox(height: AppSpacing.md),
              Text(
                c.error ?? 'Could not load earnings',
                textAlign: TextAlign.center,
                style: const TextStyle(color: ShodashaTheme.inkSecondary),
              ),
              const SizedBox(height: AppSpacing.lg),
              AppButton(
                label: 'Try again',
                kind: AppButtonKind.primary,
                expand: false,
                onPressed: () => c.load(),
              ),
            ],
          ),
        ),
      );
    }

    return RefreshIndicator(
      color: ShodashaTheme.emerald,
      onRefresh: () => c.load(),
      child: PrimaryScrollController(
        controller: _scrollCtrl,
        child: Scrollbar(
          controller: _scrollCtrl,
          child: ListView(
            controller: _scrollCtrl,
            padding: EdgeInsets.fromLTRB(
              24,
              4,
              24,
              BottomPadding.of(context, minimum: 116),
            ),
            children: [
              SectionHeader(
                topPadding: 4,
                title: "Today's earnings",
                trailing: Text(
                  '${c.stopsDone} stops',
                  style: const TextStyle(
                    color: ShodashaTheme.muted,
                    fontSize: 13,
                    fontWeight: FontWeight.w600,
                    fontFeatures: [FontFeature.tabularFigures()],
                  ),
                ),
              ),
              LiquidGlassCard(
                tinted: true,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Your commission',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                        ),
                        const LiquidGlassIcon(
                          icon: Icons.account_balance_wallet_outlined,
                          size: 36,
                          iconSize: 18,
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    AnimatedSwitcher(
                      duration: MediaQuery.disableAnimationsOf(context)
                          ? Duration.zero
                          : const Duration(milliseconds: 160),
                      switchInCurve: AppMotion.easeOut,
                      switchOutCurve: AppMotion.easeOut,
                      child: Align(
                        key: ValueKey(
                          c.earnedPayout > 0
                              ? rupees(c.earnedPayout)
                              : (c.stopsDone > 0
                                  ? 'Settlement pending'
                                  : rupees(0)),
                        ),
                        alignment: Alignment.centerLeft,
                        child: Text(
                          c.earnedPayout > 0
                              ? rupees(c.earnedPayout)
                              : (c.stopsDone > 0
                                  ? 'Settlement pending'
                                  : rupees(0)),
                          style: const TextStyle(
                            fontSize: 26,
                            fontWeight: FontWeight.w700,
                            letterSpacing: -0.5,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.emeraldDark,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      c.stopsDone > 0 && c.earnedPayout == 0
                          ? '${c.stopsDone} stops completed · Settled at end of day'
                          : '${c.stopsDone} stops completed today',
                      style: const TextStyle(
                        fontSize: 13,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(height: AppSpacing.md),
              LiquidGlassCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Agency cash (in hand)',
                            style: TextStyle(
                              fontWeight: FontWeight.w700,
                              fontSize: 15,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: ShodashaTheme.amberTint,
                            borderRadius: BorderRadius.circular(999),
                          ),
                          child: const Text(
                            'Custody',
                            style: TextStyle(
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.warning,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.sm),
                    Text(
                      rupees(c.inHand),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w700,
                        letterSpacing: -0.4,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Text(
                      vtr(
                        'ऑर्डर और डिपॉज़िट का कैश एजेंसी या एडमिन को जमा करें।',
                        'Cash collected from orders & deposits must be submitted to Agency/Admin.',
                      ),
                      style: const TextStyle(
                        fontSize: 12.5,
                        height: 1.4,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    const SizedBox(height: AppSpacing.md),
                    const Divider(height: 1),
                    const SizedBox(height: AppSpacing.md),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Cash collections (Today)',
                            style: TextStyle(
                              fontSize: 13,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                        Text(
                          rupees(c.cashTotal),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.ink,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 4),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            '  · Rider collected today',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                        Text(
                          rupees(c.riderCashToday),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 2),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            '  · Vendor collected today',
                            style: TextStyle(
                              fontSize: 12.5,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                        Text(
                          rupees(c.vendorCashToday),
                          style: const TextStyle(
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.inkSecondary,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: AppSpacing.xs),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'UPI collections (direct)',
                            style: TextStyle(
                              fontSize: 13,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                        Text(
                          rupees(c.upiTotal),
                          style: const TextStyle(
                            fontWeight: FontWeight.w700,
                            fontFeatures: [FontFeature.tabularFigures()],
                            color: ShodashaTheme.emeraldDark,
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              if (c.flaggedStops > 0) ...[
                const SizedBox(height: AppSpacing.md),
                Container(
                  padding: const EdgeInsets.all(AppSpacing.lg),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.dangerTint,
                    border: Border.all(
                      color: ShodashaTheme.danger.withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(ShodashaTheme.radius),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.flaggedHold > 0
                            ? '${c.flaggedStops} stops under review · ${rupees(c.flaggedHold)} on hold'
                            : '${c.flaggedStops} stops under review',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: ShodashaTheme.danger,
                          fontWeight: FontWeight.w700,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: AppSpacing.xs),
                      const Text(
                        'Payout settles automatically after admin verification.',
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: ShodashaTheme.inkSecondary,
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (c.note != null) ...[
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.note!,
                  style: const TextStyle(color: ShodashaTheme.muted),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
