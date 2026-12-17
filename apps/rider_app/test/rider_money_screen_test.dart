import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/money/rider_money_screen.dart';

class _StubRiderMoneyApi extends ApiClient {
  _StubRiderMoneyApi() : super(baseUrl: 'http://localhost');

  int dues = 36000;
  int collectedToday = 0;
  bool hasOpenRequest = true;
  int? lastCollectedPaise;
  String? lastCode;

  @override
  Future<Map<String, dynamic>> getRiderMoneyPos({String? date}) async => {
    'date': '2026-12-17',
    'vendor_id': 'v1',
    'summary': {
      'duty_status': 'on_duty',
      'total_pending_dues_paise': dues + 48000,
      'dues_collected_today_paise': collectedToday,
      'delivery_cash_today_paise': 10000,
      'total_cash_collected_today_paise': collectedToday + 10000,
      'requested_count': hasOpenRequest ? 1 : 0,
      'unpaid_count': dues > 0 ? 2 : 1,
      'paid_today_count': collectedToday > 0 ? 1 : 0,
      'vendor_in_hand_paise': collectedToday,
    },
    'requests': const [],
    'customers': [
      {
        'customer_id': 'u1',
        'name': 'Priya Sharma',
        'phone': '+91 98*** **020',
        'address': 'Flat 402, Sector 14',
        'origin': 'app',
        'is_subscribed': true,
        'held_jars': 2,
        'dues_paise': dues,
        'paid_today_paise': collectedToday,
        'dues_paid_today_paise': collectedToday,
        'payment_state': hasOpenRequest && dues > 0
            ? 'pickup_requested'
            : (collectedToday > 0 ? 'paid_today' : 'clear'),
        if (hasOpenRequest && dues > 0)
          'active_request': {
            'id': 'req_1',
            'requested_amount_paise': dues,
            'has_verification_code': true,
            'note': 'Morning cash pickup',
            'created_at': '2026-12-17T08:00:00Z',
          },
      },
      {
        'customer_id': 'u2',
        'name': 'Amit Verma',
        'phone': '+919800000021',
        'address': 'House 12, Sector 9',
        'origin': 'vendor',
        'is_subscribed': false,
        'held_jars': 1,
        'dues_paise': 48000,
        'paid_today_paise': 0,
        'dues_paid_today_paise': 0,
        'payment_state': 'unpaid',
      },
    ],
    'recent_collections': [
      if (collectedToday > 0)
        {
          'id': 'rec_1',
          'customer_id': 'u1',
          'customer_name': 'Priya Sharma',
          'collector_name': 'Raju Rider',
          'actor_role': 'rider',
          'amount_paise': collectedToday,
          'dues_after_paise': dues,
          'verified_with_code': true,
          'note': '',
          'created_at': '2026-12-17T08:30:00Z',
        },
    ],
  };

  @override
  Future<Map<String, dynamic>> collectDuesCash({
    required String customerId,
    required int amountPaise,
    String? requestId,
    String? verificationCode,
    String? note,
    required String idempotencyKey,
  }) async {
    lastCollectedPaise = amountPaise;
    lastCode = verificationCode;
    dues = (dues - amountPaise).clamp(0, dues);
    collectedToday += amountPaise;
    hasOpenRequest = false;
    return {
      'customer_id': customerId,
      'collected_paise': amountPaise,
      'remaining_dues_paise': dues,
    };
  }
}

void main() {
  testWidgets('Money POS enforces max server dues cap and 4-digit verification code', (
    tester,
  ) async {
    final api = _StubRiderMoneyApi();
    var synced = false;

    await tester.pumpWidget(
      MaterialApp(
        home: RiderMoneyScreen(
          api: api,
          dutyStatus: 'on_duty',
          onSyncedAction: ({bool silent = false}) async {
            synced = true;
          },
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Money POS'), findsOneWidget);
    expect(find.text('Priya Sharma'), findsOneWidget);
    expect(find.text('Amit Verma'), findsOneWidget);

    await tester.tap(find.text('Collect & Verify'));
    await tester.pumpAndSettle();

    // Entering absurd over-dues amount shows hard error inline
    await tester.enterText(find.byType(TextField).at(1), '9999');
    await tester.pump();
    expect(
      find.text('Cannot exceed verified dues (max ₹360)'),
      findsOneWidget,
    );

    // Fix amount to ₹360 and enter 4-digit code
    await tester.enterText(find.byType(TextField).at(1), '360');
    await tester.enterText(find.byType(TextField).at(2), '4829');
    await tester.pump();

    await tester.tap(find.text('Confirm Cash ₹360'));
    await tester.pumpAndSettle();

    expect(api.lastCollectedPaise, 36000);
    expect(api.lastCode, '4829');
    expect(synced, isTrue);
  });
}
