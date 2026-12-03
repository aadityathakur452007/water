import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

/// Destination descriptor for [LiquidGlassNavBar].
@immutable
class LiquidNavItem {
  const LiquidNavItem({
    required this.icon,
    required this.selectedIcon,
    required this.label,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
}

/// Floating crystal-clear Apple glass bottom navigation bar where the active
/// tab sits inside a pure transparent glass droplet (no blue fill on the
/// bubble itself — only the icon and label carry the water-blue color).
class LiquidGlassNavBar extends StatelessWidget {
  const LiquidGlassNavBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.items,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<LiquidNavItem> items;

  static const _flowCurve = Cubic(0.23, 1.0, 0.32, 1.0);

  void _select(int index) {
    HapticFeedback.selectionClick();
    if (index != selectedIndex) {
      onDestinationSelected(index);
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final duration =
        reduceMotion ? Duration.zero : const Duration(milliseconds: 220);

    return Padding(
      padding: const EdgeInsets.fromLTRB(14, 0, 14, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(36),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.06),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(36),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              height: 68,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.24),
                    Colors.white.withValues(alpha: 0.08),
                    Colors.white.withValues(alpha: 0.16),
                  ],
                  stops: const [0.0, 0.5, 1.0],
                ),
                borderRadius: BorderRadius.circular(36),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.88),
                  width: 1.2,
                ),
              ),
              child: Row(
                children: [
                  for (var i = 0; i < items.length; i++)
                    Expanded(
                      child: _NavSlot(
                        item: items[i],
                        selected: i == selectedIndex,
                        curve: _flowCurve,
                        duration: duration,
                        reduceMotion: reduceMotion,
                        onTap: () => _select(i),
                      ),
                    ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _NavSlot extends StatefulWidget {
  const _NavSlot({
    required this.item,
    required this.selected,
    required this.curve,
    required this.duration,
    required this.reduceMotion,
    required this.onTap,
  });

  final LiquidNavItem item;
  final bool selected;
  final Curve curve;
  final Duration duration;
  final bool reduceMotion;
  final VoidCallback onTap;

  @override
  State<_NavSlot> createState() => _NavSlotState();
}

class _NavSlotState extends State<_NavSlot> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final color = widget.selected ? ShodashaTheme.blue : ShodashaTheme.muted;
    final pressDuration = widget.reduceMotion
        ? Duration.zero
        : const Duration(milliseconds: 140);

    return Semantics(
      button: true,
      selected: widget.selected,
      label: widget.item.label,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => setState(() => _pressed = true),
        onTapCancel: () => setState(() => _pressed = false),
        onTapUp: (_) => setState(() => _pressed = false),
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: _pressed && !widget.reduceMotion ? 0.94 : 1.0,
          duration: pressDuration,
          curve: widget.curve,
          child: Stack(
            alignment: Alignment.center,
            children: [
              // Crystal-clear glass droplet (no opaque blue fill; pure glass
              // specular glint & rim refracting whatever is behind it).
              Positioned.fill(
                child: AnimatedOpacity(
                  opacity: widget.selected ? 1.0 : 0.0,
                  duration: widget.duration,
                  curve: widget.curve,
                  child: AnimatedScale(
                    scale: widget.selected ? 1.0 : 0.90,
                    duration: widget.duration,
                    curve: widget.curve,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        borderRadius: BorderRadius.circular(29),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white.withValues(alpha: 0.42),
                            Colors.white.withValues(alpha: 0.06),
                            Colors.white.withValues(alpha: 0.24),
                          ],
                          stops: const [0.0, 0.5, 1.0],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.92),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 10,
                            offset: const Offset(0, 3),
                          ),
                        ],
                      ),
                      child: Stack(
                        children: [
                          Align(
                            alignment: Alignment.topCenter,
                            child: Container(
                              height: 1.8,
                              margin: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 2.5,
                              ),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(2),
                                gradient: LinearGradient(
                                  colors: [
                                    Colors.white.withValues(alpha: 0.0),
                                    Colors.white.withValues(alpha: 0.98),
                                    Colors.white.withValues(alpha: 0.0),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  AnimatedScale(
                    scale: widget.selected && !widget.reduceMotion ? 1.06 : 1.0,
                    duration: widget.duration,
                    curve: widget.curve,
                    child: _AnimatedWaterFillIcon(
                      outlineIcon: widget.item.icon,
                      filledIcon: widget.item.selectedIcon,
                      selected: widget.selected,
                      duration: widget.duration,
                      curve: widget.curve,
                    ),
                  ),
                  const SizedBox(height: 2),
                  AnimatedDefaultTextStyle(
                    duration: widget.duration,
                    curve: widget.curve,
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight:
                          widget.selected ? FontWeight.w700 : FontWeight.w500,
                      color: color,
                      letterSpacing: -0.1,
                      height: 1.1,
                    ),
                    child: Text(
                      widget.item.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Progressively fills [outlineIcon] with [filledIcon] from bottom to top
/// like water rising inside the icon (`animate` skill `--ease-out`, 220ms).
class _AnimatedWaterFillIcon extends StatelessWidget {
  const _AnimatedWaterFillIcon({
    required this.outlineIcon,
    required this.filledIcon,
    required this.selected,
    required this.duration,
    required this.curve,
  });

  final IconData outlineIcon;
  final IconData filledIcon;
  final bool selected;
  final Duration duration;
  final Curve curve;

  @override
  Widget build(BuildContext context) {
    return TweenAnimationBuilder<double>(
      tween: Tween<double>(end: selected ? 1.0 : 0.0),
      duration: duration,
      curve: curve,
      builder: (context, t, _) {
        final iconColor = Color.lerp(ShodashaTheme.muted, ShodashaTheme.blue, t)!;
        return SizedBox(
          width: 24,
          height: 24,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(outlineIcon, size: 24, color: iconColor),
              if (t > 0.01)
                Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: t.clamp(0.0, 1.0),
                      child: Icon(
                        filledIcon,
                        size: 24,
                        color: ShodashaTheme.blue,
                      ),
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
