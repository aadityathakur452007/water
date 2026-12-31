import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shodasha_core/shodasha_core.dart';
import 'package:shodasha_donor/features/orders/orders_controller.dart';
import 'package:shodasha_donor/features/orders/tracking_screen.dart';

class _NotFoundOrdersRepository extends StubOrdersRepository {
  @override
  Future<Order> fetchOrder(String id) async {
    throw ApiException(
      code: 'NOT_FOUND',
      message: 'Order not found.',
      statusCode: 404,
    );
  }
}

void main() {
  testWidgets(
    'TrackingScreen shows explicit terminal message when notification order returns 404',
    (tester) async {
      final controller = OrdersController(repo: _NotFoundOrdersRepository());

      await tester.pumpWidget(
        MaterialApp(
          home: TrackingScreen(
            controller: controller,
            orderId: 'deleted-order-123',
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Order no longer available'), findsOneWidget);
      expect(find.text('Back to Orders'), findsOneWidget);
      expect(find.text('Could not load this order'), findsNothing);
    },
  );
}
