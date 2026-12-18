import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'app_press_wrap.dart';
import 'dew_bead.dart';

/// 48x48 Paper Ink icon action with tooltip, `0.97` press sink, and [AppBadge].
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
    final showBadge = badge != null && badge! > 0;
    final enabled = onPressed != null;
    final foreground =
        color ?? (selected ? ShodashaTheme.blue : ShodashaTheme.ink);
    final ground =
        backgroundColor ?? (selected ? ShodashaTheme.blueTint : InkColors.paper);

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
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    onPressed!();
                  }
                : null,
            builder: (context, pressed) => SizedBox(
                  width: ShodashaTheme.minTarget,
                  height: ShodashaTheme.minTarget,
                  child: Stack(
                    clipBehavior: Clip.none,
                    alignment: Alignment.center,
                    children: [
                      Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: ground,
                          border: Border.all(color: InkColors.ring),
                        ),
                        alignment: Alignment.center,
                        child: AppIcon(
                          icon,
                          size: 20,
                          color: enabled ? foreground : ShodashaTheme.muted,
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
            ),
          ),
        ),
      ),
    );
  }
}
