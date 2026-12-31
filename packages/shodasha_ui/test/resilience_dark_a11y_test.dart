import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

void main() {
  testWidgets(
    'AppButton and AppGradientButton lock double taps until async future completes',
    (tester) async {
      var buttonCalls = 0;
      var gradientCalls = 0;
      final buttonCompleter = Completer<void>();
      final gradientCompleter = Completer<void>();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: Column(
              children: [
                AppButton(
                  label: 'Submit Form',
                  busyLabel: 'Submitting…',
                  onPressed: null,
                  onPressedAsync: () {
                    buttonCalls++;
                    return buttonCompleter.future;
                  },
                ),
                const SizedBox(height: 16),
                AppGradientButton(
                  label: 'Pay & Confirm',
                  busyLabel: 'Processing…',
                  onTap: null,
                  onTapAsync: () {
                    gradientCalls++;
                    return gradientCompleter.future;
                  },
                ),
              ],
            ),
          ),
        ),
      );

      // Rapid double-tap on AppButton triggers once and shows busy spinner.
      await tester.tap(find.text('Submit Form'));
      await tester.pump();
      await tester.tap(find.byType(AppButton));
      await tester.pump();
      expect(buttonCalls, 1);
      expect(find.text('Submitting…'), findsOneWidget);

      buttonCompleter.complete();
      await tester.pumpAndSettle();
      expect(find.text('Submit Form'), findsOneWidget);

      // Rapid double-tap on AppGradientButton triggers once and shows busy spinner.
      await tester.tap(find.text('Pay & Confirm'));
      await tester.pump();
      await tester.tap(find.byType(AppGradientButton));
      await tester.pump();
      expect(gradientCalls, 1);
      expect(find.text('Processing…'), findsOneWidget);

      gradientCompleter.complete();
      await tester.pumpAndSettle();
      expect(find.text('Pay & Confirm'), findsOneWidget);
      final err = tester.takeException();
      if (err != null) {
        // Print exact diagnostic so any layout issue is surfaced verbatim.
        debugPrint('CAUGHT_LAYOUT_ERR: $err');
      }
      expect(err, isNull);
    },
  );

  testWidgets(
    'Large text (2.4x) wraps cleanly on narrow screens with buttons staying on screen',
    (tester) async {
      tester.view.physicalSize = const Size(340, 720);
      tester.view.devicePixelRatio = 1.0;
      addTearDown(tester.view.reset);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(2.4),
            ),
            child: ShodashaThemeTransitionScope(
              child: ShodashaGlassHost(child: child!),
            ),
          ),
          home: Scaffold(
            body: SafeArea(
              child: AppSheet(
                title: 'Morning Water Delivery',
                footer: AppGradientButton(
                  label: 'Confirm Doorstep Delivery',
                  onTap: () {},
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    const HeroMetricBlock(
                      eyebrow: 'Today',
                      value: '₹30',
                      unit: '/ 20L jar',
                      subtitle: 'Pure RO + UV water delivered daily',
                    ),
                    const SizedBox(height: 16),
                    const ShodashaThemeSelector(),
                    const SizedBox(height: 16),
                    AppButton(
                      label: 'Place Water Order Now',
                      onPressed: () {},
                    ),
                  ],
                ),
              ),
            ),
            bottomNavigationBar: LiquidGlassNavBar(
              selectedIndex: 0,
              onDestinationSelected: (_) {},
              items: const [
                LiquidNavItem(
                  icon: Icons.home_outlined,
                  selectedIcon: Icons.home_rounded,
                  label: 'Home',
                ),
                LiquidNavItem(
                  icon: Icons.receipt_long_outlined,
                  selectedIcon: Icons.receipt_long_rounded,
                  label: 'Orders',
                ),
                LiquidNavItem(
                  icon: Icons.person_outline_rounded,
                  selectedIcon: Icons.person_rounded,
                  label: 'Profile',
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);

      await tester.ensureVisible(find.text('Place Water Order Now'));
      await tester.pumpAndSettle();
      expect(find.text('Place Water Order Now'), findsOneWidget);
      expect(find.text('Confirm Doorstep Delivery'), findsOneWidget);
      // Sticky footer button always remains visible on screen even at 2.4x scale.
      expect(
        tester.getRect(find.byType(AppGradientButton)).bottom,
        lessThanOrEqualTo(720),
      );
      final err = tester.takeException();
      if (err != null) {
        // Print exact diagnostic so any layout issue is surfaced verbatim.
        debugPrint('CAUGHT_LAYOUT_ERR: $err');
      }
      expect(err, isNull);
    },
  );

  testWidgets(
    'Dark mode + ShodashaThemeSelector animates switch and adapts surface/ink contrast',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      ShodashaThemeController.instance.resetForTest(ThemeMode.light);

      await tester.pumpWidget(
        ListenableBuilder(
          listenable: ShodashaThemeController.instance,
          builder: (context, _) => MaterialApp(
            theme: buildShodashaTheme(),
            darkTheme: buildShodashaDarkTheme(),
            themeMode: ShodashaThemeController.instance.mode,
            builder: (context, child) => ShodashaThemeTransitionScope(
              child: ShodashaGlassHost(child: child!),
            ),
            home: Scaffold(
              backgroundColor: ShodashaTheme.bgOf(context),
              body: const SafeArea(
                child: Column(
                  children: [
                    HeroMetricBlock(
                      eyebrow: 'Morning',
                      value: '₹30',
                      unit: '/ 20L jar',
                    ),
                    ShodashaThemeSelector(),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(ShodashaThemeController.instance.mode, ThemeMode.light);

      await tester.tap(find.text('Dark'));
      await tester.pump(const Duration(milliseconds: 140));
      await tester.pumpAndSettle();

      expect(ShodashaThemeController.instance.mode, ThemeMode.dark);
      final scaffoldCtx = tester.element(find.byType(ShodashaThemeSelector));
      expect(ShodashaTheme.isDark(scaffoldCtx), isTrue);
      expect(ShodashaTheme.bgOf(scaffoldCtx), ShodashaTheme.bgDark);
      expect(ShodashaTheme.inkOf(scaffoldCtx), ShodashaTheme.inkDark);
      expect(
        ShodashaTheme.successTintOf(scaffoldCtx),
        isNot(equals(ShodashaTheme.successTint)),
      );
      expect(
        ShodashaTheme.warningTintOf(scaffoldCtx),
        isNot(equals(ShodashaTheme.warningTint)),
      );
      expect(
        ShodashaTheme.dangerTintOf(scaffoldCtx),
        isNot(equals(ShodashaTheme.dangerTint)),
      );

      double contrast(Color a, Color b) {
        final la = a.computeLuminance();
        final lb = b.computeLuminance();
        final hi = la > lb ? la : lb;
        final lo = la > lb ? lb : la;
        return (hi + 0.05) / (lo + 0.05);
      }

      // Ensure WCAG AA >= 4.5:1 contrast for primary/secondary/muted inks & semantic pairs in Dark mode.
      expect(contrast(ShodashaTheme.inkOf(scaffoldCtx), ShodashaTheme.bgOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.inkOf(scaffoldCtx), ShodashaTheme.surfaceOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.inkSecondaryOf(scaffoldCtx), ShodashaTheme.surfaceOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.mutedOf(scaffoldCtx), ShodashaTheme.surfaceOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.mutedOf(scaffoldCtx), ShodashaTheme.surfaceElevatedOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.blueAccentOf(scaffoldCtx), ShodashaTheme.surfaceOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.successInkOf(scaffoldCtx), ShodashaTheme.successTintOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.warningInkOf(scaffoldCtx), ShodashaTheme.warningTintOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      expect(contrast(ShodashaTheme.dangerInkOf(scaffoldCtx), ShodashaTheme.dangerTintOf(scaffoldCtx)), greaterThanOrEqualTo(4.5));
      final err = tester.takeException();
      if (err != null) {
        // Print exact diagnostic so any layout issue is surfaced verbatim.
        debugPrint('CAUGHT_LAYOUT_ERR: $err');
      }
      expect(err, isNull);
    },
  );

  testWidgets(
    'JellyPressMotion tracks finger via rubber-band formula, springs home, cancels on drag-out, and honors reduceMotion',
    (tester) async {
      // 1. Pure rubber-band formula stays strictly bounded within dimension.
      expect(rubberBandDisplacement(0, 8), 0);
      expect(rubberBandDisplacement(200, 8).abs(), lessThan(8.0));
      expect(rubberBandDisplacement(-200, 8).abs(), lessThan(8.0));

      var taps = 0;
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: AppGradientButton(
                  label: 'Continue',
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );

      final btnCenter = tester.getCenter(find.byType(AppGradientButton));

      // 2. Slight drag within safe radius moves button via rubber-band and fires tap on release.
      final gesture1 = await tester.startGesture(btnCenter);
      await tester.pump(const Duration(milliseconds: 20));
      await gesture1.moveBy(const Offset(10, 4));
      await tester.pump();
      await gesture1.up();
      await tester.pumpAndSettle();
      expect(taps, 1);

      // 3. Dragging far outside (>28dp past edge) cancels tap and springs home cleanly.
      final gesture2 = await tester.startGesture(btnCenter);
      await tester.pump(const Duration(milliseconds: 20));
      await gesture2.moveBy(const Offset(0, 120));
      await tester.pump();
      await gesture2.up();
      await tester.pumpAndSettle();
      expect(taps, 1);

      // 4. Reduced motion skips translation/stretch while still firing taps.
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context).copyWith(disableAnimations: true),
            child: child!,
          ),
          home: Scaffold(
            body: Center(
              child: SizedBox(
                width: 240,
                child: AppGradientButton(
                  label: 'Continue',
                  onTap: () => taps++,
                ),
              ),
            ),
          ),
        ),
      );
      final gesture3 = await tester.startGesture(
        tester.getCenter(find.byType(AppGradientButton)),
      );
      await gesture3.moveBy(const Offset(12, 4));
      await tester.pump();
      // No Transform.translate should be active under disableAnimations.
      final translates = tester.widgetList<Transform>(
        find.descendant(
          of: find.byType(JellyPressMotion),
          matching: find.byType(Transform),
        ),
      );
      expect(translates, isEmpty);
      await gesture3.up();
      await tester.pumpAndSettle();
      expect(taps, 2);
    },
  );
}
