import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_controller.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_screen.dart';

void main() {
  group('SubscriptionLifecycle precedence and state machine resolution', () {
    test('resolves active when normal healthy monthly COD plan', () {
      final entry = SubscriptionEntry.fromApi({
        'id': 'sub_1',
        'status': 'active',
        'billing_mode': 'monthly_postpaid',
        'payment_method': 'cod',
      });
      expect(entry.lifecycle, SubscriptionLifecycle.active);
      expect(entry.billingMode, 'monthly_postpaid');
      expect(entry.paymentMethod, 'cod');
    });

    test('canceled has highest precedence over paused and active', () {
      final entry = SubscriptionEntry.fromApi({
        'id': 'sub_2',
        'status': 'paused',
        'canceled_at': '2026-11-18T00:00:00Z',
        'hold_from': '2026-11-20',
        'hold_to': '2026-11-25',
      });
      expect(entry.lifecycle, SubscriptionLifecycle.canceled);
    });

    test('paused resolves when status is paused and not canceled', () {
      final entry = SubscriptionEntry.fromApi({
        'id': 'sub_3',
        'status': 'paused',
        'hold_from': '2026-11-20',
        'hold_to': '2026-11-25',
      });
      expect(entry.lifecycle, SubscriptionLifecycle.paused);
    });

    test('normalizes legacy billing modes to monthly_postpaid COD', () {
      final entry = SubscriptionEntry.fromApi({
        'id': 'sub_4',
        'status': 'active',
        'billing_mode': 'weekly_postpaid',
        'payment_method': 'upi',
      });
      expect(entry.lifecycle, SubscriptionLifecycle.active);
      expect(entry.billingMode, 'monthly_postpaid');
      expect(entry.paymentMethod, 'cod');
      expect(entry.isPrepaid, isFalse);
    });

    testWidgets(
      'displays Today\'s delivery OTP and rider name from today_order',
      (tester) async {
        final api = _OtpScreenApi();
        await tester.pumpWidget(
          MaterialApp(home: SubscriptionScreen(api: api)),
        );
        await tester.pumpAndSettle();

        expect(find.text("Today's delivery OTP"), findsOneWidget);
        expect(find.text('4821'), findsOneWidget);
        expect(find.text('Raju Rider'), findsOneWidget);
      },
    );

    testWidgets(
      'displays vendor leave resume date notice when vendor_leave present',
      (tester) async {
        final api = _LeaveScreenApi();
        await tester.pumpWidget(
          MaterialApp(home: SubscriptionScreen(api: api)),
        );
        await tester.pumpAndSettle();

        expect(
          find.textContaining('Vendor on scheduled leave until 2026-12-28'),
          findsOneWidget,
        );
        expect(
          find.textContaining('Deliveries resume 2026-12-29'),
          findsOneWidget,
        );
      },
    );
  });
}

class _LeaveScreenApi extends ApiClient {
  _LeaveScreenApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listSubscriptions() async => [
    {
      'id': 'sub_lv_1',
      'address_id': 'a1',
      'qty': 2,
      'sku_mix': 'container',
      'status': 'active',
      'billing_mode': 'monthly_postpaid',
      'payment_method': 'cod',
      'next_run': '2026-12-29',
      'vendor_leave': {
        'start_date': '2026-12-26',
        'end_date': '2026-12-28',
        'resume_date': '2026-12-29',
      },
    },
  ];

  @override
  Future<List<dynamic>> listAddresses() async => [
    {'id': 'a1', 'label': 'Home'},
  ];

  @override
  Future<Map<String, dynamic>> billingDues() async => {'dues': 0};
}

class _OtpScreenApi extends ApiClient {
  _OtpScreenApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listSubscriptions() async => [
    {
      'id': 'sub_otp_1',
      'address_id': 'a1',
      'qty': 2,
      'sku_mix': 'refill',
      'status': 'active',
      'billing_mode': 'monthly_postpaid',
      'payment_method': 'cod',
      'next_run': '2026-12-01',
      'today_order': {
        'order_id': 'ord_1',
        'state': 'assigned',
        'delivery_otp': '4821',
        'rider_name': 'Raju Rider',
        'stop_status': 'pending',
      },
    },
  ];

  @override
  Future<List<dynamic>> listAddresses() async => [
    {'id': 'a1', 'label': 'Home'},
  ];

  @override
  Future<Map<String, dynamic>> billingDues() async => {'dues': 0};
}
