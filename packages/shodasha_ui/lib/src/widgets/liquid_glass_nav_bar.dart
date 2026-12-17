import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

/// Destination descriptor for [LiquidGlassNavBar].
@immutable
class LiquidNavItem {
  const LiquidNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badgeCount = 0,
    this.badgeTone = AppGlassTone.red,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badgeCount;
  final AppGlassTone badgeTone;
}

/// Full-width docked `g1455` GPU Liquid Glass bottom navigation bar with
/// **0% tint opacity** ([kPureClearLiquidFinish]), calm Ink label stability
/// (no weight mutation or icon bounce), horizontal finger scrub, and
/// [AppBadge] rolling counts.
class LiquidGlassNavBar extends StatefulWidget {
  const LiquidGlassNavBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<LiquidNavItem> items;

  @override
  State<LiquidGlassNavBar> createState() => _LiquidGlassNavBarState();
}

class _LiquidGlassNavBarState extends State<LiquidGlassNavBar> {
  static const double _barHeight = 64.0;
  static const double _innerPadH = 8.0;

  bool _dragging = false;
  int? _hoverIndex;
  double _rowLeft = 0;
  double _slotWidth = 0;

  int _slotFromLocalX(double dx, bool rtl) {
    if (_slotWidth <= 0 || widget.items.isEmpty) return 0;
    final count = widget.items.length;
    final relX = (dx - _rowLeft).clamp(0.0, _slotWidth * count - 0.001);
    final rawIndex = (relX / _slotWidth).floor().clamp(0, count - 1);
    return rtl ? (count - 1) - rawIndex : rawIndex;
  }

  void _onPointerDown(PointerDownEvent e, bool rtl) {
    if (widget.items.isEmpty) return;
    _dragging = true;
    final target = _slotFromLocalX(e.localPosition.dx, rtl);
    setState(() => _hoverIndex = target);
  }

  void _onPointerMove(PointerMoveEvent e, bool rtl) {
    if (!_dragging || widget.items.isEmpty) return;
    final target = _slotFromLocalX(e.localPosition.dx, rtl);
    if (_hoverIndex != target) {
      HapticFeedback.selectionClick();
      setState(() => _hoverIndex = target);
    }
  }

  void _onPointerUp(PointerUpEvent e, bool rtl) {
    if (!_dragging || widget.items.isEmpty) return;
    _dragging = false;
    final target = _slotFromLocalX(e.localPosition.dx, rtl);
    setState(() => _hoverIndex = null);
    _commit(target);
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (!_dragging) return;
    _dragging = false;
    setState(() => _hoverIndex = null);
  }

  void _commit(int index) {
    HapticFeedback.selectionClick();
    if (index != widget.selectedIndex) {
      widget.onDestinationSelected(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.items.isEmpty) return const SizedBox.shrink();

    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final rtl = Directionality.maybeOf(context) == TextDirection.rtl;
    final activeIdx = (_hoverIndex ?? widget.selectedIndex)
        .clamp(0, widget.items.length - 1);
    final bottomInset = MediaQuery.viewPaddingOf(context).bottom;
    final totalHeight = _barHeight + bottomInset;

    return RepaintBoundary(
      child: SelectionContainer.disabled(
        child: LayoutBuilder(
          builder: (context, constraints) {
            final barWidth = constraints.maxWidth.isFinite
                ? constraints.maxWidth
                : MediaQuery.sizeOf(context).width;
            final contentWidth = math.min(barWidth, kMaxContentWidth);
            final innerWidth = math.max(0.0, contentWidth - _innerPadH * 2);
            final count = widget.items.length;
            _slotWidth = innerWidth / count;
            _rowLeft = (barWidth - innerWidth) / 2;

            return SizedBox(
              width: barWidth,
              height: totalHeight,
              child: Stack(
                children: [
                  const Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: [0.0, 0.42, 1.0],
                            colors: [
                              Color(0x00F8FAFC),
                              Color(0xD9F8FAFC),
                              Color(0xF5F8FAFC),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                  Positioned.fill(
                    child: Listener(
                      behavior: HitTestBehavior.opaque,
                      onPointerDown: (e) => _onPointerDown(e, rtl),
                      onPointerMove: (e) => _onPointerMove(e, rtl),
                      onPointerUp: (e) => _onPointerUp(e, rtl),
                      onPointerCancel: _onPointerCancel,
                      child: GlassSurface(
                        borderRadius: BorderRadius.zero,
                        labelled: false,
                        finish: kPureClearLiquidFinish,
                        ripple: reduceMotion ? null : kShodashaWaterRipple,
                        child: Padding(
                          padding: EdgeInsets.only(bottom: bottomInset),
                          child: Center(
                            child: ConstrainedBox(
                              constraints: const BoxConstraints(
                                maxWidth: kMaxContentWidth,
                              ),
                              child: Padding(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: _innerPadH,
                                ),
                                child: Row(
                                  children: [
                                    for (var i = 0; i < count; i++)
                                      Expanded(
                                        child: _NavSlotContent(
                                          item: widget.items[i],
                                          selected: i == widget.selectedIndex,
                                          highlighted: i == activeIdx,
                                          reduceMotion: reduceMotion,
                                          onSemanticsTap: () => _commit(i),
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
                ],
              ),
            );
          },
        ),
      ),
    );
  }
}

class _NavSlotContent extends StatelessWidget {
  const _NavSlotContent({
    required this.item,
    required this.selected,
    required this.highlighted,
    required this.reduceMotion,
    required this.onSemanticsTap,
  });

  final LiquidNavItem item;
  final bool selected;
  final bool highlighted;
  final bool reduceMotion;
  final VoidCallback onSemanticsTap;

  @override
  Widget build(BuildContext context) {
    final duration = reduceMotion ? Duration.zero : AppMotion.normal;
    final labelColor =
        highlighted ? ShodashaTheme.blueDark : ShodashaTheme.inkSecondary;

    return Semantics(
      button: true,
      selected: selected,
      label: item.badgeCount > 0
          ? '${item.label}, ${item.badgeCount} new'
          : item.label,
      onTap: onSemanticsTap,
      child: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          mainAxisSize: MainAxisSize.min,
          children: [
            _NavBadge(
              count: item.badgeCount,
              tone: item.badgeTone,
              child: _AnimatedWaterFillIcon(
                outlineIcon: item.icon,
                filledIcon: item.selectedIcon,
                active: highlighted,
                duration: duration,
              ),
            ),
            const SizedBox(height: 3),
            MediaQuery.withClampedTextScaling(
              maxScaleFactor: 1.15,
              child: AnimatedDefaultTextStyle(
                duration: duration,
                curve: AppMotion.spring,
                style: TextStyle(
                  fontSize: 11.5,
                  height: 1.15,
                  fontWeight: FontWeight.w600,
                  color: labelColor,
                ),
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    item.label,
                    maxLines: 1,
                  ),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _NavBadge extends StatelessWidget {
  const _NavBadge({
    required this.count,
    required this.tone,
    required this.child,
  });

  final int count;
  final AppGlassTone tone;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    if (count <= 0) return child;
    return Stack(
      clipBehavior: Clip.none,
      children: [
        child,
        Positioned(
          top: -4,
          right: -10,
          child: IgnorePointer(
            child: AppBadge(count: count, tone: tone),
          ),
        ),
      ],
    );
  }
}

class _AnimatedWaterFillIcon extends StatelessWidget {
  const _AnimatedWaterFillIcon({
    required this.outlineIcon,
    required this.filledIcon,
    required this.active,
    required this.duration,
  });

  final IconData outlineIcon;
  final IconData filledIcon;
  final bool active;
  final Duration duration;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: active ? 1.0 : 0.0),
      duration: duration,
      curve: AppMotion.spring,
      builder: (context, t, _) {
        final progress = t.clamp(0.0, 1.0);
        final iconColor = Color.lerp(
          ShodashaTheme.inkSecondary,
          ShodashaTheme.blue,
          progress,
        )!;
        return SizedBox(
          width: 24,
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(outlineIcon, size: 22, color: iconColor),
              if (progress > 0.02)
                ClipRect(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    heightFactor: progress,
                    child: Icon(
                      filledIcon,
                      size: 22,
                      color: ShodashaTheme.blue.withValues(alpha: progress),
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
