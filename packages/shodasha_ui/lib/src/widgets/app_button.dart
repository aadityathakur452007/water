import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

/// Button intent across Shodasha apps.
enum AppButtonKind { money, primary, secondary, danger, ghost }

/// Shared CTA: 48dp minimum, visible busy/disabled, calibrated Dew 5-layer
/// beads layered with `g1455` [GlassSurface] + [kShodashaButtonRipple] water
/// repel wave, hover lift/sheen, and `140ms` press sink.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
    this.height = 50,
    this.skyBlue = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final IconData? icon;
  final bool busy;
  final bool expand;
  final double height;
  final bool skyBlue;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final buttonHeight = height < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : height;
    final interactive = !busy && onPressed != null;
    final activeVisual = busy || onPressed != null;

    if (kind == AppButtonKind.ghost) {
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
            builder: (context, pressed) => SizedBox(
              width: expand ? double.infinity : null,
              height: buttonHeight,
              child: TextButton(
                onPressed: interactive
                    ? () {
                        HapticFeedback.lightImpact();
                        onPressed!();
                      }
                    : null,
                style: TextButton.styleFrom(
                  foregroundColor: ShodashaTheme.blue,
                  disabledForegroundColor: ShodashaTheme.muted,
                  minimumSize: Size(ShodashaTheme.minTarget, buttonHeight),
                  padding: const EdgeInsets.symmetric(horizontal: 16),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                  textStyle: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                child: _ButtonRowContent(
                  label: label,
                  icon: icon,
                  busy: busy,
                  foreground:
                      activeVisual ? ShodashaTheme.blue : ShodashaTheme.muted,
                  iconGradient:
                      activeVisual ? ShodashaTheme.blueIconGradient : null,
                ),
              ),
            ),
          ),
        ),
      );
    }

    final isSecondary = kind == AppButtonKind.secondary;
    final tone = switch (kind) {
      AppButtonKind.money => skyBlue ? AppGlassTone.blue : AppGlassTone.green,
      AppButtonKind.primary => AppGlassTone.blue,
      AppButtonKind.danger => AppGlassTone.red,
      AppButtonKind.secondary => AppGlassTone.white,
      AppButtonKind.ghost => AppGlassTone.white,
    };
    final spec = AppGlassToneSpec.of(tone);
    final foreground = isSecondary
        ? (activeVisual ? ShodashaTheme.blueDark : ShodashaTheme.muted)
        : spec.foreground;
    final inkShadows = !isSecondary && activeVisual && spec.inkShadow != null
        ? [spec.inkShadow!]
        : null;
    final radius = BorderRadius.circular(14);
    final glassFinish =
        isSecondary ? kSecondaryGlassFinish : kPureClearLiquidFinish;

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
                  onPressed!();
                }
              : null,
          stateBuilder: (context, pressed, hovered) {
            final paddedContent = Padding(
              padding: const EdgeInsets.symmetric(horizontal: 18),
              child: Center(
                child: _ButtonRowContent(
                  label: label,
                  icon: icon,
                  busy: busy,
                  foreground: foreground,
                  iconGradient: isSecondary && activeVisual
                      ? ShodashaTheme.blueIconGradient
                      : null,
                  shadows: inkShadows,
                ),
              ),
            );

            return ConstrainedBox(
              constraints: BoxConstraints(
                minWidth: ShodashaTheme.minTarget,
                minHeight: buttonHeight,
              ),
              child: SizedBox(
                width: expand ? double.infinity : null,
                height: buttonHeight,
                child: DewBeadSurface(
                  tone: tone,
                  borderRadius: radius,
                  pressed: pressed,
                  hovered: hovered,
                  enabled: activeVisual,
                  shadowEnabled: !isSecondary,
                  borderColorOverride: isSecondary
                      ? (activeVisual
                          ? ShodashaTheme.blue.withValues(alpha: 0.42)
                          : ShodashaTheme.border)
                      : null,
                  child: activeVisual
                      ? GlassSurface(
                          borderRadius: radius,
                          labelled: false,
                          finish: glassFinish,
                          ripple: interactive && !reduceMotion
                              ? kShodashaButtonRipple
                              : null,
                          child: paddedContent,
                        )
                      : paddedContent,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _ButtonRowContent extends StatelessWidget {
  const _ButtonRowContent({
    required this.label,
    required this.icon,
    required this.busy,
    required this.foreground,
    this.iconGradient,
    this.shadows,
  });

  final String label;
  final IconData? icon;
  final bool busy;
  final Color foreground;
  final Gradient? iconGradient;
  final List<Shadow>? shadows;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (busy) ...[
          SizedBox(
            width: 18,
            height: 18,
            child: CircularProgressIndicator(
              strokeWidth: 2,
              color: foreground,
            ),
          ),
          const SizedBox(width: AppSpacing.sm),
        ] else if (icon != null) ...[
          AppIcon(
            icon!,
            size: 18,
            color: foreground,
            gradient: iconGradient,
            shadows: shadows,
          ),
          const SizedBox(width: AppSpacing.sm),
        ],
        Flexible(
          child: Text(
            label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w600,
              color: foreground,
              shadows: shadows,
            ),
          ),
        ),
      ],
    );
  }
}
