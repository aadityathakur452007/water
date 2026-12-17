// Earnings & real D1 analytics dashboard shaped by `unslop` tokens:
// ink-tinted slate (#F5F7FA), crisp hairline cards, tabular mono numerals,
// one primary stacked Cash/UPI bar chart, customer origin split, and custody.

import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../core/vendor_locale.dart';
import '../daily_sheet/daily_sheet_controller.dart';
import '../daily_sheet/daily_sheet_screen.dart';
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

  void _openDailySheet(EarningsController c) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DailySheetScreen(
          controller: DailySheetController(api: c.api),
          onCommitted: () => c.load(),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final c = widget.controller;
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FA),
      body: SafeArea(
        bottom: false,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            VendorPageHeader(
              title: vtr('कमाई', 'Earnings'),
              trailing: BubbleIconGroup(
                actions: [
                  BubbleIconAction(
                    icon: Icons.table_chart_outlined,
                    tooltip: 'Daily Sheet',
                    color: InkHues.cyan,
                    onPressed: () => _openDailySheet(c),
                  ),
                  BubbleIconAction(
                    icon: Icons.refresh_rounded,
                    tooltip: vtr('रिफ्रेश करें', 'Refresh'),
                    color: InkHues.violet,
                    onPressed: () => c.load(),
                  ),
                ],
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
                  color: ShodashaTheme.muted,
                ),
                const SizedBox(height: AppSpacing.md),
                Text(
                  c.error ??
                      vtr('कमाई लोड नहीं हुई', 'Could not load earnings'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(
                    fontSize: 15,
                    color: ShodashaTheme.inkSecondary,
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
      color: ShodashaTheme.blue,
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
                  const Text(
                    'Overview',
                    style: TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w500,
                      color: ShodashaTheme.ink,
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

              // Compact Stat Row (commission + today's cash/UPI or window revenue)
              _LedgerCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Your commission',
                                style: TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                rupees(c.earnedPayout),
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: 28,
                                  fontWeight: FontWeight.w500,
                                  color: ShodashaTheme.ink,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                c.perStopFee > 0
                                    ? '${c.stopsDone} stops × ${rupees(c.perStopFee)}'
                                    : '${c.stopsDone} stops · today ${rupees(todayTotalPaise)}',
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.muted,
                                  fontFeatures: [FontFeature.tabularFigures()],
                                ),
                              ),
                            ],
                          ),
                        ),
                        if (a != null)
                          Flexible(
                            child: Column(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Text(
                                '${a.windowDays}d collected',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.end,
                                style: const TextStyle(
                                  fontSize: 12.5,
                                  color: ShodashaTheme.muted,
                                ),
                              ),
                              const SizedBox(height: 4),
                                DewFlow(
                                  value: a.totalCollectedPaise,
                                  format: (v) => rupees(v.toInt()),
                                style: const TextStyle(
                                  fontSize: 20,
                                  fontWeight: FontWeight.w500,
                                  color: ShodashaTheme.blueDark,
                                    fontFeatures: [
                                      FontFeature.tabularFigures(),
                                    ],
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(
                                '${a.collectedDeltaPct >= 0 ? "+" : ""}${a.collectedDeltaPct.toStringAsFixed(0)}% vs prev ${a.windowDays}d',
                                  maxLines: 2,
                                  overflow: TextOverflow.ellipsis,
                                  textAlign: TextAlign.end,
                                style: TextStyle(
                                  fontSize: 12,
                                  color: a.collectedDeltaPct >= 0
                                      ? ShodashaTheme.successDark
                                      : ShodashaTheme.danger,
                                    fontFeatures: const [
                                      FontFeature.tabularFigures(),
                                    ],
                                ),
                              ),
                            ],
                          ),
                          ),
                      ],
                    ),
                    if (a != null) ...[
                      const SizedBox(height: 16),
                      const Divider(height: 1, color: ShodashaTheme.border),
                      const SizedBox(height: 12),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: _MiniMetric(
                            label: 'Jars (${a.windowDays}d)',
                            value: '${a.totalJars}',
                          ),
                          ),
                          Expanded(
                            child: _MiniMetric(
                            label: 'Guest / Extra',
                            value: '${a.guestJars + a.extraJars}',
                          ),
                          ),
                          Expanded(
                            child: _MiniMetric(
                            label: 'Total Dues',
                            value: rupees(a.outstandingDuesPaise),
                          ),
                          ),
                        ],
                      ),
                    ],
                  ],
                ),
              ),

              if (a != null) ...[
                const SizedBox(height: 16),
                // ── Main Collection Chart (Cash vs UPI daily bars) ──
                _LedgerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          Expanded(
                            child: Text(
                            'Daily money collected (${a.windowDays}d)',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          ),
                          const SizedBox(width: 8),
                          const _ChartLegend(
                            color: ShodashaTheme.blue,
                            label: 'Cash',
                          ),
                          const SizedBox(width: 12),
                          const _ChartLegend(
                            color: ShodashaTheme.green,
                            label: 'UPI',
                          ),
                        ],
                      ),
                      const SizedBox(height: 16),
                      SizedBox(
                        height: 180,
                        child: _CollectionBarChart(points: a.dailySeries),
                      ),
                    ],
                  ),
                ),

                const SizedBox(height: 16),
                // ── Customer Source & Growth Breakdown ──
                _LedgerCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Row(
                        children: [
                          const Expanded(
                            child: Text(
                            'Customers & origin split',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 14.5,
                              fontWeight: FontWeight.w500,
                              color: ShodashaTheme.ink,
                            ),
                          ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: Text(
                            '+${a.newInWindow} new (${a.windowDays}d)',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              textAlign: TextAlign.end,
                            style: const TextStyle(
                              fontSize: 12,
                              color: ShodashaTheme.successDark,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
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
                        style: const TextStyle(
                          fontSize: 14.5,
                          fontWeight: FontWeight.w500,
                          color: ShodashaTheme.ink,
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
              Row(
                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                children: [
                  const Expanded(
                    child: Text(
                      'Custody',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 14.5,
                        fontWeight: FontWeight.w500,
                        color: ShodashaTheme.ink,
                      ),
                    ),
                  ),
                  TextButton.icon(
                    onPressed: () => _openDailySheet(c),
                    icon: const Icon(Icons.table_chart_outlined, size: 16),
                    label: const Text('Daily Sheet'),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              _LedgerCard(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.spaceBetween,
                      children: [
                        const Expanded(
                          child: Text(
                            'Cash in hand (total)',
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              fontSize: 13,
                              color: ShodashaTheme.muted,
                            ),
                          ),
                        ),
                        const Text(
                          'Agency Cash',
                          style: TextStyle(
                            fontSize: 12,
                            fontWeight: FontWeight.w500,
                            color: ShodashaTheme.warning,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      rupees(c.inHand),
                      style: const TextStyle(
                        fontSize: 24,
                        fontWeight: FontWeight.w500,
                        fontFeatures: [FontFeature.tabularFigures()],
                        color: ShodashaTheme.ink,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      vtr(
                        'ऑर्डर और गेस्ट बिक्री का कैश एजेंसी/एडमिन के साथ सिंक रहता है।',
                        'Cash collected from orders, riders, and guest/extra jars.',
                      ),
                      style: const TextStyle(
                        fontSize: 12.5,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                    const SizedBox(height: 16),
                    const Divider(height: 1, color: ShodashaTheme.border),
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
                  ],
                ),
              ),

              if (c.flaggedStops > 0) ...[
                const SizedBox(height: 12),
                Container(
                  padding: const EdgeInsets.all(16),
                  decoration: BoxDecoration(
                    color: ShodashaTheme.dangerTint,
                    border: Border.all(
                      color: ShodashaTheme.danger.withValues(alpha: 0.3),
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
                        style: const TextStyle(
                          color: ShodashaTheme.danger,
                          fontWeight: FontWeight.w500,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(height: 4),
                      const Text(
                        'Payout settles automatically after admin verification.',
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
                const SizedBox(height: 12),
                Text(
                  c.note!,
                  style: const TextStyle(
                    fontSize: 12,
                    color: ShodashaTheme.muted,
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
        color: ShodashaTheme.surface,
        border: Border.all(color: ShodashaTheme.border),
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
    return SizedBox(
      width: 192,
      child: InkSegmentedBar<int>(
        selected: selectedDays,
        onSelected: busy ? (_) {} : onSelect,
        options: const [
          InkSegmentOption(value: 7, label: '7D'),
          InkSegmentOption(value: 14, label: '14D'),
          InkSegmentOption(value: 30, label: '30D'),
      ],
      ),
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
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11.5, color: ShodashaTheme.muted),
        ),
        const SizedBox(height: 2),
        Text(
          value,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            fontSize: 14.5,
            fontWeight: FontWeight.w500,
            color: ShodashaTheme.ink,
            fontFeatures: [FontFeature.tabularFigures()],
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
              color: muted ? ShodashaTheme.muted : ShodashaTheme.inkSecondary,
            ),
          ),
        ),
        Text(
          value,
          style: TextStyle(
            fontSize: 13.5,
            fontWeight: FontWeight.w500,
            fontFeatures: const [FontFeature.tabularFigures()],
            color: valueColor ?? ShodashaTheme.ink,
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
          style: const TextStyle(fontSize: 12, color: ShodashaTheme.muted),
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
              child: Container(color: ShodashaTheme.blue),
            ),
            Expanded(
              flex: math.max(1, ((1 - vFrac) * 100).round()),
              child: Container(color: const Color(0xFF94A3B8)),
            ),
          ],
        ),
      ),
    );
  }
}

class _CollectionBarChart extends StatelessWidget {
  const _CollectionBarChart({required this.points});

  final List<DailyAnalyticsPoint> points;

  @override
  Widget build(BuildContext context) {
    if (points.isEmpty) {
      return const Center(
        child: Text(
          'No collections recorded in this window',
          style: TextStyle(fontSize: 12.5, color: ShodashaTheme.muted),
        ),
      );
    }
    final displayPoints = points.length > 14
        ? points.sublist(points.length - 14)
        : points;
    var maxPaise = 10000;
    for (final p in displayPoints) {
      if (p.totalCollectedPaise > maxPaise) {
        maxPaise = p.totalCollectedPaise;
      }
    }
    return Column(
      children: [
        Expanded(
          child: CustomPaint(
            painter: _BarPainter(points: displayPoints, maxPaise: maxPaise),
            child: const SizedBox.expand(),
          ),
        ),
        const SizedBox(height: 6),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Text(
              displayPoints.first.label,
              style: const TextStyle(
                fontSize: 11,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              'Peak ₹${maxPaise ~/ 100}',
              style: const TextStyle(
                fontSize: 11,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
            Text(
              displayPoints.last.label,
              style: const TextStyle(
                fontSize: 11,
                color: ShodashaTheme.muted,
                fontFeatures: [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ],
    );
  }
}

class _BarPainter extends CustomPainter {
  const _BarPainter({required this.points, required this.maxPaise});

  final List<DailyAnalyticsPoint> points;
  final int maxPaise;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = ShodashaTheme.border
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = size.height * (i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final n = points.length;
    if (n == 0) return;
    final slotW = size.width / n;
    final barW = math.min(20.0, slotW * 0.56);

    final cashPaint = Paint()..color = ShodashaTheme.blue;
    final upiPaint = Paint()..color = ShodashaTheme.green;

    for (var i = 0; i < n; i++) {
      final p = points[i];
      final x = i * slotW + (slotW - barW) / 2;
      final cashH = (p.cashPaise / maxPaise) * (size.height - 4);
      final upiH = (p.upiPaise / maxPaise) * (size.height - 4);
      if (cashH > 0) {
        canvas.drawRect(
          Rect.fromLTWH(x, size.height - cashH, barW, cashH),
          cashPaint,
        );
      }
      if (upiH > 0) {
        canvas.drawRect(
          Rect.fromLTWH(x, size.height - cashH - upiH, barW, upiH),
          upiPaint,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _BarPainter oldDelegate) =>
      oldDelegate.points != points || oldDelegate.maxPaise != maxPaise;
}
