import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'glass_host.dart';

enum _ButtonVisualState { idle, pressed, busy, disabled }

/// Shared Dew-calibrated Liquid Glass CTA with explicit visual state machine,
/// weighted `140ms` press sink, and subtle water-ripple feedback.
class AppGradientButton extends StatefulWidget {
  const AppGradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon = Icons.arrow_forward_rounded,
    this.busy = false,
    this.enabled = true,
    this.pill = true,
    this.tone = AppGlassTone.blue,
  });

  final String label;
  final VoidCallback? onTap;
  final IconData icon;
  final bool busy;
  final bool enabled;
  final bool pill;
  final AppGlassTone tone;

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
    final spec = AppGlassToneSpec.of(widget.tone);
    final pressDuration = reduceMotion ? Duration.zero : AppMotion.press;
    final radius = BorderRadius.circular(widget.pill ? 999 : ShodashaTheme.radius);
    final pressed = state == _ButtonVisualState.pressed;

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
              scale: pressed && !reduceMotion ? 0.97 : 1.0,
              duration: pressDuration,
              curve: AppMotion.spring,
              child: ConstrainedBox(
                constraints: const BoxConstraints(
                  minHeight: ShodashaTheme.minTarget,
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
                      color: activeSurface ? null : spec.disabled,
                      border: Border.all(
                        color: activeSurface
                            ? spec.edge
                            : ShodashaTheme.border,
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
                        if (activeSurface)
                          Positioned.fill(
                            child: IgnorePointer(
                              child: GlassSurface(
                                borderRadius: radius,
                                labelled: false,
                                ripple: interactive && !reduceMotion
                                    ? kShodashaWaterRipple
                                    : null,
                                finish: GlassFinish.clear.copyWith(
                                  tint: spec.glassTint.withValues(alpha: 0.16),
                                ),
                                child: const SizedBox.expand(),
                              ),
                            ),
                          ),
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
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: [
                              if (widget.pill)
                                Expanded(
                                  child: Center(
                                    child: _labelOrSpinner(
                                      state,
                                      activeSurface,
                                      spec,
                                    ),
                                  ),
                                )
                              else ...[
                                _labelOrSpinner(state, activeSurface, spec),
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
                                              ? Colors.white
                                                  .withValues(alpha: 0.20)
                                              : Colors.white
                                                  .withValues(alpha: 0.55),
                                          border: Border.all(
                                            color: Colors.white
                                                .withValues(alpha: 0.36),
                                            width: 0.8,
                                          ),
                                        ),
                                        child: Icon(
                                          widget.icon,
                                          size: 18,
                                          color: activeSurface
                                              ? spec.foreground
                                              : ShodashaTheme.muted,
                                          shadows: activeSurface &&
                                                  spec.inkShadow != null
                                              ? [spec.inkShadow!]
                                              : null,
                                        ),
                                      )
                                    : Icon(
                                        widget.icon,
                                        size: 17,
                                        color: activeSurface
                                            ? spec.foreground
                                            : ShodashaTheme.muted,
                                        shadows: activeSurface &&
                                                spec.inkShadow != null
                                            ? [spec.inkShadow!]
                                            : null,
                                      ),
                            ],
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

  Widget _labelOrSpinner(
    _ButtonVisualState state,
    bool activeSurface,
    AppGlassToneSpec spec,
  ) {
    if (state == _ButtonVisualState.busy) {
      return SizedBox(
        width: 20,
        height: 20,
        child: CircularProgressIndicator(
          strokeWidth: 2,
          color: spec.foreground,
        ),
      );
    }
    return Text(
      widget.label,
      maxLines: 1,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        fontSize: 15,
        fontWeight: FontWeight.w700,
        color: activeSurface ? spec.foreground : ShodashaTheme.muted,
        letterSpacing: 0.1,
        shadows: activeSurface && spec.inkShadow != null
            ? [spec.inkShadow!]
            : null,
      ),
    );
  }
}
