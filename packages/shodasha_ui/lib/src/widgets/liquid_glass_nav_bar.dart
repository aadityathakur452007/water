import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'glass_host.dart';

/// Destination descriptor for [LiquidGlassNavBar].
@immutable
class LiquidNavItem {
  const LiquidNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badgeCount;
}

/// Full-width docked `g1455` GPU Liquid Glass bottom navigation bar with
/// **0% tint opacity** ([kPureClearLiquidFinish]), no inner selection pill,
/// viscous liquid touch-wave ripple ([kShodashaWaterRipple]), horizontal finger
/// scrub, and pure spring-eased icon/label water-fill motion.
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
    final scaffoldBg = ShodashaTheme.bgOf(context);
    final textScale = MediaQuery.textScalerOf(context).scale(1.0);
    final barHeight = textScale > 1.35 ? 72.0 : _barHeight;
    final totalHeight = barHeight + bottomInset;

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
                  Positioned.fill(
                    child: IgnorePointer(
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            stops: const [0.0, 0.42, 1.0],
                            colors: [
                              scaffoldBg.withValues(alpha: 0.0),
                              scaffoldBg.withValues(alpha: 0.85),
                              scaffoldBg.withValues(alpha: 0.96),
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
    final labelColor = highlighted
        ? ShodashaTheme.blueAccentOf(context)
        : ShodashaTheme.inkSecondaryOf(context);

    return Semantics(
      button: true,
      selected: selected,
      label: item.badgeCount > 0
          ? '${item.label}, ${item.badgeCount} new'
          : item.label,
      onTap: onSemanticsTap,
      child: Center(
        child: AnimatedSlide(
          offset: highlighted && !reduceMotion
              ? const Offset(0, -0.05)
              : Offset.zero,
          duration: duration,
          curve: AppMotion.spring,
          child: Column(
            mainAxisAlignment: MainAxisAlignment.center,
            mainAxisSize: MainAxisSize.min,
            children: [
              _NavBadge(
                count: item.badgeCount,
                child: AnimatedScale(
                  scale: highlighted && !reduceMotion ? 1.12 : 1.0,
                  duration: duration,
                  curve: AppMotion.spring,
                  child: _AnimatedWaterFillIcon(
                    outlineIcon: item.icon,
                    filledIcon: item.selectedIcon,
                    active: highlighted,
                    duration: duration,
                  ),
                ),
              ),
              const SizedBox(height: 3),
              Flexible(
                child: FittedBox(
                  fit: BoxFit.scaleDown,
                  child: AnimatedDefaultTextStyle(
                    duration: duration,
                    curve: AppMotion.spring,
                    style: TextStyle(
                      fontSize: 11.5,
                      height: 1.1,
                      fontWeight: highlighted
                          ? FontWeight.w700
                          : FontWeight.w600,
                      letterSpacing: -0.1,
                      color: labelColor,
                    ),
                    child: Text(
                      item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _NavBadge extends StatelessWidget {
  const _NavBadge({required this.count, required this.child});

  final int count;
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
          right: -9,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 16, minHeight: 16),
              padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 1),
              decoration: BoxDecoration(
                color: ShodashaTheme.danger,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Colors.white, width: 1.2),
              ),
              alignment: Alignment.center,
              child: Text(
                count > 99 ? '99+' : '$count',
                style: const TextStyle(
                  fontSize: 9.5,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                  height: 1.05,
                ),
              ),
            ),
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
        final activeColor = ShodashaTheme.blueAccentOf(context);
        final iconColor = Color.lerp(
          ShodashaTheme.inkSecondaryOf(context),
          activeColor,
          progress,
        )!;
        return SizedBox(
          width: 24,
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(outlineIcon, size: 24, color: iconColor),
              if (progress > 0.02)
                ClipRect(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    heightFactor: progress,
                    child: Icon(
                      filledIcon,
                      size: 24,
                      color: activeColor.withValues(alpha: progress),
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
