// Earnings & real D1 analytics dashboard shaped by `unslop` tokens:
// ink-tinted slate (#F5F7FA), crisp hairline cards, tabular mono numerals,
// one primary stacked Cash/UPI bar chart, customer origin split, and custody.

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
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

  Future<void> _openDayCloseDeclarationSheet(EarningsController c) async {
    await showAppSheet<void>(
      context: context,
      builder: (_) => _DayCloseDeclarationSheet(controller: c),
    );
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
      backgroundColor: ShodashaTheme.bgOf(context),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VendorPageHeader(
              title: vtr('कमाई', 'Earnings'),
              trailing: EmeraldBubbleIconButton(
                icon: Icons.refresh_rounded,
                tooltip: vtr('रिफ्रेश करें', 'Refresh'),
                onPressed: () => c.load(),
              ),
            ),
            Expanded(child: _body(c)),
          ],
        ),
      ),
    );
  }

  Widget _body(EarningsController c) {
    switch (c.state) {
      case EarningsState.loading:
        return ListView(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 116),
          children: const [
            ShimmerSkeleton(height: 112),
            SizedBox(height: 12),
            ShimmerSkeleton(height: 220),
            SizedBox(height: 12),
            ShimmerSkeleton(height: 160),
          ],
        );
      case EarningsState.offline:
      case EarningsState.error:
        return Center(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 116),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(
                  c.state == EarningsState.offline
                      ? Icons.cloud_off_rounded
                      : Icons.error_outline_rounded,
                  size: 40,
                  color: ShodashaTheme.mutedOf(context),
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.error ??
                      vtr('कमाई लोड नहीं हुई', 'Could not load earnings'),
                  textAlign: TextAlign.center,
                  style: TextStyle(
                    fontSize: 15,
                    color: ShodashaTheme.inkSecondaryOf(context),
                  ),
                ),
                const SizedBox(height: AppSpacing.lg),
                AppButton(
                  label: vtr('फिर से कोशिश करें', 'Try again'),
                  kind: AppButtonKind.primary,
                  expand: false,
                  onPressed: () => c.load(),
                ),
              ],
            ),
          ),
        );
      case EarningsState.loaded:
        break;
    }

    final a = c.analytics;
    final todayTotalPaise = c.cashTotal + c.upiTotal;

    return RefreshIndicator(
      color: ShodashaTheme.blueAccentOf(context),
      onRefresh: () => c.load(),
      child: PrimaryScrollController(
        controller: _scrollCtrl,
        child: Scrollbar(
          controller: _scrollCtrl,
          child: ListView(
            controller: _scrollCtrl,
            padding: EdgeInsets.fromLTRB(
              20,
              4,
              20,
              BottomPadding.of(context, minimum: 116),
            ),
            children: [
              // ── Period selector + Primary Summary Grid ──
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 8,
                runSpacing: 8,
                children: [
                  Text(
                    'Overview',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: ShodashaTheme.inkOf(context),
                    ),
                  ),
                  _WindowChips(
                    selectedDays: c.selectedDays,
                    busy: c.analyticsLoading,
                    onSelect: (d) => c.setWindowDays(d),
                  ),
                ],
              ),
              const SizedBox(height: 12),

              // Compact Stat Row (Real Vendor Net Earnings vs Payable to Shodasha + Period Collected)
              _LedgerCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Builder(
                      builder: (context) {
                        final netWindowPaise =
                            (a != null && a.vendorNetEarningsPaise > 0)
                            ? a.vendorNetEarningsPaise
                            : (c.vendorNetTodayPaise > 0
                                  ? c.vendorNetTodayPaise
                                  : c.earnedPayout);
                        final marginWindowPaise = a != null
                            ? a.shodashaMarginPaise
                            : c.shodashaMarginTodayPaise;
                        final headlineLabel =
                            (a != null && a.vendorNetEarningsPaise > 0)
                            ? 'Your net earnings (${a.windowDays}d)'
                            : 'Your net earnings';
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Expanded(
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    headlineLabel,
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: ShodashaTheme.mutedOf(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    rupees(netWindowPaise),
                                    style: TextStyle(
                                      fontSize: 28,
                                      fontWeight: FontWeight.w600,
                                      color: ShodashaTheme.inkOf(context),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    marginWindowPaise > 0
                                        ? 'Shodasha margin: ${rupees(marginWindowPaise)}'
                                        : c.perStopFee > 0
                                        ? '${c.stopsDone} stops × ${rupees(c.perStopFee)}'
                                        : '${c.stopsDone} stops · today ${rupees(todayTotalPaise)}',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: ShodashaTheme.mutedOf(context),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            if (a != null)
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    '${a.windowDays}d collected',
                                    style: TextStyle(
                                      fontSize: 12.5,
                                      color: ShodashaTheme.mutedOf(context),
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    rupees(a.totalCollectedPaise),
                                    style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w600,
                                      color: ShodashaTheme.blueAccentOf(
                                        context,
                                      ),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    '${a.collectedDeltaPct >= 0 ? "+" : ""}${a.collectedDeltaPct.toStringAsFixed(0)}% vs prev ${a.windowDays}d',
                                    style: TextStyle(
                                      fontSize: 12,
                                      color: a.collectedDeltaPct >= 0
                                          ? ShodashaTheme.successInkOf(context)
                                          : ShodashaTheme.dangerInkOf(context),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                          ],
                        );
                      },
                    ),
                    if (a != null) ...[
                      const SizedBox(height: 16),
                      Divider(
                        height: 1,
                        color: ShodashaTheme.borderOf(context),
                      ),
                      const SizedBox(height: 12),
                      Row(
                        mainAxisAlignment: MainAxisAlignment.spaceBetween,
                        children: [
                          _MiniMetric(
                            label: 'Jars (${a.windowDays}d)',
                            value: '${a.totalJars}',
                          ),
                          _MiniMetric(
                            label: 'Own vs App',
                            value: (a.vendorOwnJars > 0 || a.shodashaJars > 0)
                                ? '${a.vendorOwnJars} · ${a.shodashaJars}'
                                : '${a.guestJars + a.extraJars} extra',
                          ),
                          _MiniMetric(
                            label: 'Total Dues',
                            value: rupees(a.outstandingDuesPaise),
                          ),
                        ],
                      ),
                      if (a.shodashaMarginPaise > 0 ||
                          a.vendorShodashaSharePaise > 0 ||
                          a.vendorOwnCollectedPaise > 0) ...[
                        const SizedBox(height: 12),
                        Divider(
                          height: 1,
                          color: ShodashaTheme.borderOf(context),
                        ),
                        const SizedBox(height: 10),
                        _KVRow(
                          label:
                              'Shodasha share (${a.shodashaJars} jars · ₹23/jar)',
                          value: rupees(a.vendorShodashaSharePaise),
                        ),
                        const SizedBox(height: 6),
                        _KVRow(
                          label:
                              'Your customer sales (${a.vendorOwnJars} jars)',
                          value: rupees(a.vendorOwnCollectedPaise),
                        ),
                        const SizedBox(height: 6),
                        _KVRow(
                          label:
                              'Shodasha margin payable (${a.shodashaJars} jars · ₹7/jar)',
                          value: rupees(a.shodashaMarginPaise),
                          valueColor: ShodashaTheme.warningInkOf(context),
                        ),
                      ],
                    ],
                  ],
                ),
              ),

              if (a != null) ...[
                const SizedBox(height: 16),
                // ── Main Interactive Collection Chart (Clickable / Scrub + Date Picker) ──
                _InteractiveCollectionCard(analytics: a),

                const SizedBox(height: 16),
                // ── Customer Source & Growth Breakdown ──
                _LedgerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Text(
                            'Customers & origin split',
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: ShodashaTheme.inkOf(context),
                            ),
                          ),
                          const Spacer(),
                          Text(
                            '+${a.newInWindow} new (${a.windowDays}d)',
                            style: TextStyle(
                              fontSize: 12,
                              color: ShodashaTheme.successInkOf(context),
                              fontFeatures: const [
                                FontFeature.tabularFigures(),
                              ],
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 12),
                      _CustomerSplitBar(
                        vendorCount: a.vendorCustomers,
                        shodashaCount: a.shodashaCustomers,
                      ),
                      const SizedBox(height: 12),
                      _KVRow(
                        label: 'Vendor-entered customers',
                        value:
                            '${a.vendorCustomers} (+${a.newVendorInWindow} new)',
                      ),
                      const SizedBox(height: 8),
                      _KVRow(
                        label: 'Shodasha app customers',
                        value:
                            '${a.shodashaCustomers} (+${a.newAppInWindow} new)',
                      ),
                      const SizedBox(height: 8),
                      _KVRow(
                        label: 'Active monthly subscriptions',
                        value: '${a.activeSubscriptions}',
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),
                // ── Revenue Mix Breakdown ──
                _LedgerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        'Collection mix (${a.windowDays}d)',
                        style: TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.inkOf(context),
                        ),
                      ),
                      const SizedBox(height: 12),
                      _KVRow(
                        label: 'Guest & extra jar sales',
                        value:
                            '${rupees(a.counterAndGuestPaise)} · ${a.guestJars + a.extraJars} jars',
                      ),
                      const SizedBox(height: 8),
                      _KVRow(
                        label: 'Scheduled monthly plans',
                        value:
                            '${rupees(a.subscriptionPaise)} · ${a.subscriptionJars} jars',
                      ),
                      const SizedBox(height: 8),
                      _KVRow(
                        label: 'App one-time orders',
                        value: '${rupees(a.appOrderPaise)} · ${a.appJars} jars',
                      ),
                    ],
                  ),
                ),
              ],

              const SizedBox(height: 20),
              // ── Custody Section (preserves existing contract + test tokens) ──
              Text(
                'Custody',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 14.5,
                  fontWeight: FontWeight.w500,
                  color: ShodashaTheme.inkOf(context),
                ),
              ),
              const SizedBox(height: 8),
              _LedgerCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        Expanded(
                          child: Text(
                            'Cash in hand (total)',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: ShodashaTheme.mutedOf(context),
                            ),
                          ),
                        ),
                        Text(
                          'Agency Cash',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: ShodashaTheme.warningInkOf(context),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      rupees(c.inHand),
                      style: TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w500,
                        fontFeatures: const [FontFeature.tabularFigures()],
                        color: ShodashaTheme.inkOf(context),
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      vtr(
                        'ऑर्डर और गेस्ट बिक्री का कैश एजेंसी/एडमिन के साथ सिंक रहता है।',
                        'Cash collected from orders, riders, and guest/extra jars.',
                      ),
                      style: TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.mutedOf(context),
                      ),
                    ),
                    const SizedBox(height: 16),
                    Divider(height: 1, color: ShodashaTheme.borderOf(context)),
                    const SizedBox(height: 12),
                    _KVRow(
                      label: 'Cash collections (Today)',
                      value: rupees(c.cashTotal),
                    ),
                    const SizedBox(height: 8),
                    _KVRow(
                      label: 'Rider collected today',
                      value: rupees(c.riderCashToday),
                      muted: true,
                    ),
                    const SizedBox(height: 8),
                    _KVRow(
                      label: 'Vendor collected today',
                      value: rupees(c.vendorCashToday),
                      muted: true,
                    ),
                    if (c.counterJarsToday > 0) ...[
                      const SizedBox(height: 8),
                      _KVRow(
                        label: 'Guest & extra jars today',
                        value:
                            '${c.counterJarsToday} jars (${rupees(c.counterCashToday + c.counterUpiToday)})',
                        muted: true,
                      ),
                    ],
                    const SizedBox(height: 8),
                    _KVRow(
                      label: 'UPI collections (direct)',
                      value: rupees(c.upiTotal),
                      valueColor: ShodashaTheme.successDark,
                    ),
                    const SizedBox(height: 14),
                    AppButton(
                      label: 'Declare Day-Close Cash',
                      kind: AppButtonKind.secondary,
                      icon: Icons.fact_check_outlined,
                      onPressed: () => _openDayCloseDeclarationSheet(c),
                    ),
                    if (c.vendorDeclarations.isNotEmpty) ...[
                      const SizedBox(height: 10),
                      () {
                        final latest = c.vendorDeclarations.first;
                        final vVar =
                            (latest['variance_paise'] as num?)?.toInt() ?? 0;
                        final st = (latest['status'] ?? 'submitted').toString();
                        return Text(
                          'Last close: ${rupees((latest['declared_paise'] as num?)?.toInt() ?? 0)} (${vVar == 0 ? 'exact' : '${vVar > 0 ? '+' : '-'}${rupees(vVar.abs())}'} · $st)',
                          style: TextStyle(
                            fontSize: 12,
                            color: ShodashaTheme.mutedOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        );
                      }(),
                    ],
                  ],
                ),
              ),

              if (c.riderDeclarations.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(
                  'Rider cash declarations',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
                const SizedBox(height: 8),
                _LedgerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      for (var i = 0; i < c.riderDeclarations.length; i++) ...[
                        if (i > 0)
                          Divider(
                            height: 18,
                            color: ShodashaTheme.borderOf(context),
                          ),
                        () {
                          final d = c.riderDeclarations[i];
                          final did = (d['id'] ?? '').toString();
                          final actorName = (d['actor_name'] ?? 'Rider')
                              .toString();
                          final sysP =
                              (d['system_total_paise'] as num?)?.toInt() ?? 0;
                          final decP =
                              (d['declared_paise'] as num?)?.toInt() ?? 0;
                          final varP =
                              (d['variance_paise'] as num?)?.toInt() ?? 0;
                          final st = (d['status'] ?? 'submitted').toString();
                          final noteText = (d['note'] ?? '').toString().trim();
                          final varLabel = varP == 0
                              ? 'Exact'
                              : varP < 0
                              ? 'Short ${rupees(varP.abs())}'
                              : 'Excess ${rupees(varP)}';
                          return Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    child: Text(
                                      actorName.isNotEmpty
                                          ? actorName
                                          : 'Rider',
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w700,
                                        color: ShodashaTheme.inkOf(context),
                                      ),
                                    ),
                                  ),
                                  Text(
                                    st == 'submitted'
                                        ? varLabel
                                        : '${st.toUpperCase()} · $varLabel',
                                    style: TextStyle(
                                      fontSize: 12,
                                      fontWeight: FontWeight.w700,
                                      color: st == 'disputed' || varP < 0
                                          ? ShodashaTheme.dangerInkOf(context)
                                          : st == 'confirmed' || varP == 0
                                          ? ShodashaTheme.successInkOf(context)
                                          : ShodashaTheme.blueAccentOf(context),
                                      fontFeatures: const [
                                        FontFeature.tabularFigures(),
                                      ],
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 4),
                              Text(
                                'System ${rupees(sysP)} · Declared ${rupees(decP)}${noteText.isNotEmpty ? ' • $noteText' : ''}',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.mutedOf(context),
                                  fontFeatures: const [
                                    FontFeature.tabularFigures(),
                                  ],
                                ),
                              ),
                              if (st == 'submitted') ...[
                                const SizedBox(height: 8),
                                Row(
                                  children: [
                                    Expanded(
                                      child: AppButton(
                                        label: 'Confirm',
                                        kind: AppButtonKind.money,
                                        icon:
                                            Icons.check_circle_outline_rounded,
                                        onPressed: () async {
                                          final msg = await c
                                              .reviewRiderDeclaration(
                                                did,
                                                action: 'confirm',
                                              );
                                          if (msg != null && mounted) {
                                            showAppToast(
                                              context,
                                              msg,
                                              tone: AppToastTone.error,
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: AppButton(
                                        label: 'Dispute',
                                        kind: AppButtonKind.danger,
                                        icon: Icons.flag_outlined,
                                        onPressed: () async {
                                          final msg = await c
                                              .reviewRiderDeclaration(
                                                did,
                                                action: 'dispute',
                                              );
                                          if (msg != null && mounted) {
                                            showAppToast(
                                              context,
                                              msg,
                                              tone: AppToastTone.error,
                                            );
                                          }
                                        },
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          );
                        }(),
                      ],
                    ],
                  ),
                ),
              ],

              if (c.flaggedStops > 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.dangerTintOf(context),
                    border: Border.all(
                      color: ShodashaTheme.dangerInkOf(
                        context,
                      ).withValues(alpha: 0.3),
                    ),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        c.flaggedHold > 0
                            ? '${c.flaggedStops} stops under review · ${rupees(c.flaggedHold)} on hold'
                            : '${c.flaggedStops} stops under review',
                        style: TextStyle(
                          color: ShodashaTheme.dangerInkOf(context),
                          fontWeight: FontWeight.w500,
                          fontFeatures: const [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        'Payout settles automatically after admin verification.',
                        style: TextStyle(
                          color: ShodashaTheme.inkSecondaryOf(context),
                          fontSize: 12.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
              if (c.note != null) ...[
                const SizedBox(height: 12),
                Text(
                  c.note!,
                  style: TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

class _LedgerCard extends StatelessWidget {
  const _LedgerCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
        borderRadius: BorderRadius.circular(12),
      ),
      child: child,
    );
  }
}

class _WindowChips extends StatelessWidget {
  const _WindowChips({
    required this.selectedDays,
    required this.busy,
    required this.onSelect,
  });

  final int selectedDays;
  final bool busy;
  final void Function(int) onSelect;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (final d in const [7, 14, 30])
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: InkWell(
              onTap: busy ? null : () => onSelect(d),
              borderRadius: BorderRadius.circular(8),
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minWidth: 44,
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: Center(
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 10,
                      vertical: 6,
                    ),
                    decoration: BoxDecoration(
                      color: selectedDays == d
                          ? ShodashaTheme.blueTintOf(context)
                          : ShodashaTheme.surfaceOf(context),
                      border: Border.all(
                        color: selectedDays == d
                            ? ShodashaTheme.blueAccentOf(context)
                            : ShodashaTheme.borderOf(context),
                      ),
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Text(
                      '${d}D',
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w500,
                        color: selectedDays == d
                            ? ShodashaTheme.blueAccentOf(context)
                            : ShodashaTheme.mutedOf(context),
                        fontFeatures: const [FontFeature.tabularFigures()],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
      ],
    );
  }
}

class _MiniMetric extends StatelessWidget {
  const _MiniMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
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
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: ShodashaTheme.inkOf(context),
            fontFeatures: const [FontFeature.tabularFigures()],
          ),
        ),
      ],
    );
  }
}

class _KVRow extends StatelessWidget {
  const _KVRow({
    required this.label,
    required this.value,
    this.muted = false,
    this.valueColor,
  });

  final String label;
  final String value;
  final bool muted;
  final Color? valueColor;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        Expanded(
          child: Text(
            label,
            style: TextStyle(
              fontSize: 13,
              color: muted
                  ? ShodashaTheme.mutedOf(context)
                  : ShodashaTheme.inkSecondaryOf(context),
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: valueColor ?? ShodashaTheme.inkOf(context),
          ),
        ),
      ],
    );
  }
}

class _ChartLegend extends StatelessWidget {
  const _ChartLegend({required this.color, required this.label});

  final Color color;
  final String label;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 8,
          height: 8,
          decoration: BoxDecoration(
            color: color,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(width: 4),
        Text(
          label,
          style: TextStyle(
            fontSize: 12,
            color: ShodashaTheme.mutedOf(context),
          ),
        ),
      ],
    );
  }
}

class _CustomerSplitBar extends StatelessWidget {
  const _CustomerSplitBar({
    required this.vendorCount,
    required this.shodashaCount,
  });

  final int vendorCount;
  final int shodashaCount;

  @override
  Widget build(BuildContext context) {
    final total = vendorCount + shodashaCount;
    final vFrac = total > 0 ? vendorCount / total : 0.5;
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        height: 8,
        child: Row(
          children: [
            Expanded(
              flex: math.max(1, (vFrac * 100).round()),
              child: Container(color: ShodashaTheme.blueAccentOf(context)),
            ),
            Expanded(
              flex: math.max(1, ((1 - vFrac) * 100).round()),
              child: Container(color: ShodashaTheme.borderOf(context)),
            ),
          ],
        ),
      ),
    );
  }
}

class _InteractiveCollectionCard extends StatefulWidget {
  const _InteractiveCollectionCard({required this.analytics});

  final VendorAnalyticsData analytics;

  @override
  State<_InteractiveCollectionCard> createState() =>
      _InteractiveCollectionCardState();
}

class _InteractiveCollectionCardState
    extends State<_InteractiveCollectionCard> {
  final ValueNotifier<int?> _selectedIdx = ValueNotifier<int?>(null);

  @override
  void didUpdateWidget(covariant _InteractiveCollectionCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.analytics.windowDays != widget.analytics.windowDays ||
        oldWidget.analytics.dailySeries != widget.analytics.dailySeries) {
      _selectedIdx.value = null;
    }
  }

  @override
  void dispose() {
    _selectedIdx.dispose();
    super.dispose();
  }

  void _pickAtDx(double dx, double width, {required bool toggleSame}) {
    final pts = widget.analytics.dailySeries;
    if (pts.isEmpty || width <= 0) return;
    final slotW = width / pts.length;
    final raw = (dx / slotW).floor().clamp(0, pts.length - 1);
    final prev = _selectedIdx.value;
    if (toggleSame && prev == raw) {
      _selectedIdx.value = null;
      HapticFeedback.selectionClick();
      return;
    }
    if (prev != raw) {
      _selectedIdx.value = raw;
      HapticFeedback.selectionClick();
    }
  }

  Future<void> _openCalendarPicker() async {
    final pts = widget.analytics.dailySeries;
    if (pts.isEmpty) return;
    final first = DateTime.tryParse(pts.first.date);
    final last = DateTime.tryParse(pts.last.date);
    if (first == null || last == null) return;
    final currentIdx = _selectedIdx.value;
    final initial =
        (currentIdx != null && currentIdx >= 0 && currentIdx < pts.length)
        ? (DateTime.tryParse(pts[currentIdx].date) ?? last)
        : last;
    final picked = await showDatePicker(
      context: context,
      initialDate: initial,
      firstDate: first,
      lastDate: last,
    );
    if (picked == null || !mounted) return;
    final key =
        '${picked.year.toString().padLeft(4, '0')}-${picked.month.toString().padLeft(2, '0')}-${picked.day.toString().padLeft(2, '0')}';
    final idx = pts.indexWhere((p) => p.date == key);
    if (idx >= 0) {
      HapticFeedback.selectionClick();
      _selectedIdx.value = idx;
    }
  }

  @override
  Widget build(BuildContext context) {
    final a = widget.analytics;
    final pts = a.dailySeries;
    var maxPaise = 10000;
    for (final p in pts) {
      if (p.totalCollectedPaise > maxPaise) {
        maxPaise = p.totalCollectedPaise;
      }
    }

    return _LedgerCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(
                  'Daily money collected (${a.windowDays}d)',
                  style: TextStyle(
                    fontSize: 14.5,
                    fontWeight: FontWeight.w500,
                    color: ShodashaTheme.inkOf(context),
                  ),
                ),
              ),
              if (pts.isNotEmpty)
                IconButton(
                  tooltip: 'Pick date',
                  constraints: const BoxConstraints(
                    minWidth: 40,
                    minHeight: 40,
                  ),
                  padding: EdgeInsets.zero,
                  onPressed: _openCalendarPicker,
                  icon: Icon(
                    Icons.calendar_today_outlined,
                    size: 17,
                    color: ShodashaTheme.blueAccentOf(context),
                  ),
                ),
              const SizedBox(width: 4),
              _ChartLegend(
                color: ShodashaTheme.blueAccentOf(context),
                label: 'Cash',
              ),
              const SizedBox(width: 10),
              _ChartLegend(
                color: ShodashaTheme.successInkOf(context),
                label: 'UPI',
              ),
            ],
          ),
          const SizedBox(height: 8),
          ValueListenableBuilder<int?>(
            valueListenable: _selectedIdx,
            builder: (context, idx, _) {
              final DailyAnalyticsPoint? sel =
                  (idx != null && idx >= 0 && idx < pts.length)
                  ? pts[idx]
                  : null;
              if (sel == null) {
                return Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    pts.isEmpty
                        ? 'No collections recorded in this window'
                        : 'Tap or drag any bar, or pick a date to see Shodasha vs Own split',
                    style: TextStyle(
                      fontSize: 12,
                      color: ShodashaTheme.mutedOf(context),
                    ),
                  ),
                );
              }
              return Container(
                margin: const EdgeInsets.only(bottom: 12),
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: ShodashaTheme.softBlueTintOf(context),
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(
                    color: ShodashaTheme.blueAccentOf(
                      context,
                    ).withValues(alpha: 0.3),
                  ),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          '${sel.label} · ${sel.jars} ${sel.jars == 1 ? 'jar' : 'jars'}',
                          style: TextStyle(
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.inkOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const Spacer(),
                        Text(
                          rupees(sel.totalCollectedPaise),
                          style: TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w700,
                            color: ShodashaTheme.blueAccentOf(context),
                            fontFeatures: const [FontFeature.tabularFigures()],
                          ),
                        ),
                        const SizedBox(width: 6),
                        InkWell(
                          onTap: () => _selectedIdx.value = null,
                          borderRadius: BorderRadius.circular(8),
                          child: Padding(
                            padding: const EdgeInsets.all(4),
                            child: Icon(
                              Icons.close_rounded,
                              size: 16,
                              color: ShodashaTheme.mutedOf(context),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 8),
                    _KVRow(
                      label: 'Cash / UPI',
                      value:
                          '${rupees(sel.cashPaise)} · ${rupees(sel.upiPaise)}',
                      muted: true,
                    ),
                    if (sel.shodashaJars > 0 || sel.vendorOwnJars > 0) ...[
                      const SizedBox(height: 4),
                      _KVRow(
                        label: 'Shodasha app (${sel.shodashaJars} jars)',
                        value:
                            'You ${rupees(sel.vendorShodashaSharePaise)} · Margin ${rupees(sel.shodashaMarginPaise)}',
                      ),
                      const SizedBox(height: 4),
                      _KVRow(
                        label: 'Your customers (${sel.vendorOwnJars} jars)',
                        value: '${rupees(sel.vendorOwnCollectedPaise)} (100%)',
                      ),
                      const SizedBox(height: 4),
                      _KVRow(
                        label: 'Your total net on ${sel.label}',
                        value: rupees(sel.vendorNetPaise),
                        valueColor: ShodashaTheme.successInkOf(context),
                      ),
                    ],
                  ],
                ),
              );
            },
          ),
          if (pts.isEmpty)
            SizedBox(
              height: 120,
              child: Center(
                child: Text(
                  'No collections recorded in this window',
                  style: TextStyle(
                    fontSize: 12.5,
                    color: ShodashaTheme.mutedOf(context),
                  ),
                ),
              ),
            )
          else ...[
            SizedBox(
              height: 170,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return GestureDetector(
                    key: const ValueKey('vendor_analytics_chart_canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: true),
                    onHorizontalDragStart: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: false),
                    onHorizontalDragUpdate: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: false),
                    child: ValueListenableBuilder<int?>(
                      valueListenable: _selectedIdx,
                      builder: (context, activeIdx, _) => CustomPaint(
                        painter: _BarPainter(
                          points: pts,
                          maxPaise: maxPaise,
                          selectedIndex: activeIdx,
                          borderColor: ShodashaTheme.borderOf(context),
                          cashColor: ShodashaTheme.blueAccentOf(context),
                          upiColor: ShodashaTheme.successInkOf(context),
                        ),
                        child: const SizedBox.expand(),
                      ),
                    ),
                  );
                },
              ),
            ),
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  pts.first.label,
                  style: TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.mutedOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  'Peak ₹${maxPaise ~/ 100}',
                  style: TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.mutedOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
                Text(
                  pts.last.label,
                  style: TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.mutedOf(context),
                    fontFeatures: const [FontFeature.tabularFigures()],
                  ),
                ),
              ],
            ),
          ],
        ],
      ),
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter({
    required this.points,
    required this.maxPaise,
    this.selectedIndex,
    required this.borderColor,
    required this.cashColor,
    required this.upiColor,
  });

  final List<DailyAnalyticsPoint> points;
  final int maxPaise;
  final int? selectedIndex;
  final Color borderColor;
  final Color cashColor;
  final Color upiColor;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = borderColor
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = size.height * (i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final n = points.length;
    if (n == 0) return;
    final slotW = size.width / n;
    final barW = math.max(3.5, math.min(20.0, slotW * 0.56));
    final usableH = size.height - 8;

    if (selectedIndex != null && selectedIndex! >= 0 && selectedIndex! < n) {
      final gx = selectedIndex! * slotW + slotW / 2;
      canvas.drawLine(
        Offset(gx, 0),
        Offset(gx, size.height),
        Paint()
          ..color = cashColor.withValues(alpha: 0.25)
          ..strokeWidth = 1.5,
      );
    }

    for (var i = 0; i < n; i++) {
      final p = points[i];
      final dimmed = selectedIndex != null && selectedIndex != i;
      final alpha = dimmed ? 0.35 : 1.0;
      final cashPaint = Paint()
        ..color = cashColor.withValues(alpha: alpha);
      final upiPaint = Paint()
        ..color = upiColor.withValues(alpha: alpha);
      final x = i * slotW + (slotW - barW) / 2;
      final cashH = (p.cashPaise / maxPaise) * usableH;
      final upiH = (p.upiPaise / maxPaise) * usableH;
      if (cashH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x, size.height - cashH, barW, cashH),
            topLeft: upiH <= 0 ? const Radius.circular(3) : Radius.zero,
            topRight: upiH <= 0 ? const Radius.circular(3) : Radius.zero,
          ),
          cashPaint,
        );
      }
      if (upiH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x, size.height - cashH - upiH, barW, upiH),
            topLeft: const Radius.circular(3),
            topRight: const Radius.circular(3),
          ),
          upiPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter oldDelegate) =>
      oldDelegate.points != points ||
      oldDelegate.maxPaise != maxPaise ||
      oldDelegate.selectedIndex != selectedIndex ||
      oldDelegate.borderColor != borderColor ||
      oldDelegate.cashColor != cashColor ||
      oldDelegate.upiColor != upiColor;
}

class _DayCloseDeclarationSheet extends StatefulWidget {
  const _DayCloseDeclarationSheet({required this.controller});

  final EarningsController controller;

  @override
  State<_DayCloseDeclarationSheet> createState() =>
      _DayCloseDeclarationSheetState();
}

class _DayCloseDeclarationSheetState extends State<_DayCloseDeclarationSheet> {
  late final TextEditingController _cashCtrl;
  final _noteCtrl = TextEditingController();
  String? _err;
  bool _busy = false;
  bool _saved = false;

  @override
  void initState() {
    super.initState();
    _cashCtrl = TextEditingController(
      text: '${widget.controller.inHand ~/ 100}',
    );
  }

  @override
  void dispose() {
    _cashCtrl.dispose();
    _noteCtrl.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    final parsed = int.tryParse(_cashCtrl.text.trim());
    if (parsed == null || parsed < 0) {
      setState(() => _err = 'Enter a valid rupee amount');
      return;
    }
    setState(() {
      _busy = true;
      _err = null;
    });
    final resErr = await widget.controller.submitDayCloseDeclaration(
      declaredPaise: parsed * 100,
      note: _noteCtrl.text.trim(),
    );
    if (!mounted) return;
    if (resErr != null) {
      setState(() {
        _busy = false;
        _err = resErr;
      });
    } else {
      setState(() {
        _busy = false;
        _saved = true;
      });
      await Future<void>.delayed(const Duration(milliseconds: 250));
      if (mounted) Navigator.of(context).pop();
    }
  }

  @override
  Widget build(BuildContext context) {
    final inHand = widget.controller.inHand;
    final rs = int.tryParse(_cashCtrl.text.trim()) ?? 0;
    final sysRs = inHand ~/ 100;
    final diffRs = rs - sysRs;
    final diffLabel = diffRs == 0
        ? 'Exact match'
        : diffRs < 0
        ? 'Short ₹${diffRs.abs()}'
        : 'Excess ₹$diffRs';

    return AppSheet(
      title: 'Day-close cash declaration',
      onClose: (_busy || _saved) ? null : () => Navigator.of(context).pop(),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            'System cash in hand: ${rupees(inHand)} ($diffLabel). Tally-only — custody balance only updates when admin confirms handover.',
            style: TextStyle(
              fontSize: 13,
              color: ShodashaTheme.mutedOf(context),
            ),
          ),
          const SizedBox(height: AppSpacing.md),
          TextField(
            controller: _cashCtrl,
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly],
            onChanged: (_) => setState(() => _err = null),
            decoration: const InputDecoration(
              labelText: 'Cash counted for handover (₹)',
            ),
          ),
          const SizedBox(height: AppSpacing.sm),
          TextField(
            controller: _noteCtrl,
            decoration: const InputDecoration(labelText: 'Note (optional)'),
          ),
          if (_err != null) ...[
            const SizedBox(height: AppSpacing.sm),
            Text(
              _err!,
              style: TextStyle(
                fontSize: 12.5,
                color: ShodashaTheme.dangerInkOf(context),
                fontWeight: FontWeight.w600,
              ),
            ),
          ],
          const SizedBox(height: AppSpacing.lg),
          AppGradientButton(
            label: 'Submit Declaration',
            icon: Icons.verified_rounded,
            busy: _busy,
            success: _saved,
            busyLabel: 'Submitting…',
            successLabel: 'Declared',
            enabled: !_busy && !_saved,
            onTap: _submit,
          ),
        ],
      ),
    );
  }
}
