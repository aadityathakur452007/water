import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

/// 48x48 Paper Ink icon action with tooltip, `0.97` press sink, and [AppBadge].
class AppIconButton extends StatefulWidget {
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
  State<AppIconButton> createState() => _AppIconButtonState();
}

class _AppIconButtonState extends State<AppIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final showBadge = widget.badge != null && widget.badge! > 0;
    final enabled = widget.onPressed != null;
    final foreground = widget.color ??
        (widget.selected ? ShodashaTheme.blue : ShodashaTheme.ink);
    final ground = widget.backgroundColor ??
        (widget.selected ? ShodashaTheme.blueTint : InkColors.paper);

    return Semantics(
      button: true,
      enabled: enabled,
      selected: widget.selected,
      label: showBadge ? '${widget.tooltip}, ${widget.badge} new' : widget.tooltip,
      child: Tooltip(
        message: widget.tooltip,
        excludeFromSemantics: true,
        child: ExcludeSemantics(
          child: Listener(
            onPointerDown:
                enabled ? (_) => setState(() => _pressed = true) : null,
            onPointerUp:
                enabled ? (_) => setState(() => _pressed = false) : null,
            onPointerCancel:
                enabled ? (_) => setState(() => _pressed = false) : null,
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: enabled
                  ? () {
                      HapticFeedback.selectionClick();
                      widget.onPressed!();
                    }
                  : null,
              child: AnimatedScale(
                scale: _pressed && !reduce ? 0.97 : 1.0,
                duration: reduce ? Duration.zero : AppMotion.press,
                curve: AppMotion.spring,
                child: SizedBox(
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
                          widget.icon,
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
                              count: widget.badge!,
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
        ),
      ),
    );
  }
}
