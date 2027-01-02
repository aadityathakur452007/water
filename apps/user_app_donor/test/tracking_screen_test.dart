import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_ui/shodasha_ui.dart';
import 'package:shodasha_donor/features/orders/orders_controller.dart';
import 'package:shodasha_donor/features/orders/tracking_screen.dart';

void main() {
  testWidgets('renders Next stop is yours when stopsAhead is 0', (
    tester,
  ) async {
    final order = _buildOrder(
      id: 'ord-next',
      state: OrderState.dispatched,
      stopsAhead: 0,
    );
    final repo = StubOrdersRepository([order]);
    final controller = OrdersController(repo: repo);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: TrackingScreen(controller: controller, orderId: 'ord-next'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Next stop is yours'), findsOneWidget);
    expect(
      find.text('Arriving now · Please keep your empty jar ready'),
      findsOneWidget,
    );
    expect(find.text('Your stop is next!'), findsNothing);
  });

  testWidgets(
    'renders stops away banner and estimated arrival when stopsAhead > 0',
    (tester) async {
      final order = _buildOrder(
        id: 'ord-2stops',
        state: OrderState.dispatched,
        stopsAhead: 2,
      );
      final repo = StubOrdersRepository([order]);
      final controller = OrdersController(repo: repo);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: TrackingScreen(controller: controller, orderId: 'ord-2stops'),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Driver is 2 stops away'), findsOneWidget);
      expect(
        find.text('Estimated arrival in ~20–30 mins · Keep empty jar ready'),
        findsOneWidget,
      );
    },
  );

  testWidgets('renders sanitized delivery code verified status when used', (
    tester,
  ) async {
    final order = _buildOrder(
      id: 'ord-used',
      state: OrderState.delivered,
      deliveryCodeState: 'used',
    );
    final repo = StubOrdersRepository([order]);
    final controller = OrdersController(repo: repo);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: TrackingScreen(controller: controller, orderId: 'ord-used'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Delivery complete · Code verified'), findsOneWidget);
    expect(find.text('Delivery complete — code used.'), findsNothing);
  });

  testWidgets('renders clean locked code notice after wrong attempts', (
    tester,
  ) async {
    final order = _buildOrder(
      id: 'ord-locked',
      state: OrderState.dispatched,
      deliveryCodeState: 'locked',
    );
    final repo = StubOrdersRepository([order]);
    final controller = OrdersController(repo: repo);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: TrackingScreen(controller: controller, orderId: 'ord-locked'),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Too many wrong attempts'), findsOneWidget);
    expect(
      find.text('Code locked after wrong attempts · Request a new code'),
      findsOneWidget,
    );
  });

  testWidgets('renders failure banner with formatted reason when failed', (
    tester,
  ) async {
    final order = _buildOrder(
      id: 'ord-failed',
      state: OrderState.failed,
      failureReason: 'DOOR_LOCKED',
    );
    final repo = StubOrdersRepository([order]);
    final controller = OrdersController(repo: repo);
    await controller.load();

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: TrackingScreen(controller: controller, orderId: 'ord-failed'),
      ),
    );
    await tester.pumpAndSettle();

    expect(
      find.text('Delivery could not be completed: Door was locked'),
      findsOneWidget,
    );
    expect(find.text('Talk to support'), findsOneWidget);
    expect(find.text('Call delivery partner'), findsNothing);
  });

  testWidgets(
    'renders extra-jar confirmation callout when isExtraJarOrder is true',
    (tester) async {
      final order = _buildOrder(
        id: 'ord-extra',
        state: OrderState.dispatched,
        isExtraJarOrder: true,
      );
      final repo = StubOrdersRepository([order]);
      final controller = OrdersController(repo: repo);
      await controller.load();

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: TrackingScreen(controller: controller, orderId: 'ord-extra'),
        ),
      );
      await tester.pumpAndSettle();

      expect(
        find.text(
          'Did you order extra water jars? Share this OTP ONLY if you requested 2 × 20L Refill.',
        ),
        findsOneWidget,
      );
    },
  );

  testWidgets('renders smooth live OSM map card without key-rebuild flicker', (
    tester,
  ) async {
    final order = _buildOrder(
      id: 'ord-live-map',
      state: OrderState.dispatched,
      stopsAhead: 0,
    );
    final repo = StubOrdersRepository([order]);
    final controller = OrdersController(repo: repo);
    await controller.load();

    // Seed live coordinates + destination into controller via test helper or state
    controller.setLiveTrackingForTest(
      freshness: 'live',
      ageSeconds: 4,
      lat: 23.251,
      lng: 77.411,
      headingDeg: 90.0,
      speedMps: 0.0,
      destinationLat: 23.260,
      destinationLng: 77.420,
    );

    await tester.pumpWidget(
      MaterialApp(
        theme: buildShodashaTheme(),
        builder: (_, child) => ShodashaGlassHost(child: child!),
        home: TrackingScreen(controller: controller, orderId: 'ord-live-map'),
      ),
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 50));

    expect(find.text('Delivering nearby'), findsOneWidget);
    expect(find.text('Center'), findsOneWidget);
    expect(find.byIcon(Icons.home_rounded), findsOneWidget);
    expect(find.byIcon(Icons.two_wheeler_rounded), findsOneWidget);

    // Moving rider shows "On the way" smoothly without rebuilding map
    controller.setLiveTrackingForTest(
      freshness: 'live',
      ageSeconds: 2,
      lat: 23.254,
      lng: 77.414,
      headingDeg: 110.0,
      speedMps: 4.5,
      destinationLat: 23.260,
      destinationLng: 77.420,
    );
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('On the way'), findsNWidgets(2));

    // Low-signal delayed state shows calm elapsed time instead of technical jargon
    controller.setLiveTrackingForTest(
      freshness: 'stale',
      ageSeconds: 95,
      lat: 23.254,
      lng: 77.414,
      headingDeg: 110.0,
      destinationLat: 23.260,
      destinationLng: 77.420,
    );
    await tester.pump();
    expect(find.text('Low signal · 1m ago'), findsOneWidget);
  });
}

Order _buildOrder({
  required String id,
  required OrderState state,
  int stopsAhead = 0,
  String deliveryCodeState = 'active',
  bool isExtraJarOrder = false,
  String? failureReason,
}) {
  return Order(
    id: id,
    state: state,
    windowStart: DateTime(2026, 10, 31, 9),
    windowEnd: DateTime(2026, 10, 31, 9, 30),
    itemSummary: '2 × 20L Refill',
    addressLabel: 'Arera Colony',
    totalPaise: 5600,
    stopsAhead: stopsAhead,
    riderName: 'Vikram Singh',
    riderPhone: '+919876543210',
    deliveryOtp: '654321',
    deliveryCodeState: deliveryCodeState,
    deliveryCodeExpiresAt: DateTime.now().add(const Duration(hours: 6)),
    isExtraJarOrder: isExtraJarOrder,
    failureReason: failureReason,
  );
}
