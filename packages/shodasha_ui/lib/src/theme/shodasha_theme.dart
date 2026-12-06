import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

/// Unified Sky-Water Blue & Liquid-Glass design tokens across Shodasha apps.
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
  static const Color link = Color(0xFF0369A1);
  static const Color eta = link;
  static const Color etaTint = Color(0xFFE0F2FE);

  // Legacy aliases retained so existing screens/tests compile cleanly
  static const Color emeraldBright = blueBright;
  static const Color emerald = blue;
  static const Color emeraldDark = blueDark;
  static const Color emeraldDeep = blueDeep;
  static const Color emeraldTint = blueTint;
  static const Color mintWash = skyWash;
  static const Color mintLight = skyLight;

  static const Color teal = blue;
  static const Color tealDark = blueDark;
  static const Color tealDeep = blueDeep;
  static const Color tealTint = blueTint;

  // Semantic status
  static const Color green = Color(0xFF16A34A);
  static const Color greenDark = Color(0xFF15803D);
  static const Color greenSoft = Color(0xFFF0FDF4);
  static const Color greenTint = Color(0xFFDCFCE7);
  static const Color greenBorder = Color(0xFFBBF7D0);

  static const Color success = Color(0xFF15803D);
  static const Color successDark = Color(0xFF047857);
  static const Color successTint = Color(0xFFF0FDF4);

  static const Color solar = Color(0xFFFACC15);
  static const Color solarHover = Color(0xFFEAB308);
  static const Color solarDark = Color(0xFFCA8A04);
  static const Color solarTint = Color(0xFFFEF9C3);
  static const Color solarBorder = Color(0xFFFDE047);
  static const Color onSolar = Color(0xFF78350F);

  static const Color amberTint = Color(0xFFFEF3C7);
  static const Color warning = Color(0xFFB45309);
  static const Color warningDark = Color(0xFF92400E);
  static const Color warningTint = Color(0xFFFEF3C7);

  static const Color danger = Color(0xFFDC2626);
  static const Color dangerDark = Color(0xFFB91C1C);
  static const Color dangerTint = Color(0xFFFEF2F2);

  // Metrics
  static const double radiusSm = 12.0;
  static const double radius = 16.0;
  static const double radiusLg = 20.0;
  static const double radiusSheet = 28.0;
  static const double minTarget = 48.0;

  static const List<BoxShadow> subtleCardShadow = [
    BoxShadow(
      color: Color(0x0A0F172A),
      blurRadius: 14,
      offset: Offset(0, 4),
    ),
  ];

  static RoundedRectangleBorder get shape => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      );

  static ThemeData get lightTheme => buildShodashaTheme();
}

/// 4/8/12/16/24/32 spacing scale.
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
  static const Curve easeOut = Cubic(0.23, 1.0, 0.32, 1.0);
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 300);

  static Duration responsive(BuildContext ctx, Duration d) {
    return MediaQuery.disableAnimationsOf(ctx) ? Duration.zero : d;
  }
}

/// Global bouncing scroll physics matching iOS/Apple feel across Android & iOS.
class AppleBouncingScrollBehavior extends MaterialScrollBehavior {
  const AppleBouncingScrollBehavior();

  @override
  ScrollPhysics getScrollPhysics(BuildContext context) {
    return const BouncingScrollPhysics(
      parent: AlwaysScrollableScrollPhysics(),
    );
  }
}

/// Friendly fallback rendered by [ErrorWidget.builder] instead of red error screens.
Widget buildFriendlyErrorWidget(FlutterErrorDetails details) {
  return Material(
    color: ShodashaTheme.bg,
    child: Center(
      child: Padding(
        padding: const EdgeInsets.all(24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: const [
            Icon(Icons.water_drop_outlined, size: 40, color: ShodashaTheme.blue),
            SizedBox(height: 12),
            Text(
              'Something went wrong displaying this view.',
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 15,
                fontWeight: FontWeight.w600,
                color: ShodashaTheme.ink,
              ),
            ),
          ],
        ),
      ),
    ),
  );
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
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ShodashaTheme.blue,
      contentTextStyle: const TextStyle(
        color: Colors.white,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    cardTheme: CardThemeData(
      color: ShodashaTheme.surface,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        side: const BorderSide(color: ShodashaTheme.border),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ShodashaTheme.surface,
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.border),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.border),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.blue, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.danger),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: ShodashaTheme.border,
      thickness: 1,
      space: 1,
    ),
  );
}
