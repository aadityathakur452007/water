import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/tracking/location_buffer.dart';
import 'package:rider_app/features/tracking/permission_primer_sheet.dart';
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
    expect(find.text('Location sharing stopped'), findsOneWidget);
    expect(find.text('Allow location all the time (1-tap permission)'), findsOneWidget);
    ctrl.dispose();
  });

  testWidgets('showLocationPrimerSheet step 2 explains Allow all the time clearly',
      (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (ctx) => ElevatedButton(
              onPressed: () => showLocationPrimerSheet(
                ctx,
                foregroundAlreadyGranted: true,
              ),
              child: const Text('Prompt'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Prompt'));
    await tester.pumpAndSettle();
    expect(find.text('Allow location all the time'), findsOneWidget);
    expect(find.text('Open Location Permission'), findsOneWidget);
  });
}
