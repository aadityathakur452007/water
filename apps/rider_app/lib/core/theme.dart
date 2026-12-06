// Rider app theme — Sky-Water Blue Gradient & Frosted Liquid-Glass system
// (aligned with user_app_donor & vendor_app). Light-only canvas (#F8FAFC),
// deep slate ink (#0F172A), sky-water blue accent (#0284C7 / #0EA5E9),
// 4dp rhythm, 48dp minimum touch targets.

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

abstract final class AppSpacing {
  static const double xs = 4.0;
  static const double sm = 8.0;
  static const double md = 12.0;
  static const double lg = 16.0;
  static const double xl = 24.0;
  static const double xxl = 32.0;
}

/// Phone-first content cap; wider layouts center instead of stretching.
const double kMaxContentWidth = 560.0;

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

  /// Returns Duration.zero when the platform requests reduced motion.
  static Duration responsive(BuildContext ctx, Duration d) {
    return MediaQuery.disableAnimationsOf(ctx) ? Duration.zero : d;
  }
}

abstract final class ShodashaTheme {
  // Neutral ramp
  static const Color bg = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color ink = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color muted = Color(0xFF64748B);
  static const Color border = Color(0xFFE2E8F0);
  static const Color skeleton = Color(0xFFE2E8F0);

  // Sky-Water Blue brand identity
  static const Color blueBright = Color(0xFF0EA5E9);
  static const Color blue = Color(0xFF0284C7);
  static const Color blueDark = Color(0xFF0369A1);
  static const Color blueDeep = Color(0xFF075985);
  static const Color blueTint = Color(0xFFE0F2FE);
  static const Color skyWash = Color(0xFFBAE6FD);
  static const Color skyLight = Color(0xFF93C5FD);

  // Semantic status
  static const Color success = Color(0xFF15803D);
  static const Color successDark = Color(0xFF15803D);
  static const Color successTint = Color(0xFFF0FDF4);

  static const Color danger = Color(0xFFDC2626);
  static const Color dangerDark = Color(0xFFB91C1C);
  static const Color dangerTint = Color(0xFFFEF2F2);

  static const Color warning = Color(0xFFD97706);
  static const Color warningDark = Color(0xFFB45309);
  static const Color warningTint = Color(0xFFFEF3C7);

  static const double radius = 16.0;
  static const double radiusSm = 12.0;
  static const double radiusSheet = 28.0;
  static const double minTarget = 48.0;

  static const List<BoxShadow> subtleCardShadow = [
    BoxShadow(
      color: Color(0x0A0F172A),
      blurRadius: 14,
      offset: Offset(0, 4),
    ),
  ];

  static ThemeData get lightTheme => buildShodashaTheme();
}

ThemeData buildShodashaTheme() {
  final base = ThemeData(
    useMaterial3: true,
    colorScheme: ColorScheme.fromSeed(
      seedColor: ShodashaTheme.blue,
    ).copyWith(
      primary: ShodashaTheme.blue,
      onPrimary: ShodashaTheme.surface,
      secondary: ShodashaTheme.blueBright,
      surface: ShodashaTheme.surface,
      onSurface: ShodashaTheme.ink,
      error: ShodashaTheme.danger,
    ),
    scaffoldBackgroundColor: ShodashaTheme.bg,
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: ShodashaTheme.blue,
      selectionColor: ShodashaTheme.skyWash,
      selectionHandleColor: ShodashaTheme.blue,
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
        backgroundColor: ShodashaTheme.blue,
        foregroundColor: ShodashaTheme.surface,
        disabledBackgroundColor: ShodashaTheme.border,
        minimumSize: const Size.fromHeight(ShodashaTheme.minTarget),
        elevation: 0,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ShodashaTheme.blue,
        foregroundColor: ShodashaTheme.surface,
        minimumSize: const Size.fromHeight(ShodashaTheme.minTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ShodashaTheme.blue,
        side: const BorderSide(color: ShodashaTheme.border, width: 1.5),
        minimumSize: const Size.fromHeight(ShodashaTheme.minTarget),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        ),
      ),
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ShodashaTheme.blue,
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 14,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
      ),
    ),
  );
}
