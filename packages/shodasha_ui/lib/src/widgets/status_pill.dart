import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'app_icon.dart';
import 'dew_bead.dart';

enum StatusPillTone { neutral, info, success, warning, danger, solar, brand }

/// User-facing status chip: neutral facts render as clean Dew white glass
/// beads (`dew-taste` §2); semantic active states use calibrated status beads.
class StatusPill extends StatelessWidget {
  const StatusPill({
    super.key,
    required this.label,
    this.tone = StatusPillTone.neutral,
    this.icon = AppIcons.info,
  });

  final String label;
  final StatusPillTone tone;
  final IconData icon;

  @override
  Widget build(BuildContext context) {
    if (tone == StatusPillTone.neutral) {
      return DewPillBadge(
        label: label,
        tone: AppGlassTone.white,
        icon: icon,
      );
    }

    final (ground, ink, line) = switch (tone) {
      StatusPillTone.neutral => (
          ShodashaTheme.bg,
          ShodashaTheme.muted,
          ShodashaTheme.border,
        ),
      StatusPillTone.info => (
          ShodashaTheme.etaTint,
          ShodashaTheme.link,
          ShodashaTheme.link.withValues(alpha: 0.25),
        ),
      StatusPillTone.success => (
          ShodashaTheme.greenTint,
          ShodashaTheme.successDark,
          ShodashaTheme.greenBorder,
        ),
      StatusPillTone.warning => (
          ShodashaTheme.solarTint,
          ShodashaTheme.warning,
          ShodashaTheme.solarBorder,
        ),
      StatusPillTone.danger => (
          ShodashaTheme.dangerTint,
          ShodashaTheme.danger,
          ShodashaTheme.danger.withValues(alpha: 0.25),
        ),
      StatusPillTone.solar => (
          ShodashaTheme.solar,
          ShodashaTheme.onSolar,
          ShodashaTheme.solarDark.withValues(alpha: 0.35),
        ),
      StatusPillTone.brand => (
          ShodashaTheme.blueTint,
          ShodashaTheme.link,
          ShodashaTheme.blue.withValues(alpha: 0.25),
        ),
    };

    return Semantics(
      container: true,
      label: label,
      child: ExcludeSemantics(
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: ground,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: line),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              AppIcon(icon, size: 13, color: ink),
              const SizedBox(width: AppSpacing.xs),
              Flexible(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    fontSize: 12,
                    height: 1.1,
                    fontWeight: FontWeight.w600,
                    color: ink,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
