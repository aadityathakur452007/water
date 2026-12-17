import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';
import 'dew_flow.dart';

/// Dew switch: `48×28` recessed well, left-to-right liquid hue bead fill
/// (`360ms` `AppMotion.spring`), and a `22px` white glass knob that stretches
/// `+5px` on press (`140ms`), inside a `48×48` touch target.
class AppSwitch extends StatefulWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor = ShodashaTheme.blue,
    this.tone,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;
  final AppGlassTone? tone;
  final String? semanticLabel;

  @override
  State<AppSwitch> createState() => _AppSwitchState();
}

class _AppSwitchState extends State<AppSwitch> {
  bool _pressed = false;

  AppGlassTone get _resolvedTone {
    if (widget.tone != null) return widget.tone!;
    if (widget.activeColor == ShodashaTheme.green ||
        widget.activeColor == ShodashaTheme.greenDark ||
        widget.activeColor == ShodashaTheme.success) {
      return AppGlassTone.green;
    }
    if (widget.activeColor == ShodashaTheme.danger ||
        widget.activeColor == ShodashaTheme.dangerDark) {
      return AppGlassTone.red;
    }
    return AppGlassTone.blue;
  }

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onChanged != null;
    final fillSpec = AppGlassToneSpec.of(_resolvedTone);
    final fillDur = reduce ? Duration.zero : AppMotion.switchFill;
    final pressDur = reduce ? Duration.zero : AppMotion.press;
    final knobWidth = _pressed && enabled && !reduce ? 27.0 : 22.0;

    return Semantics(
      toggled: widget.value,
      enabled: enabled,
      label: widget.semanticLabel,
      child: ExcludeSemantics(
        child: Listener(
          onPointerDown: enabled ? (_) => setState(() => _pressed = true) : null,
          onPointerUp: enabled ? (_) => setState(() => _pressed = false) : null,
          onPointerCancel: enabled
              ? (_) => setState(() => _pressed = false)
              : null,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: enabled
                ? () {
                    HapticFeedback.selectionClick();
                    widget.onChanged!(!widget.value);
                  }
                : null,
            child: ConstrainedBox(
              constraints: const BoxConstraints(
                minWidth: ShodashaTheme.minTarget,
                minHeight: ShodashaTheme.minTarget,
              ),
              child: Center(
                child: Opacity(
                  opacity: enabled ? 1.0 : 0.45,
                  child: SizedBox(
                    width: 48,
                    height: 28,
                    child: DecoratedBox(
                      decoration: BoxDecoration(
                        color: ShodashaTheme.well,
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: const Color(0x0A000000),
                          width: 0.5,
                        ),
                        boxShadow: const [
                          BoxShadow(
                            color: Color(0x1F000000),
                            blurRadius: 2,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                      child: ClipRRect(
                        borderRadius: BorderRadius.circular(999),
                        child: Stack(
                          children: [
                            // Flush liquid hue bead fill entering from the left
                            Positioned.fill(
                              child: Align(
                                alignment: Alignment.centerLeft,
                                child: TweenAnimationBuilder<double>(
                                  tween: Tween<double>(
                                    end: widget.value ? 1.0 : 0.0,
                                  ),
                                  duration: fillDur,
                                  curve: AppMotion.spring,
                                  builder: (context, t, _) {
                                    if (t <= 0.01) {
                                      return const SizedBox.shrink();
                                    }
                                    return FractionallySizedBox(
                                      widthFactor: t.clamp(0.0, 1.0),
                                      heightFactor: 1.0,
                                      child: DecoratedBox(
                                        decoration: BoxDecoration(
                                          borderRadius:
                                              BorderRadius.circular(999),
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            colors: [
                                              fillSpec.top,
                                              fillSpec.mid,
                                              fillSpec.bottom,
                                            ],
                                          ),
                                        ),
                                      ),
                                    );
                                  },
                                ),
                              ),
                            ),
                            // White Dew glass knob stretching +5px on press
                            Padding(
                              padding: const EdgeInsets.all(3),
                              child: AnimatedAlign(
                                alignment: widget.value
                                    ? Alignment.centerRight
                                    : Alignment.centerLeft,
                                duration: fillDur,
                                curve: AppMotion.spring,
                                child: AnimatedContainer(
                                  duration: pressDur,
                                  curve: AppMotion.spring,
                                  width: knobWidth,
                                  height: 22,
                                  child: const DewBeadSurface(
                                    tone: AppGlassTone.white,
                                    borderRadius: BorderRadius.all(
                                      Radius.circular(999),
                                    ),
                                    shadowEnabled: true,
                                    child: SizedBox.expand(),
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
        ),
      ),
    );
  }
}

/// Tactile stepper pairing crisp `48dp` `-` / `+` buttons (`0.97` press sink)
/// with a Dew white bead [DewFlow] readout capsule.
class AppStepper extends StatelessWidget {
  const AppStepper({
    super.key,
    required this.value,
    required this.onChanged,
    this.min = 0,
    this.max = 100,
    this.step = 1,
    this.unitLabel,
    this.semanticLabel,
  });

  final int value;
  final ValueChanged<int>? onChanged;
  final int min;
  final int max;
  final int step;
  final String? unitLabel;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final formatted = unitLabel == null ? '$value' : '$value $unitLabel';
    final canDecrement = onChanged != null && value > min;
    final canIncrement = onChanged != null && value < max;

    return Semantics(
      label: semanticLabel,
      value: formatted,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          DewBeadSurface(
            tone: AppGlassTone.white,
            borderRadius: BorderRadius.circular(999),
            shadowEnabled: false,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            child: ConstrainedBox(
              constraints: const BoxConstraints(minWidth: 24),
              child: Center(
                child: DewFlow(
                  value: value,
                  format: (_) => formatted,
                  style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w700,
                    color: ShodashaTheme.ink,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            decoration: BoxDecoration(
              color: InkColors.paper,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: InkColors.ring),
              boxShadow: InkColors.paperShadow,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StepperIconButton(
                  icon: AppIcons.minus,
                  tooltip: 'Decrease',
                  onTap: canDecrement
                      ? () {
                          HapticFeedback.selectionClick();
                          final next = (value - step).clamp(min, max);
                          onChanged!(next);
                        }
                      : null,
                ),
                Container(
                  width: 1,
                  height: 20,
                  color: InkColors.seam,
                ),
                _StepperIconButton(
                  icon: AppIcons.plus,
                  tooltip: 'Increase',
                  onTap: canIncrement
                      ? () {
                          HapticFeedback.selectionClick();
                          final next = (value + step).clamp(min, max);
                          onChanged!(next);
                        }
                      : null,
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _StepperIconButton extends StatefulWidget {
  const _StepperIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  State<_StepperIconButton> createState() => _StepperIconButtonState();
}

class _StepperIconButtonState extends State<_StepperIconButton> {
  bool _pressed = false;

  @override
  Widget build(BuildContext context) {
    final reduce = MediaQuery.disableAnimationsOf(context);
    final enabled = widget.onTap != null;
    return Tooltip(
      message: widget.tooltip,
      child: Listener(
        onPointerDown: enabled ? (_) => setState(() => _pressed = true) : null,
        onPointerUp: enabled ? (_) => setState(() => _pressed = false) : null,
        onPointerCancel: enabled
            ? (_) => setState(() => _pressed = false)
            : null,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _pressed && !reduce ? 0.97 : 1.0,
            duration: reduce ? Duration.zero : AppMotion.press,
            curve: AppMotion.spring,
            child: SizedBox(
              width: ShodashaTheme.minTarget,
              height: ShodashaTheme.minTarget,
              child: Center(
                child: AppIcon(
                  widget.icon,
                  size: 18,
                  color: enabled ? ShodashaTheme.ink : ShodashaTheme.muted,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}
