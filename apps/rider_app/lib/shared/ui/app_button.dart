import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

enum AppButtonKind {
  primary,
  secondary,
  money,
  danger,
}

class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.label,
    this.onPressed,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final AppButtonKind kind;
  final IconData? icon;
  final bool busy;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final disabled = widget.onPressed == null || widget.busy;

    Color bg;
    Color fg;
    BorderSide side = BorderSide.none;

    switch (widget.kind) {
      case AppButtonKind.primary:
        bg = ShodashaTheme.blue;
        fg = Colors.white;
      case AppButtonKind.secondary:
        bg = ShodashaTheme.surface;
        fg = ShodashaTheme.ink;
        side = const BorderSide(color: ShodashaTheme.border, width: 1.5);
      case AppButtonKind.money:
        bg = ShodashaTheme.blueDark;
        fg = Colors.white;
      case AppButtonKind.danger:
        bg = ShodashaTheme.danger;
        fg = Colors.white;
    }

    return Listener(
      onPointerDown: disabled ? null : (_) => setState(() => _pressed = true),
      onPointerUp: disabled ? null : (_) => setState(() => _pressed = false),
      onPointerCancel: disabled ? null : (_) => setState(() => _pressed = false),
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.97 : 1.0,
        duration: reduceMotion
            ? Duration.zero
            : Duration(milliseconds: _pressed ? 100 : 180),
        curve: AppMotion.easeOut,
        child: SizedBox(
          height: 52,
          child: ElevatedButton(
            onPressed: disabled
                ? null
                : () {
                    HapticFeedback.selectionClick();
                    widget.onPressed!();
                  },
            style: ElevatedButton.styleFrom(
              backgroundColor: bg,
              foregroundColor: fg,
              disabledBackgroundColor: ShodashaTheme.border,
              disabledForegroundColor: ShodashaTheme.muted,
              elevation: 0,
              side: side,
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
              ),
              padding: const EdgeInsets.symmetric(horizontal: AppSpacing.lg),
            ),
            child: widget.busy
                ? SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                      strokeWidth: 2.5,
                      valueColor: AlwaysStoppedAnimation<Color>(fg),
                    ),
                  )
                : Row(
                    mainAxisSize: MainAxisSize.min,
                    mainAxisAlignment: MainAxisAlignment.center,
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
                          style: TextStyle(
                            fontSize: 15.5,
                            fontWeight: FontWeight.w700,
                            color: disabled ? ShodashaTheme.muted : fg,
                          ),
                        ),
                      ),
                    ],
                  ),
          ),
        ),
      ),
    );
  }
}
