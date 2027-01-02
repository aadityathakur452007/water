import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/tracking/location_buffer.dart';
import 'package:rider_app/features/tracking/permission_primer_sheet.dart';
import 'package:rider_app/features/tracking/tracking_engine.dart';
import 'package:rider_app/features/tracking/tracking_service.dart';
import 'package:rider_app/features/tracking/tracking_state.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  setUp(() {
    SharedPreferences.setMockInitialValues({});
  });

  test('LocationPingBuffer caps at 100 entries and restores newest first',
      () async {
    final buf = LocationPingBuffer();
    final oldTs =
        DateTime.now().toUtc().subtract(const Duration(minutes: 10)).toIso8601String();
    final freshTs = DateTime.now().toUtc().toIso8601String();

    for (var i = 1; i <= 105; i++) {
      await buf.push({
        'seq': i,
        'lat': 12.9 + i * 0.0001,
        'lng': 77.6,
        'device_ts': i < 105 ? oldTs : freshTs,
      });
    }
    expect(buf.length, LocationPingBuffer.maxEntries);

    final latest = await buf.takeLatestAndPrune();
    expect(latest, isNotNull);
    expect(latest!['seq'], 105);
    expect(buf.length, 0);
  });

  test('RiderTrackingController enforces Rule 1A operational states', () async {
    final api = ApiClient(baseUrl: 'https://example.test');
    final ctrl = RiderTrackingController(
      api: api,
      enableHardwarePlugins: false,
    );

    await ctrl.syncFromRoutePayload({
      'duty_status': 'off_duty',
      'stops': [],
      'tracking_policy': {
        'eligible': false,
        'tracking_armed': false,
        'within_window': true,
        'reason': 'off_duty',
      },
    });
    expect(ctrl.snapshot.state, RiderTrackingState.trackingStopped);

    await ctrl.syncFromRoutePayload({
      'duty_status': 'on_duty',
      'stops': [],
      'tracking_policy': {
        'eligible': false,
        'tracking_armed': true,
        'within_window': true,
        'reason': 'no_active_stops',
      },
    });
    expect(ctrl.snapshot.state, RiderTrackingState.deliveryCompleted);

    await ctrl.syncFromRoutePayload({
      'duty_status': 'on_duty',
      'stops': [
        {'id': 's1', 'order_id': 'o1', 'status': 'pending'},
      ],
      'tracking_policy': {
        'eligible': false,
        'tracking_armed': true,
        'within_window': false,
        'reason': 'outside_window',
      },
    });
    expect(ctrl.snapshot.state, RiderTrackingState.readyForDuty);

    await ctrl.syncFromRoutePayload({
      'duty_status': 'on_duty',
      'stops': [
        {'id': 's1', 'order_id': 'o1', 'status': 'pending'},
      ],
      'tracking_policy': {
        'eligible': true,
        'tracking_armed': true,
        'within_window': true,
        'reason': null,
      },
    });
    expect(ctrl.snapshot.state, RiderTrackingState.shiftActive);
    ctrl.dispose();
  });

  testWidgets('TrackingStatusCard and primer sheet render cleanly',
      (tester) async {
    final api = ApiClient(baseUrl: 'https://example.test');
    final ctrl = RiderTrackingController(
      api: api,
      enableHardwarePlugins: false,
    );

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Padding(
            padding: const EdgeInsets.all(16),
            child: TrackingStatusCard(tracking: ctrl),
          ),
        ),
      ),
    );
    expect(find.text('Off duty'), findsOneWidget);
    expect(find.text('Optional: allow location all the time'), findsNothing);
    ctrl.dispose();
  });

  testWidgets('showLocationPrimerSheet prompts While using the app cleanly',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showLocationPrimerSheet(
                ctx,
                foregroundAlreadyGranted: false,
              ),
              child: const Text('Prompt'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Prompt'));
    await tester.pumpAndSettle();
    expect(find.text('Allow location for deliveries'), findsOneWidget);
    expect(find.text('Continue & Allow'), findsOneWidget);
  });

  test('RiderTrackingEngine includes active_order_ids and battery_pct via HTTP fallback',
      () async {
    final sentPayloads = <Map<String, dynamic>>[];
    final mockHttp = MockClient((req) async {
      sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response('{"status":"accepted"}', 200);
    });
    final api = ApiClient(baseUrl: 'https://example.test', client: mockHttp);
    final buf = LocationPingBuffer();
    await buf.ensureLoaded();

    RiderTrackingState? latestState;
    final engine = RiderTrackingEngine(
      api: api,
      buffer: buf,
      readBatteryPct: () async => 78,
      onStatus: ({
        state,
        lastLat,
        lastLng,
        lastAccuracyM,
        lastSentAt,
        bufferedCount,
        seq,
        wsConnected,
        pendingStops,
      }) {
        if (state != null) latestState = state;
      },
    );
    engine.configure(
      eligible: true,
      movingIntervalS: 10,
      stationaryIntervalS: 45,
      distanceFilterM: 25,
      pendingStops: 2,
      activeOrderId: 'o1',
      activeStopId: 's1',
      activeOrderIds: const ['o1', 'o2'],
    );

    await engine.onRawPosition(
      lat: 23.255,
      lng: 77.415,
      accuracyM: 6.5,
      headingDeg: 45.0,
      speedMps: 4.0,
      deviceTs: DateTime.now().toUtc(),
      isMock: false,
    );

    expect(latestState, RiderTrackingState.transmitting);
    expect(sentPayloads, hasLength(1));
    expect(sentPayloads.first['active_order_id'], 'o1');
    expect(sentPayloads.first['active_order_ids'], ['o1', 'o2']);
    expect(sentPayloads.first['battery_pct'], 78);
    expect(sentPayloads.first['connectivity'], 'http_fallback');
    engine.stop();
  });

  test('RiderTrackingEngine resilientPulse flushes buffered points and emits idle heartbeat cleanly',
      () async {
    final sentPayloads = <Map<String, dynamic>>[];
    final mockHttp = MockClient((req) async {
      sentPayloads.add(jsonDecode(req.body) as Map<String, dynamic>);
      return http.Response('{"status":"accepted"}', 200);
    });
    final api = ApiClient(baseUrl: 'https://example.test', client: mockHttp);
    final buf = LocationPingBuffer();
    await buf.ensureLoaded();
    await buf.push({
      'lat': 23.251,
      'lng': 77.411,
      'accuracy_m': 8.0,
      'heading_deg': 0.0,
      'speed_mps': 0.0,
      'device_ts': DateTime.now().toUtc().toIso8601String(),
      'seq': 1,
      'session_id': buf.sessionId,
      'tracking_state': 'transmitting',
      'connectivity': 'buffered',
      'is_mock': false,
    });

    final engine = RiderTrackingEngine(
      api: api,
      buffer: buf,
      onStatus: ({
        state,
        lastLat,
        lastLng,
        lastAccuracyM,
        lastSentAt,
        bufferedCount,
        seq,
        wsConnected,
        pendingStops,
      }) {},
    );
    engine.configure(
      eligible: true,
      movingIntervalS: 10,
      stationaryIntervalS: 45,
      distanceFilterM: 25,
      pendingStops: 1,
    );

    await engine.resilientPulse();
    expect(sentPayloads, hasLength(1));
    expect(buf.length, 0);
    engine.stop();
  });
}
