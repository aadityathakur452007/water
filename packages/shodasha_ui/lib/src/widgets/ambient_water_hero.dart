import 'dart:ui' show ImageFilter;

import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Full-bleed edge-to-edge sunlit crystal-water backdrop that bleeds cleanly
/// behind the status bar and feathers into [ShodashaTheme.bg], creating the
/// ambient depth behind layered glass surfaces.
class AmbientWaterCanvas extends StatelessWidget {
  const AmbientWaterCanvas({
    super.key,
    this.height = 340,
    this.showArtwork = true,
  });

  final double height;
  final bool showArtwork;

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.paddingOf(context).top;
    final totalHeight = height + topPad;
    final isDark = ShodashaTheme.isDark(context);
    final scaffoldBg = ShodashaTheme.bgOf(context);

    return Positioned(
      top: 0,
      left: 0,
      right: 0,
      height: totalHeight,
      child: IgnorePointer(
        child: Stack(
          fit: StackFit.expand,
          children: [
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: isDark
                      ? [
                          const Color(0xFF0C2A45),
                          const Color(0xFF0F223A),
                          const Color(0xFF0D182C),
                          scaffoldBg,
                        ]
                      : [
                          const Color(0xFF38BDF8),
                          const Color(0xFFBAE6FD),
                          const Color(0xFFE0F2FE),
                          scaffoldBg,
                        ],
                  stops: const [0.0, 0.36, 0.72, 1.0],
                ),
              ),
            ),
            if (showArtwork)
              DecoratedBox(
                decoration: BoxDecoration(
                  image: DecorationImage(
                    image: const AssetImage(
                      'assets/water_hero_bg.jpg',
                      package: 'shodasha_ui',
                    ),
                    fit: BoxFit.cover,
                    alignment: const Alignment(0.25, -0.1),
                    opacity: isDark ? 0.30 : 0.78,
                    onError: (_, _) {},
                  ),
                ),
              ),
            // Sunlit (or moonlit in dark mode) ambient refraction bloom
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: const Alignment(-0.75, -0.85),
                  radius: 1.15,
                  colors: isDark
                      ? const [
                          Color(0x4038BDF8),
                          Color(0x140EA5E9),
                          Color(0x000B1220),
                        ]
                      : const [
                          Color(0x66FFFFFF),
                          Color(0x1AE0F2FE),
                          Color(0x00FFFFFF),
                        ],
                  stops: const [0.0, 0.45, 1.0],
                ),
              ),
            ),
            // Soft feather into scaffold background at the lower edge
            DecoratedBox(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    scaffoldBg.withValues(alpha: 0.0),
                    scaffoldBg.withValues(alpha: 0.35),
                    scaffoldBg.withValues(alpha: 0.85),
                    scaffoldBg,
                  ],
                  stops: const [0.35, 0.65, 0.86, 1.0],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Layered frosted-glass surface designed to float cleanly over [AmbientWaterCanvas].
class LayeredGlassSurface extends StatelessWidget {
  const LayeredGlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppGrid.x2),
    this.borderRadius = AppGrid.rCard,
    this.blurSigma = 18.0,
    this.fillAlpha = 0.72,
    this.accentGlow = false,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final double borderRadius;
  final double blurSigma;
  final double fillAlpha;
  final bool accentGlow;

  @override
  Widget build(BuildContext context) {
    final radius = BorderRadius.circular(borderRadius);
    final isDark = ShodashaTheme.isDark(context);
    final inner = Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: isDark
              ? [
                  const Color(0xFF1A2942)
                      .withValues(alpha: (fillAlpha + 0.14).clamp(0.0, 0.94)),
                  const Color(0xFF131E33).withValues(alpha: fillAlpha),
                  const Color(0xFF0F253E)
                      .withValues(alpha: (fillAlpha * 0.9).clamp(0.0, 0.92)),
                ]
              : [
                  Colors.white
                      .withValues(alpha: (fillAlpha + 0.14).clamp(0.0, 0.96)),
                  Colors.white.withValues(alpha: fillAlpha),
                  const Color(0xFFE0F2FE).withValues(alpha: fillAlpha * 0.85),
                ],
          stops: const [0.0, 0.58, 1.0],
        ),
        border: Border.all(
          color: isDark
              ? ShodashaTheme.blueBright.withValues(alpha: 0.28)
              : Colors.white.withValues(alpha: 0.88),
          width: 1.2,
        ),
      ),
      child: Material(type: MaterialType.transparency, child: child),
    );

    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: accentGlow
            ? ShodashaTheme.ambientGlassShadow
            : ShodashaTheme.subtleCardShadow,
      ),
      child: ClipRRect(
        borderRadius: radius,
        child: blurSigma > 0
            ? BackdropFilter(
                filter: ImageFilter.blur(sigmaX: blurSigma, sigmaY: blurSigma),
                child: inner,
              )
            : inner,
      ),
    );
  }
}

/// Primary metric block enforcing "the one number you need first" (`44sp` Hero)
/// over ambient water light with a crisp eyebrow (`12sp`) and supporting line (`15sp`).
class HeroMetricBlock extends StatelessWidget {
  const HeroMetricBlock({
    super.key,
    required this.eyebrow,
    required this.value,
    this.unit,
    this.subtitle,
    this.statusBadge,
    this.trailing,
  });

  final String eyebrow;
  final String value;
  final String? unit;
  final String? subtitle;
  final Widget? statusBadge;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final isDark = ShodashaTheme.isDark(context);
    final eyebrowBg = isDark
        ? ShodashaTheme.surfaceElevatedDark.withValues(alpha: 0.88)
        : Colors.white.withValues(alpha: 0.72);
    final eyebrowBorder = isDark
        ? ShodashaTheme.borderDark
        : Colors.white.withValues(alpha: 0.9);
    final accentColor = ShodashaTheme.blueAccentOf(context);

    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Wrap(
                spacing: AppGrid.x1,
                runSpacing: AppGrid.iconGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: AppGrid.x1,
                      vertical: 4,
                    ),
                    decoration: BoxDecoration(
                      color: eyebrowBg,
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(color: eyebrowBorder),
                    ),
                    child: Text(
                      eyebrow.toUpperCase(),
                      style: ShodashaType.micro.copyWith(
                        color: accentColor,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ),
                  if (statusBadge != null) statusBadge!,
                ],
              ),
              const SizedBox(height: AppGrid.x1),
              Wrap(
                spacing: AppGrid.x1,
                runSpacing: AppGrid.iconGap,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(
                      value,
                      maxLines: 1,
                      style: ShodashaType.heroOf(context),
                    ),
                  ),
                  if (unit != null && unit!.isNotEmpty)
                    Text(
                      unit!,
                      style: ShodashaType.titleOf(context).copyWith(
                        color: accentColor,
                      ),
                    ),
                ],
              ),
              if (subtitle != null && subtitle!.isNotEmpty) ...[
                const SizedBox(height: AppGrid.iconGap),
                Text(
                  subtitle!,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: ShodashaType.bodyOf(context).copyWith(
                    color: ShodashaTheme.inkSecondaryOf(context),
                  ),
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
    );
  }
}
