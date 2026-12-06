// Vendor app theme — Sky-Water Blue Gradient & Frosted Liquid-Glass system
// (aligned with user_app_donor). Light-only canvas (#F8FAFC), deep slate ink (#0F172A),
// sky-water blue accent (#0284C7 / #0EA5E9), 4dp rhythm, 48dp minimum touch targets.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

abstract final class ShodashaTheme {
  // Neutral ramp
  static const Color bg = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color ink = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color muted = Color(0xFF64748B);
  static const Color border = Color(0xFFE2E8F0);

  // Sky-Water Blue brand identity (aligned with user_app_donor)
  static const Color emeraldBright = Color(0xFF0EA5E9);
  static const Color emerald = Color(0xFF0284C7);
  static const Color emeraldDark = Color(0xFF0369A1);
  static const Color emeraldDeep = Color(0xFF075985);
  static const Color emeraldTint = Color(0xFFE0F2FE);
  static const Color mintWash = Color(0xFFBAE6FD);
  static const Color mintLight = Color(0xFF93C5FD);

  // Semantic aliases
  static const Color blue = emerald;
  static const Color blueTint = emeraldTint;
  static const Color teal = emerald;
  static const Color tealDark = emeraldDark;
  static const Color tealDeep = emeraldDeep;

  // Semantic status
  static const Color amberTint = Color(0xFFFEF3C7);
  static const Color warning = Color(0xFFD97706);
  static const Color danger = Color(0xFFDC2626);
  static const Color dangerTint = Color(0xFFFEF2F2);
  static const Color success = Color(0xFF15803D);
  static const Color successTint = Color(0xFFF0FDF4);

  static const double radius = 16;
  static const double radiusSm = 12;
  static const double radiusSheet = 28;
  static const List<BoxShadow> subtleCardShadow = [
    BoxShadow(
      color: Color(0x0A0F172A),
      blurRadius: 14,
      offset: Offset(0, 4),
    ),
  ];

  static const double minTarget = 48;

  static RoundedRectangleBorder get shape => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      );
}

/// 4/8/12/16/24/32 spacing scale — one rhythm across every vendor screen.
abstract final class AppSpacing {
  static const double xs = 4;
  static const double sm = 8;
  static const double md = 12;
  static const double lg = 16;
  static const double xl = 24;
  static const double xxl = 32;
}

/// Phone-first content cap; wider layouts center instead of stretching.
const double kMaxContentWidth = 560;

/// Motion curves and durations with reduced-motion gate.
abstract final class AppMotion {
  /// Strong UI ease-out curve (--ease-out).
  static const Curve easeOut = Cubic(0.23, 1.0, 0.32, 1.0);

  /// Press feedback (100-140ms).
  static const Duration fast = Duration(milliseconds: 120);

  /// Standard state transitions & reveals (180-240ms).
  static const Duration normal = Duration(milliseconds: 220);

  /// Sheets & larger layout transitions.
  static const Duration slow = Duration(milliseconds: 300);

  /// Returns 0ms when the platform requests reduced motion.
  static Duration responsive(BuildContext ctx, Duration d) {
    return MediaQuery.disableAnimationsOf(ctx) ? Duration.zero : d;
  }
}

ThemeData buildShodashaTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: ShodashaTheme.emerald,
    ).copyWith(
      primary: ShodashaTheme.emerald,
      onPrimary: ShodashaTheme.surface,
      secondary: ShodashaTheme.emeraldBright,
      surface: ShodashaTheme.surface,
      onSurface: ShodashaTheme.ink,
      error: ShodashaTheme.danger,
    ),
    scaffoldBackgroundColor: ShodashaTheme.bg,
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: ShodashaTheme.emerald,
      selectionColor: ShodashaTheme.mintWash,
      selectionHandleColor: ShodashaTheme.emerald,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
  return base.copyWith(
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: ShodashaTheme.ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(
        fontSize: 22,
        fontWeight: FontWeight.w700,
        letterSpacing: -0.4,
        color: ShodashaTheme.ink,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(
        backgroundColor: ShodashaTheme.emerald,
        foregroundColor: ShodashaTheme.surface,
        disabledBackgroundColor: ShodashaTheme.border,
        minimumSize: const Size.fromHeight(ShodashaTheme.minTarget),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
        textStyle: const TextStyle(
          fontSize: 15.5,
          fontWeight: FontWeight.w600,
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ShodashaTheme.ink,
        side: const BorderSide(color: ShodashaTheme.border),
        minimumSize: const Size(ShodashaTheme.minTarget, ShodashaTheme.minTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ShodashaTheme.emerald,
        minimumSize: const Size(ShodashaTheme.minTarget, ShodashaTheme.minTarget),
        textStyle: const TextStyle(fontWeight: FontWeight.w600),
      ),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ShodashaTheme.surface,
      hintStyle: const TextStyle(color: ShodashaTheme.muted),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.emerald, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.danger),
      ),
      focusedErrorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.danger, width: 1.5),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ShodashaTheme.emerald,
      contentTextStyle: const TextStyle(
        color: ShodashaTheme.surface,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(16),
      ),
    ),
    dividerTheme: const DividerThemeData(color: ShodashaTheme.border),
  );
}
