import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:shodasha_donor/features/addresses/address_screen.dart';
import 'package:shodasha_donor/features/booking/booking_controller.dart';
import 'package:shodasha_donor/features/home/customer_home_screen.dart';
import 'package:shodasha_donor/features/orders/orders_controller.dart';
import 'package:shodasha_donor/shared/ui/status_pill.dart';

void main() {
  testWidgets(
    'home tab renders unified mode cards, trust pill, and updated copy',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeHomeApi();
      final booking = BookingController(
        initialRates: const CatalogRates(
          refillPaise: 2800,
          containerPaise: 3000,
          depositPaise: 15000,
          capPaise: 300,
        ),
      );
      final addresses = AddressController(api: api);
      final repo = StubOrdersRepository();
      final orders = OrdersController(repo: repo);

      bool instantTapped = false;
      bool subscribeTapped = false;

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: DonorHomeTab(
              api: api,
              booking: booking,
              addresses: addresses,
              orders: orders,
              onInstantOrder: () => instantTapped = true,
              onSubscribe: () => subscribeTapped = true,
              onOpenAddresses: () {},
              onOpenNotifications: () {},
              onOpenProfile: () {},
              onOpenSupport: () {},
              onOpenCart: () {},
              onOrderProduct:
                  ({required int refill, required int container}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify Hero & RO + UV trust pill
      expect(find.text('Pure water, delivered.'), findsOneWidget);
      expect(find.text('Morning delivery • 7 AM – 12 PM'), findsOneWidget);
      expect(find.widgetWithText(StatusPill, 'RO + UV'), findsOneWidget);

      // 2. Verify 2-column Water Jar Grid
      expect(find.text('Order 20L Water'), findsOneWidget);
      expect(find.text('20L Refill'), findsOneWidget);
      expect(find.text('20L + New Jar'), findsOneWidget);
      expect(find.text('Exchange empty jar · RO + UV purified'), findsOneWidget);
      expect(find.text('Includes ₹150 deposit · Food-grade'), findsOneWidget);

      // 3. Verify daily water delivery CTA button below
      await tester.scrollUntilVisible(
        find.text('Set up daily water delivery'),
        200,
      );
      expect(find.text('Set up daily water delivery'), findsOneWidget);
      await tester.tap(find.text('Set up daily water delivery'));
      await tester.pump();
      expect(subscribeTapped, isTrue);
      expect(instantTapped, isFalse);
    },
  );
}

class _FakeHomeApi extends ApiClient {
  _FakeHomeApi()
    : super(
        baseUrl: 'http://127.0.0.1/v1',
        deviceId: 'test-device',
        accessTokenGetter: () => 'test-token',
      );

  @override
  Future<Map<String, dynamic>> catalog({
    bool allowStale = false,
    bool forceRefresh = false,
  }) async => {
    'skus': [
      {'id': 'refill', 'price_paise': 2800},
      {'id': 'container', 'price_paise': 3000},
    ],
    'deposit_per_jar': 15000,
    'cap_charge': 300,
  };

  @override
  Future<List<dynamic>> listAddresses() async => const [];
}
