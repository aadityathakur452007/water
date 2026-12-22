import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

/// Shared Dew-calibrated Liquid Glass primary pill CTA: 5-layer radial
/// gloss/pool/sink surface layered with `g1455` [GlassSurface] +
/// [kShodashaButtonRipple] water-repel wave, hover lift/sheen, and weighted
/// `140ms` press feedback via [AppPressWrap].
class AppGradientButton extends StatelessWidget {
  const AppGradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon = AppIcons.forward,
    this.busy = false,
    this.enabled = true,
    this.pill = true,
    this.tone = AppGlassTone.blue,
    this.expand = false,
    this.height,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData icon;
  final bool busy;
  final bool enabled;
  final bool pill;
  final AppGlassTone tone;
  final bool expand;
  final double? height;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final interactive = enabled && onTap != null && !busy;
    final activeSurface = busy || interactive;
    final spec = AppGlassToneSpec.of(tone);
    final radius = BorderRadius.circular(pill ? 999 : 14);
    final buttonHeight = height == null || height! < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : height!;
    final inkShadows =
        activeSurface && spec.inkShadow != null ? [spec.inkShadow!] : null;
    final contentPadding = pill
        ? const EdgeInsets.fromLTRB(20, 10, 12, 10)
        : const EdgeInsets.symmetric(horizontal: 18, vertical: 12);

    return Semantics(
      button: true,
      enabled: interactive,
      label: label,
      value: busy ? 'Busy' : null,
      child: ExcludeSemantics(
        child: AppPressWrap(
          enabled: interactive,
          scale: 0.97,
          hoverScale: 1.015,
          onTap: interactive
              ? () {
                  HapticFeedback.lightImpact();
                  onTap!();
                }
              : null,
          stateBuilder: (context, pressed, hovered) {
            final rowContent = Padding(
              padding: contentPadding,
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Flexible(
                    child: Text(
                      label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        color: spec.foreground,
                        shadows: inkShadows,
                      ),
                    ),
                  ),
                  const SizedBox(width: 8),
                  AnimatedSwitcher(
                    duration: reduceMotion ? Duration.zero : AppMotion.fast,
                    child: busy
                        ? SizedBox(
                            key: const ValueKey('busy'),
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: spec.foreground,
                            ),
                          )
                        : Container(
                            key: const ValueKey('icon'),
                            width: pill ? 28 : 20,
                            height: pill ? 28 : 20,
                            decoration: pill
                                ? BoxDecoration(
                                    shape: BoxShape.circle,
                                    color:
                                        spec.foreground.withValues(alpha: 0.16),
                                  )
                                : null,
                            alignment: Alignment.center,
                            child: AppIcon(
                              icon,
                              size: 16,
                              color: spec.foreground,
                              shadows: inkShadows,
                            ),
                          ),
                  ),
                ],
              ),
            );

            return SizedBox(
              width: expand ? double.infinity : null,
              height: height == null ? null : buttonHeight,
              child: ConstrainedBox(
                constraints: BoxConstraints(minHeight: buttonHeight),
                child: DewBeadSurface(
                  tone: tone,
                  borderRadius: radius,
                  pressed: pressed && interactive,
                  hovered: hovered && interactive,
                  enabled: activeSurface,
                  child: activeSurface
                      ? GlassSurface(
                          borderRadius: radius,
                          labelled: false,
                          finish: kPureClearLiquidFinish,
                          ripple: interactive && !reduceMotion
                              ? kShodashaButtonRipple
                              : null,
                          child: rowContent,
                        )
                      : rowContent,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}
