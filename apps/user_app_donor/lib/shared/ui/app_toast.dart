import 'package:flutter/material.dart';

import '../../core/theme.dart';

enum AppToastTone { info, success, error }

/// Shows a floating blue-gradient liquid-glass toast (or crimson on error).
void showAppToast(
  BuildContext context,
  String message, {
  AppToastTone tone = AppToastTone.info,
}) {
  final colors = switch (tone) {
    AppToastTone.error => const [Color(0xFFEF4444), ShodashaTheme.danger],
    AppToastTone.success ||
    AppToastTone.info => const [Color(0xFF0EA5E9), ShodashaTheme.blue],
  };
  final icon = switch (tone) {
    AppToastTone.error => Icons.error_outline_rounded,
    AppToastTone.success => Icons.check_circle_rounded,
    AppToastTone.info => Icons.info_outline_rounded,
  };

  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        elevation: 0,
        backgroundColor: Colors.transparent,
        padding: EdgeInsets.zero,
        content: DecoratedBox(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: colors,
            ),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(
              color: Colors.white.withValues(alpha: 0.35),
              width: 1,
            ),
            boxShadow: [
              BoxShadow(
                color:
                    (tone == AppToastTone.error
                            ? ShodashaTheme.danger
                            : ShodashaTheme.blue)
                        .withValues(alpha: 0.25),
                blurRadius: 16,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
            child: Row(
              children: [
                Icon(icon, size: 18, color: Colors.white),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    message,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13.5,
                      fontWeight: FontWeight.w600,
                      height: 1.35,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
}
