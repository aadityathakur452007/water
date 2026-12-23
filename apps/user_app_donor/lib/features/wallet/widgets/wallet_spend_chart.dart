// Mobile-first interactive Cash/UPI & Jars chart for DonorWalletScreen.
//
// UX & animation craft:
// - CustomPainter + ValueNotifier<int?> so finger-scrub updates only the chart
//   canvas and header callout at 60fps without rebuilding the scroll list.
// - Horizontal drag scrub & tap with haptic selection tick.
// - Non-clipping callout header (date, ₹ spent, Cash vs UPI, containers)
//   plus direct-manipulation filter callback for receipts below.

import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

import '../../orders/orders_controller.dart';

enum WalletChartRange { days7, days30 }

class WalletSpendChart extends StatefulWidget {
  const WalletSpendChart({
    super.key,
    required this.series,
    this.selectedDate,
    this.onSelectDate,
  });

  final List<DailySpendPoint> series;
  final String? selectedDate;
  final ValueChanged<String?>? onSelectDate;

  @override
  State<WalletSpendChart> createState() => _WalletSpendChartState();
}

class _WalletSpendChartState extends State<WalletSpendChart>
    with SingleTickerProviderStateMixin {
  WalletChartRange _range = WalletChartRange.days7;
  final ValueNotifier<int?> _activeIdx = ValueNotifier<int?>(null);
  late final AnimationController _enterCtrl;

  @override
  void initState() {
    super.initState();
    _enterCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 420),
    )..forward();
    _syncSelectedFromProp();
  }

  @override
  void didUpdateWidget(covariant WalletSpendChart oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.series != widget.series) {
      final reduce = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
      if (reduce) {
        _enterCtrl.value = 1.0;
      } else {
        _enterCtrl.forward(from: 0.0);
      }
      _syncSelectedFromProp();
    } else if (oldWidget.selectedDate != widget.selectedDate) {
      _syncSelectedFromProp();
    }
  }

  void _syncSelectedFromProp() {
    final target = widget.selectedDate;
    if (target == null) {
      _activeIdx.value = null;
      return;
    }
    final vis = _visiblePoints;
    final idx = vis.indexWhere((p) => p.date == target);
    _activeIdx.value = idx >= 0 ? idx : null;
  }

  @override
  void dispose() {
    _enterCtrl.dispose();
    _activeIdx.dispose();
    super.dispose();
  }

  List<DailySpendPoint> get _visiblePoints {
    final all = widget.series;
    if (all.isEmpty) return const [];
    if (_range == WalletChartRange.days7 && all.length > 7) {
      return all.sublist(all.length - 7);
    }
    return all;
  }

  void _pickAtDx(double dx, double width, {required bool toggleSame}) {
    final pts = _visiblePoints;
    if (pts.isEmpty || width <= 0) return;
    final slotW = width / pts.length;
    final rawIdx = (dx / slotW).floor().clamp(0, pts.length - 1);
    final prev = _activeIdx.value;
    if (toggleSame && prev == rawIdx) {
      _activeIdx.value = null;
      widget.onSelectDate?.call(null);
      HapticFeedback.selectionClick();
      return;
    }
    if (prev != rawIdx) {
      _activeIdx.value = rawIdx;
      widget.onSelectDate?.call(pts[rawIdx].date);
      HapticFeedback.selectionClick();
    }
  }

  void _clearSelection() {
    _activeIdx.value = null;
    widget.onSelectDate?.call(null);
  }

  @override
  Widget build(BuildContext context) {
    final pts = _visiblePoints;
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    var totalCash = 0;
    var totalUpi = 0;
    var totalJars = 0;
    var maxPaise = 6000;
    for (final p in pts) {
      totalCash += p.cashPaise;
      totalUpi += p.upiPaise;
      totalJars += p.jars;
      final sum = p.cashPaise + p.upiPaise;
      if (sum > maxPaise) maxPaise = sum;
    }
    final periodTotal = totalCash + totalUpi;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: ShodashaTheme.surface,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: ShodashaTheme.border),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Expanded(
                child: Text(
                  'Spending & jars',
                  style: TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
              _RangeToggle(
                range: _range,
                onChanged: (next) {
                  if (next == _range) return;
                  HapticFeedback.selectionClick();
                  setState(() => _range = next);
                  _clearSelection();
                  if (!reduceMotion) _enterCtrl.forward(from: 0.0);
                },
              ),
            ],
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder<int?>(
            valueListenable: _activeIdx,
            builder: (context, idx, _) {
              final DailySpendPoint? sel =
                  (idx != null && idx >= 0 && idx < pts.length) ? pts[idx] : null;
              if (sel != null) {
                final dayTot = sel.cashPaise + sel.upiPaise;
                return Row(
                  children: [
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${sel.label} · ${sel.jars} ${sel.jars == 1 ? 'container' : 'containers'}',
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: ShodashaTheme.blue,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            dayTot == 0
                                ? 'No payment recorded'
                                : '${formatInr(dayTot)}'
                                    '${sel.cashPaise > 0 ? ' · Cash ${formatInr(sel.cashPaise)}' : ''}'
                                    '${sel.upiPaise > 0 ? ' · UPI ${formatInr(sel.upiPaise)}' : ''}',
                            style: const TextStyle(
                              fontSize: 15.5,
                              fontWeight: FontWeight.w700,
                              color: ShodashaTheme.ink,
                              fontFeatures: [FontFeature.tabularFigures()],
                            ),
                          ),
                        ],
                      ),
                    ),
                    IconButton(
                      tooltip: 'Clear selected day',
                      constraints: const BoxConstraints(
                        minWidth: ShodashaTheme.minTarget,
                        minHeight: ShodashaTheme.minTarget,
                      ),
                      onPressed: _clearSelection,
                      icon: const Icon(
                        Icons.close_rounded,
                        size: 18,
                        color: ShodashaTheme.muted,
                      ),
                    ),
                  ],
                );
              }

              return Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      DewFlow(
                        value: periodTotal,
                        format: (v) => formatInr(v.toInt()),
                        style: const TextStyle(
                          fontSize: 22,
                          fontWeight: FontWeight.w700,
                          letterSpacing: -0.4,
                          color: ShodashaTheme.ink,
                          fontFeatures: [FontFeature.tabularFigures()],
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          '$totalJars ${totalJars == 1 ? 'jar' : 'jars'} · '
                          '${_range == WalletChartRange.days7 ? '7 days' : '30 days'}',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 12,
                            color: ShodashaTheme.muted,
                            fontFeatures: [FontFeature.tabularFigures()],
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 6),
                  Row(
                    children: [
                      const _LegendDot(
                        color: ShodashaTheme.blue,
                        label: 'Cash',
                      ),
                      const SizedBox(width: 12),
                      const _LegendDot(
                        color: ShodashaTheme.greenDark,
                        label: 'UPI',
                      ),
                      const Spacer(),
                      if (pts.isNotEmpty)
                        const Text(
                          'Tap or drag bars',
                          style: TextStyle(
                            fontSize: 11,
                            color: ShodashaTheme.muted,
                          ),
                        ),
                    ],
                  ),
                ],
              );
            },
          ),
          const SizedBox(height: 14),
          if (pts.isEmpty || periodTotal == 0)
            Container(
              height: 104,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: ShodashaTheme.bg,
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Text(
                'No water payments in this period yet',
                style: TextStyle(fontSize: 12.5, color: ShodashaTheme.muted),
              ),
            )
          else
            SizedBox(
              height: 124,
              child: LayoutBuilder(
                builder: (context, constraints) {
                  final width = constraints.maxWidth;
                  return GestureDetector(
                    key: const ValueKey('wallet_spend_chart_canvas'),
                    behavior: HitTestBehavior.opaque,
                    onTapDown: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: true),
                    onHorizontalDragStart: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: false),
                    onHorizontalDragUpdate: (d) =>
                        _pickAtDx(d.localPosition.dx, width, toggleSame: false),
                    child: ValueListenableBuilder<int?>(
                      valueListenable: _activeIdx,
                      builder: (context, activeIdx, _) => AnimatedBuilder(
                        animation: _enterCtrl,
                        builder: (context, _) {
                          final progress = reduceMotion
                              ? 1.0
                              : const Cubic(0.23, 1.0, 0.32, 1.0).transform(
                                  _enterCtrl.value,
                                );
                          return CustomPaint(
                            painter: _WalletBarPainter(
                              points: pts,
                              maxPaise: maxPaise,
                              selectedIndex: activeIdx,
                              progress: progress,
                            ),
                            child: const SizedBox.expand(),
                          );
                        },
                      ),
                    ),
                  );
                },
              ),
            ),
          if (pts.isNotEmpty && periodTotal > 0) ...[
            const SizedBox(height: 6),
            Row(
              mainAxisAlignment: MainAxisAlignment.spaceBetween,
              children: [
                Text(
                  pts.first.label,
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
                  pts.last.label,
                  style: const TextStyle(
                    fontSize: 11,
                    color: ShodashaTheme.muted,
                    fontFeatures: [FontFeature.tabularFigures()],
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

class _RangeToggle extends StatelessWidget {
  const _RangeToggle({required this.range, required this.onChanged});

  final WalletChartRange range;
  final ValueChanged<WalletChartRange> onChanged;

  @override
  Widget build(BuildContext context) {
    Widget item(WalletChartRange v, String text) {
      final active = range == v;
      return GestureDetector(
        onTap: () => onChanged(v),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 160),
          curve: const Cubic(0.23, 1.0, 0.32, 1.0),
          constraints: const BoxConstraints(minWidth: 40, minHeight: 32),
          alignment: Alignment.center,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: active ? ShodashaTheme.blue : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
          ),
          child: Text(
            text,
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w600,
              color: active ? Colors.white : ShodashaTheme.muted,
            ),
          ),
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: ShodashaTheme.bg,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ShodashaTheme.border),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          item(WalletChartRange.days7, '7D'),
          item(WalletChartRange.days30, '30D'),
        ],
      ),
    );
  }
}

class _LegendDot extends StatelessWidget {
  const _LegendDot({required this.color, required this.label});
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
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
        ),
        const SizedBox(width: 5),
        Text(
          label,
          style: const TextStyle(fontSize: 11.5, color: ShodashaTheme.muted),
        ),
      ],
    );
  }
}

class _WalletBarPainter extends CustomPainter {
  const _WalletBarPainter({
    required this.points,
    required this.maxPaise,
    required this.selectedIndex,
    required this.progress,
  });

  final List<DailySpendPoint> points;
  final int maxPaise;
  final int? selectedIndex;
  final double progress;

  @override
  void paint(Canvas canvas, Size size) {
    final gridPaint = Paint()
      ..color = ShodashaTheme.ink.withValues(alpha: 0.07)
      ..strokeWidth = 1;
    for (var i = 0; i <= 2; i++) {
      final y = size.height * (i / 2);
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }

    final n = points.length;
    if (n == 0 || maxPaise <= 0) return;
    final slotW = size.width / n;
    final barW = math.max(4.0, math.min(20.0, slotW * 0.56));
    const radius = Radius.circular(4);
    final usableH = size.height - 10;

    if (selectedIndex != null &&
        selectedIndex! >= 0 &&
        selectedIndex! < n) {
      final guideX = selectedIndex! * slotW + slotW / 2;
      final guidePaint = Paint()
        ..color = ShodashaTheme.blue.withValues(alpha: 0.28)
        ..strokeWidth = 1.5;
      canvas.drawLine(
        Offset(guideX, 2),
        Offset(guideX, size.height),
        guidePaint,
      );
    }

    for (var i = 0; i < n; i++) {
      final p = points[i];
      final isSelected = selectedIndex == i;
      final dimmed = selectedIndex != null && !isSelected;
      final alpha = dimmed ? 0.34 : 1.0;

      final cashPaint = Paint()
        ..color = ShodashaTheme.blue.withValues(alpha: alpha);
      final upiPaint = Paint()
        ..color = ShodashaTheme.greenDark.withValues(alpha: alpha);

      final x = i * slotW + (slotW - barW) / 2;
      final cashH = (p.cashPaise / maxPaise) * usableH * progress;
      final upiH = (p.upiPaise / maxPaise) * usableH * progress;

      if (cashH > 0 && upiH > 0) {
        canvas.drawRect(
          Rect.fromLTWH(x, size.height - cashH, barW, cashH),
          cashPaint,
        );
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x, size.height - cashH - upiH, barW, upiH),
            topLeft: radius,
            topRight: radius,
          ),
          upiPaint,
        );
      } else if (cashH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x, size.height - cashH, barW, cashH),
            topLeft: radius,
            topRight: radius,
          ),
          cashPaint,
        );
      } else if (upiH > 0) {
        canvas.drawRRect(
          RRect.fromRectAndCorners(
            Rect.fromLTWH(x, size.height - upiH, barW, upiH),
            topLeft: radius,
            topRight: radius,
          ),
          upiPaint,
        );
      }

      if (isSelected) {
        final topY = (size.height - cashH - upiH - 4).clamp(4.0, size.height - 4);
        canvas.drawCircle(
          Offset(x + barW / 2, topY),
          3.5,
          Paint()..color = ShodashaTheme.blue,
        );
      }
    }
  }

  @override
  bool shouldRepaint(covariant _WalletBarPainter old) =>
      old.points != points ||
      old.maxPaise != maxPaise ||
      old.selectedIndex != selectedIndex ||
      old.progress != progress;
}
