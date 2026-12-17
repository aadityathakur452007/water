import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

enum _ButtonVisualState { idle, pressed, busy, disabled }

/// Shared Dew-calibrated Liquid Glass CTA with explicit visual state machine,
/// 5-layer radial gloss/pool/sink surface, and weighted `140ms` press feedback.
class AppGradientButton extends StatefulWidget {
  const AppGradientButton({
    super.key,
    required this.label,
    required this.onTap,
    this.icon = AppIcons.forward,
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
    final isBusy = state == _ButtonVisualState.busy;
    final spec = AppGlassToneSpec.of(widget.tone);
    final pressDuration = reduceMotion ? Duration.zero : AppMotion.press;
    final radius = BorderRadius.circular(widget.pill ? 999 : 14);
    final pressed = state == _ButtonVisualState.pressed;
    final inkShadows =
        activeSurface && spec.inkShadow != null ? [spec.inkShadow!] : null;

    return Semantics(
      button: true,
      enabled: interactive,
      label: widget.label,
      value: isBusy ? 'Busy' : null,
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
                child: DewBeadSurface(
                  tone: widget.tone,
                  borderRadius: radius,
                  pressed: pressed,
                  enabled: activeSurface,
                  padding: widget.pill
                      ? const EdgeInsets.fromLTRB(20, 10, 12, 10)
                      : const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Flexible(
                        child: Text(
                          widget.label,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                            color: spec.foreground,
                            shadows: inkShadows,
                          ),
                        ),
                      ),
                      const SizedBox(width: 8),
                      AnimatedSwitcher(
                        duration: reduceMotion ? Duration.zero : AppMotion.fast,
                        child: isBusy
                            ? SizedBox(
                                key: const ValueKey('busy'),
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: spec.foreground,
                                ),
                              )
                            : Container(
                                key: const ValueKey('icon'),
                                width: widget.pill ? 28 : 20,
                                height: widget.pill ? 28 : 20,
                                decoration: widget.pill
                                    ? BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: spec.foreground
                                            .withValues(alpha: 0.16),
                                      )
                                    : null,
                                alignment: Alignment.center,
                                child: AppIcon(
                                  widget.icon,
                                  size: 16,
                                  color: spec.foreground,
                                  shadows: inkShadows,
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
    );
  }
}
