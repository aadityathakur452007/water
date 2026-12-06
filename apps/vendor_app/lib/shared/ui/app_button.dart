import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

/// Vendor button intents — emerald for primary & money, hairline for secondary, crimson for danger.
enum AppButtonKind { primary, secondary, money, danger, ghost }

/// Vendor CTA: 48dp minimum, busy/disabled states, pointer-down press physics.
class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
    this.height = 52,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final IconData? icon;
  final bool busy;
  final bool expand;
  final double height;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final buttonHeight = widget.height < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : widget.height;
    final interactive = !widget.busy && widget.onPressed != null;

    final fill = switch (widget.kind) {
      AppButtonKind.primary || AppButtonKind.money => ShodashaTheme.emerald,
      AppButtonKind.danger => ShodashaTheme.danger,
      AppButtonKind.secondary => ShodashaTheme.surface,
      AppButtonKind.ghost => Colors.transparent,
    };
    final foreground = switch (widget.kind) {
      AppButtonKind.primary ||
      AppButtonKind.money ||
      AppButtonKind.danger =>
        ShodashaTheme.surface,
      AppButtonKind.secondary => ShodashaTheme.ink,
      AppButtonKind.ghost => ShodashaTheme.emerald,
    };
    final disabledFill =
        widget.kind == AppButtonKind.secondary ||
                widget.kind == AppButtonKind.ghost
            ? fill
            : ShodashaTheme.border;

    final style = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return widget.busy ? fill : disabledFill;
        }
        return fill;
      }),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled) && !widget.busy) {
          return ShodashaTheme.muted;
        }
        return foreground;
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return foreground.withValues(alpha: 0.12);
        }
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.hovered)) {
          return foreground.withValues(alpha: 0.06);
        }
        return null;
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (widget.kind == AppButtonKind.secondary) {
          return BorderSide(
            color: states.contains(WidgetState.disabled)
                ? ShodashaTheme.border
                : ShodashaTheme.border,
          );
        }
        if (widget.kind == AppButtonKind.ghost) return BorderSide.none;
        if (states.contains(WidgetState.focused)) {
          return const BorderSide(color: ShodashaTheme.emeraldDark, width: 2);
        }
        return BorderSide.none;
      }),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      minimumSize: WidgetStatePropertyAll(
        Size(interactive ? ShodashaTheme.minTarget : 0, buttonHeight),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 20),
      ),
      shape: WidgetStatePropertyAll(
        RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
          letterSpacing: 0.1,
        ),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
    );

    final content = widget.busy
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (widget.icon != null) ...[
                Icon(widget.icon, size: 20),
                const SizedBox(width: AppSpacing.sm),
              ],
              Flexible(
                child: Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          );

    void handleTap() {
      HapticFeedback.lightImpact();
      widget.onPressed?.call();
    }

    final button = switch (widget.kind) {
      AppButtonKind.secondary => OutlinedButton(
          onPressed: interactive ? handleTap : null,
          style: style,
          child: content,
        ),
      AppButtonKind.ghost => TextButton(
          onPressed: interactive ? handleTap : null,
          style: style,
          child: content,
        ),
      AppButtonKind.primary ||
      AppButtonKind.money ||
      AppButtonKind.danger =>
        FilledButton(
          onPressed: interactive ? handleTap : null,
          style: style,
          child: content,
        ),
    };

    return Semantics(
      button: true,
      enabled: interactive,
      label: widget.label,
      value: widget.busy ? 'Busy' : null,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: interactive
              ? (_) => setState(() => _pressed = true)
              : null,
          onPointerUp: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          onPointerCancel: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          child: AnimatedScale(
            scale: _pressed && interactive && !reduceMotion ? 0.97 : 1.0,
            duration: reduceMotion
                ? Duration.zero
                : Duration(milliseconds: _pressed ? 100 : 180),
            curve: AppMotion.easeOut,
            child: SizedBox(
              width: widget.expand ? double.infinity : null,
              height: buttonHeight,
              child: button,
            ),
          ),
        ),
      ),
    );
  }
}
