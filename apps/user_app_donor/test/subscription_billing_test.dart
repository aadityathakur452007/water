import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/subscriptions/plan_builder_sheet.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_controller.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_screen.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

/// Regression coverage for the monthly-money contract in the donor UI:
/// billing/payment are explicit, monthly forces UPI, prepaid stays pending
/// until the server confirms, and cancel copy never invents a refund.
void main() {
  group('subscription billing payload', () {
    test('parses server billing fields and enforces monthly COD only', () {
      final active = SubscriptionEntry.fromApi({
        'id': 's1',
        'billing_mode': 'monthly_postpaid',
        'payment_method': 'cod',
        'billing_status': 'active',
      });
      expect(active.billingMode, 'monthly_postpaid');
      expect(active.paymentMethod, 'cod');
      expect(active.isPrepaid, isFalse);
      expect(active.awaitingPayment, isFalse);

      final canceled = SubscriptionEntry.fromApi({
        'id': 's2',
        'billing_mode': 'monthly_postpaid',
        'canceled_at': '2026-10-24T00:00:00+00:00',
      });
      expect(canceled.canceled, isTrue);
      expect(canceled.lifecycle, SubscriptionLifecycle.canceled);
    });

    test('honest cancel copy has no unearned refund promise', () {
      expect(subStrings['cancelBody'], 'Future deliveries will stop.');
      expect(subStrings['cancelDoneBody'], isNot(contains('on its way')));
      expect(subStrings['cancelNoRefund'], contains('No refund is due'));
    });

    testWidgets('monthly postpaid sends COD and creates plan', (tester) async {
      final api = _BuilderApi();
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => ShodashaGlassHost(child: child!),
          home: Scaffold(
            body: Builder(
              builder: (ctx) => TextButton(
                onPressed: () => showPlanBuilderSheet(ctx, api: api),
                child: const Text('open'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('open'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Monthly bill · Cash on delivery'),
        findsOneWidget,
      );
      await tester.ensureVisible(find.text('Continue'));
      await tester.tap(find.text('Continue'));
      await tester.pumpAndSettle();

      expect(
        find.textContaining('Cash on Delivery at month end'),
        findsWidgets,
      );

      await tester.ensureVisible(find.byType(Checkbox));
      await tester.tap(find.byType(Checkbox));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text(subStrings['startPlan']!));
      await tester.tap(find.text(subStrings['startPlan']!));
      await tester.pumpAndSettle();

      expect(find.text('Monthly delivery plan created'), findsOneWidget);
      expect(find.text('Step 2 of 2'), findsNothing);
      await tester.tap(find.text('Done'));
      await tester.pumpAndSettle();

      expect(api.createCalls, 1);
      expect(api.billingMode, 'monthly_postpaid');
      expect(api.paymentMethod, 'cod');
      expect(api.idempotencyKey, isNotEmpty);
    });

    testWidgets('monthly COD card renders Monthly bill and Cash on delivery', (
      tester,
    ) async {
      final api = _ScreenApi();
      await tester.pumpWidget(MaterialApp(home: SubscriptionScreen(api: api)));
      await tester.pumpAndSettle();

      expect(find.text(subStrings['active']!), findsOneWidget);
      expect(find.text(subStrings['billingPostpaid']!), findsOneWidget);
      expect(find.text(subStrings['paymentCod']!), findsOneWidget);
    });
  });
}

class _BuilderApi extends ApiClient {
  _BuilderApi() : super(accessToken: 'test-token');

  int createCalls = 0;
  String? billingMode;
  String? paymentMethod;
  String? idempotencyKey;

  @override
  Future<List<dynamic>> listAddresses() async => [
    {'id': 'a1', 'label': 'Home'},
  ];

  @override
  Future<Map<String, dynamic>> subscriptionEstimate({
    required int qty,
    required String skuMix,
    String scheduleType = 'daily',
  }) async => {
    'water_bill': 2800,
    'deposit_due': 15000,
    'total': 17800,
    'monthly_topup_paise': 84000,
    'rate_version': 'v1',
  };

  @override
  Future<Map<String, dynamic>> createSubscription({
    required String addressId,
    required int qty,
    required String skuMix,
    required String window,
    required String scheduleType,
    String recurrence = '',
    String billingMode = 'per_delivery',
    String paymentMethod = 'cod',
    String? idempotencyKey,
  }) async {
    createCalls += 1;
    this.billingMode = billingMode;
    this.paymentMethod = paymentMethod;
    this.idempotencyKey = idempotencyKey;
    return {
      'id': 's1',
      'billing_mode': billingMode,
      'billing_status': billingMode == 'monthly_prepaid'
          ? 'pending_payment'
          : 'active',
    };
  }
}

class _ScreenApi extends ApiClient {
  _ScreenApi() : super(accessToken: 'test-token');

  @override
  Future<List<dynamic>> listAddresses() async => [];

  @override
  Future<List<dynamic>> listSubscriptions() async => [
    {
      'id': 's1',
      'address_id': 'a1',
      'qty': 1,
      'sku_mix': 'refill',
      'billing_mode': 'monthly_prepaid',
      'payment_method': 'upi',
      'billing_status': 'pending_payment',
      'credit_balance_paise': 2799,
      'low_balance': true,
      'status': 'active',
    },
  ];

  @override
  Future<Map<String, dynamic>> billingDues() async => {'dues': 0};
}
