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
    this.badgeCount = 0,
  });

  final IconData icon;
  final IconData selectedIcon;
  final String label;
  final int badgeCount;
}

/// Floating crystal-clear Apple glass bottom navigation bar modeled after
/// `user_app_donor`'s water-droplet bubble lens (specular top glint,
/// colorless glass bubble, and smooth bottom-up blue water-fill icon).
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

  static const _flowCurve = AppMotion.easeOut;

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
      padding: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      child: DecoratedBox(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(38),
          boxShadow: [
            BoxShadow(
              color: Colors.black.withValues(alpha: 0.08),
              blurRadius: 24,
              offset: const Offset(0, 8),
            ),
            BoxShadow(
              color: ShodashaTheme.blue.withValues(alpha: 0.07),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(38),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
            child: Container(
              height: 74,
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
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
                borderRadius: BorderRadius.circular(38),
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
              // Crystal-clear glass bubble droplet with top specular glint arc.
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
                        borderRadius: BorderRadius.circular(32),
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            Colors.white.withValues(alpha: 0.44),
                            Colors.white.withValues(alpha: 0.06),
                            Colors.white.withValues(alpha: 0.26),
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
                mainAxisSize: MainAxisSize.min,
                children: [
                  Badge(
                    isLabelVisible: widget.item.badgeCount > 0,
                    backgroundColor: ShodashaTheme.danger,
                    label: Text('${widget.item.badgeCount}'),
                    child: AnimatedScale(
                      scale: widget.selected && !widget.reduceMotion
                          ? 1.08
                          : 1.0,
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
                  ),
                  const SizedBox(height: 2),
                  AnimatedDefaultTextStyle(
                    duration: widget.duration,
                    curve: widget.curve,
                    style: TextStyle(
                      fontSize: 11,
                      height: 1.1,
                      fontWeight:
                          widget.selected ? FontWeight.w700 : FontWeight.w500,
                      letterSpacing: -0.1,
                      color: color,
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
          width: 25,
          height: 25,
          child: Stack(
            alignment: Alignment.center,
            children: [
              Icon(outlineIcon, size: 25, color: iconColor),
              if (t > 0.01)
                Opacity(
                  opacity: t.clamp(0.0, 1.0),
                  child: ClipRect(
                    child: Align(
                      alignment: Alignment.bottomCenter,
                      heightFactor: t.clamp(0.0, 1.0),
                      child: Icon(
                        filledIcon,
                        size: 25,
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
