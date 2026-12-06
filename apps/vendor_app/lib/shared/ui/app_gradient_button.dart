import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../core/theme.dart';

enum _ButtonVisualState { idle, pressed, busy, disabled }

/// Shared emerald-gradient liquid-glass CTA with explicit visual state machine.
class AppGradientButton extends StatefulWidget {
  const AppGradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon = Icons.arrow_forward_rounded,
    this.busy = false,
    this.enabled = true,
    this.pill = true,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData icon;
  final bool busy;
  final bool enabled;
  final bool pill;

  @override
  State<AppGradientButton> createState() => _AppGradientButtonState();
}

class _AppGradientButtonState extends State<AppGradientButton> {
  bool _pressed = false;

  _ButtonVisualState get _visualState {
    if (widget.busy) return _ButtonVisualState.busy;
    if (!widget.enabled || widget.onTap == null) {
      return _ButtonVisualState.disabled;
    }
    return _pressed ? _ButtonVisualState.pressed : _ButtonVisualState.idle;
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    final state = _visualState;
    final interactive =
        state == _ButtonVisualState.idle || state == _ButtonVisualState.pressed;
    final activeSurface = state != _ButtonVisualState.disabled;

    return Semantics(
      button: true,
      enabled: interactive,
      label: widget.label,
      value: state == _ButtonVisualState.busy ? 'Busy' : null,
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
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: interactive
                ? () {
                    HapticFeedback.lightImpact();
                    widget.onTap!();
                  }
                : null,
            child: AnimatedScale(
              scale: state == _ButtonVisualState.pressed && !reduceMotion
                  ? 0.97
                  : 1.0,
              duration: reduceMotion
                  ? Duration.zero
                  : Duration(
                      milliseconds:
                          state == _ButtonVisualState.pressed ? 100 : 180,
                    ),
              curve: AppMotion.easeOut,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
                ),
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(
                      widget.pill ? 999 : ShodashaTheme.radiusSm,
                    ),
                    gradient: activeSurface
                        ? const LinearGradient(
                            begin: Alignment.topLeft,
                            end: Alignment.bottomRight,
                            colors: [
                              ShodashaTheme.emeraldBright,
                              ShodashaTheme.emerald,
                            ],
                          )
                        : null,
                    color: activeSurface ? null : ShodashaTheme.border,
                    border: activeSurface
                        ? Border.all(
                            color: Colors.white.withValues(alpha: 0.42),
                            width: 1,
                          )
                        : null,
                    boxShadow: activeSurface
                        ? [
                            BoxShadow(
                              color:
                                  ShodashaTheme.emerald.withValues(alpha: 0.24),
                              blurRadius: 14,
                              offset: const Offset(0, 5),
                            ),
                          ]
                        : null,
                  ),
                  child: Padding(
                    padding: widget.pill
                        ? const EdgeInsets.fromLTRB(22, 8, 8, 8)
                        : const EdgeInsets.symmetric(
                            horizontal: 20,
                            vertical: 12,
                          ),
                    child: Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        if (widget.pill)
                          Expanded(
                            child: Center(
                              child: _labelOrSpinner(state, activeSurface),
                            ),
                          )
                        else ...[
                          Flexible(
                            child: _labelOrSpinner(state, activeSurface),
                          ),
                          if (state != _ButtonVisualState.busy)
                            const SizedBox(width: 8),
                        ],
                        if (state != _ButtonVisualState.busy)
                          widget.pill
                              ? Container(
                                  width: 36,
                                  height: 36,
                                  decoration: BoxDecoration(
                                    shape: BoxShape.circle,
                                    color: activeSurface
                                        ? Colors.white.withValues(alpha: 0.18)
                                        : Colors.white.withValues(alpha: 0.5),
                                  ),
                                  child: Icon(
                                    widget.icon,
                                    size: 18,
                                    color: activeSurface
                                        ? Colors.white
                                        : ShodashaTheme.muted,
                                  ),
                                )
                              : Icon(
                                  widget.icon,
                                  size: 17,
                                  color: activeSurface
                                      ? Colors.white
                                      : ShodashaTheme.muted,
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

  Widget _labelOrSpinner(_ButtonVisualState state, bool activeSurface) {
    if (state == _ButtonVisualState.busy) {
      return const SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white),
      );
    }
    return Text(
      widget.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15.5,
        fontWeight: FontWeight.w700,
        color: activeSurface ? Colors.white : ShodashaTheme.muted,
      ),
    );
  }
}
