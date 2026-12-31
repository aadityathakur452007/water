import 'package:cupertino_ui/cupertino_ui.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Unified Sky-Water Blue & Liquid-Glass design tokens across Shodasha apps.
abstract final class ShodashaTheme {
  // Neutral ramp (Light)
  static const Color bg = Color(0xFFF8FAFC);
  static const Color surface = Color(0xFFFFFFFF);
  static const Color ink = Color(0xFF0F172A);
  static const Color inkSecondary = Color(0xFF475569);
  static const Color muted = Color(0xFF64748B);
  static const Color border = Color(0xFFE2E8F0);
  static const Color skeleton = Color(0xFFE2E8F0);

  // Abyssal Ocean Neutral Ramp (Dark — avoids pure #000000 per guardrails)
  static const Color bgDark = Color(0xFF0B1220);
  static const Color surfaceDark = Color(0xFF131E33);
  static const Color surfaceElevatedDark = Color(0xFF1A2842);
  static const Color inkDark = Color(0xFFF1F5F9);
  static const Color inkSecondaryDark = Color(0xFFCBD5E1);
  static const Color mutedDark = Color(0xFF94A3B8);
  static const Color borderDark = Color(0x337DD3FC);
  static const Color skeletonDark = Color(0xFF1E293B);
  static const Color blueAccentDark = Color(0xFF38BDF8);
  static const Color blueTintDark = Color(0xFF0F2942);

  static bool isDark(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark;

  static Color bgOf(BuildContext context) => isDark(context) ? bgDark : bg;
  static Color surfaceOf(BuildContext context) =>
      isDark(context) ? surfaceDark : surface;
  static Color surfaceElevatedOf(BuildContext context) =>
      isDark(context) ? surfaceElevatedDark : surface;
  static Color inkOf(BuildContext context) => isDark(context) ? inkDark : ink;
  static Color inkSecondaryOf(BuildContext context) =>
      isDark(context) ? inkSecondaryDark : inkSecondary;
  static Color mutedOf(BuildContext context) =>
      isDark(context) ? mutedDark : muted;
  static Color borderOf(BuildContext context) =>
      isDark(context) ? borderDark : border;
  static Color blueAccentOf(BuildContext context) =>
      isDark(context) ? blueAccentDark : blueDark;
  static Color blueTintOf(BuildContext context) =>
      isDark(context) ? blueTintDark : blueTint;
  static Color glassTintOf(BuildContext context) =>
      isDark(context) ? const Color(0xCC16243B) : const Color(0xB8FFFFFF);
  static Color glassBorderTopOf(BuildContext context) =>
      isDark(context) ? const Color(0x477DD3FC) : const Color(0xE6FFFFFF);
  static Color skeletonOf(BuildContext context) =>
      isDark(context) ? skeletonDark : skeleton;
  static Color softBlueTintOf(BuildContext context) =>
      isDark(context) ? const Color(0xFF102742) : const Color(0xFFEFF6FF);
  static Color successTintOf(BuildContext context) =>
      isDark(context) ? const Color(0xFF0E2A1E) : greenSoft;
  static Color successInkOf(BuildContext context) =>
      isDark(context) ? const Color(0xFF4ADE80) : greenDark;
  static Color warningTintOf(BuildContext context) =>
      isDark(context) ? const Color(0xFF2D210B) : warningTint;
  static Color warningInkOf(BuildContext context) =>
      isDark(context) ? const Color(0xFFFBBF24) : warning;
  static Color dangerTintOf(BuildContext context) =>
      isDark(context) ? const Color(0xFF331418) : dangerTint;
  static Color dangerInkOf(BuildContext context) =>
      isDark(context) ? const Color(0xFFFCA5A5) : danger;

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

  // Metrics (modular 4/8pt mobile grid locked)
  static const double radiusSm = 12.0;
  static const double radius = 16.0;
  static const double radiusLg = 20.0;
  static const double radiusSheet = 24.0;
  static const double minTarget = 48.0;

  static const List<BoxShadow> subtleCardShadow = [
    BoxShadow(
      color: Color(0x140284C7),
      blurRadius: 24,
      offset: Offset(0, 8),
    ),
    BoxShadow(
      color: Color(0x0A0F172A),
      blurRadius: 4,
      offset: Offset(0, 1),
    ),
  ];

  static const List<BoxShadow> ambientGlassShadow = [
    BoxShadow(
      color: Color(0x1F0284C7),
      blurRadius: 32,
      offset: Offset(0, 12),
    ),
    BoxShadow(
      color: Color(0x0D0F172A),
      blurRadius: 6,
      offset: Offset(0, 2),
    ),
  ];

  static RoundedRectangleBorder get shape => RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(radius),
      );

  static ThemeData get lightTheme => buildShodashaTheme();
  static ThemeData get darkTheme => buildShodashaDarkTheme();
}

/// Manages persistent [ThemeMode] (`system`, `light`, `dark`) plus focal origin
/// metadata for animated Apple/Emil-calibrated Light <-> Dark reveals.
class ShodashaThemeController extends ChangeNotifier {
  ShodashaThemeController._();

  static final ShodashaThemeController instance = ShodashaThemeController._();
  static const String _prefKey = 'shodasha_theme_mode_v1';

  ThemeMode _mode = ThemeMode.system;
  Offset? _lastOrigin;
  int _changeRevision = 0;

  ThemeMode get mode => _mode;
  Offset? get lastOrigin => _lastOrigin;
  int get changeRevision => _changeRevision;

  Future<void> init() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getString(_prefKey);
      _mode = switch (saved) {
        'light' => ThemeMode.light,
        'dark' => ThemeMode.dark,
        _ => ThemeMode.system,
      };
      notifyListeners();
    } catch (_) {}
  }

  Future<void> setMode(ThemeMode next, {Offset? origin}) async {
    _lastOrigin = origin;
    if (_mode == next) return;
    _mode = next;
    _changeRevision++;
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_prefKey, switch (next) {
        ThemeMode.light => 'light',
        ThemeMode.dark => 'dark',
        ThemeMode.system => 'system',
      });
    } catch (_) {}
  }

  /// Resets in-memory state cleanly for deterministic widget tests.
  void resetForTest([ThemeMode mode = ThemeMode.system]) {
    _mode = mode;
    _lastOrigin = null;
    _changeRevision = 0;
    notifyListeners();
  }
}

/// Strict 4-size typographic scale across all Shodasha mobile surfaces:
/// Hero (`32sp`), Title (`17sp`), Body (`14sp`), Micro (`12sp`).
abstract final class ShodashaType {
  static const TextStyle hero = TextStyle(
    fontSize: 32.0,
    height: 1.1,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.8,
    color: ShodashaTheme.ink,
    fontFeatures: [FontFeature.tabularFigures()],
  );

  static const TextStyle title = TextStyle(
    fontSize: 17.0,
    height: 1.25,
    fontWeight: FontWeight.w700,
    letterSpacing: -0.25,
    color: ShodashaTheme.ink,
  );

  static const TextStyle body = TextStyle(
    fontSize: 14.0,
    height: 1.45,
    fontWeight: FontWeight.w500,
    letterSpacing: 0.0,
    color: ShodashaTheme.ink,
  );

  static const TextStyle bodyBold = TextStyle(
    fontSize: 14.0,
    height: 1.45,
    fontWeight: FontWeight.w700,
    letterSpacing: 0.0,
    color: ShodashaTheme.ink,
  );

  static const TextStyle micro = TextStyle(
    fontSize: 12.0,
    height: 1.35,
    fontWeight: FontWeight.w600,
    letterSpacing: 0.15,
    color: ShodashaTheme.muted,
  );

  static TextStyle heroOf(BuildContext context) =>
      hero.copyWith(color: ShodashaTheme.inkOf(context));
  static TextStyle titleOf(BuildContext context) =>
      title.copyWith(color: ShodashaTheme.inkOf(context));
  static TextStyle bodyOf(BuildContext context) =>
      body.copyWith(color: ShodashaTheme.inkOf(context));
  static TextStyle bodyBoldOf(BuildContext context) =>
      bodyBold.copyWith(color: ShodashaTheme.inkOf(context));
  static TextStyle microOf(BuildContext context) =>
      micro.copyWith(color: ShodashaTheme.mutedOf(context));
}

/// 4-unit modular grid rhythm: 4 · 8 · 12 · 16 · 24 · 32 · 48.
abstract final class AppGrid {
  static const double iconGap = 4.0;
  static const double x1 = 8.0;
  static const double mid = 12.0;
  static const double x2 = 16.0;
  static const double page = 16.0;
  static const double x3 = 24.0;
  static const double x4 = 32.0;
  static const double x6 = 48.0;

  static const double rInner = 12.0;
  static const double rCard = 16.0;
  static const double rSheet = 24.0;
}

/// Canonical 4/8/12/16/24/32 spacing scale.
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
  static const Curve spring = Cubic(0.32, 0.72, 0.2, 1.0);
  static const Curve pour = Cubic(0.45, 0.0, 0.25, 1.0);
  static const Duration fast = Duration(milliseconds: 120);
  static const Duration press = Duration(milliseconds: 140);
  static const Duration toastIn = Duration(milliseconds: 160);
  static const Duration toastOut = Duration(milliseconds: 90);
  static const Duration normal = Duration(milliseconds: 220);
  static const Duration slow = Duration(milliseconds: 300);
  static const Duration flow = Duration(milliseconds: 420);
  static const Duration pourDuration = Duration(milliseconds: 620);

  static Duration responsive(BuildContext ctx, Duration d) {
    return MediaQuery.disableAnimationsOf(ctx) ? Duration.zero : d;
  }
}

/// Dew semantic bead hues: colour arrives as a calibrated glass bead or pill.
enum AppGlassTone { blue, green, red, white }

/// Calibrated surface colors, gradients, and ink shadows per [AppGlassTone].
final class AppGlassToneSpec {
  const AppGlassToneSpec({
    required this.top,
    required this.mid,
    required this.bottom,
    required this.solid,
    required this.disabled,
    required this.foreground,
    required this.edge,
    required this.shadow,
    required this.gloss,
    required this.glassTint,
    this.inkShadow,
  });

  final Color top;
  final Color mid;
  final Color bottom;
  final Color solid;
  final Color disabled;
  final Color foreground;
  final Color edge;
  final Color shadow;
  final Color gloss;
  final Color glassTint;
  final Shadow? inkShadow;

  static AppGlassToneSpec of(AppGlassTone tone) => switch (tone) {
        AppGlassTone.blue => const AppGlassToneSpec(
            top: Color(0xFF38BDF8),
            mid: ShodashaTheme.blueBright,
            bottom: ShodashaTheme.blueDark,
            solid: ShodashaTheme.blue,
            disabled: Color(0xFFBAE6FD),
            foreground: Color(0xFFFFFFFF),
            edge: Color(0x59075985),
            shadow: Color(0x520284C7),
            gloss: Color(0x57FFFFFF),
            glassTint: Color(0xD90284C7),
            inkShadow: Shadow(
              color: Color(0x73075985),
              offset: Offset(0, 1),
              blurRadius: 1.5,
            ),
          ),
        AppGlassTone.green => const AppGlassToneSpec(
            top: Color(0xFF22C55E),
            mid: ShodashaTheme.green,
            bottom: ShodashaTheme.greenDark,
            solid: ShodashaTheme.greenDark,
            disabled: Color(0xFFBBF7D0),
            foreground: Color(0xFFFFFFFF),
            edge: Color(0x5914532D),
            shadow: Color(0x5215803D),
            gloss: Color(0x57FFFFFF),
            glassTint: Color(0xD915803D),
            inkShadow: Shadow(
              color: Color(0x7314532D),
              offset: Offset(0, 1),
              blurRadius: 1.5,
            ),
          ),
        AppGlassTone.red => const AppGlassToneSpec(
            top: Color(0xFFEF4444),
            mid: ShodashaTheme.danger,
            bottom: ShodashaTheme.dangerDark,
            solid: ShodashaTheme.danger,
            disabled: Color(0xFFFECACA),
            foreground: Color(0xFFFFFFFF),
            edge: Color(0x597F1D1D),
            shadow: Color(0x52B91C1C),
            gloss: Color(0x57FFFFFF),
            glassTint: Color(0xD9DC2626),
            inkShadow: Shadow(
              color: Color(0x737F1D1D),
              offset: Offset(0, 1),
              blurRadius: 1.5,
            ),
          ),
        AppGlassTone.white => const AppGlassToneSpec(
            top: Color(0xFFFDFDFD),
            mid: Color(0xFFF4F4F6),
            bottom: Color(0xFFE9E9ED),
            solid: Color(0xFFF4F4F6),
            disabled: Color(0xFFE2E8F0),
            foreground: Color(0xFF0F172A),
            edge: Color(0x1A000000),
            shadow: Color(0x33000000),
            gloss: Color(0xE6FFFFFF),
            glassTint: Color(0xF5FFFFFF),
          ),
      };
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
    iconTheme: const IconThemeData(color: ShodashaTheme.inkDark),
    textTheme: base.textTheme.apply(
      bodyColor: ShodashaTheme.inkDark,
      displayColor: ShodashaTheme.inkDark,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: ShodashaTheme.surfaceDark,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: ShodashaTheme.surfaceDark,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(
        color: ShodashaTheme.inkDark,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: ShodashaTheme.inkSecondaryDark,
        fontSize: 14,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: ShodashaTheme.surfaceElevatedDark,
      textStyle: const TextStyle(color: ShodashaTheme.inkDark, fontSize: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ShodashaTheme.borderDark),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: ShodashaTheme.inkSecondaryDark,
      textColor: ShodashaTheme.inkDark,
    ),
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

ThemeData buildShodashaDarkTheme() {
  final base = ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: ColorScheme.fromSeed(
      seedColor: ShodashaTheme.blueBright,
      brightness: Brightness.dark,
    ).copyWith(
      primary: ShodashaTheme.blueBright,
      onPrimary: ShodashaTheme.bgDark,
      secondary: ShodashaTheme.skyWash,
      surface: ShodashaTheme.surfaceDark,
      onSurface: ShodashaTheme.inkDark,
      error: const Color(0xFFF87171),
    ),
    scaffoldBackgroundColor: ShodashaTheme.bgDark,
    textSelectionTheme: const TextSelectionThemeData(
      cursorColor: ShodashaTheme.blueBright,
      selectionColor: Color(0x5538BDF8),
      selectionHandleColor: ShodashaTheme.blueBright,
    ),
    pageTransitionsTheme: const PageTransitionsTheme(
      builders: {
        TargetPlatform.android: CupertinoPageTransitionsBuilder(),
        TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      },
    ),
  );
  return base.copyWith(
    iconTheme: const IconThemeData(color: ShodashaTheme.inkDark),
    textTheme: base.textTheme.apply(
      bodyColor: ShodashaTheme.inkDark,
      displayColor: ShodashaTheme.inkDark,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: ShodashaTheme.surfaceDark,
      surfaceTintColor: Colors.transparent,
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: ShodashaTheme.surfaceDark,
      surfaceTintColor: Colors.transparent,
      titleTextStyle: const TextStyle(
        color: ShodashaTheme.inkDark,
        fontSize: 18,
        fontWeight: FontWeight.w700,
      ),
      contentTextStyle: const TextStyle(
        color: ShodashaTheme.inkSecondaryDark,
        fontSize: 14,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
    ),
    popupMenuTheme: PopupMenuThemeData(
      color: ShodashaTheme.surfaceElevatedDark,
      textStyle: const TextStyle(color: ShodashaTheme.inkDark, fontSize: 14),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(14),
        side: const BorderSide(color: ShodashaTheme.borderDark),
      ),
    ),
    listTileTheme: const ListTileThemeData(
      iconColor: ShodashaTheme.inkSecondaryDark,
      textColor: ShodashaTheme.inkDark,
    ),
    appBarTheme: const AppBarTheme(
      backgroundColor: Colors.transparent,
      foregroundColor: ShodashaTheme.inkDark,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
    ),
    snackBarTheme: SnackBarThemeData(
      behavior: SnackBarBehavior.floating,
      backgroundColor: ShodashaTheme.surfaceElevatedDark,
      contentTextStyle: const TextStyle(
        color: ShodashaTheme.inkDark,
        fontSize: 13.5,
        fontWeight: FontWeight.w600,
      ),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
    ),
    cardTheme: CardThemeData(
      color: ShodashaTheme.surfaceDark,
      elevation: 0,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radius),
        side: const BorderSide(color: ShodashaTheme.borderDark),
      ),
      margin: EdgeInsets.zero,
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: ShodashaTheme.surfaceElevatedDark,
      labelStyle: const TextStyle(color: ShodashaTheme.mutedDark),
      hintStyle: const TextStyle(color: ShodashaTheme.mutedDark),
      contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.borderDark),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.borderDark),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: ShodashaTheme.blueBright, width: 1.6),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(ShodashaTheme.radiusSm),
        borderSide: const BorderSide(color: Color(0xFFF87171)),
      ),
    ),
    dividerTheme: const DividerThemeData(
      color: ShodashaTheme.borderDark,
      thickness: 1,
      space: 1,
    ),
  );
}
