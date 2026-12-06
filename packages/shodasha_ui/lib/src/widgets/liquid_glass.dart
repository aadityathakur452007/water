import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../theme/shodasha_theme.dart';

/// Shared sky-water upper backdrop used across tabs and pushed screens.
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
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [
                ShodashaTheme.skyLight,
                ShodashaTheme.skyWash,
                ShodashaTheme.blueTint,
                ShodashaTheme.bg,
              ],
              stops: [0.0, 0.34, 0.72, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}

typedef EmeraldGlassBackdrop = SkyWaterBackdrop;

/// Liquid-glass icon container with specular white rim and soft sky-blue glow.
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
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(size * 0.32),
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Colors.white.withValues(alpha: 0.94),
            ShodashaTheme.blueTint.withValues(alpha: 0.88),
          ],
        ),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.96),
          width: 1.2,
        ),
        boxShadow: [
          BoxShadow(
            color: color.withValues(alpha: 0.14),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      alignment: Alignment.center,
      child: Icon(icon, size: iconSize, color: color),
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
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.center,
        children: [
          if (showBack) ...[
            BubbleIconButton(
              icon: Icons.arrow_back_rounded,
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
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 26,
                      height: 1.2,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                      color: ShodashaTheme.ink,
                    ),
                  ),
                ),
                if (subtitle != null && subtitle!.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    subtitle!,
                    maxLines: 1,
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

/// Frosted sky-water glass icon button used across page headers.
class BubbleIconButton extends StatefulWidget {
  const BubbleIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.color = ShodashaTheme.blueDark,
    this.badge,
    this.size = 40,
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

typedef WaterBubbleIconButton = BubbleIconButton;
typedef EmeraldBubbleIconButton = BubbleIconButton;
typedef SkyBubbleIconButton = BubbleIconButton;

class _BubbleIconButtonState extends State<BubbleIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showBadge = widget.badge != null && widget.badge! > 0;
    return Tooltip(
      message: widget.tooltip,
      child: Semantics(
        button: true,
        label: showBadge
            ? '${widget.tooltip}, ${widget.badge} new'
            : widget.tooltip,
        child: Listener(
          onPointerDown: (_) => setState(() => _pressed = true),
          onPointerUp: (_) => setState(() => _pressed = false),
          onPointerCancel: (_) => setState(() => _pressed = false),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onPressed == null
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    widget.onPressed!();
                  },
            child: AnimatedScale(
              scale: _pressed && !reduceMotion ? 0.92 : 1.0,
              duration: reduceMotion
                  ? Duration.zero
                  : const Duration(milliseconds: 120),
              curve: AppMotion.easeOut,
              child: SizedBox(
                width: 48,
                height: 48,
                child: Stack(
                  alignment: Alignment.center,
                  clipBehavior: Clip.none,
                  children: [
                    ClipOval(
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 16, sigmaY: 16),
                        child: Container(
                          width: widget.size,
                          height: widget.size,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [
                                Colors.white.withValues(alpha: 0.72),
                                ShodashaTheme.skyWash.withValues(alpha: 0.45),
                              ],
                            ),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.92),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: widget.color.withValues(alpha: 0.14),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Icon(
                            widget.icon,
                            size: widget.iconSize,
                            color: widget.color,
                          ),
                        ),
                      ),
                    ),
                    if (showBadge)
                      Positioned(
                        top: 2,
                        right: 2,
                        child: IgnorePointer(
                          child: Container(
                            constraints: const BoxConstraints(minWidth: 18),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 5,
                              vertical: 2,
                            ),
                            decoration: const BoxDecoration(
                              color: ShodashaTheme.solar,
                              borderRadius:
                                  BorderRadius.all(Radius.circular(9)),
                            ),
                            child: Text(
                              widget.badge! > 99 ? '99+' : '${widget.badge}',
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                fontSize: 11,
                                height: 1.1,
                                fontWeight: FontWeight.w800,
                                color: ShodashaTheme.ink,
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
        ),
      ),
    );
  }
}

/// Frosted Double-Bezel card container for hero summaries and key panels.
class LiquidGlassCard extends StatelessWidget {
  const LiquidGlassCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(18),
    this.tinted = false,
    this.outerRadius = 22,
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
    return Container(
      padding: const EdgeInsets.all(4),
      decoration: BoxDecoration(
        color: tinted
            ? ShodashaTheme.blueTint.withValues(alpha: 0.7)
            : Colors.white.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(effectiveRadius),
        border: Border.all(
          color: tinted
              ? ShodashaTheme.blue.withValues(alpha: 0.20)
              : ShodashaTheme.border,
          width: 1,
        ),
        boxShadow: ShodashaTheme.subtleCardShadow,
      ),
      child: Container(
        padding: padding,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(effectiveRadius - 4),
          gradient: tinted
              ? const LinearGradient(
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                  colors: [ShodashaTheme.blueTint, ShodashaTheme.surface],
                )
              : null,
          color: tinted ? null : ShodashaTheme.surface,
          border: Border.all(
            color: Colors.white.withValues(alpha: 0.9),
            width: 1,
          ),
        ),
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
    )..repeat();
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
          color: ShodashaTheme.blueTint,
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
                Color(0xFFE2E8F0),
                ShodashaTheme.blueTint,
                Color(0xFFE2E8F0),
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
