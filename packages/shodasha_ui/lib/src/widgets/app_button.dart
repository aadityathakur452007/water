import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'button_motion_parts.dart';

/// Button intent across Shodasha apps.
enum AppButtonKind { money, primary, secondary, danger, ghost }

/// Shared CTA: 48dp minimum, visible busy/success/disabled, weighted `140ms`
/// pointer-down press spring, and hue-preserving success morph.
class AppButton extends StatefulWidget {
  const AppButton({
    super.key,
    required this.label,
    required this.onPressed,
    this.onPressedAsync,
    this.kind = AppButtonKind.primary,
    this.icon,
    this.busy = false,
    this.success = false,
    this.busyLabel,
    this.successLabel,
    this.successHaptic = true,
    this.expand = true,
    this.height = 52,
    this.skyBlue = false,
  });

  final String label;
  final VoidCallback? onPressed;
  final Future<void> Function()? onPressedAsync;
  final AppButtonKind kind;
  final IconData? icon;
  final bool busy;
  final bool success;
  final String? busyLabel;
  final String? successLabel;
  final bool successHaptic;
  final bool expand;
  final double height;
  final bool skyBlue;

  @override
  State<AppButton> createState() => _AppButtonState();
}

class _AppButtonState extends State<AppButton>
    with SingleTickerProviderStateMixin {
  late final AnimationController _checkCtrl = AnimationController(
    vsync: this,
    duration: AppMotion.normal,
  );
  late final CurvedAnimation _checkAnim = CurvedAnimation(
    parent: _checkCtrl,
    curve: AppMotion.easeOut,
  );
  bool _hapticFiredForSuccess = false;
  bool _initialized = false;
  bool _asyncBusy = false;

  Future<void> _handleTap() async {
    if (widget.busy || _asyncBusy || widget.success) return;
    if (widget.onPressedAsync != null) {
      setState(() => _asyncBusy = true);
      try {
        await widget.onPressedAsync!();
      } finally {
        if (mounted) setState(() => _asyncBusy = false);
      }
      return;
    }
    widget.onPressed?.call();
  }

  @override
  void initState() {
    super.initState();
    _checkCtrl.addStatusListener(_onCheckStatus);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_initialized) {
      _initialized = true;
      if (widget.success) {
        _checkCtrl.value = 1.0;
        _hapticFiredForSuccess = true;
      }
    }
  }

  @override
  void didUpdateWidget(AppButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.success && !oldWidget.success) {
      _hapticFiredForSuccess = false;
      final reduceMotion = MediaQuery.disableAnimationsOf(context);
      if (reduceMotion) {
        _checkCtrl.value = 1.0;
        _fireSuccessHapticOnce();
      } else {
        _checkCtrl.forward(from: 0.0);
      }
    } else if (!widget.success && oldWidget.success) {
      _hapticFiredForSuccess = false;
      _checkCtrl.value = 0.0;
    }
  }

  void _onCheckStatus(AnimationStatus status) {
    if (status == AnimationStatus.completed && mounted && widget.success) {
      _fireSuccessHapticOnce();
    }
  }

  void _fireSuccessHapticOnce() {
    if (_hapticFiredForSuccess || !widget.successHaptic) return;
    _hapticFiredForSuccess = true;
    HapticFeedback.mediumImpact();
  }

  @override
  void dispose() {
    _checkCtrl.removeStatusListener(_onCheckStatus);
    _checkAnim.dispose();
    _checkCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final buttonHeight = widget.height < ShodashaTheme.minTarget
        ? ShodashaTheme.minTarget
        : widget.height;
    final effectiveBusy = widget.busy || _asyncBusy;
    final hasHandler = widget.onPressedAsync != null || widget.onPressed != null;
    final interactive = !effectiveBusy && !widget.success && hasHandler;
    final keepActiveFill = effectiveBusy || widget.success;

    final isDark = ShodashaTheme.isDark(context);
    final primaryBlue =
        isDark ? ShodashaTheme.blueAccentDark : ShodashaTheme.blue;
    final solidBlue = ShodashaTheme.blue;
    final surfaceColor = ShodashaTheme.surfaceOf(context);
    final borderColor = ShodashaTheme.borderOf(context);
    final mutedColor = ShodashaTheme.mutedOf(context);
    final inkColor = ShodashaTheme.inkOf(context);

    final fill = switch (widget.kind) {
      AppButtonKind.money =>
        widget.skyBlue ? solidBlue : ShodashaTheme.greenDark,
      AppButtonKind.primary => solidBlue,
      AppButtonKind.danger => ShodashaTheme.danger,
      AppButtonKind.secondary => surfaceColor,
      AppButtonKind.ghost => Colors.transparent,
    };
    final foreground = switch (widget.kind) {
      AppButtonKind.money ||
      AppButtonKind.primary ||
      AppButtonKind.danger => Colors.white,
      AppButtonKind.secondary || AppButtonKind.ghost => primaryBlue,
    };
    final disabledFill =
        widget.kind == AppButtonKind.secondary ||
                widget.kind == AppButtonKind.ghost
            ? fill
            : borderColor;

    final style = ButtonStyle(
      backgroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled)) {
          return keepActiveFill ? fill : disabledFill;
        }
        return fill;
      }),
      foregroundColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.disabled) && !keepActiveFill) {
          return mutedColor;
        }
        return foreground;
      }),
      overlayColor: WidgetStateProperty.resolveWith((states) {
        if (states.contains(WidgetState.pressed)) {
          return foreground.withValues(alpha: 0.14);
        }
        if (states.contains(WidgetState.focused)) {
          return foreground.withValues(alpha: 0.08);
        }
        return null;
      }),
      side: WidgetStateProperty.resolveWith((states) {
        if (widget.kind == AppButtonKind.secondary) {
          return BorderSide(
            color: states.contains(WidgetState.disabled) && !keepActiveFill
                ? borderColor
                : primaryBlue,
          );
        }
        if (widget.kind == AppButtonKind.ghost) return BorderSide.none;
        if (states.contains(WidgetState.focused)) {
          return BorderSide(color: inkColor, width: 2);
        }
        return BorderSide.none;
      }),
      elevation: const WidgetStatePropertyAll(0),
      shadowColor: const WidgetStatePropertyAll(Colors.transparent),
      minimumSize: WidgetStatePropertyAll(
        Size(interactive ? ShodashaTheme.minTarget : 0, buttonHeight),
      ),
      padding: const WidgetStatePropertyAll(
        EdgeInsets.symmetric(horizontal: 20, vertical: 10),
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
      animationDuration: reduceMotion ? Duration.zero : AppMotion.press,
    );

    final Widget innerState = effectiveBusy
        ? KeyedSubtree(
            key: const ValueKey('app-btn-busy'),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                SizedBox(
                  width: 20,
                  height: 20,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: foreground,
                  ),
                ),
                if (widget.busyLabel != null) ...[
                  const SizedBox(width: AppSpacing.sm),
                  Flexible(
                    child: Text(
                      widget.busyLabel!,
                      softWrap: true,
                      textAlign: TextAlign.center,
                    ),
                  ),
                ],
              ],
            ),
          )
        : widget.success
            ? KeyedSubtree(
                key: const ValueKey('app-btn-success'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DrawnCheckMark(
                      progress: _checkAnim,
                      color: foreground,
                      size: 20,
                    ),
                    const SizedBox(width: AppSpacing.sm),
                    Flexible(
                      child: SuccessShiftLabel(
                        animation: _checkAnim,
                        reduceMotion: reduceMotion,
                        child: Text(
                          widget.successLabel ?? widget.label,
                          softWrap: true,
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ),
                  ],
                ),
              )
            : KeyedSubtree(
                key: const ValueKey('app-btn-idle'),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (widget.icon != null) ...[
                      Icon(widget.icon, size: 20),
                      const SizedBox(width: AppSpacing.sm),
                    ],
                    Flexible(
                      child: Text(
                        widget.label,
                        softWrap: true,
                        textAlign: TextAlign.center,
                      ),
                    ),
                  ],
                ),
              );

    final content = AnimatedSwitcher(
      duration: reduceMotion
          ? AppMotion.fast
          : (widget.success ? AppMotion.normal : AppMotion.toastIn),
      reverseDuration: reduceMotion ? AppMotion.fast : AppMotion.toastIn,
      switchInCurve: AppMotion.easeOut,
      switchOutCurve: AppMotion.easeOut,
      layoutBuilder: centeredButtonSwitcherLayout,
      transitionBuilder: (child, anim) => FadeTransition(
        opacity: anim,
        child: child,
      ),
      child: innerState,
    );

    final VoidCallback? onTap = interactive ? _handleTap : null;

    final button = switch (widget.kind) {
      AppButtonKind.secondary => OutlinedButton(
          onPressed: onTap,
          style: style,
          child: content,
        ),
      AppButtonKind.ghost => TextButton(
          onPressed: onTap,
          style: style,
          child: content,
        ),
      AppButtonKind.money ||
      AppButtonKind.primary ||
      AppButtonKind.danger => FilledButton(
          onPressed: onTap,
          style: style,
          child: content,
        ),
    };

    final activeLabel = effectiveBusy
        ? (widget.busyLabel ?? widget.label)
        : widget.success
            ? (widget.successLabel ?? widget.label)
            : widget.label;
    final semanticValue = effectiveBusy
        ? 'Busy'
        : widget.success
            ? 'Success'
            : null;

    return Semantics(
      button: true,
      enabled: interactive,
      liveRegion: effectiveBusy || widget.success,
      label: activeLabel,
      value: semanticValue,
      child: ExcludeSemantics(
        child: _PressScaleWrap(
          enabled: interactive,
          child: ConstrainedBox(
            constraints: BoxConstraints(
              minWidth: widget.expand ? double.infinity : 0,
              minHeight: buttonHeight,
            ),
            child: SizedBox(
              width: widget.expand ? double.infinity : null,
              child: button,
            ),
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
  void didUpdateWidget(_PressScaleWrap oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!widget.enabled && _pressed) {
      _pressed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return Listener(
      onPointerDown: widget.enabled
          ? (_) {
              HapticFeedback.lightImpact();
              setState(() => _pressed = true);
            }
          : null,
      onPointerUp: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      onPointerCancel: widget.enabled
          ? (_) => setState(() => _pressed = false)
          : null,
      child: AnimatedScale(
        scale: _pressed && !reduceMotion ? 0.97 : 1.0,
        duration: reduceMotion ? Duration.zero : AppMotion.press,
        curve: AppMotion.spring,
        child: widget.child,
      ),
    );
  }
}
