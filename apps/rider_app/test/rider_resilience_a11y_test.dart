import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/delivery/delivery_screen.dart';
import 'package:rider_app/features/delivery/widgets/pod_sheet.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _StubRiderApi extends ApiClient {}

void main() {
  testWidgets(
    'DeliveryScreen keeps loaded stops visible when offline refresh fails and exposes Retry',
    (tester) async {
      var retried = false;
      final api = _StubRiderApi();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: DeliveryScreen(
            api: api,
            loadState: RouteLoadState.ready,
            stops: const [
              {
                'id': 'stop-1',
                'customer_name': 'Kiran Verma',
                'quantity': 2,
                'amount_due': 6000,
                'status': 'pending',
                'address': {'formatted': '14 Lake View'},
              },
            ],
            summary: const {'total': 1, 'delivered': 0, 'pending': 1},
            dutyStatus: 'on_duty',
            errorMessage: "You're offline. Showing cached route.",
            onRefresh: ({bool silent = false}) async {
              retried = true;
            },
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kiran Verma'), findsOneWidget);
      expect(find.text("You're offline. Showing cached route."), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      await tester.tap(find.text('Retry'));
      await tester.pumpAndSettle();
      expect(retried, isTrue);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'PodSheet restores partial cash draft across close/reopen without saving OTP',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _StubRiderApi();
      const stop = {
        'id': 'stop-draft-9',
        'customer_name': 'Meera Patel',
        'quantity': 1,
        'amount_due': 3000,
        'payment_mode': 'cod',
        'status': 'pending',
        'address': {'formatted': '7 Park Road'},
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showAppSheet<void>(
                    context: ctx,
                    builder: (_) => PodSheet(
                      stop: stop,
                      api: api,
                      onSuccess: () {},
                    ),
                  ),
                  child: const Text('Open POD'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Open POD'));
      await tester.pumpAndSettle();

      expect(find.text('Customer Delivery OTP'), findsOneWidget);
      final otpField = find.byType(TextField).first;
      final cashField = find.widgetWithText(TextField, 'Cash received (₹)');
      await tester.ensureVisible(otpField);
      await tester.enterText(otpField, '4821');
      await tester.ensureVisible(cashField);
      await tester.enterText(cashField, '135');
      await tester.pump(const Duration(milliseconds: 300));

      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Open POD'));
      await tester.pumpAndSettle();

      expect(find.text('135'), findsOneWidget);
      expect(find.text('4821'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'DeliveryScreen and PodSheet render cleanly with dark tokens in ThemeMode.dark',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = _StubRiderApi();
      const stop = {
        'id': 'stop-dark-1',
        'customer_name': 'Sonal Verma',
        'quantity': 2,
        'amount_due': 6000,
        'payment_mode': 'cod',
        'status': 'pending',
        'address': {'formatted': '21 Lake View'},
      };

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          darkTheme: buildShodashaDarkTheme(),
          themeMode: ThemeMode.dark,
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Builder(
            builder: (ctx) => Stack(
              children: [
                DeliveryScreen(
                  api: api,
                  loadState: RouteLoadState.ready,
                  stops: const [stop],
                  summary: const {'total': 1, 'delivered': 0, 'pending': 1},
                  dutyStatus: 'on_duty',
                  errorMessage: null,
                  onRefresh: ({bool silent = false}) async {},
                ),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: ElevatedButton(
                    onPressed: () => showAppSheet<void>(
                      context: ctx,
                      builder: (_) => PodSheet(
                        stop: stop,
                        api: api,
                        onSuccess: () {},
                      ),
                    ),
                    child: const Text('Open POD Dark'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      final screenCtx = tester.element(find.byType(DeliveryScreen));
      expect(ShodashaTheme.isDark(screenCtx), isTrue);
      expect(ShodashaTheme.bgOf(screenCtx), ShodashaTheme.bgDark);
      expect(ShodashaTheme.inkOf(screenCtx), ShodashaTheme.inkDark);

      await tester.tap(find.text('Open POD Dark'));
      await tester.pumpAndSettle();
      expect(find.byType(AppSheet), findsOneWidget);
      final sheetCtx = tester.element(find.byType(AppSheet));
      expect(ShodashaTheme.surfaceOf(sheetCtx), ShodashaTheme.surfaceDark);
      expect(tester.takeException(), isNull);
    },
  );
}
