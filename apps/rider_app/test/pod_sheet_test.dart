import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';

import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/delivery/widgets/pod_sheet.dart';

class _FakeApiClient extends ApiClient {
  _FakeApiClient() : super();

  Completer<Map<String, dynamic>>? completeCompleter;
  String? lastDeliveryOtp;
  String? lastCancelledStopId;
  String? lastCancelReason;
  String? lastCancelOtp;

  @override
  Future<Map<String, dynamic>> completeDelivery({
    required String stopId,
    required String deliveryOtp,
    int emptiesCount = 0,
    int? fullsGiven,
    int cash = 0,
    bool unpaidToday = false,
    int damagedEmpties = 0,
    int capsMissing = 0,
    String? emptyCondition,
    bool? sealOk,
    String? idempotencyKey,
  }) {
    lastDeliveryOtp = deliveryOtp;
    final c = completeCompleter;
    if (c != null) return c.future;
    return Future.value({'status': 'delivered', 'stop_id': stopId});
  }

  @override
  Future<Map<String, dynamic>> cancelDelivery({
    required String stopId,
    String? cancelOtp,
    String reason = 'CUSTOMER_UNREACHABLE',
    String note = '',
  }) async {
    lastCancelledStopId = stopId;
    lastCancelOtp = cancelOtp;
    lastCancelReason = reason;
    return {'status': 'cancelled', 'stop_id': stopId};
  }
}

void main() {
  group('HandoverMode State Machine Resolution', () {
    test('daily subscription resolves to HandoverMode.dailySubscription', () {
      final stop = {
        'is_subscription': true,
        'is_monthly_dues': false,
        'amount_due': 0,
        'payment_mode': 'cod',
      };
      expect(resolveHandoverMode(stop), equals(HandoverMode.dailySubscription));
    });

    test('month-end dues with amount_due > 0 resolves to HandoverMode.monthEndDues', () {
      final stop = {
        'is_subscription': true,
        'is_monthly_dues': true,
        'amount_due': 5600,
        'payment_mode': 'cod',
      };
      expect(resolveHandoverMode(stop), equals(HandoverMode.monthEndDues));
    });

    test(
      'standard COD with amount_due > 0 resolves to HandoverMode.standardCod',
      () {
        final stop = {
          'is_subscription': false,
          'is_monthly_dues': false,
          'amount_due': 2800,
          'payment_mode': 'cod',
        };
        expect(resolveHandoverMode(stop), equals(HandoverMode.standardCod));
      },
    );

    test('prepaid UPI resolves to HandoverMode.prepaid', () {
      final stop = {
        'is_subscription': false,
        'is_monthly_dues': false,
        'payment_status': 'paid_upi',
        'amount_due': 0,
        'payment_mode': 'upi',
      };
      expect(resolveHandoverMode(stop), equals(HandoverMode.prepaid));
    });

    test('unpaid_today resolves to HandoverMode.unpaidUdhaar', () {
      final stop = {
        'is_subscription': false,
        'is_monthly_dues': false,
        'unpaid_today': true,
        'status': 'done',
        'amount_due': 2800,
        'payment_mode': 'cod',
      };
      expect(resolveHandoverMode(stop), equals(HandoverMode.unpaidUdhaar));
    });

    test('advance paid day resolves to HandoverMode.dailySubscription', () {
      final stop = {
        'is_subscription': false,
        'is_advance_paid': true,
        'is_monthly_dues': false,
        'amount_due': 0,
        'payment_mode': 'cod',
      };
      expect(resolveHandoverMode(stop), equals(HandoverMode.dailySubscription));
    });
  });

  group('PodSheet UI Mode Rendering', () {
    testWidgets(
      'daily subscription renders monthly banner and hides cash collection checkbox',
      (tester) async {
        final stop = {
          'id': 'stop-sub-1',
          'customer_name': 'Aaditya',
          'customer_phone': '+919713710316',
          'quantity': 1,
          'empties_expected': 1,
          'is_subscription': true,
          'is_monthly_dues': false,
          'amount_due': 0,
          'payment_mode': 'cod',
          'address': {'formatted': 'E-8 Arera Colony', 'has_lift': true},
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PodSheet(
                stop: stop,
                api: _FakeApiClient(),
                onSuccess: () {},
              ),
            ),
          ),
        );

        // Verify monthly plan banner is displayed
        expect(find.text('Monthly plan · ₹0 due today'), findsOneWidget);

        // Verify cash collection checkbox is NOT present
        expect(find.byType(Checkbox), findsNothing);
      },
    );

    testWidgets('month-end dues renders cash received field without tags', (
      tester,
    ) async {
      final stop = {
        'id': 'stop-dues-1',
        'customer_name': 'Aaditya',
        'customer_phone': '+919713710316',
        'quantity': 1,
        'empties_expected': 1,
        'is_subscription': true,
        'is_monthly_dues': true,
        'amount_due': 8400,
        'payment_mode': 'cod',
        'address': {'formatted': 'E-8 Arera Colony', 'has_lift': true},
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PodSheet(stop: stop, api: _FakeApiClient(), onSuccess: () {}),
          ),
        ),
      );

      // 046 derive model: single cash-received field, no checkbox/tagging.
      expect(find.text('Collect ₹84'), findsOneWidget);
      expect(find.byType(Checkbox), findsNothing);
      expect(find.text('Cash received (₹)'), findsOneWidget);
      expect(find.text('Jars delivered'), findsOneWidget);

      // Entering over max allowed advance (84 + 500 = 584) shows inline validation error
      final cashField = find.widgetWithText(TextField, 'Cash received (₹)');
      await tester.enterText(cashField, '9999');
      await tester.pump();
      expect(
        find.text('Cannot exceed ₹584 (due + ₹500 advance)'),
        findsOneWidget,
      );
    });

    testWidgets(
      'F3 repeat pilot shows Verifying -> pops at 0ms dwell on success',
      (tester) async {
        final api = _FakeApiClient()
          ..completeCompleter = Completer<Map<String, dynamic>>();
        var succeeded = false;
        final stop = {
          'id': 'stop-pod-1',
          'customer_name': 'Aaditya',
          'customer_phone': '+919713710316',
          'quantity': 1,
          'empties_expected': 1,
          'is_subscription': true,
          'is_monthly_dues': false,
          'amount_due': 0,
          'payment_mode': 'cod',
          'address': {'formatted': 'E-8 Arera Colony', 'has_lift': true},
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: Builder(
                builder: (ctx) => TextButton(
                  onPressed: () {
                    showModalBottomSheet<void>(
                      context: ctx,
                      isScrollControlled: true,
                      builder: (_) => PodSheet(
                        stop: stop,
                        api: api,
                        onSuccess: () => succeeded = true,
                      ),
                    );
                  },
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        );

        await tester.tap(find.text('open'));
        await tester.pumpAndSettle();

        await tester.enterText(find.byType(TextField).first, '1234');
        await tester.tap(find.text('Verify & Complete'));
        await tester.pump();
        await tester.pump(const Duration(milliseconds: 180));

        expect(find.text('Verifying…'), findsOneWidget);
        expect(succeeded, isFalse);

        api.completeCompleter!.complete({
          'status': 'delivered',
          'stop_id': 'stop-pod-1',
        });
        await tester.pumpAndSettle();

        expect(succeeded, isTrue);
        expect(find.byType(PodSheet), findsNothing);
      },
    );

    testWidgets(
      'otp_required false hides Customer Delivery OTP and completes directly',
      (tester) async {
        final api = _FakeApiClient();
        var succeeded = false;
        final stop = {
          'id': 'stop-no-otp',
          'order_id': 'ord-no-otp',
          'customer_name': 'Sita Ram',
          'quantity': 1,
          'empties_expected': 1,
          'is_subscription': false,
          'is_monthly_dues': false,
          'amount_due': 0,
          'payment_mode': 'upi',
          'otp_required': false,
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PodSheet(
                stop: stop,
                api: api,
                onSuccess: () => succeeded = true,
              ),
            ),
          ),
        );

        expect(find.text('Customer Delivery OTP'), findsNothing);
        expect(
          find.text('Customer chose direct delivery — no OTP required'),
          findsOneWidget,
        );
        await tester.tap(find.text('Verify & Complete'));
        await tester.pumpAndSettle();
        expect(succeeded, isTrue);
        expect(api.lastDeliveryOtp, '');
      },
    );

    testWidgets(
      'Cancel stop instead allows direct rider cancel without vendor OTP',
      (tester) async {
        final api = _FakeApiClient();
        var cancelled = false;
        final stop = {
          'id': 'stop-cancel-1',
          'order_id': 'ord-cancel-1',
          'customer_name': 'Mohan',
          'quantity': 1,
          'empties_expected': 1,
          'is_subscription': false,
          'is_monthly_dues': false,
          'amount_due': 7000,
          'payment_mode': 'cod',
          'otp_required': true,
        };

        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PodSheet(
                stop: stop,
                api: api,
                onSuccess: () {},
                onCancelled: () => cancelled = true,
              ),
            ),
          ),
        );

        await tester.ensureVisible(find.text('Cancel stop instead'));
        await tester.tap(find.text('Cancel stop instead'));
        await tester.pumpAndSettle();

        expect(
          find.textContaining('without vendor approval'),
          findsOneWidget,
        );
        expect(find.textContaining('Vendor Cancel OTP'), findsNothing);

        await tester.ensureVisible(find.text('Confirm Cancel'));
        await tester.tap(find.text('Confirm Cancel'));
        await tester.pumpAndSettle();

        expect(cancelled, isTrue);
        expect(api.lastCancelledStopId, 'stop-cancel-1');
        expect(api.lastCancelOtp, isNull);
        expect(api.lastCancelReason, isNotEmpty);
      },
    );
  });
}
