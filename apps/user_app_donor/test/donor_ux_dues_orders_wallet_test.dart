import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/orders/my_orders_screen.dart';
import 'package:shodasha_donor/features/orders/orders_controller.dart';
import 'package:shodasha_donor/features/subscriptions/subscription_screen.dart';
import 'package:shodasha_donor/features/wallet/donor_wallet_screen.dart';
import 'package:shodasha_donor/features/wallet/widgets/wallet_spend_chart.dart';
import 'package:shodasha_ui/shodasha_ui.dart';

class _PayableDuesSplitApi extends ApiClient {
  _PayableDuesSplitApi({
    required this.totalDues,
    required this.payableDues,
  }) : super(accessToken: 'test-token');

  final int totalDues;
  final int payableDues;

  @override
  Future<List<dynamic>> listAddresses() async => [];

  @override
  Future<List<dynamic>> listSubscriptions() async => [
    {
      'id': 'sub-split-1',
      'address_id': 'a1',
      'qty': 1,
      'sku_mix': 'container',
      'schedule_type': 'daily',
      'status': 'active',
      'billing_mode': 'per_delivery',
      'payment_method': 'cod',
    },
  ];

  @override
  Future<Map<String, dynamic>> billingDues() async => {
    'dues': totalDues,
    'payable_dues': payableDues,
    'upcoming_order_due': totalDues - payableDues,
  };
}

class _ChartWalletApi extends ApiClient {
  _ChartWalletApi({required this.series, required this.payments})
    : super(accessToken: 'test-token');

  final List<Map<String, dynamic>> series;
  final List<Map<String, dynamic>> payments;

  @override
  Future<Map<String, dynamic>> ledgerMe() async => {
    'held': 2,
    'deposit_paid': 0,
    'deposit_refunded': 0,
    'wallet_held': 0,
    'dues': 9000,
    'advance_paise': 0,
  };

  @override
  Future<Map<String, dynamic>> orderSummary({int days = 30}) async => {
    'window_days': days,
    'days_7': {'orders': 2, 'containers': 3, 'spent_paise': 9000},
    'days_30': {'orders': 2, 'containers': 3, 'spent_paise': 9000},
    'all_time': {'orders': 2, 'containers': 3, 'spent_paise': 9000},
    'daily_series': series,
  };

  @override
  Future<List<dynamic>> listUserPayments({int limit = 50}) async => payments;
}

void main() {
  testWidgets(
    'SubscriptionScreen hides Pending water bill when payable_dues is 0 even if active COD order due > 0',
    (tester) async {
      final api = _PayableDuesSplitApi(totalDues: 6000, payableDues: 0);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: SubscriptionScreen(api: api, onOpenWallet: () {}),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pending water bill'), findsNothing);
      expect(find.text('Pay dues'), findsNothing);
    },
  );

  testWidgets(
    'SubscriptionScreen shows single Pay in Wallet button without duplicate stacked Pay dues/Wallet',
    (tester) async {
      var walletOpened = false;
      final api = _PayableDuesSplitApi(totalDues: 9000, payableDues: 9000);
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: SubscriptionScreen(
            api: api,
            onOpenWallet: () => walletOpened = true,
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Pending water bill'), findsOneWidget);
      expect(find.text('₹90'), findsOneWidget);
      expect(find.text('Pay in Wallet'), findsOneWidget);
      expect(find.text('Pay dues'), findsNothing);

      await tester.tap(find.text('Pay in Wallet'));
      expect(walletOpened, isTrue);
    },
  );

  testWidgets(
    'DonorOrdersScreen shows 7D/30D/All POS summary and month accordions instead of flat wall',
    (tester) async {
      final now = DateTime.now();
      final twoDaysAgo = now.subtract(const Duration(days: 2));
      final twentyDaysAgo = now.subtract(const Duration(days: 20));
      final repo = StubOrdersRepository([
        Order(
          id: 'ord-recent',
          state: OrderState.delivered,
          windowStart: twoDaysAgo,
          containerQty: 2,
          totalPaise: 6000,
          paymentMode: 'cod',
          paymentStatus: 'paid_cash',
        ),
        Order(
          id: 'ord-older',
          state: OrderState.delivered,
          windowStart: twentyDaysAgo,
          containerQty: 1,
          totalPaise: 3000,
          paymentMode: 'upi',
          paymentStatus: 'paid_upi',
        ),
      ]);
      final controller = OrdersController(repo: repo);

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: DonorOrdersScreen(controller: controller),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Water summary'), findsOneWidget);
      expect(find.text('Search by order ID, address, or jar…'), findsNothing);
      expect(find.text('7D'), findsOneWidget);
      expect(find.text('30D'), findsOneWidget);
      expect(find.text('All'), findsOneWidget);
      expect(find.text('₹90'), findsAtLeastNWidgets(1));

      await tester.tap(find.text('7D'));
      await tester.pumpAndSettle();
      expect(find.text('₹60'), findsAtLeastNWidgets(1));
    },
  );

  testWidgets(
    'DonorWalletScreen renders interactive WalletSpendChart and filters receipts on bar tap',
    (tester) async {
      final api = _ChartWalletApi(
        series: const [
          {
            'date': '2026-12-17',
            'label': '17 Dec',
            'cash_paise': 3000,
            'upi_paise': 0,
            'dues_paise': 0,
            'total_paise': 3000,
            'jars': 1,
            'orders': 1,
          },
          {
            'date': '2026-12-18',
            'label': '18 Dec',
            'cash_paise': 0,
            'upi_paise': 6000,
            'dues_paise': 0,
            'total_paise': 6000,
            'jars': 2,
            'orders': 1,
          },
        ],
        payments: const [
          {
            'amount': 3000,
            'method': 'cod',
            'status': 'paid',
            'jars_count': 1,
            'deposit_due': 0,
            'created_at': '2026-12-17T08:00:00+05:30',
            'provider_ref': 'cash:o1',
          },
          {
            'amount': 6000,
            'method': 'upi',
            'status': 'paid',
            'jars_count': 2,
            'deposit_due': 0,
            'created_at': '2026-12-18T08:00:00+05:30',
            'provider_ref': 'upi:o2',
          },
        ],
      );

      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.byType(WalletSpendChart), findsOneWidget);
      expect(find.text('Spending & jars'), findsOneWidget);
      expect(find.text('3 jars · 7 days'), findsOneWidget);

      // Scroll chart canvas into viewport and tap the 2nd bar (18 Dec)
      final paintBox = find.byKey(const ValueKey('wallet_spend_chart_canvas'));
      await tester.ensureVisible(paintBox);
      await tester.pumpAndSettle();
      final rect = tester.getRect(paintBox);
      await tester.tapAt(Offset(rect.right - rect.width * 0.2, rect.center.dy));
      await tester.pumpAndSettle();

      expect(find.text('18 Dec · 2 containers'), findsOneWidget);
      expect(find.text('Receipts · 2026-12-18'), findsOneWidget);
      expect(find.text('Show all'), findsOneWidget);
    },
  );

  testWidgets(
    'WalletSpendChart shows total billed (paid + due) matching container rate',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(
          theme: buildShodashaTheme(),
          home: Scaffold(
            body: WalletSpendChart(
              series: const [
                DailySpendPoint(
                  date: '2026-12-17',
                  label: '17 Dec',
                  cashPaise: 6000,
                  upiPaise: 0,
                  duesPaise: 0,
                  totalPaise: 6000,
                  jars: 2,
                  orders: 1,
                ),
                DailySpendPoint(
                  date: '2026-12-19',
                  label: '19 Dec',
                  cashPaise: 6000,
                  upiPaise: 0,
                  duesPaise: 0,
                  totalPaise: 6000,
                  jars: 2,
                  orders: 1,
                ),
                DailySpendPoint(
                  date: '2026-12-21',
                  label: '21 Dec',
                  cashPaise: 0,
                  upiPaise: 0,
                  duesPaise: 6000,
                  totalPaise: 6000,
                  jars: 2,
                  orders: 1,
                ),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.bySemanticsLabel('₹180'), findsOneWidget);
      expect(find.text('6 jars · 7 days'), findsOneWidget);
      expect(find.text('Paid ₹120'), findsOneWidget);
      expect(find.text('Due ₹60'), findsOneWidget);
    },
  );
}
