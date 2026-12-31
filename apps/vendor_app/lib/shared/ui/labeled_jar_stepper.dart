import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

/// Compact mobile stepper relocated from the retired Daily Jar Sheet for
/// quick jar & empty-return counting inside bottom sheets.
class LabeledJarStepper extends StatelessWidget {
  const LabeledJarStepper({
    super.key,
    required this.label,
    required this.value,
    required this.onDec,
    required this.onInc,
    this.minValue = 0,
  });

  final String label;
  final int value;
  final VoidCallback onDec;
  final VoidCallback onInc;
  final int minValue;

  @override
  Widget build(BuildContext context) {
    final canDec = value > minValue;
    final ink = ShodashaTheme.inkOf(context);
    final muted = ShodashaTheme.mutedOf(context);
    final accent = ShodashaTheme.blueAccentOf(context);
    return Container(
      height: 48,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        color: ShodashaTheme.bgOf(context),
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: ShodashaTheme.borderOf(context)),
      ),
      child: Row(
        children: [
          Expanded(
            child: Text(
              label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 12.5,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.inkSecondaryOf(context),
              ),
            ),
          ),
          InkWell(
            onTap: canDec
                ? () {
                    HapticFeedback.selectionClick();
                    onDec();
                  }
                : null,
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 36,
              height: 44,
              child: Icon(
                Icons.remove_rounded,
                size: 18,
                color: canDec ? ink : muted,
              ),
            ),
          ),
          SizedBox(
            width: 26,
            child: Text(
              '$value',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: value > 0 ? FontWeight.w700 : FontWeight.w500,
                color: value > 0 ? accent : ink,
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ),
          InkWell(
            onTap: () {
              HapticFeedback.selectionClick();
              onInc();
            },
            borderRadius: BorderRadius.circular(8),
            child: SizedBox(
              width: 36,
              height: 44,
              child: Icon(
                Icons.add_rounded,
                size: 18,
                color: accent,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
