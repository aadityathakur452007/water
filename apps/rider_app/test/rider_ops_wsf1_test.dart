import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/delivery/delivery_screen.dart';
import 'package:rider_app/features/delivery/widgets/pod_sheet.dart';
import 'package:rider_app/features/sync/rider_sync_controller.dart';

class _StubRiderApi extends ApiClient {
  _StubRiderApi({
    this.throwNetworkOnComplete = false,
    Map<String, dynamic>? syncResponse,
  }) : syncResponse =
           syncResponse ??
           const {
             'applied': <String>[],
             'replayed': <String>[],
             'rejected': <Map<String, dynamic>>[],
           };

  bool throwNetworkOnComplete;
  Map<String, dynamic> syncResponse;

  Map<String, dynamic>? lastCompleteCall;
  Map<String, dynamic>? lastFailCall;
  List<Map<String, dynamic>>? lastSyncItems;

  @override
  Map<String, dynamic>? get riderUser => const {
    'id': 'r1',
    'name': 'Raju Rider',
    'role': 'rider',
  };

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
  }) async {
    if (throwNetworkOnComplete) {
      throw ApiException(
        statusCode: 0,
        message: 'Network unavailable',
        code: 'NETWORK',
      );
    }
    lastCompleteCall = {
      'stopId': stopId,
      'deliveryOtp': deliveryOtp,
      'emptiesCount': emptiesCount,
      'fullsGiven': fullsGiven,
      'cash': cash,
      'damagedEmpties': damagedEmpties,
      'capsMissing': capsMissing,
      'emptyCondition': emptyCondition,
      'sealOk': sealOk,
      'idempotencyKey': idempotencyKey,
    };
    return {'status': 'delivered', 'stop_id': stopId};
  }

  @override
  Future<Map<String, dynamic>> failDelivery({
    required String stopId,
    required String reasonCode,
    String note = '',
  }) async {
    lastFailCall = {'stopId': stopId, 'reasonCode': reasonCode, 'note': note};
    return {'status': 'failed', 'stop_id': stopId};
  }

  @override
  Future<Map<String, dynamic>> syncBatch(
    List<Map<String, dynamic>> items,
  ) async {
    lastSyncItems = items;
    return syncResponse;
  }
}

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  testWidgets(
    'PodSheet sends damaged empties, clamped caps, condition & seal',
    (tester) async {
      final api = _StubRiderApi();
      final stop = {
        'id': 'stop-1',
        'customer_name': 'Asha Sharma',
        'customer_phone': '+91 98*** **100',
        'quantity': 2,
        'empties_expected': 3,
        'max_empties': 3,
        'amount_due': 6000,
        'payment_mode': 'cod',
        'is_offline_customer': false,
        'address': {'formatted': 'B-12 Arera Colony'},
      };
      var completed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PodSheet(
              stop: stop,
              api: api,
              onSuccess: () => completed = true,
            ),
          ),
        ),
      );

      // Enter OTP
      await tester.enterText(find.byType(TextField).first, '1234');

      // Add 1 damaged empty -> choose Contaminated -> add 1 missing cap -> uncheck seal
      final addButtons = find.byIcon(Icons.add_circle_outline_rounded);
      // 0: fulls, 1: empties, 2: damaged, 3: caps
      await tester.ensureVisible(addButtons.at(2));
      await tester.tap(addButtons.at(2));
      await tester.pumpAndSettle();

      await tester.ensureVisible(find.text('Contaminated'));
      await tester.tap(find.text('Contaminated'));
      await tester.pump();

      await tester.ensureVisible(addButtons.at(3));
      await tester.tap(addButtons.at(3));
      await tester.pump();

      final sealSwitch = find.byType(SwitchListTile);
      await tester.ensureVisible(sealSwitch);
      await tester.tap(sealSwitch);
      await tester.pump();

      final submitBtn = find.text('Verify & Complete');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(completed, isTrue);
      expect(api.lastCompleteCall?['emptiesCount'], 3);
      expect(api.lastCompleteCall?['damagedEmpties'], 1);
      expect(api.lastCompleteCall?['capsMissing'], 1);
      expect(api.lastCompleteCall?['emptyCondition'], 'contaminated');
      expect(api.lastCompleteCall?['sealOk'], isFalse);
      expect(api.lastCompleteCall?['idempotencyKey'], isNotEmpty);
    },
  );

  testWidgets('PodSheet fail mode calls failDelivery with reason & note', (
    tester,
  ) async {
    final api = _StubRiderApi();
    var failed = false;
    final stop = {
      'id': 'stop-2',
      'customer_name': 'Ravi Verma',
      'quantity': 1,
      'empties_expected': 1,
      'amount_due': 3000,
      'payment_mode': 'cod',
      'address': {'formatted': 'Shop 5 MP Nagar'},
    };

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PodSheet(
            stop: stop,
            api: api,
            onSuccess: () {},
            onFailed: () => failed = true,
          ),
        ),
      ),
    );

    await tester.ensureVisible(find.text('Mark failed'));
    await tester.tap(find.text('Mark failed'));
    await tester.pumpAndSettle();

    await tester.tap(find.text('Shop closed'));
    await tester.pump();
    await tester.enterText(find.byType(TextField).last, 'Shutter down');

    await tester.ensureVisible(find.text('Confirm Failed'));
    await tester.tap(find.text('Confirm Failed'));
    await tester.pumpAndSettle();

    expect(failed, isTrue);
    expect(api.lastFailCall, {
      'stopId': 'stop-2',
      'reasonCode': 'SHOP_CLOSED',
      'note': 'Shutter down',
    });
  });

  testWidgets(
    'Network error queues PoD offline and RiderSyncController flushes',
    (tester) async {
      final api = _StubRiderApi(throwNetworkOnComplete: true);
      final sync = RiderSyncController(api: api);
      await sync.load();
      var queuedOffline = false;

      final stop = {
        'id': 'stop-offline',
        'customer_name': 'Kiran Rao',
        'quantity': 1,
        'empties_expected': 1,
        'amount_due': 3000,
        'payment_mode': 'cod',
        'address': {'formatted': '10 Kolar Rd'},
      };

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: PodSheet(
              stop: stop,
              api: api,
              syncController: sync,
              onSuccess: () {},
              onQueuedOffline: () => queuedOffline = true,
            ),
          ),
        ),
      );

      await tester.enterText(find.byType(TextField).first, '4321');
      final submitBtn = find.text('Verify & Complete');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(queuedOffline, isTrue);
      expect(sync.queue.length, 1);
      expect(sync.hasPendingStop('stop-offline'), isTrue);

      // Survives reload from SharedPreferences
      final reloaded = RiderSyncController(api: api);
      await reloaded.load();
      expect(reloaded.queue.length, 1);

      // Add a rejected stop and verify flush removes applied & quarantines rejected
      await reloaded.enqueuePod(
        stopId: 'stop-bad',
        cashAmountPaise: 4500,
        pod: {'delivery_otp': '0000', 'empties_count': 0, 'cash': 4500},
      );
      api.syncResponse = {
        'applied': ['stop-offline'],
        'replayed': <String>[],
        'rejected': [
          {
            'stop_id': 'stop-bad',
            'code': 'WRONG_OTP',
            'message': 'Wrong delivery OTP',
          },
        ],
      };

      final ok = await reloaded.syncNow();
      expect(ok, isTrue);
      expect(reloaded.queue, isEmpty);
      expect(reloaded.rejected.length, 1);
      expect(
        reloaded.rejected.first['cash_warning'],
        contains('₹45 cash collected offline'),
      );
    },
  );

  testWidgets(
    'DeliveryScreen stop search filters stops and renders sync banner',
    (tester) async {
      final api = _StubRiderApi(
        syncResponse: {
          'applied': ['s1'],
          'replayed': <String>[],
          'rejected': <Map<String, dynamic>>[],
        },
      );
      final sync = RiderSyncController(api: api);
      await sync.load();
      await sync.enqueuePod(
        stopId: 's1',
        pod: {'delivery_otp': '1234', 'empties_count': 1, 'cash': 0},
      );

      final stops = [
        {
          'id': 's1',
          'seq': 1,
          'status': 'pending',
          'customer_name': 'Neha Joshi',
          'customer_phone': '+91 98*** **111',
          'quantity': 1,
          'amount_due': 3000,
          'payment_mode': 'cod',
          'address': {'formatted': 'Arera Colony E-4', 'landmark': 'Near Park'},
        },
        {
          'id': 's2',
          'seq': 2,
          'status': 'pending',
          'customer_name': 'Vikram Patel',
          'customer_phone': '+91 97*** **222',
          'quantity': 2,
          'amount_due': 6000,
          'payment_mode': 'cod',
          'address': {'formatted': 'Kolar Road Lane 3'},
        },
      ];

      var refreshed = false;
      await tester.pumpWidget(
        MaterialApp(
          home: DeliveryScreen(
            api: api,
            loadState: RouteLoadState.ready,
            stops: stops,
            summary: const {'total': 2, 'delivered': 0, 'pending': 2},
            dutyStatus: 'on_duty',
            errorMessage: null,
            syncController: sync,
            onRefresh: ({bool silent = false}) async {
              refreshed = true;
            },
          ),
        ),
      );
      await tester.pump();

      expect(find.text('1 delivery pending sync'), findsOneWidget);
      expect(find.text('Queued offline'), findsOneWidget);
      expect(find.text('Neha Joshi'), findsOneWidget);

      await tester.enterText(find.byType(TextField), 'Kolar');
      await tester.pump();
      expect(find.text('Neha Joshi'), findsNothing);
      await tester.ensureVisible(find.text('Vikram Patel'));
      expect(find.text('Vikram Patel'), findsOneWidget);

      await tester.tap(find.text('Sync now'));
      await tester.pumpAndSettle();
      expect(refreshed, isTrue);
      expect(sync.queue, isEmpty);
    },
  );
}
