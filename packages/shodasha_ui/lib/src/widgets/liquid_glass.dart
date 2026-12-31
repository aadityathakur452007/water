import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'ambient_water_hero.dart';

const LinearGradient kSkyWaterHeaderGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    ShodashaTheme.skyLight,
    ShodashaTheme.skyWash,
    ShodashaTheme.blueTint,
    ShodashaTheme.bg,
  ],
  stops: [0.0, 0.34, 0.72, 1.0],
);

/// Passthrough wrapper retained for backwards compatibility (no glass backdrop capture).
class SkyWaterBackdropRegion extends StatelessWidget {
  const SkyWaterBackdropRegion({
    super.key,
    required this.child,
    this.height = 240,
  });

  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) => child;
}

/// Shared sky-water upper ambient backdrop used inside `Stack`-based screens.
class SkyWaterBackdrop extends StatelessWidget {
  const SkyWaterBackdrop({super.key, this.height = 300});

  final double height;

  @override
  Widget build(BuildContext context) => AmbientWaterCanvas(height: height);
}

typedef EmeraldGlassBackdrop = SkyWaterBackdrop;

/// Passthrough wrapper retained for backwards compatibility (the bottom bar
/// itself owns the pure 0-opacity liquid glass effect).
enum DewEdgeSide { top, bottom }

class DewScrollEdge extends StatelessWidget {
  const DewScrollEdge({
    super.key,
    required this.side,
    required this.extent,
    this.child,
  });

  final DewEdgeSide side;
  final double extent;
  final Widget? child;

  @override
  Widget build(BuildContext context) => child ?? const SizedBox.shrink();
}

/// Dew circular icon bead with specular top gloss rim and soft sky glow.
class LiquidGlassIcon extends StatelessWidget {
  const LiquidGlassIcon({
    super.key,
    required this.icon,
    this.size = 40,
    this.iconSize = 20,
    this.color = ShodashaTheme.blue,
  });

  final IconData icon;
  final double size;
  final double iconSize;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final effectiveColor = isDark && color == ShodashaTheme.blue
        ? ShodashaTheme.blueAccentDark
        : color;
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? [
                  ShodashaTheme.surfaceElevatedDark,
                  ShodashaTheme.surfaceDark,
                  ShodashaTheme.blueTintDark,
                ]
              : [
                  const Color(0xFFFDFDFD),
                  Colors.white.withValues(alpha: 0.96),
                  ShodashaTheme.blueTint.withValues(alpha: 0.90),
                ],
          stops: const [0.0, 0.58, 1.0],
        ),
        border: Border.all(
          color: isDark
              ? ShodashaTheme.borderDark
              : Colors.white.withValues(alpha: 0.96),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: effectiveColor.withValues(alpha: isDark ? 0.24 : 0.16),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
          const BoxShadow(
            color: Color(0x0D0F172A),
            blurRadius: 2,
            offset: Offset(0, 1),
          ),
        ],
      ),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned(
            top: 2,
            left: size * 0.2,
            right: size * 0.2,
            height: size * 0.34,
            child: DecoratedBox(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(999),
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.white.withValues(alpha: isDark ? 0.22 : 0.85),
                    const Color(0x00FFFFFF),
                  ],
                ),
              ),
            ),
          ),
          Icon(icon, size: iconSize, color: effectiveColor),
        ],
      ),
    );
  }
}

/// Unified pinned page header for tab and pushed screens on [SkyWaterBackdrop].
class LiquidGlassPageHeader extends StatelessWidget {
  const LiquidGlassPageHeader({
    super.key,
    required this.title,
    this.subtitle,
    this.showBack = false,
    this.onBack,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final bool showBack;
  final VoidCallback? onBack;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(
        AppGrid.page,
        AppGrid.mid,
        AppGrid.page,
        AppGrid.mid,
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showBack) ...[
            BubbleIconButton(
              icon: Icons.arrow_back_rounded,
              tooltip: 'Back',
              onPressed: onBack ?? () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: AppGrid.x2),
          ],
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Semantics(
                  header: true,
                  child: Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ShodashaType.titleOf(context),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: AppGrid.iconGap),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: ShodashaType.microOf(context),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: AppGrid.x2),
            trailing!,
          ],
        ],
      ),
    );
  }
}

typedef SkyWaterPageHeader = LiquidGlassPageHeader;
typedef VendorPageHeader = LiquidGlassPageHeader;
typedef RiderPageHeader = LiquidGlassPageHeader;

/// Crisp circular icon button used across page headers & controls (no glass).
class BubbleIconButton extends StatefulWidget {
  const BubbleIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = ShodashaTheme.blueDark,
    this.badge,
    this.size = 44,
    this.iconSize = 20,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;
  final int? badge;
  final double size;
  final double iconSize;

  @override
  State<BubbleIconButton> createState() => _BubbleIconButtonState();
}

class _BubbleIconButtonState extends State<BubbleIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final showBadge = widget.badge != null && widget.badge! > 0;
    final target = math.max(ShodashaTheme.minTarget, widget.size);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onPressed != null;

    Widget core = Semantics(
      button: true,
      enabled: enabled,
      label: showBadge ? '${widget.tooltip}, ${widget.badge} new' : widget.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.tooltip,
          child: Listener(
            onPointerDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onPointerUp: enabled ? (_) => setState(() => _pressed = false) : null,
            onPointerCancel: enabled ? (_) => setState(() => _pressed = false) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      widget.onPressed!();
                    }
                  : null,
              child: AnimatedScale(
                scale: _pressed && !reduce ? 0.94 : 1.0,
                duration: reduce ? Duration.zero : AppMotion.press,
                curve: AppMotion.spring,
                child: ConstrainedBox(
                  constraints: BoxConstraints(minWidth: target, minHeight: target),
                  child: Center(
                    child: Container(
                      width: widget.size,
                      height: widget.size,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: ShodashaTheme.surfaceOf(context),
                        border: Border.all(
                          color: ShodashaTheme.borderOf(context),
                        ),
                        boxShadow: ShodashaTheme.subtleCardShadow,
                      ),
                      alignment: Alignment.center,
                      child: Icon(
                        widget.icon,
                        size: widget.iconSize,
                        color: enabled
                            ? (ShodashaTheme.isDark(context) &&
                                      widget.color == ShodashaTheme.blueDark
                                  ? ShodashaTheme.blueAccentDark
                                  : widget.color)
                            : ShodashaTheme.mutedOf(context),
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    if (!showBadge) return core;

    return Stack(
      clipBehavior: Clip.none,
      children: [
        core,
        Positioned(
          top: -2,
          right: -2,
          child: IgnorePointer(
            child: Container(
              constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
              padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
              decoration: BoxDecoration(
                color: ShodashaTheme.solar,
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: Colors.white, width: 1.5),
              ),
              alignment: Alignment.center,
              child: Text(
                '${widget.badge}',
                style: const TextStyle(
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                  color: ShodashaTheme.ink,
                  height: 1.1,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

typedef WaterBubbleIconButton = BubbleIconButton;
typedef EmeraldBubbleIconButton = BubbleIconButton;
typedef SkyBubbleIconButton = BubbleIconButton;

/// Action item inside a shared-surface [BubbleIconGroup].
class BubbleIconAction {
  const BubbleIconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = ShodashaTheme.blueDark,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;
}

/// Groups multiple adjacent icon actions into one clean white Dew capsule
/// (no glass).
class BubbleIconGroup extends StatelessWidget {
  const BubbleIconGroup({
    super.key,
    required this.actions,
  });

  final List<BubbleIconAction> actions;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final borderColor = ShodashaTheme.borderOf(context);
    return Container(
      decoration: BoxDecoration(
        color: ShodashaTheme.surfaceOf(context),
        borderRadius: BorderRadius.circular(999),
        border: Border.all(color: borderColor),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (var i = 0; i < actions.length; i++) ...[
            if (i > 0)
              Container(
                width: 1,
                height: 20,
                color: borderColor,
              ),
            _GroupActionButton(action: actions[i]),
          ],
        ],
      ),
    );
  }
}

class _GroupActionButton extends StatelessWidget {
  const _GroupActionButton({required this.action});

  final BubbleIconAction action;

  @override
  Widget build(BuildContext context) {
    final enabled = action.onPressed != null;
    final activeColor = ShodashaTheme.isDark(context) &&
            action.color == ShodashaTheme.blueDark
        ? ShodashaTheme.blueAccentDark
        : action.color;
    return Semantics(
      button: true,
      enabled: enabled,
      label: action.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: action.tooltip,
          child: InkResponse(
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    action.onPressed!();
                  }
                : null,
            radius: 24,
            child: SizedBox(
              width: ShodashaTheme.minTarget,
              height: ShodashaTheme.minTarget,
              child: Icon(
                action.icon,
                size: 20,
                color: enabled ? activeColor : ShodashaTheme.mutedOf(context),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Luminous layered Dew content card on an 8pt radius (`24dp`) with top highlight rim.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppGrid.x2),
    this.tinted = false,
    this.outerRadius = AppGrid.rCard,
    this.borderRadius,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final bool tinted;
  final double outerRadius;
  final double? borderRadius;

  @override
  Widget build(BuildContext context) {
    final effectiveRadius = borderRadius ?? outerRadius;
    final isDark = ShodashaTheme.isDark(context);
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(effectiveRadius),
        gradient: tinted
            ? LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isDark
                    ? [
                        ShodashaTheme.blueTintDark.withValues(alpha: 0.94),
                        ShodashaTheme.surfaceDark.withValues(alpha: 0.94),
                      ]
                    : const [
                        Color(0xDDF0F9FF),
                        Color(0xEBFFFFFF),
                      ],
              )
            : LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: isDark
                    ? [
                        ShodashaTheme.surfaceElevatedDark.withValues(alpha: 0.94),
                        ShodashaTheme.surfaceDark.withValues(alpha: 0.94),
                      ]
                    : [
                        Colors.white.withValues(alpha: 0.96),
                        Colors.white.withValues(alpha: 0.90),
                      ],
              ),
        border: Border.all(
          color: isDark
              ? ShodashaTheme.borderDark
              : (tinted
                  ? Colors.white.withValues(alpha: 0.92)
                  : const Color(0xCCFFFFFF)),
          width: 1.2,
        ),
        boxShadow: tinted
            ? ShodashaTheme.ambientGlassShadow
            : ShodashaTheme.subtleCardShadow,
      ),
      child: Padding(
        padding: padding,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

/// Shimmer loading block guarded by [MediaQuery.disableAnimationsOf].
class ShimmerSkeleton extends StatefulWidget {
  const ShimmerSkeleton({
    super.key,
    this.height = 76,
    this.width = double.infinity,
    this.radius = ShodashaTheme.radius,
    this.borderRadius,
  });

  final double height;
  final double width;
  final double radius;
  final double? borderRadius;

  @override
  State<ShimmerSkeleton> createState() => _ShimmerSkeletonState();
}

class _ShimmerSkeletonState extends State<ShimmerSkeleton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    );
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final reduce = MediaQuery.disableAnimationsOf(context);
    if (reduce) {
      if (_ctrl.isAnimating) _ctrl.stop();
    } else if (!_ctrl.isAnimating) {
      _ctrl.repeat();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final effectiveRadius = widget.borderRadius ?? widget.radius;
    final isDark = ShodashaTheme.isDark(context);
    final baseColor =
        isDark ? ShodashaTheme.skeletonDark : const Color(0xFFE2E8F0);
    final highlightColor = ShodashaTheme.blueTintOf(context);
    if (reduceMotion) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: highlightColor,
          borderRadius: BorderRadius.circular(effectiveRadius),
        ),
      );
    }
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        return Container(
          width: widget.width,
          height: widget.height,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(effectiveRadius),
            gradient: LinearGradient(
              begin: Alignment(-1.5 + t * 3.0, -0.3),
              end: Alignment(-0.5 + t * 3.0, 0.3),
              colors: [
                baseColor,
                highlightColor,
                baseColor,
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Bottom clearance helper avoiding SafeArea on scrollables.
class BottomPadding extends StatelessWidget {
  const BottomPadding({super.key, this.minimum = 16});

  final double minimum;

  static double of(BuildContext context, {double minimum = 16}) {
    final viewPadding = MediaQuery.viewPaddingOf(context).bottom;
    return viewPadding > minimum ? viewPadding : minimum;
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(height: of(context, minimum: minimum));
  }
}
