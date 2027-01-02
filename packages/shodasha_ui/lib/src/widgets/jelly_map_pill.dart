import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../theme/shodasha_theme.dart';
import 'button_motion_parts.dart';

/// Compact, Apple-Jelly tactile pill for map controls and 2nd-measure
/// external navigation fallbacks. Uses pointer-down rubber-band squeeze and
/// spring release via [JellyPressMotion].
class JellyMapPill extends StatelessWidget {
  const JellyMapPill({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
    this.busy = false,
    this.tintColor,
    this.foregroundColor,
  });

  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool busy;
  final Color? tintColor;
  final Color? foregroundColor;

  @override
  Widget build(BuildContext context) {
    final enabled = onTap != null && !busy;
    final fg = foregroundColor ?? ShodashaTheme.blueAccentOf(context);
    final bg =
        tintColor ??
        (ShodashaTheme.isDark(context)
            ? ShodashaTheme.surfaceElevatedDark.withValues(alpha: 0.92)
            : ShodashaTheme.surface.withValues(alpha: 0.94));
    final border = fg.withValues(alpha: enabled ? 0.24 : 0.12);

    return Opacity(
      opacity: enabled ? 1.0 : 0.55,
      child: JellyPressMotion(
        enabled: enabled,
        onTap: () {
          HapticFeedback.selectionClick();
          onTap?.call();
        },
        child: Container(
          constraints: const BoxConstraints(minHeight: 44),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(999),
            border: Border.all(color: border, width: 1),
            boxShadow: ShodashaTheme.isDark(context)
                ? null
                : const [
                    BoxShadow(
                      color: Color(0x120F172A),
                      blurRadius: 10,
                      offset: Offset(0, 3),
                    ),
                  ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              if (busy)
                SizedBox(
                  width: 15,
                  height: 15,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: fg,
                  ),
                )
              else
                Icon(icon, size: 17, color: fg),
              const SizedBox(width: 6),
              Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w700,
                  letterSpacing: -0.1,
                  color: fg,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
