import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_flow.dart';

/// Canonical 5-layer Dew liquid-glass bead surface (`face`, `glass` bottom
/// light pool + inner rim, radial top `gloss`, press `sink`, and tinted depth).
///
/// Never adds white outer bevel rings or decorative outer glows.
class DewBeadSurface extends StatelessWidget {
  const DewBeadSurface({
    super.key,
    required this.child,
    this.tone = AppGlassTone.blue,
    this.borderRadius = const BorderRadius.all(Radius.circular(14)),
    this.shape = BoxShape.rectangle,
    this.pressed = false,
    this.hovered = false,
    this.enabled = true,
    this.focused = false,
    this.padding,
    this.shadowEnabled = true,
    this.borderColorOverride,
  });

  final Widget child;
  final AppGlassTone tone;
  final BorderRadius borderRadius;
  final BoxShape shape;
  final bool pressed;
  final bool hovered;
  final bool enabled;
  final bool focused;
  final EdgeInsetsGeometry? padding;
  final bool shadowEnabled;
  final Color? borderColorOverride;

  @override
  Widget build(BuildContext context) {
    final spec = AppGlassToneSpec.of(tone);
    final reduce = MediaQuery.disableAnimationsOf(context);
    final animDur = reduce ? Duration.zero : AppMotion.press;
    final isCircle = shape == BoxShape.circle;
    final effectiveRadius = isCircle ? null : borderRadius;
    final double targetGlossOpacity =
        pressed ? 0.38 : (hovered && enabled ? 1.0 : 0.85);
    final double targetSinkOpacity = pressed && enabled ? 1.0 : 0.0;

    final body = DecoratedBox(
      decoration: BoxDecoration(
        shape: shape,
        borderRadius: effectiveRadius,
        // 1. Face: top-to-bottom calibrated hue gradient
        gradient: LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [spec.top, spec.mid, spec.bottom],
          stops: const [0.0, 0.55, 1.0],
        ),
        border: Border.all(
          color: borderColorOverride ?? spec.edge,
          width: borderColorOverride != null ? 1.15 : 0.75,
        ),
        boxShadow: !shadowEnabled || !enabled
            ? null
            : [
                BoxShadow(
                  color: spec.shadow,
                  blurRadius: pressed ? 9 : (hovered ? 20 : 16),
                  spreadRadius: pressed ? -4 : -6,
                  offset: Offset(0, pressed ? 2 : (hovered ? 8 : 7)),
                ),
                const BoxShadow(
                  color: Color(0x14000000),
                  blurRadius: 3,
                  offset: Offset(0, 1),
                ),
              ],
      ),
      child: ClipRRect(
        borderRadius: isCircle ? BorderRadius.circular(999) : borderRadius,
        child: Stack(
          alignment: Alignment.center,
          children: [
            // 2. Glass: light pooled at the bottom + subtle inner rim
            Positioned.fill(
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    shape: shape,
                    borderRadius: effectiveRadius,
                    gradient: RadialGradient(
                      center: const Alignment(0.1, 0.95),
                      radius: 0.85,
                      colors: [
                        spec.pool.withValues(alpha: hovered ? 0.70 : 0.55),
                        const Color(0x00FFFFFF),
                      ],
                    ),
                    border: Border.all(
                      color: spec.innerRim.withValues(alpha: 0.45),
                      width: 0.75,
                    ),
                  ),
                ),
              ),
            ),
            // 3. Gloss: soft radial top highlight (color-alpha tween, zero Opacity layer)
            Positioned(
              top: 1.5,
              left: 4,
              right: 4,
              bottom: null,
              child: FractionallySizedBox(
                widthFactor: 0.92,
                child: IgnorePointer(
                  child: TweenAnimationBuilder<double>(
                    tween: Tween<double>(end: targetGlossOpacity),
                    duration: animDur,
                    curve: AppMotion.easeOut,
                    builder: (context, glossAlpha, _) => SizedBox(
                      height: 18,
                      child: DecoratedBox(
                        decoration: BoxDecoration(
                          borderRadius: effectiveRadius ??
                              BorderRadius.circular(999),
                          gradient: RadialGradient(
                            center: Alignment.topCenter,
                            radius: 1.15,
                            colors: [
                              spec.gloss.withValues(
                                alpha: spec.gloss.a * glossAlpha,
                              ),
                              const Color(0x00FFFFFF),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            ),
            // 4. Sink: inset darken overlay visible while pressed
            Positioned.fill(
              child: IgnorePointer(
                child: TweenAnimationBuilder<double>(
                  tween: Tween<double>(end: targetSinkOpacity),
                  duration: animDur,
                  curve: AppMotion.easeOut,
                  builder: (context, sinkAlpha, _) {
                    if (sinkAlpha <= 0.005) return const SizedBox.shrink();
                    return DecoratedBox(
                      decoration: BoxDecoration(
                        shape: shape,
                        borderRadius: effectiveRadius,
                        gradient: LinearGradient(
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                          colors: [
                            spec.sink.withValues(
                              alpha: spec.sink.a * sinkAlpha,
                            ),
                            const Color(0x00000000),
                          ],
                          stops: const [0.0, 0.55],
                        ),
                      ),
                    );
                  },
                ),
              ),
            ),
            if (padding != null)
              Padding(padding: padding!, child: child)
            else
              child,
          ],
        ),
      ),
    );

    final withFocus = focused
        ? Container(
            padding: const EdgeInsets.all(2),
            decoration: BoxDecoration(
              shape: shape,
              borderRadius: isCircle ? null : borderRadius,
              border: Border.all(
                color: spec.solid.withValues(alpha: 0.5),
                width: 2,
              ),
            ),
            child: body,
          )
        : body;

    if (!enabled) {
      return Opacity(opacity: 0.45, child: withFocus);
    }
    return withFocus;
  }
}

/// Dew pill badge: neutral facts render as **white** glass beads; semantic
/// status renders as `blue` / `green` / `red` beads (`dew-taste` §2).
class DewPillBadge extends StatelessWidget {
  const DewPillBadge({
    super.key,
    required this.label,
    this.tone = AppGlassTone.white,
    this.icon,
    this.compact = false,
  });

  final String label;
  final AppGlassTone tone;
  final IconData? icon;
  final bool compact;

  @override
  Widget build(BuildContext context) {
    final spec = AppGlassToneSpec.of(tone);
    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: DewBeadSurface(
          tone: tone,
          borderRadius: BorderRadius.circular(999),
          shadowEnabled: tone != AppGlassTone.white,
          padding: EdgeInsets.symmetric(
            horizontal: compact ? 8 : 10,
            vertical: compact ? 4 : 5,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                AppIcon(
                  icon!,
                  size: compact ? 12 : 13,
                  color: spec.foreground,
                  shadows: spec.inkShadow != null ? [spec.inkShadow!] : null,
                ),
                const SizedBox(width: 4),
              ],
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: compact ? 11.5 : 12,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: spec.foreground,
                    shadows: spec.inkShadow != null ? [spec.inkShadow!] : null,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Unified animated count badge powered by [DewFlow] and [DewBeadSurface].
class AppBadge extends StatelessWidget {
  const AppBadge({
    super.key,
    required this.count,
    this.tone = AppGlassTone.red,
    this.maxCount = 99,
  });

  final int count;
  final AppGlassTone tone;
  final int maxCount;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final spec = AppGlassToneSpec.of(tone);

    return AnimatedSwitcher(
      duration: reduce ? Duration.zero : AppMotion.normal,
      switchInCurve: AppMotion.spring,
      switchOutCurve: AppMotion.easeOut,
      transitionBuilder: (child, anim) {
        if (reduce) return FadeTransition(opacity: anim, child: child);
        return FadeTransition(
          opacity: anim,
          child: ScaleTransition(
            scale: Tween<double>(begin: 0.92, end: 1.0).animate(anim),
            child: child,
          ),
        );
      },
      child: count <= 0
          ? const SizedBox.shrink(key: ValueKey('empty'))
          : MediaQuery.withClampedTextScaling(
              key: const ValueKey('badge'),
              maxScaleFactor: 1.1,
              child: DewBeadSurface(
                tone: tone,
                borderRadius: BorderRadius.circular(999),
                shadowEnabled: false,
                padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
                child: ConstrainedBox(
                  constraints: const BoxConstraints(minWidth: 16, minHeight: 15),
                  child: Center(
                    child: DewFlow(
                      value: count,
                      format: (v) => v > maxCount ? '$maxCount+' : '${v.toInt()}',
                      style: TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w700,
                        color: spec.foreground,
                        height: 1.05,
                        shadows: spec.inkShadow != null ? [spec.inkShadow!] : null,
                      ),
                    ),
                  ),
                ),
              ),
            ),
    );
  }
}
