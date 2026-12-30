import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:vendor_app/core/api_client.dart';
import 'package:vendor_app/features/tracking/fleet_map_sheet.dart';
import 'package:vendor_app/features/tracking/rider_live_card.dart';
import 'package:vendor_app/features/tracking/tracking_controller.dart';
import 'package:vendor_app/features/tracking/tracking_models.dart';

class _FakeVendorApi extends ApiClient {
  _FakeVendorApi(this.payload) : super(baseUrl: 'https://example.test/v1');

  final Map<String, dynamic> payload;

  @override
  Future<Map<String, dynamic>> getLiveTracking({String? status}) async {
    return payload;
  }
}

void main() {
  test('VendorLiveRider parses coordinates and age labels', () {
    final live = VendorLiveRider.fromJson({
      'rider_id': 'r1',
      'rider_name': 'Suresh',
      'vendor_id': 'v1',
      'duty_status': 'on_duty',
      'pending_stops': 5,
      'lat': 12.9716,
      'lng': 77.5946,
      'speed_mps': 5.0,
      'battery_pct': 82,
      'freshness': 'live',
      'age_seconds': 8,
      'has_location': true,
    });
    expect(live.hasCoordinates, isTrue);
    expect(live.ageLabel, 'Just now');
    expect(live.freshness, VendorRiderFreshness.live);

    final zero = VendorLiveRider.fromJson({
      'rider_id': 'r2',
      'rider_name': 'Amit',
      'vendor_id': 'v1',
      'lat': 0,
      'lng': 0,
      'freshness': 'stale',
      'age_seconds': 95,
      'has_location': true,
    });
    expect(zero.hasCoordinates, isFalse);
    expect(zero.ageLabel, '1m ago');
  });

  test('VendorTrackingController loads snapshot and exposes counts', () async {
    final api = _FakeVendorApi({
      'riders': [
        {
          'rider_id': 'r1',
          'rider_name': 'Suresh',
          'vendor_id': 'v1',
          'pending_stops': 3,
          'lat': 12.9716,
          'lng': 77.5946,
          'freshness': 'live',
          'age_seconds': 5,
          'has_location': true,
        },
        {
          'rider_id': 'r2',
          'rider_name': 'Mohan',
          'vendor_id': 'v1',
          'pending_stops': 1,
          'lat': 12.98,
          'lng': 77.60,
          'freshness': 'stale',
          'age_seconds': 75,
          'has_location': true,
        },
      ],
      'map_config': {
        'raster_tile_url': 'https://tile.openstreetmap.org/{z}/{x}/{y}.png',
        'stale_after_s': 45,
        'offline_after_s': 180,
      },
    });

    final ctrl = VendorTrackingController(api: api, enableWebSocket: false);
    await ctrl.start();

    expect(ctrl.state, VendorStreamState.polling);
    expect(ctrl.liveCount, 1);
    expect(ctrl.staleCount, 1);
    expect(ctrl.riderById('r1')?.riderName, 'Suresh');

    ctrl.dispose();
  });

  test('VendorTrackingController accepts new session_id with seq reset to 1', () async {
    final api = _FakeVendorApi({
      'riders': [
        {
          'rider_id': 'r1',
          'rider_name': 'Suresh',
          'vendor_id': 'v1',
          'pending_stops': 2,
          'lat': 23.250,
          'lng': 77.410,
          'last_seq': 42,
          'session_id': 'sess-old',
          'freshness': 'live',
          'age_seconds': 5,
          'has_location': true,
        },
      ],
    });
    final ctrl = VendorTrackingController(api: api, enableWebSocket: false);
    await ctrl.start();

    // Same session lower seq -> ignored
    ctrl.handleWsMessageForTest({
      'type': 'rider_location',
      'rider': {
        'rider_id': 'r1',
        'lat': 23.251,
        'lng': 77.411,
        'last_seq': 10,
        'session_id': 'sess-old',
      },
    });
    expect(ctrl.riderById('r1')?.lat, 23.250);

    // New session with seq = 1 -> accepted immediately!
    ctrl.handleWsMessageForTest({
      'type': 'rider_location',
      'rider': {
        'rider_id': 'r1',
        'lat': 23.262,
        'lng': 77.422,
        'last_seq': 1,
        'session_id': 'sess-new',
      },
    });
    expect(ctrl.riderById('r1')?.lat, 23.262);
    expect(ctrl.riderById('r1')?.sessionId, 'sess-new');
    ctrl.dispose();
  });

  testWidgets('VendorFleetMapScreen switches to List view cleanly',
      (tester) async {
    final api = _FakeVendorApi({
      'riders': [
        {
          'rider_id': 'r1',
          'rider_name': 'Suresh Kumar',
          'vendor_id': 'v1',
          'pending_stops': 4,
          'lat': 12.9716,
          'lng': 77.5946,
          'freshness': 'live',
          'age_seconds': 12,
          'has_location': true,
        },
      ],
    });
    final ctrl = VendorTrackingController(api: api, enableWebSocket: false);
    await ctrl.refresh();

    await tester.pumpWidget(
      MaterialApp(
        home: VendorFleetMapScreen(controller: ctrl),
      ),
    );
    await tester.pump();

    // Selected rider name shows on both the map label chip and the bottom card.
    expect(find.text('Suresh Kumar'), findsNWidgets(2));
    expect(find.byType(RiderFreshnessBadge), findsOneWidget);

    await tester.tap(find.byIcon(Icons.list_alt_rounded));
    await tester.pumpAndSettle();
    expect(find.text('Suresh Kumar'), findsOneWidget);

    ctrl.dispose();
  });
}
