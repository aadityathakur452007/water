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

/// Floating Apple-style frosted liquid-glass bottom navigation bar (74dp capsule)
/// with a translucent liquid-circle active indicator and smooth water-fill icon.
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
              color: ShodashaTheme.blue.withValues(alpha: 0.08),
              blurRadius: 16,
              offset: const Offset(0, 4),
            ),
          ],
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(38),
          child: BackdropFilter(
            filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
            child: Container(
              height: 74,
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: 0.30),
                    Colors.white.withValues(alpha: 0.12),
                    Colors.white.withValues(alpha: 0.20),
                  ],
                  stops: const [0.0, 0.5, 1.0],
                ),
                borderRadius: BorderRadius.circular(38),
                border: Border.all(
                  color: Colors.white.withValues(alpha: 0.90),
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
        : const Duration(milliseconds: 120);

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
              // Apple liquid circle lens behind the active slot (no glint arc).
              Center(
                child: AnimatedOpacity(
                  opacity: widget.selected ? 1.0 : 0.0,
                  duration: widget.duration,
                  curve: widget.curve,
                  child: AnimatedScale(
                    scale: widget.selected ? 1.0 : 0.88,
                    duration: widget.duration,
                    curve: widget.curve,
                    child: Container(
                      width: 60,
                      height: 60,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [
                            Colors.white.withValues(alpha: 0.72),
                            ShodashaTheme.blueTint.withValues(alpha: 0.56),
                          ],
                        ),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.95),
                          width: 1.2,
                        ),
                        boxShadow: [
                          BoxShadow(
                            color: ShodashaTheme.blue.withValues(alpha: 0.14),
                            blurRadius: 12,
                            offset: const Offset(0, 3),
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
                          ? 1.06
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
