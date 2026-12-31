import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Full-bleed edge-to-edge sky-water gradient backdrop that bleeds cleanly
/// behind the status bar and feathers into [ShodashaTheme.bgOf(context)],
/// using the original [kSkyWaterHeaderGradient] light ramp and a luminous
/// deep-ocean dark ramp.
class AmbientWaterCanvas extends StatelessWidget {
  const AmbientWaterCanvas({
    super.key,
    this.height = 240,
  });

  final double height;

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
        child: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: isDark
                  ? [
                      const Color(0xFF0C4A7E),
                      const Color(0xFF0D355C),
                      const Color(0xFF0A213A),
                      scaffoldBg,
                    ]
                  : const [
                      ShodashaTheme.skyLight,
                      ShodashaTheme.skyWash,
                      ShodashaTheme.blueTint,
                      ShodashaTheme.bg,
                    ],
              stops: const [0.0, 0.34, 0.72, 1.0],
            ),
          ),
        ),
      ),
    );
  }
}

/// Clean tonal surface designed to sit over [AmbientWaterCanvas] with single-line
/// elevation (one crisp hairline or soft shadow — never overlapping ghost lines).
class LayeredGlassSurface extends StatelessWidget {
  const LayeredGlassSurface({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(AppGrid.x2),
    this.borderRadius = AppGrid.rCard,
    this.blurSigma = 0.0,
    this.fillAlpha = 0.96,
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

    // Single-elevation surface: opaque/near-opaque tonal fill prevents any
    // underlying shadow edge from bleeding through as a second outline.
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        borderRadius: radius,
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDark
              ? const [
                  ShodashaTheme.surfaceElevatedDark,
                  ShodashaTheme.surfaceDark,
                ]
              : [
                  Colors.white.withValues(alpha: fillAlpha.clamp(0.92, 1.0)),
                  const Color(0xFFF6FAFF),
                ],
        ),
        border: Border.all(
          color: isDark
              ? ShodashaTheme.borderDark
              : (accentGlow
                    ? const Color(0xFFDBEAFE)
                    : ShodashaTheme.border),
          width: 1.0,
        ),
        boxShadow: isDark
            ? null
            : (accentGlow
                  ? ShodashaTheme.subtleCardShadow
                  : null),
      ),
      child: Material(type: MaterialType.transparency, child: child),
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
