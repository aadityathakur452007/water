import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'button_motion_parts.dart';

enum _ButtonVisualState { idle, pressed, busy, success, disabled }

/// Shared Dew-calibrated Liquid Glass CTA with explicit visual state machine,
/// weighted `140ms` pointer-down press sink, and hue-preserving success morph.
class AppGradientButton extends StatefulWidget {
  const AppGradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.onTapAsync,
    this.icon = Icons.arrow_forward_rounded,
    this.busy = false,
    this.success = false,
    this.busyLabel,
    this.successLabel,
    this.successHaptic = true,
    this.enabled = true,
    this.pill = true,
    this.tone = AppGlassTone.blue,
  });

  final String label;
  final VoidCallback? onTap;
  final Future<void> Function()? onTapAsync;
  final IconData icon;
  final bool busy;
  final bool success;
  final String? busyLabel;
  final String? successLabel;
  final bool successHaptic;
  final bool enabled;
  final bool pill;
  final AppGlassTone tone;

  @override
  State<AppGradientButton> createState() => _AppGradientButtonState();
}

class _AppGradientButtonState extends State<AppGradientButton>
    with SingleTickerProviderStateMixin {
  bool _pressed = false;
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

  _ButtonVisualState get _visualState {
    if (widget.busy || _asyncBusy) return _ButtonVisualState.busy;
    if (widget.success) return _ButtonVisualState.success;
    if (!widget.enabled || (widget.onTapAsync == null && widget.onTap == null)) {
      return _ButtonVisualState.disabled;
    }
    return _pressed ? _ButtonVisualState.pressed : _ButtonVisualState.idle;
  }

  Future<void> _handleTap() async {
    if (widget.busy || _asyncBusy || widget.success) return;
    if (widget.onTapAsync != null) {
      setState(() {
        _pressed = false;
        _asyncBusy = true;
      });
      try {
        await widget.onTapAsync!();
      } finally {
        if (mounted) setState(() => _asyncBusy = false);
      }
      return;
    }
    widget.onTap?.call();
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
  void didUpdateWidget(AppGradientButton oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.busy || widget.success || !widget.enabled || widget.onTap == null) {
      _pressed = false;
    }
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
    final state = _visualState;
    final interactive =
        state == _ButtonVisualState.idle || state == _ButtonVisualState.pressed;
    final activeSurface = state != _ButtonVisualState.disabled;
    final spec = AppGlassToneSpec.of(widget.tone);
    final pressDuration = reduceMotion ? Duration.zero : AppMotion.press;
    final radius = BorderRadius.circular(widget.pill ? 999 : ShodashaTheme.radius);
    final pressed = state == _ButtonVisualState.pressed;

    final activeLabel = switch (state) {
      _ButtonVisualState.busy => widget.busyLabel ?? widget.label,
      _ButtonVisualState.success => widget.successLabel ?? widget.label,
      _ => widget.label,
    };
    final semanticValue = switch (state) {
      _ButtonVisualState.busy => 'Busy',
      _ButtonVisualState.success => 'Success',
      _ => null,
    };

    return Semantics(
      button: true,
      enabled: interactive,
      liveRegion:
          state == _ButtonVisualState.busy ||
          state == _ButtonVisualState.success,
      label: activeLabel,
      value: semanticValue,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: interactive
              ? (_) {
                  HapticFeedback.lightImpact();
                  setState(() => _pressed = true);
                }
              : null,
          onPointerUp: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          onPointerCancel: interactive
              ? (_) => setState(() => _pressed = false)
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: interactive ? _handleTap : null,
            child: AnimatedScale(
              scale: pressed && !reduceMotion ? 0.97 : 1.0,
              duration: pressDuration,
              curve: AppMotion.spring,
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  minHeight: widget.pill ? 52 : ShodashaTheme.minTarget,
                ),
                child: ClipRRect(
                  borderRadius: radius,
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      borderRadius: radius,
                      gradient: activeSurface
                          ? LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              colors: [spec.top, spec.mid, spec.bottom],
                              stops: const [0.0, 0.55, 1.0],
                            )
                          : null,
                      color: activeSurface
                          ? null
                          : (ShodashaTheme.isDark(context)
                              ? ShodashaTheme.surfaceElevatedDark
                              : spec.disabled),
                      border: Border.all(
                        color: activeSurface
                            ? spec.edge
                            : ShodashaTheme.borderOf(context),
                        width: 0.9,
                      ),
                      boxShadow: activeSurface
                          ? [
                              BoxShadow(
                                color: spec.shadow,
                                blurRadius: pressed ? 9 : 16,
                                offset: Offset(0, pressed ? 2 : 6),
                              ),
                            ]
                          : null,
                    ),
                    child: Stack(
                      alignment: Alignment.center,
                      children: [
                        // Dew upper specular gloss highlight; softens while pressed.
                        if (activeSurface)
                          Positioned(
                            top: 1.5,
                            left: 8,
                            right: 8,
                            height: 18,
                            child: IgnorePointer(
                              child: AnimatedOpacity(
                                opacity: pressed ? 0.35 : 0.82,
                                duration: pressDuration,
                                curve: AppMotion.spring,
                                child: DecoratedBox(
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(999),
                                    gradient: LinearGradient(
                                      begin: Alignment.topCenter,
                                      end: Alignment.bottomCenter,
                                      colors: [
                                        spec.gloss,
                                        const Color(0x00FFFFFF),
                                      ],
                                    ),
                                  ),
                                ),
                              ),
                            ),
                          ),
                        Padding(
                          padding: widget.pill
                              ? const EdgeInsets.fromLTRB(22, 8, 8, 8)
                              : const EdgeInsets.symmetric(
                                  horizontal: 20,
                                  vertical: 12,
                                ),
                          child: ConstrainedBox(
                            constraints: BoxConstraints(
                              minHeight: widget.pill ? 36 : 24,
                            ),
                            child: AnimatedSwitcher(
                              duration: reduceMotion
                                  ? AppMotion.fast
                                  : (state == _ButtonVisualState.success
                                      ? AppMotion.normal
                                      : AppMotion.toastIn),
                              reverseDuration:
                                  reduceMotion ? AppMotion.fast : AppMotion.toastIn,
                              switchInCurve: AppMotion.easeOut,
                              switchOutCurve: AppMotion.easeOut,
                              layoutBuilder: centeredButtonSwitcherLayout,
                              transitionBuilder: (child, anim) =>
                                  FadeTransition(opacity: anim, child: child),
                              child: _stateRow(
                                state: state,
                                activeSurface: activeSurface,
                                spec: spec,
                                reduceMotion: reduceMotion,
                              ),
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
      ),
    );
  }

  Widget _stateRow({
    required _ButtonVisualState state,
    required bool activeSurface,
    required AppGlassToneSpec spec,
    required bool reduceMotion,
  }) {
    if (state == _ButtonVisualState.busy) {
      return KeyedSubtree(
        key: const ValueKey('grad-btn-busy'),
        child: Padding(
          // Balance left/right padding visually while trailing circle is hidden.
          padding: EdgeInsets.only(right: widget.pill ? 14 : 0),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: spec.foreground,
                ),
              ),
              if (widget.busyLabel != null) ...[
                const SizedBox(width: AppSpacing.sm),
                Flexible(
                  child: _labelText(
                    widget.busyLabel!,
                    activeSurface: activeSurface,
                    spec: spec,
                  ),
                ),
              ],
            ],
          ),
        ),
      );
    }

    if (state == _ButtonVisualState.success) {
      final text = SuccessShiftLabel(
        animation: _checkAnim,
        reduceMotion: reduceMotion,
        child: _labelText(
          widget.successLabel ?? widget.label,
          activeSurface: activeSurface,
          spec: spec,
        ),
      );
      final check = DrawnCheckMark(
        progress: _checkAnim,
        color: spec.foreground,
        size: 18,
      );
      return KeyedSubtree(
        key: const ValueKey('grad-btn-success'),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            if (widget.pill)
              Expanded(child: Center(heightFactor: 1.0, child: text))
            else ...[
              Flexible(child: text),
              const SizedBox(width: 8),
            ],
            if (widget.pill)
              _trailingCircle(activeSurface: activeSurface, child: check)
            else
              check,
          ],
        ),
      );
    }

    final text = _labelText(
      widget.label,
      activeSurface: activeSurface,
      spec: spec,
    );
    final iconWidget = Icon(
      widget.icon,
      size: widget.pill ? 18 : 17,
      color: activeSurface ? spec.foreground : ShodashaTheme.muted,
      shadows: activeSurface && spec.inkShadow != null
          ? [spec.inkShadow!]
          : null,
    );

    return KeyedSubtree(
      key: const ValueKey('grad-btn-idle'),
      child: Row(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          if (widget.pill)
            Expanded(child: Center(heightFactor: 1.0, child: text))
          else ...[
            Flexible(child: text),
            const SizedBox(width: 8),
          ],
          if (widget.pill)
            _trailingCircle(activeSurface: activeSurface, child: iconWidget)
          else
            iconWidget,
        ],
      ),
    );
  }

  Widget _trailingCircle({required bool activeSurface, required Widget child}) {
    return Container(
      width: 36,
      height: 36,
      alignment: Alignment.center,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: activeSurface
            ? Colors.white.withValues(alpha: 0.20)
            : Colors.white.withValues(alpha: 0.55),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.36),
          width: 0.8,
        ),
      ),
      child: child,
    );
  }

  Widget _labelText(
    String text, {
    required bool activeSurface,
    required AppGlassToneSpec spec,
  }) {
    return Builder(
      builder: (context) => Text(
        text,
        softWrap: true,
        textAlign: TextAlign.center,
        style: TextStyle(
          fontSize: 15,
          fontWeight: FontWeight.w700,
          color: activeSurface ? spec.foreground : ShodashaTheme.mutedOf(context),
          letterSpacing: 0.1,
          shadows: activeSurface && spec.inkShadow != null
              ? [spec.inkShadow!]
              : null,
        ),
      ),
    );
  }
}
