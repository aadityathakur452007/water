import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/customers/customers_controller.dart';
import 'package:vendor_app/features/customers/customers_screen.dart';

void main() {
  group('Indian mobile strict validation', () {
    test('rejects repeating and dummy numbers', () {
      expect(validateIndianMobile('9999999999'), isNotNull);
      expect(validateIndianMobile('8888888888'), isNotNull);
      expect(validateIndianMobile('9876543210'), isNotNull);
      expect(validateIndianMobile('5123456789'), isNotNull);
      expect(validateIndianMobile('9826012345'), isNull);
    });
  });

  group('VendorCustomer model', () {
    test('parses custom rates, held jars, and dues', () {
      final c = VendorCustomer.fromJson({
        'customer_id': 'u1',
        'customer_name': 'Rajesh Sharma',
        'customer_phone': '+919826012345',
        'held': 2,
        'dues': 14000,
        'container_paise': 3200,
        'has_custom_rate': true,
        'stops': [],
      });
      expect(c.containerPaise, 3200);
      expect(c.hasCustomRate, isTrue);
      expect(c.held, 2);
      expect(c.duesPaise, 14000);
    });
  });

  group('Single container & admin rate lock UI', () {
    testWidgets(
      'AddCustomerSheet hides refill input and offers Daily/Alternate',
      (tester) async {
        final mock = MockClient(
          (_) async => http.Response('{"customers": []}', 200),
        );
        final ctrl = CustomersController(
          api: ApiClient(client: mock, deviceId: 't'),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildShodashaTheme(),
            builder: (_, child) => ShodashaGlassHost(child: child!),
            home: Scaffold(
              body: Builder(
                builder: (ctx) => ElevatedButton(
                  onPressed: () => showAddCustomerSheet(ctx, ctrl),
                  child: const Text('Open Add'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Open Add'));
        await tester.pumpAndSettle();

        expect(find.text('20L Refill (₹)'), findsNothing);
        expect(find.text('20L Water Container rate (₹)'), findsOneWidget);

        final toggle = find.text('Start monthly COD plan');
        await tester.ensureVisible(toggle);
        await tester.tap(toggle);
        await tester.pumpAndSettle();

        await tester.ensureVisible(find.text('Daily'));
        expect(find.text('Daily'), findsOneWidget);
        expect(find.text('Alternate'), findsOneWidget);
      },
    );

    testWidgets(
      'CustomersScreen locks rate edit for Shodasha-acquired customer',
      (tester) async {
        final mock = MockClient((_) async {
          return http.Response(
            jsonEncode({
              'customers': [
                {
                  'customer_id': 'app-1',
                  'customer_name': 'App User',
                  'customer_phone': '9826100099',
                  'created_via': 'app',
                  'is_vendor_created': false,
                  'container_paise': 3500,
                  'stops': [],
                },
              ],
            }),
            200,
          );
        });
        final ctrl = CustomersController(
          api: ApiClient(client: mock, deviceId: 't'),
        );

        await tester.pumpWidget(
          MaterialApp(
            theme: buildShodashaTheme(),
            builder: (_, child) => ShodashaGlassHost(child: child!),
            home: CustomersScreen(controller: ctrl),
          ),
        );
        await tester.pumpAndSettle();

        await tester.tap(find.text('App User'));
        await tester.pumpAndSettle();

        expect(
          find.text('Shodasha price · ₹35/jar · Managed by Admin'),
          findsOneWidget,
        );
        expect(find.text('Save rate'), findsNothing);
        expect(find.text('Office account'), findsOneWidget);
      },
    );

    test('VendorCustomer parses is_office and daily_jar_limit', () {
      final c = VendorCustomer.fromJson({
        'customer_id': 'off-1',
        'customer_name': 'Acme Office',
        'is_office': true,
        'daily_jar_limit': 50,
        'stops': [],
      });
      expect(c.isOffice, isTrue);
      expect(c.dailyLimit, 50);
    });
  });
}
