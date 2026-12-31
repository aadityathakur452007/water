import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

/// Elevated/Flat card: 16 radius, 1px border, 2dp subtle drop shadow, 16dp padding.
/// Includes subtle Apple press scale when [onTap] is provided.
class AppCard extends StatefulWidget {
  const AppCard({
    super.key,
    required this.child,
    this.onTap,
    this.padding = const EdgeInsets.all(AppSpacing.lg),
    this.color,
    this.borderColor,
    this.elevation = true,
  });

  final Widget child;
  final VoidCallback? onTap;
  final EdgeInsetsGeometry padding;
  final Color? color;
  final Color? borderColor;
  final bool elevation;

  @override
  State<AppCard> createState() => _AppCardState();
}

class _AppCardState extends State<AppCard> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final radius = BorderRadius.circular(ShodashaTheme.radiusLg);
    final content = Padding(padding: widget.padding, child: widget.child);
    final resolvedColor = widget.color ?? ShodashaTheme.surfaceOf(context);
    final resolvedBorder =
        widget.borderColor ?? ShodashaTheme.borderOf(context);

    final card = Container(
      decoration: BoxDecoration(
        borderRadius: radius,
        boxShadow: widget.elevation ? ShodashaTheme.subtleCardShadow : null,
      ),
      child: Material(
        color: resolvedColor,
        elevation: 0,
        clipBehavior: Clip.antiAlias,
        shape: RoundedRectangleBorder(
          borderRadius: radius,
          side: BorderSide(color: resolvedBorder),
        ),
        child: widget.onTap == null
            ? content
            : InkWell(
                onTap: () {
                  HapticFeedback.selectionClick();
                  widget.onTap!();
                },
                child: content,
              ),
      ),
    );

    return Semantics(
      container: true,
      button: widget.onTap != null,
      child: widget.onTap == null
          ? card
          : Listener(
              onPointerDown: (_) => setState(() => _pressed = true),
              onPointerUp: (_) => setState(() => _pressed = false),
              onPointerCancel: (_) => setState(() => _pressed = false),
              child: AnimatedScale(
                scale: _pressed && !reduceMotion ? 0.98 : 1.0,
                duration: Duration(milliseconds: _pressed ? 100 : 160),
                curve: const Cubic(0.23, 1.0, 0.32, 1.0),
                child: card,
              ),
            ),
    );
  }
}
