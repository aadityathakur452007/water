import 'package:material_ui/material_ui.dart';

import 'package:shodasha_ui/shodasha_ui.dart';

enum StatusPillTone { neutral, info, success, warning, danger, solar, brand }

/// User-facing status chip: icon + sentence-case label + semantic tone.
/// Callers pass the translated label, never a raw enum or status code.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusPillTone.neutral,
    this.icon = Icons.circle,
  });

  final String label;
  final StatusPillTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    final accent = ShodashaTheme.blueAccentOf(context);
    final warningInk = ShodashaTheme.warningInkOf(context);
    final dangerInk = ShodashaTheme.dangerInkOf(context);
    final successInk = ShodashaTheme.successInkOf(context);
    final (ground, ink, line) = switch (tone) {
      StatusPillTone.neutral => (
        ShodashaTheme.bgOf(context),
        ShodashaTheme.mutedOf(context),
        ShodashaTheme.borderOf(context),
      ),
      StatusPillTone.info => (
        ShodashaTheme.softBlueTintOf(context),
        accent,
        accent.withValues(alpha: 0.30),
      ),
      StatusPillTone.success => (
        ShodashaTheme.successTintOf(context),
        successInk,
        successInk.withValues(alpha: 0.35),
      ),
      StatusPillTone.warning => (
        ShodashaTheme.warningTintOf(context),
        warningInk,
        warningInk.withValues(alpha: 0.35),
      ),
      StatusPillTone.danger => (
        ShodashaTheme.dangerTintOf(context),
        dangerInk,
        dangerInk.withValues(alpha: 0.30),
      ),
      StatusPillTone.solar => (
        ShodashaTheme.warningTintOf(context),
        warningInk,
        warningInk.withValues(alpha: 0.35),
      ),
      StatusPillTone.brand => (
        ShodashaTheme.blueTintOf(context),
        accent,
        accent.withValues(alpha: 0.30),
      ),
    };

    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
            border: Border.all(color: line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 14, color: ink),
              const SizedBox(width: AppSpacing.xs),
              Text(
                label,
                style: TextStyle(
                  fontSize: 12,
                  height: 1.1,
                  fontWeight: FontWeight.w600,
                  color: ink,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
