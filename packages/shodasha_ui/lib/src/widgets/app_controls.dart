import 'package:flutter/services.dart';
import 'package:g1455/g1455.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'dew_flow.dart';

/// Shared `g1455` GPU Liquid Glass switch with stretchable clear drop and Dew
/// brand blue active tint.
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
    final reduce = MediaQuery.disableAnimationsOf(context);
    return GlassSwitch(
      value: value,
      onChanged: onChanged == null
          ? null
          : (next) {
              HapticFeedback.selectionClick();
              onChanged!(next);
            },
      activeColor: activeColor,
      dropMotion: reduce ? GlassDropMotion.none : null,
      semanticLabel: semanticLabel,
    );
  }
}

/// Tactile stepper pairing `g1455` `GlassStepper` with a crisp animated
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
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          constraints: const BoxConstraints(minWidth: 44),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
          decoration: BoxDecoration(
            color: ShodashaTheme.blueTint.withValues(alpha: 0.72),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: ShodashaTheme.blue.withValues(alpha: 0.22),
            ),
          ),
          alignment: Alignment.center,
          child: DewFlow(
            value: value,
            format: (_) => formatted,
            style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w800,
              color: ShodashaTheme.ink,
            ),
          ),
        ),
        const SizedBox(width: 10),
        GlassStepper(
          value: value.toDouble(),
          min: min.toDouble(),
          max: max.toDouble(),
          step: step.toDouble(),
          finish: GlassFinish.regularLight,
          semanticLabel: semanticLabel,
          onChanged: onChanged == null
              ? null
              : (next) {
                  HapticFeedback.selectionClick();
                  onChanged!(next.round());
                },
        ),
      ],
    );
  }
}
