import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Compiles `g1455` GPU fragment shaders before frame 1 so there is no cold hitch.
Future<void> precacheShodashaGlass() => GlassHost.precache();

/// Viscous water touch-wave impulse applied exclusively to [LiquidGlassNavBar].
const GlassRipple kShodashaWaterRipple = GlassRipple(
  viscosity: 0.42,
  amplitude: 5.5,
  speed: 360,
  width: 14,
  press: 0.55,
  pressRadius: 28,
  light: 0.04,
);

/// Calibrated water-repel touch-wave impulse for buttons, icon pills, and toasts.
const GlassRipple kShodashaButtonRipple = GlassRipple(
  viscosity: 0.38,
  amplitude: 5.5,
  speed: 360,
  width: 14,
  press: 0.55,
  pressRadius: 26,
  light: 0.06,
);

/// Pure 0-opacity clear liquid glass finish (`tint` alpha = 0, `blur` = 0,
/// measured `clear` optics + `kCalibratedRim` specular edge).
final GlassFinish kPureClearLiquidFinish = GlassFinish.clear.copyWith(
  tint: const Color(0x00FFFFFF),
);

/// Frosted clear-white glass finish for secondary buttons and light glass pills.
final GlassFinish kSecondaryGlassFinish = GlassFinish.regularLight.copyWith(
  tint: const Color(0xB8FFFFFF),
);

/// Returns true when a [GlassHost] is mounted above [context].
bool hasShodashaGlassHost(BuildContext context) =>
    GlassScope.maybeOf(context) != null;

/// Single root GPU Liquid Glass host wrapping an app's `Navigator` inside
/// `MaterialApp.builder` solely to drive [LiquidGlassNavBar].
class ShodashaGlassHost extends StatelessWidget {
  const ShodashaGlassHost({
    super.key,
    required this.child,
    this.backdrop = ShodashaTheme.bg,
    this.tier,
  });

  final Widget child;
  final Color backdrop;
  final GlassTierChoice? tier;

  @override
  Widget build(BuildContext context) {
    final highContrast = MediaQuery.highContrastOf(context);
    final resolvedTier = tier ??
        GlassTierPolicy(
          reduceTransparency: highContrast,
        ).choose();

    return GlassHost(
      backdrop: backdrop,
      richBackdrop: true,
      appearance: Brightness.light,
      finish: GlassFinish.regularLight,
      minLabelContrast: kTextContrastAA,
      highContrast: highContrast,
      tier: resolvedTier,
      dropMotion: GlassDropMotion.none,
      press: GlassPress.none,
      child: child,
    );
  }
}

/// Passthrough wrapper retained for backwards compatibility.
class AppLiveGlassRegion extends StatelessWidget {
  const AppLiveGlassRegion({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) => child;
}
