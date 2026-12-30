import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/customers/rider_customers_screen.dart';

class _StubCustomersApi extends ApiClient {
  Map<String, dynamic>? lastCollectCall;

  @override
  Future<Map<String, dynamic>> getVendorCustomers() async => {
    'customers': [
      {
        'customer_id': 'u1',
        'customer_name': 'Asha Devi',
        'customer_phone': '9876543210',
        'is_vendor_created': true,
        'is_offline_customer': true,
        'subscription_status': 'active',
        'subscription_qty': 1,
        'held': 3,
        'dues': 0,
        'container_paise': 3000,
        'address': {'formatted': '12 Lake Road'},
      },
    ],
  };

  @override
  Future<Map<String, dynamic>> collectCustomerEmpties({
    required String customerId,
    required int emptiesCollected,
    int damagedEmpties = 0,
    int capsMissing = 0,
    String? emptyCondition,
    String note = '',
    String? idempotencyKey,
  }) async {
    lastCollectCall = {
      'customerId': customerId,
      'emptiesCollected': emptiesCollected,
      'damagedEmpties': damagedEmpties,
      'capsMissing': capsMissing,
      'emptyCondition': emptyCondition,
    };
    return {'held': 3 - emptiesCollected, 'dues': 0};
  }
}

void main() {
  testWidgets('RiderCustomersScreen exposes Collect Empties and submits collection', (
    tester,
  ) async {
    final api = _StubCustomersApi();
    var synced = false;

    await tester.pumpWidget(
      MaterialApp(
        home: RiderCustomersScreen(
          api: api,
          dutyStatus: 'on_duty',
          onSyncedAction: ({bool silent = false}) async {
            synced = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Collect Empties (3)'), findsOneWidget);
    await tester.tap(find.text('Collect Empties (3)'));
    await tester.pumpAndSettle();

    expect(find.text('Collect Empty Jars · Asha Devi'), findsOneWidget);
    await tester.tap(find.text('Confirm Empty Collection'));
    await tester.pumpAndSettle();

    expect(api.lastCollectCall, isNotNull);
    expect(api.lastCollectCall!['customerId'], 'u1');
    expect(api.lastCollectCall!['emptiesCollected'], 3);
    expect(synced, isTrue);
  });
}
