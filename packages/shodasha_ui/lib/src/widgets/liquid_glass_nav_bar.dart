import 'dart:math' as math;

import 'package:flutter/physics.dart';
import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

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

/// Floating `g1455` GPU Liquid Glass bottom navigation bar with a true circular
/// crystal-clear droplet lens (`1.17x` optical zoom), horizontal drag scrub,
/// `DropMotion` stretch-and-squash, and crisp `#0284C7` outline-to-filled icons.
/// Stays expanded at all times so 1-tap navigation is effortless.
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

class _LiquidGlassNavBarState extends State<LiquidGlassNavBar>
    with TickerProviderStateMixin {
  static const double _barHeight = 74.0;
  static const double _innerPadH = 6.0;
  static const double _innerPadV = 6.0;
  static const SpringDescription _slideSpring =
      SpringDescription(mass: 1, stiffness: 420, damping: 34);

  late final AnimationController _pos = AnimationController.unbounded(
    vsync: this,
    value: widget.selectedIndex.toDouble(),
  );
  late final AnimationController _lift = AnimationController(
    vsync: this,
    duration: AppMotion.press,
    reverseDuration: AppMotion.fast,
  );
  late final GlassDropStretchDriver _stretch = GlassDropStretchDriver(
    vsync: this,
    position: () => _pos.value,
  );

  bool _dragging = false;
  int? _hoverIndex;
  double _slotWidth = 0;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    _stretch.motion = GlassDropMotion.resolve(
      context,
      reduce ? GlassDropMotion.none : null,
    );
  }

  @override
  void didUpdateWidget(LiquidGlassNavBar oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.items.isEmpty) return;
    final clamped = widget.selectedIndex.clamp(0, widget.items.length - 1);
    if (!_dragging && oldWidget.selectedIndex != widget.selectedIndex) {
      _animateTo(clamped.toDouble(), 0);
    }
  }

  @override
  void dispose() {
    _stretch.dispose();
    _lift.dispose();
    _pos.dispose();
    super.dispose();
  }

  void _animateTo(double target, double velocitySlotsPerSec) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      _pos.value = target;
      return;
    }
    _stretch.wake();
    _pos.animateWith(
      SpringSimulation(_slideSpring, _pos.value, target, velocitySlotsPerSec),
    );
  }

  double _posFromLocalX(double dx, bool rtl) {
    if (_slotWidth <= 0 || widget.items.isEmpty) return 0;
    final count = widget.items.length;
    final innerX = (dx - _innerPadH).clamp(0.0, _slotWidth * count);
    final raw = (innerX / _slotWidth) - 0.5;
    final norm = raw.clamp(0.0, (count - 1).toDouble());
    return rtl ? (count - 1) - norm : norm;
  }

  int _nearestSlot(double pos) {
    if (widget.items.isEmpty) return 0;
    return pos.round().clamp(0, widget.items.length - 1);
  }

  void _onPointerDown(PointerDownEvent e, bool rtl) {
    if (widget.items.isEmpty) return;
    _dragging = true;
    final p = _posFromLocalX(e.localPosition.dx, rtl);
    final nearest = _nearestSlot(p);
    setState(() => _hoverIndex = nearest);
    if (!MediaQuery.disableAnimationsOf(context)) {
      _lift.forward();
    }
  }

  void _onPointerMove(PointerMoveEvent e, bool rtl) {
    if (!_dragging || widget.items.isEmpty) return;
    final p = _posFromLocalX(e.localPosition.dx, rtl);
    _stretch.wake();
    _pos.value = p;
    final nearest = _nearestSlot(p);
    if (_hoverIndex != nearest) {
      HapticFeedback.selectionClick();
      setState(() => _hoverIndex = nearest);
    }
  }

  void _onPointerUp(PointerUpEvent e, bool rtl) {
    if (!_dragging || widget.items.isEmpty) return;
    _dragging = false;
    final p = _posFromLocalX(e.localPosition.dx, rtl);
    final target = _nearestSlot(p);
    setState(() => _hoverIndex = null);
    _lift.reverse();
    _animateTo(target.toDouble(), 0);
    _commit(target);
  }

  void _onPointerCancel(PointerCancelEvent e) {
    if (!_dragging) return;
    _dragging = false;
    setState(() => _hoverIndex = null);
    _lift.reverse();
    _animateTo(widget.selectedIndex.toDouble(), 0);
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

    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: RepaintBoundary(
        child: SelectionContainer.disabled(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final barWidth = constraints.maxWidth;
              final innerWidth = math.max(0.0, barWidth - _innerPadH * 2);
              final count = widget.items.length;
              final slotWidth = innerWidth / count;
              _slotWidth = slotWidth;

              final innerHeight = _barHeight - _innerPadV * 2;
              final circleDiameter =
                  math.max(44.0, math.min(slotWidth - 6, innerHeight));

              return SizedBox(
                width: barWidth,
                height: _barHeight,
                child: Listener(
                  behavior: HitTestBehavior.opaque,
                  onPointerDown: (e) => _onPointerDown(e, rtl),
                  onPointerMove: (e) => _onPointerMove(e, rtl),
                  onPointerUp: (e) => _onPointerUp(e, rtl),
                  onPointerCancel: _onPointerCancel,
                  child: GlassBar(
                    borderRadius: BorderRadius.circular(38),
                    padding: const EdgeInsets.symmetric(
                      horizontal: _innerPadH,
                      vertical: _innerPadV,
                    ),
                    finish: GlassFinish.regularLight,
                    child: RepaintBoundary(
                      child: Stack(
                        clipBehavior: Clip.none,
                        alignment: Alignment.center,
                        children: [
                          // Crisp icon + label slots drawn cleanly underneath the clear drop lens.
                          Row(
                            children: [
                              for (var i = 0; i < count; i++)
                                Expanded(
                                  child: _NavSlotContent(
                                    item: widget.items[i],
                                    selected: i == widget.selectedIndex,
                                    highlighted: i == activeIdx,
                                    reduceMotion: reduceMotion,
                                    onSemanticsTap: () {
                                      _animateTo(i.toDouble(), 0);
                                      _commit(i);
                                    },
                                  ),
                                ),
                            ],
                          ),
                          // Circular crystal-clear liquid glass droplet lens with 1.17x optical zoom.
                          Positioned.fill(
                            child: IgnorePointer(
                              child: GlassTravel(
                                child: RepaintBoundary(
                                  child: AnimatedBuilder(
                                    animation:
                                        Listenable.merge([_pos, _lift, _stretch]),
                                    builder: (context, _) {
                                      final visualIndex = rtl
                                          ? (count - 1) - _pos.value
                                          : _pos.value;
                                      final centerX =
                                          (visualIndex + 0.5) * slotWidth;
                                      final liftScale =
                                          1.0 + (_lift.value * 0.08);
                                      final baseSize = Size.square(
                                        circleDiameter * liftScale,
                                      );
                                      final stretched = reduceMotion
                                          ? baseSize
                                          : GlassDropStretch.apply(
                                              baseSize,
                                              _stretch.value,
                                            );
                                      final left = centerX - stretched.width / 2;
                                      final top =
                                          (innerHeight - stretched.height) / 2;

                                      return Stack(
                                        clipBehavior: Clip.none,
                                        children: [
                                          Positioned(
                                            left: left,
                                            top: top,
                                            width: stretched.width,
                                            height: stretched.height,
                                            child: GlassSurface(
                                              borderRadius: kGlassCapsule,
                                              labelled: false,
                                              finish: GlassFinish.clear.copyWith(
                                                optics: kGlassDropOptics.copyWith(
                                                  zoom: kGlassTabDropZoom,
                                                ),
                                              ),
                                              child: const SizedBox.expand(),
                                            ),
                                          ),
                                        ],
                                      );
                                    },
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              );
            },
          ),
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
            GlassBadge(
              count: item.badgeCount,
              isVisible: item.badgeCount > 0,
              color: ShodashaTheme.danger,
              child: AnimatedScale(
                scale: highlighted && !reduceMotion ? 1.07 : 1.0,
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
            const SizedBox(height: 2),
            AnimatedDefaultTextStyle(
              duration: duration,
              curve: AppMotion.spring,
              style: TextStyle(
                fontSize: 11.2,
                height: 1.1,
                fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600,
                letterSpacing: -0.1,
                color: labelColor,
              ),
              child: Text(
                item.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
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
              Icon(outlineIcon, size: 24, color: iconColor),
              if (progress > 0.02)
                ClipRect(
                  child: Align(
                    alignment: Alignment.bottomCenter,
                    heightFactor: progress,
                    child: Icon(
                      filledIcon,
                      size: 24,
                      color: ShodashaTheme.blue,
                      shadows: const [
                        Shadow(
                          color: Color(0x40075985),
                          offset: Offset(0, 1),
                          blurRadius: 1.5,
                        ),
                      ],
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
