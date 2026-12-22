import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';
import 'glass_host.dart';

/// 48x48 Liquid Glass Lucide icon action with blue gradient, tooltip,
/// `0.94` press sink / `1.06` hover lift, `GlassRipple` repel, and [AppBadge].
class AppIconButton extends StatelessWidget {
  const AppIconButton({
    super.key,
    required this.icon,
    required this.tooltip,
    required this.onPressed,
    this.selected = false,
    this.badge,
    this.color,
    this.backgroundColor,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onPressed;
  final bool selected;
  final int? badge;
  final Color? color;
  final Color? backgroundColor;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final showBadge = badge != null && badge! > 0;
    final enabled = onPressed != null;
    final foreground =
        color ?? (selected ? ShodashaTheme.blue : ShodashaTheme.ink);
    final useBlueGradient =
        enabled && (selected || isShodashaBrandBlue(color));

    return Semantics(
      button: true,
      enabled: enabled,
      selected: selected,
      label: showBadge ? '$tooltip, $badge new' : tooltip,
      child: Tooltip(
        message: tooltip,
        excludeFromSemantics: true,
        child: ExcludeSemantics(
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
              final iconWidget = Center(
                child: AppIcon(
                  icon,
                  size: 20,
                  color: enabled ? foreground : ShodashaTheme.muted,
                  gradient:
                      useBlueGradient ? ShodashaTheme.blueIconGradient : null,
                ),
              );
              final circleBody = DewBeadSurface(
                tone: AppGlassTone.white,
                shape: BoxShape.circle,
                pressed: pressed,
                hovered: hovered,
                enabled: enabled,
                shadowEnabled: backgroundColor == null,
                borderColorOverride: selected
                    ? ShodashaTheme.blue.withValues(alpha: 0.48)
                    : null,
                child: enabled
                    ? GlassSurface(
                        borderRadius: kGlassCapsule,
                        labelled: false,
                        finish: kPureClearLiquidFinish,
                        ripple: reduceMotion ? null : kShodashaButtonRipple,
                        child: iconWidget,
                      )
                    : iconWidget,
              );

              return SizedBox(
                width: ShodashaTheme.minTarget,
                height: ShodashaTheme.minTarget,
                child: Stack(
                  clipBehavior: Clip.none,
                  alignment: Alignment.center,
                  children: [
                    SizedBox(
                      width: 40,
                      height: 40,
                      child: backgroundColor == null
                          ? circleBody
                          : DecoratedBox(
                              decoration: BoxDecoration(
                                shape: BoxShape.circle,
                                color: backgroundColor,
                                border: Border.all(color: InkColors.ring),
                              ),
                              child: enabled
                                  ? GlassSurface(
                                      borderRadius: kGlassCapsule,
                                      labelled: false,
                                      finish: kPureClearLiquidFinish,
                                      ripple: reduceMotion
                                          ? null
                                          : kShodashaButtonRipple,
                                      child: iconWidget,
                                    )
                                  : iconWidget,
                            ),
                    ),
                    if (showBadge)
                      Positioned(
                        top: 1,
                        right: 1,
                        child: IgnorePointer(
                          child: AppBadge(
                            count: badge!,
                            tone: AppGlassTone.red,
                          ),
                        ),
                      ),
                  ],
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}
