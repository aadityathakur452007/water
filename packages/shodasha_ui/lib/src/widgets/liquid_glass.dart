import 'dart:math' as math;

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

const LinearGradient kSkyWaterHeaderGradient = LinearGradient(
  begin: Alignment.topCenter,
  end: Alignment.bottomCenter,
  colors: [
    ShodashaTheme.bg,
    ShodashaTheme.bg,
  ],
);

/// Passthrough wrapper retained for backwards compatibility.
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

/// Calm neutral upper backdrop retained so existing `Stack`-based screens keep
/// clean proportions without decorative gradient washes (`unslop` / `dew-taste`).
class SkyWaterBackdrop extends StatelessWidget {
  const SkyWaterBackdrop({super.key, this.height = 240});

  final double height;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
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

/// Dew circular white bead housing a crisp icon (`dew-taste` §4 white bead).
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
    return SizedBox(
      width: size,
      height: size,
      child: DewBeadSurface(
        tone: AppGlassTone.white,
        shape: BoxShape.circle,
        shadowEnabled: false,
        child: Center(
          child: AppIcon(icon, size: iconSize, color: color),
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

/// Crisp circular Paper Ink icon button (`48dp` target, `0.97` press sink).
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

    final Widget core = Semantics(
      button: true,
      enabled: enabled,
      label: showBadge ? '${widget.tooltip}, ${widget.badge} new' : widget.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.tooltip,
          child: Listener(
            onPointerDown: enabled ? (_) => setState(() => _pressed = true) : null,
            onPointerUp: enabled ? (_) => setState(() => _pressed = false) : null,
            onPointerCancel: enabled
                ? (_) => setState(() => _pressed = false)
                : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      widget.onPressed!();
                    }
                  : null,
              child: AnimatedScale(
                scale: _pressed && !reduce ? 0.97 : 1.0,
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
                        color: InkColors.paper,
                        border: Border.all(color: InkColors.ring),
                        boxShadow: InkColors.paperShadow,
                      ),
                      alignment: Alignment.center,
                      child: AppIcon(
                        widget.icon,
                        size: widget.iconSize,
                        color: enabled ? widget.color : ShodashaTheme.muted,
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
            child: AppBadge(count: widget.badge!, tone: AppGlassTone.red),
          ),
        ),
      ],
    );
  }
}

typedef WaterBubbleIconButton = BubbleIconButton;
typedef EmeraldBubbleIconButton = BubbleIconButton;
typedef SkyBubbleIconButton = BubbleIconButton;

/// Action item inside a shared-surface Ink [BubbleIconGroup].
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

/// Groups adjacent icon actions into one Paper Ink bar (`#FDFDFD`, engraved
/// seam, `0.97` press sink, vivid icon hues).
class BubbleIconGroup extends StatelessWidget {
  const BubbleIconGroup({
    super.key,
    required this.actions,
  });

  final List<BubbleIconAction> actions;

  @override
  Widget build(BuildContext context) {
    if (actions.isEmpty) return const SizedBox.shrink();
    return Container(
      decoration: BoxDecoration(
        color: InkColors.paper,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: InkColors.ring),
        boxShadow: InkColors.paperShadow,
      ),
      child: Row(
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
      ),
    );
  }
}

class _GroupActionButton extends StatefulWidget {
  const _GroupActionButton({required this.action});

  final BubbleIconAction action;

  @override
  State<_GroupActionButton> createState() => _GroupActionButtonState();
}

class _GroupActionButtonState extends State<_GroupActionButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final enabled = widget.action.onPressed != null;
    final reduce = MediaQuery.disableAnimationsOf(context);
    return Semantics(
      button: true,
      enabled: enabled,
      label: widget.action.tooltip,
      child: ExcludeSemantics(
        child: Tooltip(
          message: widget.action.tooltip,
          child: Listener(
            onPointerDown: enabled
                ? (_) => setState(() => _pressed = true)
                : null,
            onPointerUp: enabled
                ? (_) => setState(() => _pressed = false)
                : null,
            onPointerCancel: enabled
                ? (_) => setState(() => _pressed = false)
                : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      widget.action.onPressed!();
                    }
                  : null,
              child: AnimatedScale(
                scale: _pressed && !reduce ? 0.97 : 1.0,
                duration: reduce ? Duration.zero : AppMotion.press,
                curve: AppMotion.spring,
                child: SizedBox(
                  width: ShodashaTheme.minTarget,
                  height: ShodashaTheme.minTarget,
                  child: Center(
                    child: AppIcon(
                      widget.action.icon,
                      size: 19,
                      color: enabled ? widget.action.color : ShodashaTheme.muted,
                    ),
                  ),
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
