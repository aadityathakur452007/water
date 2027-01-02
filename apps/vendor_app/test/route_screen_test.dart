// Route screen renders server-driven stops (MockClient, no backend).

import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:vendor_app/features/route/route_controller.dart';
import 'package:vendor_app/features/route/route_screen.dart';

void main() {
  testWidgets('route sheet shows loading header + stop cards',
      (tester) async {
    final mock = MockClient((req) async {
      if (req.url.path.endsWith('/vendor/routes/today')) {
        return http.Response(
          jsonEncode({
            'route': {'id': 'r1'},
            'stops': [
              {
                'id': 's1',
                'seq': 1,
                'customer_name': 'Sharma Ji',
                'address': '12 MG Road',
                'fulls_exp': 2,
                'empties_exp': 1,
                'cash_due': 8600,
                'total': 8600,
                'payment_mode': 'cod',
                'payment_status': 'unpaid',
                'version': 1,
                'status': 'pending',
              },
              {
                'id': 's2',
                'seq': 2,
                'customer_name': 'Verma Ji',
                'address': '7 Station Road',
                'fulls_exp': 1,
                'empties_exp': 1,
                'cash_due': 15000,
                'total': 15000,
                'payment_mode': 'upi',
                'payment_status': 'paid_upi',
                'version': 1,
                'status': 'pending',
              },
            ],
            'skip': [],
            'loading': {'take_fulls': 40, 'expect_empties': 35},
          }),
          200,
        );
      }
      return http.Response('not found', 404);
    });
    final api = ApiClient(client: mock, deviceId: 'test-device');
    final controller = RouteController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        home: RouteScreen(controller: controller, onOpenStop: (_) {}),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(seconds: 1));
    await tester.pump();

    expect(find.text("Today's route"), findsOneWidget);
    expect(find.text("Today's summary"), findsOneWidget);
    expect(find.textContaining('0 of 3 jars delivered today'), findsOneWidget);
    expect(find.text('Sharma Ji'), findsOneWidget);
    expect(find.text('Verma Ji'), findsOneWidget);
    expect(find.textContaining('Rs 86'), findsWidgets);
    expect(find.text('UPI · Paid'), findsOneWidget);
    expect(find.textContaining('COD'), findsWidgets);
    expect(find.textContaining('UPI'), findsWidgets);
    expect(find.textContaining('Collect'), findsWidgets);
    expect(find.textContaining('Paid'), findsOneWidget);
  });

  testWidgets('calm WhatsApp receipts banner opens sheet and ignores cleanly',
      (tester) async {
    String? markedState;
    List<String>? markedIds;
    final mock = MockClient((req) async {
      if (req.url.path.endsWith('/vendor/routes/today')) {
        return http.Response(
          jsonEncode({
            'route': {'id': 'r1'},
            'stops': [
              {
                'id': 's_done_1',
                'seq': 1,
                'customer_name': 'Meera Devi',
                'customer_phone': '9876543210',
                'address': '5 Arera Colony',
                'fulls_exp': 2,
                'empties_exp': 1,
                'cash_due': 0,
                'total': 14000,
                'payment_mode': 'cod',
                'payment_status': 'paid_cash',
                'cash_collected': 14000,
                'synced_at': '2027-01-02T03:15:00Z',
                'version': 2,
                'status': 'done',
                'receipt_state': 'pending',
              },
            ],
            'skip': [],
            'loading': {'take_fulls': 2, 'expect_empties': 1},
          }),
          200,
        );
      }
      if (req.url.path.endsWith('/vendor/stops/receipts/mark')) {
        final body = jsonDecode(req.body) as Map<String, dynamic>;
        markedState = body['state'] as String?;
        markedIds = (body['stop_ids'] as List).cast<String>();
        return http.Response(
          jsonEncode({'updated': 1, 'state': markedState}),
          200,
        );
      }
      return http.Response('{}', 200);
    });

    final api = ApiClient(client: mock, deviceId: 'test-device');
    final controller = RouteController(api: api);

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: RouteScreen(controller: controller, api: api, onOpenStop: (_) {}),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('1 WhatsApp receipt ready'), findsOneWidget);
    expect(find.text('Optional · Send from your number'), findsOneWidget);

    await tester.tap(find.text('1 WhatsApp receipt ready'));
    await tester.pumpAndSettle();

    expect(find.text('WhatsApp receipts'), findsOneWidget);
    expect(find.text('Meera Devi'), findsOneWidget);
    expect(find.text('Clear all'), findsOneWidget);

    await tester.tap(find.text('Clear all'));
    await tester.pumpAndSettle();

    expect(markedState, 'dismissed');
    expect(markedIds, ['s_done_1']);
    expect(find.text('1 WhatsApp receipt ready'), findsNothing);
    controller.dispose();
  });
}
