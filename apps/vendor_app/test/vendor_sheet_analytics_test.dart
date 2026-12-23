import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/customers/customers_controller.dart';
import 'package:vendor_app/features/customers/customers_screen.dart';
import 'package:vendor_app/features/daily_sheet/daily_sheet_controller.dart';
import 'package:vendor_app/features/daily_sheet/daily_sheet_screen.dart';
import 'package:vendor_app/features/earnings/earnings_controller.dart';
import 'package:vendor_app/features/earnings/earnings_screen.dart';

void main() {
  testWidgets('EarningsScreen renders real D1 analytics chart and origin mix', (tester) async {
    final mock = MockClient((req) async {
      if (req.url.path.contains('/vendor/earnings')) {
        return http.Response(
          jsonEncode({
            'stops_done': 8,
            'cash_total': 120000,
            'rider_cash_today': 40000,
            'vendor_cash_today': 80000,
            'upi_total': 30000,
            'counter_cash_today': 20000,
            'counter_upi_today': 10000,
            'counter_jars_today': 5,
            'in_hand': 120000,
            'earned_payout': 16000,
            'per_stop_fee': 2000,
          }),
          200,
        );
      }
      if (req.url.path.contains('/vendor/analytics')) {
        return http.Response(
          jsonEncode({
            'window_days': 7,
            'summary': {
              'total_collected_paise': 450000,
              'prev_collected_paise': 400000,
              'collected_delta_pct': 12.5,
              'cash_collected_paise': 310000,
              'upi_collected_paise': 140000,
              'outstanding_dues_paise': 25000,
              'total_jars': 140,
              'guest_jars': 12,
              'extra_jars': 8,
              'subscription_jars': 90,
              'app_jars': 30,
              'shodasha_jars': 40,
              'vendor_own_jars': 100,
              'shodasha_collected_paise': 120000,
              'vendor_own_collected_paise': 330000,
              'vendor_shodasha_share_paise': 92000,
              'shodasha_margin_paise': 28000,
              'vendor_net_earnings_paise': 422000,
            },
            'customers': {
              'total': 42,
              'vendor_created': 28,
              'shodasha_app': 14,
              'active_subscriptions': 22,
              'new_in_window': 5,
              'new_vendor_in_window': 3,
              'new_app_in_window': 2,
            },
            'collection_mix': {
              'counter_and_guest_paise': 60000,
              'subscription_paise': 280000,
              'app_order_paise': 110000,
            },
            'daily_series': [
              {
                'date': '2026-12-10',
                'label': '10 Dec',
                'cash_paise': 40000,
                'upi_paise': 15000,
                'total_collected_paise': 55000,
                'jars': 18,
                'shodasha_jars': 6,
                'vendor_own_jars': 12,
                'shodasha_collected_paise': 18000,
                'vendor_own_collected_paise': 37000,
                'vendor_shodasha_share_paise': 13800,
                'shodasha_margin_paise': 4200,
                'vendor_net_paise': 50800,
              },
              {
                'date': '2026-12-16',
                'label': '16 Dec',
                'cash_paise': 60000,
                'upi_paise': 25000,
                'total_collected_paise': 85000,
                'jars': 26,
                'shodasha_jars': 10,
                'vendor_own_jars': 16,
                'shodasha_collected_paise': 30000,
                'vendor_own_collected_paise': 55000,
                'vendor_shodasha_share_paise': 23000,
                'shodasha_margin_paise': 7000,
                'vendor_net_paise': 78000,
              },
            ],
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = ApiClient(client: mock, deviceId: 'dev-1');
    final controller = EarningsController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        home: EarningsScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Your net earnings (7d)'), findsOneWidget);
    expect(find.text('Shodasha margin: Rs 280'), findsOneWidget);
    expect(find.text('Daily money collected (7d)'), findsOneWidget);

    // Tap right half of interactive chart to inspect 16 Dec Shodasha vs Own breakdown
    final chartBox = find.byKey(const ValueKey('vendor_analytics_chart_canvas'));
    await tester.ensureVisible(chartBox);
    await tester.pumpAndSettle();
    final rect = tester.getRect(chartBox);
    await tester.tapAt(Offset(rect.right - rect.width * 0.2, rect.center.dy));
    await tester.pumpAndSettle();
    expect(find.text('16 Dec · 26 jars'), findsOneWidget);
    expect(find.text('Shodasha app (10 jars)'), findsOneWidget);
    expect(find.text('Your customers (16 jars)'), findsOneWidget);
    expect(find.text('Your total net on 16 Dec'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Customers & origin split'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Customers & origin split'), findsOneWidget);
    expect(find.text('Vendor-entered customers'), findsOneWidget);
    expect(find.text('Shodasha app customers'), findsOneWidget);
    expect(find.text('+5 new (7d)'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Custody'),
      300,
      scrollable: find.byType(Scrollable).first,
    );
    expect(find.text('Custody'), findsOneWidget);

    controller.dispose();
  });

  testWidgets('DailySheetScreen edits jars and commits guest order atomically', (tester) async {
    Map<String, dynamic>? committedBody;
    final mock = MockClient((req) async {
      if (req.url.path.contains('/vendor/daily-sheet/commit')) {
        committedBody = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(
          jsonEncode({
            'date': '2026-12-16',
            'rows': [],
            'counter_sales': [
              {
                'id': 'cs-1',
                'sale_kind': 'guest_order',
                'customer_label': 'Walk-in Tent',
                'sku': 'refill_20l',
                'qty': 2,
                'total_paise': 5600,
                'payment_mode': 'cash',
                'recorded_by_role': 'vendor',
              }
            ],
            'totals': {
              'total_jars': 3,
              'cash_paise': 8600,
              'upi_paise': 0,
              'udhaar_paise': 0,
            },
          }),
          200,
        );
      }
      if (req.url.path.contains('/vendor/daily-sheet')) {
        return http.Response(
          jsonEncode({
            'date': '2026-12-16',
            'rows': [
              {
                'customer_id': 'c1',
                'name': 'Ramesh Register',
                'phone': '9826000011',
                'created_via': 'vendor',
                'is_vendor_created': true,
                'is_offline_customer': true,
                'subscription_status': 'active',
                'refill_paise': 3000,
                'container_paise': 3500,
                'held': 1,
                'dues_paise': 0,
              }
            ],
            'counter_sales': [],
            'totals': {
              'total_jars': 0,
              'cash_paise': 0,
              'upi_paise': 0,
              'udhaar_paise': 0,
            },
          }),
          200,
        );
      }
      return http.Response('{}', 404);
    });

    final api = ApiClient(client: mock, deviceId: 'dev-1');
    final controller = DailySheetController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: DailySheetScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Daily Jar Sheet'), findsOneWidget);
    expect(find.text('Ramesh Register'), findsOneWidget);

    // Increment Regular jar stepper on row 1 and commit
    await tester.tap(find.byIcon(Icons.add_rounded).at(1));
    await tester.pump();
    expect(find.text('Save 1 entries'), findsOneWidget);

    await tester.tap(find.text('Save 1 entries'));
    await tester.pumpAndSettle();
    expect(committedBody, isNotNull);
    expect((committedBody!['customer_entries'] as List).length, 1);

    controller.dispose();
  });

  testWidgets('CustomersScreen lets vendor set monthly plan on existing customer', (tester) async {
    Map<String, dynamic>? subPayload;
    final mock = MockClient((req) async {
      if (req.url.path.endsWith('/subscription') && req.method == 'PUT') {
        subPayload = jsonDecode(req.body) as Map<String, dynamic>;
        return http.Response(jsonEncode({'status': 'active', 'qty': 2}), 200);
      }
      return http.Response(
        jsonEncode({
          'customers': [
            {
              'customer_id': 'c-off',
              'customer_name': 'Mohan Offline',
              'customer_phone': '9826000011',
              'is_offline_customer': true,
              'created_via': 'vendor',
              'is_vendor_created': true,
              'stops': [],
            },
          ],
        }),
        200,
      );
    });

    final api = ApiClient(client: mock, deviceId: 'dev-1');
    final controller = CustomersController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: CustomersScreen(controller: controller),
      ),
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Mohan Offline'));
    await tester.pumpAndSettle();

    expect(find.text('Monthly subscription plan'), findsOneWidget);
    await tester.scrollUntilVisible(
      find.text('Set plan'),
      120,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.tap(find.text('Set plan'));
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Save subscription'),
      200,
      scrollable: find.byType(Scrollable).last,
    );
    await tester.ensureVisible(find.text('Save subscription'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Save subscription'));
    await tester.pumpAndSettle();
    expect(subPayload, isNotNull);
    expect(subPayload!['status'], 'active');

    controller.dispose();
  });
}
