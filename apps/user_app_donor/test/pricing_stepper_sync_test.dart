import 'dart:async';
import 'dart:convert';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_donor/features/booking/booking_controller.dart';
import 'package:shodasha_donor/features/booking/booking_sheet.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_controller.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

void main() {
  test('BookingController.setContainer clears stale server quote immediately', () {
    final c = BookingController();
    c.applyQuote({
      'total': 3200,
      'water_bill': 3200,
      'deposit_due': 0,
      'quote_hash': 'h1',
      'rate_version': 'v1',
      'expires_at': DateTime.now()
          .toUtc()
          .add(const Duration(minutes: 15))
          .toIso8601String(),
    });
    expect(c.serverTotalPaise, 3200);
    expect(c.frozenHash, c.currentHash);

    c.setContainer(2);
    expect(c.serverTotalPaise, isNull);
    expect(c.serverWaterPaise, isNull);
    expect(c.frozenHash, isEmpty);
  });

  testWidgets(
    'BookingSheet shows Updating price and locks Place Order on Add jar until fresh POST /quotes resolves',
    (tester) async {
      final quote2Completer = Completer<http.Response>();
      var quoteCalls = 0;

      final mockClient = MockClient((req) async {
        if (req.url.path.endsWith('/windows')) {
          return http.Response(
            jsonEncode({
              'date': '2026-12-26',
              'serviceable': true,
              'windows': [
                {'start': '08:00', 'end': '08:30'},
              ],
            }),
            200,
          );
        }
        if (req.url.path.endsWith('/quotes')) {
          quoteCalls += 1;
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          final qty = ((body['items'] as List).first as Map)['qty'] as int;
          if (qty == 1) {
            return http.Response(
              jsonEncode({
                'water_bill': 2500,
                'deposit_due': 0,
                'total': 2500,
                'quote_hash': 'q-hash-1',
                'rate_version': 'v1',
                'expires_at': DateTime.now()
                    .toUtc()
                    .add(const Duration(minutes: 15))
                    .toIso8601String(),
              }),
              200,
            );
          }
          return quote2Completer.future;
        }
        return http.Response('{}', 404);
      });

      final api = ApiClient(
        client: mockClient,
        baseUrl: 'https://api.example.test/v1',
        accessToken: 'tok-user',
      );
      final booking = BookingController(catalog: HttpCatalogApi(api));
      booking.setContainer(1);
      const addr = AddressEntry(
        id: 'addr-1',
        label: 'Home',
        type: AddrType.home,
        phone: '9876543210',
        addressLine: '12 Lake View',
        pincode: '462001',
        isDefault: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showCheckoutSheet(
                  ctx,
                  controller: booking,
                  api: api,
                  razorpayKeyId: '',
                  address: addr,
                  onChangeAddress: () {},
                  onDone: (_) {},
                ),
                child: const Text('Checkout'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Checkout'));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Next'));
      await tester.pumpAndSettle();

      expect(find.text('Place Order · ₹25'), findsOneWidget);
      expect(quoteCalls, 1);

      // Tap Add jar: stale ₹25 must clear immediately and Updating price… show.
      await tester.tap(find.byTooltip('Add jar'));
      await tester.pump();
      expect(find.text('Updating price…'), findsWidgets);
      expect(find.text('Place Order · ₹25'), findsNothing);

      // Past 200ms debounce, second POST /quotes is in flight.
      await tester.pump(const Duration(milliseconds: 220));
      expect(quoteCalls, 2);

      quote2Completer.complete(
        http.Response(
          jsonEncode({
            'water_bill': 5000,
            'deposit_due': 0,
            'total': 5000,
            'quote_hash': 'q-hash-2',
            'rate_version': 'v1',
            'expires_at': DateTime.now()
                .toUtc()
                .add(const Duration(minutes: 15))
                .toIso8601String(),
          }),
          200,
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Place Order · ₹50'), findsOneWidget);
    },
  );

  test(
    'SubscriptionEntry parses vendor-added rate, schedule, and today OTP; ApiClient rotates fallback gateway & tracks D1 bookmark',
    () async {
      final entry = SubscriptionEntry.fromApi({
        'id': 'sub-vc-1',
        'address_id': 'a1',
        'qty': 2,
        'sku_mix': 'container',
        'schedule_type': 'alternate',
        'container_paise': 2500,
        'monthly_estimate_paise': 75000,
        'billing_mode': 'monthly_postpaid',
        'payment_method': 'cod',
        'status': 'active',
        'today_order': {
          'order_id': 'ord-1',
          'state': 'dispatched',
          'delivery_otp': '482910',
          'rider_name': 'Ramesh',
        },
      });
      expect(entry.scheduleType, 'alternate');
      expect(entry.unitRatePaise, 2500);
      expect(entry.monthlyEstimatePaise, 75000);
      expect(entry.todayDeliveryOtp, '482910');

      final hostsSeen = <String>[];
      final bmsSeen = <String?>[];
      final client = MockClient((req) async {
        hostsSeen.add(req.url.host);
        bmsSeen.add(req.headers['X-D1-Bookmark']);
        if (hostsSeen.length == 1) {
          return http.Response('{"error":{"code":"DOWN"}}', 503);
        }
        return http.Response(
          jsonEncode({'ok': true}),
          200,
          headers: const {'x-d1-bookmark': 'bm-after-read'},
        );
      });

      final api = ApiClient(
        client: client,
        baseUrl: 'https://gw1.example.test/v1',
        fallbackBaseUrls: const ['https://gw2.example.test/v1'],
        accessToken: 'tok-ha',
      );
      final res = await api.send('GET', '/catalog');
      expect((res as Map)['ok'], isTrue);
      expect(hostsSeen, ['gw1.example.test', 'gw2.example.test']);

      // Subsequent request sticks to healthy gw2 and echoes X-D1-Bookmark!
      await api.send('GET', '/addresses');
      expect(hostsSeen.last, 'gw2.example.test');
      expect(bmsSeen.last, 'bm-after-read');
    },
  );
}
