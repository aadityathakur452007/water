import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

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

/// Static sky-water background painter declared to `GlassHost` so static
/// screens cost zero backdrop captures.
class SkyWaterProxyPainter extends GlassProxyPainter {
  const SkyWaterProxyPainter({this.height = 240});

  final double height;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = ShodashaTheme.bg,
    );
    final bandHeight = math.min(size.height, height + 64);
    final rect = Rect.fromLTWH(0, 0, size.width, bandHeight);
    canvas.drawRect(
      rect,
      Paint()..shader = kSkyWaterHeaderGradient.createShader(rect),
    );
  }

  @override
  bool shouldRepaint(SkyWaterProxyPainter oldDelegate) =>
      oldDelegate.height != height;
}

/// Declares the static Sky-Water backdrop gradient for static screens
/// so glass surfaces sample the cached texture without GPU captures.
class SkyWaterBackdropRegion extends StatelessWidget {
  const SkyWaterBackdropRegion({
    super.key,
    required this.child,
    this.height = 240,
  });

  final Widget child;
  final double height;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return GlassBackdrop.painter(
      SkyWaterProxyPainter(height: height + topPad),
      child: child,
    );
  }
}

/// Shared sky-water upper gradient backdrop used inside `Stack`-based screens
/// across all Shodasha apps.
class SkyWaterBackdrop extends StatelessWidget {
  const SkyWaterBackdrop({super.key, this.height = 240});

  final double height;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: height + topPad,
      child: const IgnorePointer(
        child: DecoratedBox(
          decoration: BoxDecoration(gradient: kSkyWaterHeaderGradient),
        ),
      ),
    );
  }
}

typedef EmeraldGlassBackdrop = SkyWaterBackdrop;

/// Reusable Sky-Water gradient backdrop wrapper for `Scaffold` bodies across
/// all Shodasha apps: paints [SkyWaterBackdrop] seamlessly from the top edge
/// behind [child] on [ShodashaTheme.bg].
class SkyWaterScaffoldBody extends StatelessWidget {
  const SkyWaterScaffoldBody({
    super.key,
    required this.child,
    this.backdropHeight = 240,
    this.safeAreaTop = true,
  });

  final Widget child;
  final double backdropHeight;
  final bool safeAreaTop;

  @override
  Widget build(BuildContext context) {
    final content = safeAreaTop
        ? SafeArea(bottom: false, child: child)
        : child;
    return ColoredBox(
      color: ShodashaTheme.bg,
      child: Stack(
        children: [
          SkyWaterBackdrop(height: backdropHeight),
          Positioned.fill(child: content),
        ],
      ),
    );
  }
}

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

/// Dew circular liquid-glass bead housing a crisp Lucide icon (with Sky-Water
/// blue gradient when using brand blue).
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
    final useBlueGradient = isShodashaBrandBlue(color);
    return SizedBox(
      width: size,
      height: size,
      child: DewBeadSurface(
        tone: AppGlassTone.white,
        shape: BoxShape.circle,
        shadowEnabled: false,
        child: GlassSurface(
          borderRadius: kGlassCapsule,
          labelled: false,
          finish: kPureClearLiquidFinish,
          child: Center(
            child: AppIcon(
              icon,
              size: iconSize,
              color: color,
              gradient: useBlueGradient ? ShodashaTheme.blueIconGradient : null,
            ),
          ),
        ),
      ),
    );
  }
}

/// Unified pinned page header for tab and pushed screens.
/// Wraps gracefully up to 2 lines at `1.35x` text scale.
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
      padding: const EdgeInsets.fromLTRB(24, 16, 24, 14),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showBack) ...[
            BubbleIconButton(
              icon: AppIcons.back,
              tooltip: 'Back',
              onPressed: onBack ?? () => Navigator.of(context).pop(),
            ),
            const SizedBox(width: 14),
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
                    style: const TextStyle(
                      fontSize: 24,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.4,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 13.5,
                      height: 1.3,
                      fontWeight: FontWeight.w500,
                      color: ShodashaTheme.muted,
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (trailing != null) ...[
            const SizedBox(width: 12),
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

/// Crisp circular Liquid Glass Lucide icon button (`48dp` target, blue gradient,
/// `GlassRipple` repel, `0.94` press sink, and `1.06` hover lift).
class BubbleIconButton extends StatelessWidget {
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
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showBadge = badge != null && badge! > 0;
    final target = math.max(ShodashaTheme.minTarget, size);
    final enabled = onPressed != null;
    final useBlueGradient = enabled && isShodashaBrandBlue(color);

    final Widget core = Semantics(
      button: true,
      enabled: enabled,
      label: showBadge ? '$tooltip, $badge new' : tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: tooltip,
          child: AppPressWrap(
            enabled: enabled,
            scale: 0.94,
            hoverScale: 1.06,
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onPressed!();
                  }
                : null,
            stateBuilder: (context, pressed, hovered) {
              final iconChild = Center(
                child: AppIcon(
                  icon,
                  size: iconSize,
                  color: enabled ? color : ShodashaTheme.muted,
                  gradient:
                      useBlueGradient ? ShodashaTheme.blueIconGradient : null,
                ),
              );
              return ConstrainedBox(
                constraints: BoxConstraints(minWidth: target, minHeight: target),
                child: Center(
                  child: SizedBox(
                    width: size,
                    height: size,
                    child: DewBeadSurface(
                      tone: AppGlassTone.white,
                      shape: BoxShape.circle,
                      pressed: pressed,
                      hovered: hovered,
                      enabled: enabled,
                      child: enabled
                          ? GlassSurface(
                              borderRadius: kGlassCapsule,
                              labelled: false,
                              finish: kPureClearLiquidFinish,
                              ripple:
                                  reduceMotion ? null : kShodashaButtonRipple,
                              child: iconChild,
                            )
                          : iconChild,
                    ),
                  ),
                ),
              );
            },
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
            child: AppBadge(count: badge!, tone: AppGlassTone.red),
          ),
        ),
      ],
    );
  }
}

typedef WaterBubbleIconButton = BubbleIconButton;
typedef EmeraldBubbleIconButton = BubbleIconButton;
typedef SkyBubbleIconButton = BubbleIconButton;

/// Action item inside a shared-surface Liquid Glass [BubbleIconGroup].
class BubbleIconAction {
  const BubbleIconAction({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = InkHues.blue,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final Color color;
}

/// Groups adjacent icon actions into one Liquid Glass bar (`GlassSurface` +
/// [kShodashaButtonRipple] repel, engraved seam, `0.93` press sink, `1.06`
/// hover lift, and blue gradient on brand-blue Lucide icons).
class BubbleIconGroup extends StatelessWidget {
  const BubbleIconGroup({
    super.key,
    required this.actions,
  });

  final List<BubbleIconAction> actions;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final anyEnabled = actions.any((a) => a.onPressed != null);
    final radius = BorderRadius.circular(14);

    final row = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < actions.length; i++) ...[
          if (i > 0)
            Container(
              width: 1,
              height: 20,
              color: InkColors.seam,
            ),
          _GroupActionButton(action: actions[i]),
        ],
      ],
    );

    return DewBeadSurface(
      tone: AppGlassTone.white,
      borderRadius: radius,
      child: anyEnabled
          ? GlassSurface(
              borderRadius: radius,
              labelled: false,
              finish: kPureClearLiquidFinish,
              ripple: reduceMotion ? null : kShodashaButtonRipple,
              child: row,
            )
          : row,
    );
  }
}

class _GroupActionButton extends StatelessWidget {
  const _GroupActionButton({required this.action});

  final BubbleIconAction action;

  @override
  Widget build(BuildContext context) {
    final enabled = action.onPressed != null;
    final useBlueGradient = enabled && isShodashaBrandBlue(action.color);
    return Semantics(
      button: true,
      enabled: enabled,
      label: action.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: action.tooltip,
          child: AppPressWrap(
            enabled: enabled,
            scale: 0.93,
            hoverScale: 1.06,
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    action.onPressed!();
                  }
                : null,
            builder: (context, pressed) => SizedBox(
              width: ShodashaTheme.minTarget,
              height: ShodashaTheme.minTarget,
              child: Center(
                child: AppIcon(
                  action.icon,
                  size: 19,
                  color: enabled ? action.color : ShodashaTheme.muted,
                  gradient:
                      useBlueGradient ? ShodashaTheme.blueIconGradient : null,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Calm Dew content card (`#FFFFFF` matte surface, hairline border, soft depth).
/// `tinted` is retained as a no-op/subtle-border compatibility param so screens
/// never render decorative gradient washes over card content.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.tinted = false,
    this.outerRadius = 20,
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
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(effectiveRadius),
        color: ShodashaTheme.surface,
        border: Border.all(
          color: ShodashaTheme.border,
          width: 1,
        ),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Padding(
        padding: padding,
        child: Material(type: MaterialType.transparency, child: child),
      ),
    );
  }
}

/// Neutral shimmer loading block guarded by [MediaQuery.disableAnimationsOf].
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
    if (reduceMotion) {
      return Container(
        width: widget.width,
        height: widget.height,
        decoration: BoxDecoration(
          color: ShodashaTheme.skeleton,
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
              colors: const [
                ShodashaTheme.skeleton,
                ShodashaTheme.skeletonHighlight,
                ShodashaTheme.skeleton,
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
