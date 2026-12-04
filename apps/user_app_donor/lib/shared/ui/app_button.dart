import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

/// Button intent. Green is reserved for money actions; teal for structure.
enum AppButtonKind { money, primary, secondary, danger, ghost }

/// Shared CTA: 48dp minimum, visible busy/disabled, one accessible label.
class AppButton extends StatelessWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
    this.expand = true,
    this.height = 52,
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
    final buttonHeight = height < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : height;
    final interactive = !busy && onPressed != null;

    final primaryBlue = ShodashaTheme.blue;
    final borderBlue = ShodashaTheme.blue;

    final fill = switch (kind) {
      AppButtonKind.money => ShodashaTheme.greenDark,
      AppButtonKind.primary => primaryBlue,
      AppButtonKind.danger => ShodashaTheme.danger,
      AppButtonKind.secondary => ShodashaTheme.surface,
      AppButtonKind.ghost => Colors.transparent,
    };
    final foreground = switch (kind) {
      AppButtonKind.money ||
      AppButtonKind.primary ||
      AppButtonKind.danger => ShodashaTheme.surface,
      AppButtonKind.secondary || AppButtonKind.ghost => primaryBlue,
    };
    final disabledFill =
        kind == AppButtonKind.secondary || kind == AppButtonKind.ghost
        ? fill
        : ShodashaTheme.border;

    final style = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        // Busy keeps the full-opacity fill; a spinner never fades the CTA.
        if (states.contains(WidgetState.disabled)) {
          return busy ? fill : disabledFill;
        }
        return fill;
      }),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled) && !busy) {
          return ShodashaTheme.muted;
        }
        return foreground;
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return foreground.withValues(alpha: 0.14);
        }
        if (states.contains(WidgetState.focused) ||
            states.contains(WidgetState.hovered)) {
          return foreground.withValues(alpha: 0.08);
        }
        return null;
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (kind == AppButtonKind.secondary) {
          return BorderSide(
            color: states.contains(WidgetState.disabled)
                ? ShodashaTheme.border
                : borderBlue,
          );
        }
        if (kind == AppButtonKind.ghost) return BorderSide.none;
        if (states.contains(WidgetState.focused)) {
          return const BorderSide(color: ShodashaTheme.ink, width: 2);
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
          borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        ),
      ),
      textStyle: const WidgetStatePropertyAll(
        TextStyle(
          fontSize: 16,
          fontWeight: FontWeight.w700,
          letterSpacing: 0.1,
        ),
      ),
      tapTargetSize: MaterialTapTargetSize.padded,
      animationDuration: AppMotion.fast,
    );

    final content = busy
        ? SizedBox(
            width: 20,
            height: 20,
            child: CircularProgressIndicator(strokeWidth: 2, color: foreground),
          )
        : Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (icon != null) ...[
                Icon(icon, size: 20),
                const SizedBox(width: AppSpacing.sm),
              ],
              Text(label, maxLines: 1, overflow: TextOverflow.ellipsis),
            ],
          );

    final button = switch (kind) {
      AppButtonKind.secondary => OutlinedButton(
        onPressed: interactive ? onPressed : null,
        style: style,
        child: content,
      ),
      AppButtonKind.ghost => TextButton(
        onPressed: interactive ? onPressed : null,
        style: style,
        child: content,
      ),
      AppButtonKind.money ||
      AppButtonKind.primary ||
      AppButtonKind.danger => FilledButton(
        onPressed: interactive
            ? () {
                HapticFeedback.lightImpact();
                onPressed!();
              }
            : null,
        style: style,
        child: content,
      ),
    };

    return Semantics(
      button: true,
      enabled: interactive,
      label: label,
      value: busy ? 'Busy' : null,
      child: ExcludeSemantics(
        child: _PressScaleWrap(
          enabled: interactive,
          child: SizedBox(
            width: expand ? double.infinity : null,
            height: buttonHeight,
            child: button,
          ),
        ),
      ),
    );
  }
}

class _PressScaleWrap extends StatefulWidget {
  const _PressScaleWrap({required this.enabled, required this.child});

  final bool enabled;
  final Widget child;

  @override
  State<_PressScaleWrap> createState() => _PressScaleWrapState();
}

class _PressScaleWrapState extends State<_PressScaleWrap> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled
          ? (_) => setState(() => _pressed = true)
          : null,
      onPointerUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      onPointerCancel: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.97 : 1.0,
        duration: Duration(milliseconds: _pressed ? 100 : 160),
        curve: const Cubic(0.23, 1.0, 0.32, 1.0),
        child: widget.child,
      ),
    );
  }
}
