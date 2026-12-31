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
              onOrderProduct: ({required int container}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // 1. Verify Hero, plain unboxed top-bar logo & RO + UV trust pill
      expect(find.text('Pure water, delivered.'), findsOneWidget);
      expect(find.text('Morning delivery • 7 AM – 12 PM'), findsOneWidget);
      expect(find.widgetWithText(StatusPill, 'RO + UV'), findsOneWidget);
      final logoFinder = find.byWidgetPredicate(
        (w) =>
            w is Image &&
            w.image is AssetImage &&
            (w.image as AssetImage).assetName == 'assets/logo.png',
      );
      expect(logoFinder, findsOneWidget);
      expect(
        find.ancestor(of: logoFinder, matching: find.byType(Container)),
        findsNothing,
      );

      // 2. Verify Single 20L Water Container Card
      expect(find.text('Order 20L Water'), findsOneWidget);
      expect(find.text('20L Water Container'), findsOneWidget);
      expect(
        find.text('Pure RO + UV water · ₹150 deposit on new jar'),
        findsOneWidget,
      );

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

  testWidgets(
    'home tab renders live CMS announcement banner, badge, and product copy',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);

      final api = _FakeHomeApi();
      final cmsRates = CatalogRates.fromCatalog(const {
        'skus': [
          {'id': 'container', 'price_paise': 3500},
        ],
        'deposit_per_jar': 15000,
        'cap_charge': 300,
        'container_title': 'Shodasha Pure 20L Jar',
        'container_subtitle': 'Triple-tested mineral balanced drinking water',
        'offer_badge': 'Zero Delivery Fee',
        'banner': {
          'title': 'Monsoon Purity Drive',
          'subtitle': 'Every sealed batch tested before dispatch',
          'tone': 'offer',
        },
      });
      final booking = BookingController(initialRates: cmsRates);
      final addresses = AddressController(api: api);
      final orders = OrdersController(repo: StubOrdersRepository());

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: DonorHomeTab(
              api: api,
              booking: booking,
              addresses: addresses,
              orders: orders,
              onInstantOrder: () {},
              onSubscribe: () {},
              onOpenAddresses: () {},
              onOpenNotifications: () {},
              onOpenProfile: () {},
              onOpenSupport: () {},
              onOpenCart: () {},
              onOrderProduct: ({required int container}) {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Monsoon Purity Drive'), findsOneWidget);
      expect(
        find.text('Every sealed batch tested before dispatch'),
        findsOneWidget,
      );
      expect(find.text('Zero Delivery Fee'), findsOneWidget);
      expect(find.text('Shodasha Pure 20L Jar'), findsOneWidget);
      expect(
        find.text('Triple-tested mineral balanced drinking water'),
        findsOneWidget,
      );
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
  Future<Map<String, dynamic>> catalog({bool allowStale = false}) async => {
    'skus': [
      {'id': 'container', 'price_paise': 3000},
    ],
    'deposit_per_jar': 15000,
    'cap_charge': 300,
  };

  @override
  Future<List<dynamic>> listAddresses() async => const [];
}
