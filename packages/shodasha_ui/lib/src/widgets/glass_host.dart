import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Compiles `g1455` GPU fragment shaders before frame 1 so there is no cold hitch.
Future<void> precacheShodashaGlass() => GlassHost.precache();

/// Subtle water-ripple tactile impulse for Sky-Water primary glass actions.
const GlassRipple kShodashaWaterRipple = GlassRipple(
  viscosity: 0.72,
  amplitude: 3.5,
  press: 0.25,
  light: 0.04,
);

/// Single root GPU Liquid Glass host wrapping an app's `Navigator` inside
/// `MaterialApp.builder`.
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
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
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
      dropMotion: reduceMotion
          ? GlassDropMotion.none
          : const GlassDropMotion(maxStretch: 0.22),
      press: reduceMotion ? GlassPress.none : const GlassPress(grow: 8),
      child: child,
    );
  }
}

/// Marks a dynamically updating subtree (such as scrolling lists beneath bars)
/// so the static-painter fast path refreshes smoothly during motion.
class AppLiveGlassRegion extends StatelessWidget {
  const AppLiveGlassRegion({
    super.key,
    required this.child,
  });

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return GlassBackdrop.live(child: child);
  }
}
