import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/booking/booking_controller.dart';
import 'package:shodasha_donor/features/wallet/donor_wallet_screen.dart';

class _StubWalletApi extends ApiClient {
  _StubWalletApi({
    this.held = 0,
    this.depositPaid = 0,
    this.dues = 0,
    this.advancePaise = 0,
    this.referralCount = 0,
    this.referralCreditsPaise = 0,
    this.isOffice = false,
    this.dailyJarLimit = 10,
    this.monthlyDueDate,
    this.isOverdue = false,
  }) : super(accessToken: 'test-token');

  final int held;
  final int depositPaid;
  final int dues;
  final int advancePaise;
  final int referralCount;
  final int referralCreditsPaise;
  final bool isOffice;
  final int dailyJarLimit;
  final String? monthlyDueDate;
  final bool isOverdue;
  Map<String, dynamic>? activeRequest;

  @override
  Future<Map<String, dynamic>> ledgerMe() async => {
    'held': held,
    'deposit_paid': depositPaid,
    'deposit_refunded': 0,
    'wallet_held': depositPaid,
    'dues': dues,
    'advance_paise': advancePaise,
    'referral_count': referralCount,
    'referral_credits_paise': referralCreditsPaise,
    'is_office': isOffice,
    'daily_jar_limit': dailyJarLimit,
    if (monthlyDueDate != null) 'monthly_due_date': monthlyDueDate,
    'is_overdue': isOverdue,
    if (activeRequest != null) 'active_request': activeRequest,
  };

  @override
  Future<Map<String, dynamic>> requestDuesCashPickup({
    int? amountPaise,
    String? note,
    required String idempotencyKey,
  }) async {
    activeRequest = {
      'id': 'req_1',
      'requested_amount_paise': amountPaise ?? dues,
      'verification_code': '4829',
      'status': 'requested',
      'created_at': '2026-12-17T08:00:00Z',
    };
    return {'request': activeRequest, 'dues_paise': dues};
  }

  @override
  Future<Map<String, dynamic>> cancelDuesCashPickup(String requestId) async {
    activeRequest = null;
    return {'cancelled': true};
  }

  @override
  Future<List<dynamic>> listUserPayments({int limit = 50}) async => [];
}

void main() {
  testWidgets(
    'zero-jar custody renders quiet disabled action tile without layout collapse',
    (tester) async {
      final api = _StubWalletApi(held: 0, depositPaid: 0, dues: 0);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Verify empty custody title is rendered
      expect(find.text('No jars with you yet'), findsOneWidget);

      // Verify standalone empty pickup and duplicate "Payments & deposits" tile are removed
      expect(find.text('Return empty jars'), findsNothing);
      expect(find.text('Request empty jar pickup'), findsNothing);
      expect(find.text('Payments & deposits'), findsNothing);
      expect(find.text('Recent receipts'), findsOneWidget);
    },
  );

  testWidgets(
    'active custody deduplicates jars count and lets customer request cash dues pickup with 4-digit code',
    (tester) async {
      final api = _StubWalletApi(held: 2, depositPaid: 30000, dues: 2800);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      // Hero shows the jars count badge
      expect(find.text('2 jars with you'), findsOneWidget);

      // "Deposit details" card has "Deposit paid", but no duplicate "Jars with you" row
      expect(find.text('Deposit paid'), findsOneWidget);
      expect(find.text('Jars with you'), findsNothing);

      // Outstanding dues card shows cash pickup CTA instead of UPI link minting
      final buttonFinder = find.text('Pay dues (₹28 Cash Pickup)');
      expect(buttonFinder, findsOneWidget);

      await tester.tap(buttonFinder);
      await tester.pumpAndSettle();

      expect(find.text('Rider notified for ₹28 cash pickup'), findsOneWidget);
      expect(find.text('4 8 2 9'), findsOneWidget);
    },
  );

  testWidgets(
    'office wallet renders Office badge, monthly due date, and warn-only overdue notice',
    (tester) async {
      final api = _StubWalletApi(
        held: 25,
        dues: 250000,
        isOffice: true,
        dailyJarLimit: 50,
        monthlyDueDate: '2026-02-15',
        isOverdue: true,
      );

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Office · 50/day'), findsOneWidget);
      expect(find.text('Running monthly bill'), findsOneWidget);
      expect(find.text('Monthly due date'), findsOneWidget);
      expect(find.text('2026-02-15'), findsOneWidget);
      expect(
        find.textContaining('Deliveries continue normally'),
        findsOneWidget,
      );
    },
  );

  test('BookingController allows office jars up to daily_limit and skips ₹2,000 COD cap', () {
    final c = BookingController();
    c.applyAllowance({'is_office': true, 'daily_limit': 50});
    c.applyLedger(dues: 250000, held: 30, depositPaid: 0);
    c.setContainer(40);
    c.serverTotalPaise = 160000;

    expect(c.effectiveStepperMax, 50);
    expect(c.containerQty, 40);
    expect(c.isTanker, isFalse);
    expect(c.codAllowed, isTrue);
  });

  testWidgets('wallet displays referral rewards summary when credits > 0', (
    tester,
  ) async {
    final api = _StubWalletApi(
      advancePaise: 6000,
      referralCount: 2,
      referralCreditsPaise: 6000,
    );
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('Referral rewards (2)'), findsOneWidget);
    expect(find.text('Advance credit'), findsOneWidget);
    expect(find.text('₹60'), findsWidgets);
  });

  test('BookingController allows COD when held > 3 and sets returned empties up to held', () {
    final c = BookingController();
    c.applyLedger(dues: 0, held: 5, depositPaid: 0);
    c.setContainer(1);
    c.serverTotalPaise = 3000;

    expect(c.codAllowed, isTrue);
    c.setReturnedEmpties(4);
    expect(c.emptiesQty, 4);
    expect(c.declaredExtraEmpties, 3);
  });

  testWidgets('wallet shows Settle jar balance button when heldJars > 0 and dues == 0', (
    tester,
  ) async {
    final api = _StubWalletApi(held: 2, depositPaid: 0, dues: 0);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DonorWalletScreen(api: api, onOpenSubscriptions: () {}),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text("Can't return 2 jars? Settle jar balance"), findsOneWidget);
  });
}
