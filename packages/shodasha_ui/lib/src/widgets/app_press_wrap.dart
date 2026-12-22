import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Shared press-sink & hover-lift primitive: pointer-down state drives a
/// `0.97` (or custom [scale]) sink (`140ms` [AppMotion.press]/[AppMotion.spring])
/// and pointer hover drives [hoverScale] (`1.0` default, or subtle `1.015–1.06`
/// lift). Zero animation when `MediaQuery.disableAnimationsOf` is active.
class AppPressWrap extends StatefulWidget {
  const AppPressWrap({
    super.key,
    required this.enabled,
    this.builder,
    this.stateBuilder,
    this.onTap,
    this.scale = 0.97,
    this.hoverScale = 1.0,
  }) : assert(builder != null || stateBuilder != null);

  final bool enabled;
  final VoidCallback? onTap;
  final double scale;
  final double hoverScale;
  final Widget Function(BuildContext context, bool pressed)? builder;
  final Widget Function(BuildContext context, bool pressed, bool hovered)?
      stateBuilder;

  @override
  State<AppPressWrap> createState() => _AppPressWrapState();
}

class _AppPressWrapState extends State<AppPressWrap> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  void didUpdateWidget(AppPressWrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && (_pressed || _hovered)) {
      _pressed = false;
      _hovered = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final activeHover = widget.enabled && _hovered && !_pressed;
    final targetScale = reduceMotion
        ? 1.0
        : (_pressed && widget.enabled
            ? widget.scale
            : (activeHover ? widget.hoverScale : 1.0));
    final content = widget.stateBuilder != null
        ? widget.stateBuilder!(context, _pressed && widget.enabled, activeHover)
        : widget.builder!(context, _pressed && widget.enabled);

    return MouseRegion(
      cursor: widget.enabled ? SystemMouseCursors.click : SystemMouseCursors.basic,
      onEnter: widget.enabled ? (_) => setState(() => _hovered = true) : null,
      onExit: (_) {
        if (_hovered) setState(() => _hovered = false);
      },
      child: Listener(
        onPointerDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
        onPointerUp: widget.enabled ? (_) => setState(() => _pressed = false) : null,
        onPointerCancel:
            widget.enabled ? (_) => setState(() => _pressed = false) : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.enabled ? widget.onTap : null,
          child: AnimatedScale(
            scale: targetScale,
            duration: reduceMotion ? Duration.zero : AppMotion.press,
            curve: AppMotion.spring,
            child: content,
          ),
        ),
      ),
    );
  }
}
