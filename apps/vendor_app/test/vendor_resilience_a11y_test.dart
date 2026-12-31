import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/customers/customers_controller.dart';
import 'package:vendor_app/features/customers/customers_screen.dart';
import 'package:vendor_app/features/route/route_controller.dart';
import 'package:vendor_app/features/route/route_screen.dart';

void main() {
  testWidgets(
    'RouteScreen keeps loaded stops when refresh goes offline and recovers on Retry',
    (tester) async {
      var failOffline = false;
      final client = MockClient((req) async {
        if (failOffline) {
          throw http.ClientException('No internet');
        }
        if (req.url.path.endsWith('/vendor/routes/today')) {
          return http.Response(
            jsonEncode({
              'stops': [
                {
                  'id': 's1',
                  'seq': 1,
                  'customer_name': 'Neha Gupta',
                  'address': '12 Hill Street',
                  'fulls_exp': 1,
                  'empties_exp': 1,
                  'cash_due': 3000,
                  'total': 3000,
                  'payment_mode': 'cod',
                  'payment_status': 'pending',
                  'version': 1,
                  'status': 'pending',
                },
              ],
              'skip': [],
              'loading': {'take_fulls': 1, 'expect_empties': 1},
            }),
            200,
          );
        }
        return http.Response('[]', 200);
      });

      final api = ApiClient(client: client, deviceId: 'test-dev');
      final controller = RouteController(api: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: RouteScreen(controller: controller, onOpenStop: (_) {}),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(controller.stops.length, 1);
      expect(find.text('Neha Gupta'), findsOneWidget);

      // Go offline while stops are already loaded; pump enough FakeAsync time for retries.
      failOffline = true;
      final offlineRefresh = controller.load();
      for (var i = 0; i < 6; i++) {
        await tester.pump(const Duration(seconds: 1));
      }
      await offlineRefresh;
      await tester.pump();

      expect(controller.state, RouteState.loaded);
      expect(controller.staleOffline, isTrue);
      expect(find.text('Neha Gupta'), findsOneWidget);
      expect(find.text('Retry'), findsOneWidget);

      failOffline = false;
      await tester.tap(find.text('Retry'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(controller.staleOffline, isFalse);
      expect(find.text('Neha Gupta'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'AddCustomerSheet saves half-typed customer draft if closed before submitting',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient(
        client: MockClient((_) async => http.Response('[]', 200)),
        deviceId: 'test-dev',
      );
      final customers = CustomersController(api: api);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (context, child) =>
              ShodashaGlassHost(child: child ?? const SizedBox.shrink()),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => Center(
                child: ElevatedButton(
                  onPressed: () => showAddCustomerSheet(ctx, customers),
                  child: const Text('Add Customer'),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.tap(find.text('Add Customer'));
      await tester.pumpAndSettle();

      await tester.enterText(
        find.widgetWithText(TextFormField, 'Customer name'),
        'Rohan Kulkarni',
      );
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.byIcon(Icons.close));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Add Customer'));
      await tester.pumpAndSettle();
      expect(find.text('Rohan Kulkarni'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'RouteScreen and AddCustomerSheet render cleanly with dark tokens in ThemeMode.dark',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final api = ApiClient(
        client: MockClient((req) async {
          if (req.url.path.endsWith('/vendor/routes/today')) {
            return http.Response(
              jsonEncode({
                'stops': [
                  {
                    'id': 's1',
                    'seq': 1,
                    'customer_name': 'Neha Gupta',
                    'address': '42 MG Road',
                    'fulls_expected': 1,
                    'amount_due': 3000,
                    'status': 'pending',
                  },
                ],
                'skip': [],
                'loading': {'take_fulls': 1, 'expect_empties': 1},
              }),
              200,
            );
          }
          return http.Response('[]', 200);
        }),
        deviceId: 'test-dev',
      );
      final controller = RouteController(api: api);
      final customers = CustomersController(api: api);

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
                RouteScreen(controller: controller, onOpenStop: (_) {}),
                Positioned(
                  bottom: 0,
                  right: 0,
                  child: ElevatedButton(
                    onPressed: () => showAddCustomerSheet(ctx, customers),
                    child: const Text('Open Add Dark'),
                  ),
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      final screenCtx = tester.element(find.byType(RouteScreen));
      expect(ShodashaTheme.isDark(screenCtx), isTrue);
      expect(ShodashaTheme.bgOf(screenCtx), ShodashaTheme.bgDark);
      expect(ShodashaTheme.inkOf(screenCtx), ShodashaTheme.inkDark);

      await tester.tap(find.text('Open Add Dark'));
      await tester.pumpAndSettle();
      expect(find.byType(AppSheet), findsOneWidget);
      final sheetCtx = tester.element(find.byType(AppSheet));
      expect(ShodashaTheme.surfaceOf(sheetCtx), ShodashaTheme.surfaceDark);
      expect(tester.takeException(), isNull);
    },
  );
}
