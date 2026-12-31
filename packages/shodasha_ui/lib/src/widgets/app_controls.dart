import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'dew_flow.dart';

/// Shared Dew switch with clean platform semantics and haptic feedback.
class AppSwitch extends StatelessWidget {
  const AppSwitch({
    super.key,
    required this.value,
    required this.onChanged,
    this.activeColor = ShodashaTheme.blue,
    this.semanticLabel,
  });

  final bool value;
  final ValueChanged<bool>? onChanged;
  final Color activeColor;
  final String? semanticLabel;

  @override
  Widget build(BuildContext context) {
    final control = Switch.adaptive(
      value: value,
      activeTrackColor: activeColor,
      activeThumbColor: Colors.white,
      inactiveThumbColor: Colors.white,
      inactiveTrackColor: ShodashaTheme.borderOf(context),
      trackOutlineColor: const WidgetStatePropertyAll(Colors.transparent),
      onChanged: onChanged == null
          ? null
          : (next) {
              HapticFeedback.selectionClick();
              onChanged!(next);
            },
    );

    if (semanticLabel == null || semanticLabel!.isEmpty) {
      return control;
    }
    return Semantics(
      label: semanticLabel,
      toggled: value,
      child: control,
    );
  }
}

/// Tactile stepper pairing crisp `44dp` `-` / `+` buttons with an animated
/// [DewFlow] readout capsule.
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
    final borderColor = ShodashaTheme.borderOf(context);
    final surfaceColor = ShodashaTheme.surfaceOf(context);
    final inkColor = ShodashaTheme.inkOf(context);

    return Semantics(
      label: semanticLabel,
      value: formatted,
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            constraints: const BoxConstraints(minWidth: 44),
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
            decoration: BoxDecoration(
              color: ShodashaTheme.blueTintOf(context),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: ShodashaTheme.blueAccentOf(context).withValues(
                  alpha: 0.28,
                ),
              ),
            ),
            alignment: Alignment.center,
            child: DewFlow(
              value: value,
              format: (_) => formatted,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w800,
                color: inkColor,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Container(
            decoration: BoxDecoration(
              color: surfaceColor,
              borderRadius: BorderRadius.circular(999),
              border: Border.all(color: borderColor),
              boxShadow: ShodashaTheme.subtleCardShadow,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _StepperIconButton(
                  icon: Icons.remove_rounded,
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
                  color: borderColor,
                ),
                _StepperIconButton(
                  icon: Icons.add_rounded,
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

class _StepperIconButton extends StatelessWidget {
  const _StepperIconButton({
    required this.icon,
    required this.tooltip,
    required this.onTap,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: tooltip,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(999),
        child: SizedBox(
          width: ShodashaTheme.minTarget,
          height: ShodashaTheme.minTarget,
          child: Icon(
            icon,
            size: 19,
            color: onTap == null
                ? ShodashaTheme.mutedOf(context)
                : ShodashaTheme.inkOf(context),
          ),
        ),
      ),
    );
  }
}
