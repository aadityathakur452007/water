import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:latlong2/latlong.dart';
import 'package:material_ui/material_ui.dart';
import 'package:rider_app/core/api_client.dart';
import 'package:rider_app/features/route_map/route_map_screen.dart';
import 'package:rider_app/features/route_map/route_plan.dart';
import 'package:rider_app/features/tracking/tracking_service.dart';

void main() {
  test('RoutePlan.fromJson parses geometry, legs and straight-line flag', () {
    final plan = RoutePlan.fromJson({
      'routing': 'straight-line',
      'optimized': false,
      'ordered_stop_ids': ['s1', 's2'],
      'legs': [
        {'stop_id': 's1', 'distance_m': 850.0, 'duration_s': 170.0, 'pin_missing': false},
        {'stop_id': 's2', 'distance_m': 0.0, 'duration_s': 0.0, 'pin_missing': true},
      ],
      'geometry': [
        [23.25, 77.41],
        [23.26, 77.42],
      ],
      'total_distance_m': 850.0,
      'total_duration_s': 170.0,
    });

    expect(plan.isStraightLine, isTrue);
    expect(plan.orderedStopIds, ['s1', 's2']);
    expect(plan.geometry, [const LatLng(23.25, 77.41), const LatLng(23.26, 77.42)]);
    expect(plan.legsByStop['s1']?.distanceM, 850.0);
    expect(plan.legsByStop['s2']?.pinMissing, isTrue);
  });

  test('distance and duration formatting stay tabular-friendly', () {
    expect(formatRouteDistance(350), '350 m');
    expect(formatRouteDistance(1250), contains('km'));
    expect(formatRouteDuration(30), 'under 1 min');
    expect(formatRouteDuration(360), 'approx. 6 min');
    expect(formatRouteDuration(3900), 'approx. 1 h 5 min');
  });

  testWidgets('RouteMapScreen shows next stop card and actions', (tester) async {
    final mock = MockClient((req) async {
      return http.Response(
        jsonEncode({
          'routing': 'osrm',
          'optimized': false,
          'ordered_stop_ids': ['s1', 's2'],
          'legs': [
            {'stop_id': 's1', 'distance_m': 1200.0, 'duration_s': 300.0, 'pin_missing': false},
            {'stop_id': 's2', 'distance_m': 900.0, 'duration_s': 240.0, 'pin_missing': false},
          ],
          'geometry': [
            [23.25, 77.41],
            [23.255, 77.415],
            [23.26, 77.42],
          ],
          'total_distance_m': 2100.0,
          'total_duration_s': 540.0,
        }),
        200,
        headers: {'content-type': 'application/json'},
      );
    });
    final api = ApiClient(baseUrl: 'https://example.test', client: mock);
    final tracking = RiderTrackingController(api: api, enableHardwarePlugins: false);

    Map<String, dynamic> stop(String id, int seq, String name) => {
          'id': id,
          'seq': seq,
          'status': 'pending',
          'customer_name': name,
          'customer_phone': '9000000001',
          'quantity': 1,
          'amount_due': 3000,
          'lat': 23.255 + seq * 0.005,
          'lng': 77.415 + seq * 0.005,
          'address': {'formatted': 'House 12, MG Road', 'landmark': 'Near park'},
        };

    await tester.pumpWidget(
      MaterialApp(
        home: RouteMapScreen(
          api: api,
          stops: [stop('s1', 1, 'Asha Verma'), stop('s2', 2, 'Rohit Jain')],
          tracking: tracking,
          focusStopId: 's1',
          onMarkDelivered: (_) async => 'delivered',
          onCall: (_) {},
        ),
      ),
    );
    await tester.pump(const Duration(milliseconds: 300));

    expect(find.text('Morning route'), findsOneWidget);
    expect(find.text('Asha Verma'), findsWidgets);
    expect(find.text('Mark delivered'), findsOneWidget);
    expect(find.text('Call'), findsOneWidget);
    tracking.dispose();
  });
}
