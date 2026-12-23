import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shodasha_donor/core/api_client.dart';
import 'package:shodasha_donor/features/wallet/donor_wallet_screen.dart';

class _StubWalletApi extends ApiClient {
  _StubWalletApi({
    this.held = 0,
    this.depositPaid = 0,
    this.dues = 0,
  }) : super(accessToken: 'test-token');

  final int held;
  final int depositPaid;
  final int dues;
  Map<String, dynamic>? activeRequest;

  @override
  Future<Map<String, dynamic>> ledgerMe() async => {
        'held': held,
        'deposit_paid': depositPaid,
        'deposit_refunded': 0,
        'wallet_held': depositPaid,
        'dues': dues,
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
  testWidgets('zero-jar custody renders quiet disabled action tile without layout collapse', (tester) async {
    final api = _StubWalletApi(held: 0, depositPaid: 0, dues: 0);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DonorWalletScreen(
            api: api,
            onOpenSubscriptions: () {},
          ),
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
  });

  testWidgets('active custody deduplicates jars count and lets customer request cash dues pickup with 4-digit code', (tester) async {
    final api = _StubWalletApi(held: 2, depositPaid: 30000, dues: 2800);

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: DonorWalletScreen(
            api: api,
            onOpenSubscriptions: () {},
          ),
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
  });
}
