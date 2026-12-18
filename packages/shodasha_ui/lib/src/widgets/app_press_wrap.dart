import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';

/// Shared press-sink primitive: pointer-down state drives a `0.97` scale
/// (`140ms` [AppMotion.press]/[AppMotion.spring], zero when animations are
/// disabled) and feeds the `pressed` flag to [builder] so beads can show
/// their sink layer. Replaces per-widget Listener+GestureDetector copies.
class AppPressWrap extends StatefulWidget {
  const AppPressWrap({
    super.key,
    required this.enabled,
    required this.builder,
    this.onTap,
    this.scale = 0.97,
  });

  final bool enabled;
  final VoidCallback? onTap;
  final double scale;
  final Widget Function(BuildContext context, bool pressed) builder;

  @override
  State<AppPressWrap> createState() => _AppPressWrapState();
}

class _AppPressWrapState extends State<AppPressWrap> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled ? (_) => setState(() => _pressed = true) : null,
      onPointerUp: widget.enabled ? (_) => setState(() => _pressed = false) : null,
      onPointerCancel:
          widget.enabled ? (_) => setState(() => _pressed = false) : null,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.enabled ? widget.onTap : null,
        child: AnimatedScale(
          scale: _pressed && !reduceMotion ? widget.scale : 1.0,
          duration: reduceMotion ? Duration.zero : AppMotion.press,
          curve: AppMotion.spring,
          child: widget.builder(context, _pressed),
        ),
      ),
    );
  }
}
