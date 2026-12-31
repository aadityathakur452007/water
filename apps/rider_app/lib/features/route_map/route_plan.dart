import 'dart:math' as math;

import 'package:latlong2/latlong.dart';

/// Server route plan (ADR-358): road geometry + per-leg distance/duration,
/// or labelled straight-line geometry when routing is unavailable.
class RoutePlan {
  const RoutePlan({
    required this.routing,
    required this.optimized,
    required this.orderedStopIds,
    required this.legsByStop,
    required this.geometry,
    required this.totalDistanceM,
    required this.totalDurationS,
  });

  final String routing; // 'osrm' | 'straight-line'
  final bool optimized;
  final List<String> orderedStopIds;
  final Map<String, RouteLeg> legsByStop;
  final List<LatLng> geometry;
  final double totalDistanceM;
  final double totalDurationS;

  bool get isStraightLine => routing == 'straight-line';

  factory RoutePlan.fromJson(Map<String, dynamic> json) {
    final legs = <String, RouteLeg>{};
    for (final raw in (json['legs'] as List?) ?? const []) {
      if (raw is! Map) continue;
      final leg = RouteLeg.fromJson(Map<String, dynamic>.from(raw));
      legs[leg.stopId] = leg;
    }
    final geometry = <LatLng>[];
    for (final raw in (json['geometry'] as List?) ?? const []) {
      if (raw is List && raw.length >= 2 && raw[0] is num && raw[1] is num) {
        geometry.add(
          LatLng((raw[0] as num).toDouble(), (raw[1] as num).toDouble()),
        );
      }
    }
    return RoutePlan(
      routing: json['routing']?.toString() ?? 'straight-line',
      optimized: json['optimized'] == true,
      orderedStopIds: [
        for (final id in (json['ordered_stop_ids'] as List?) ?? const [])
          if (id is String) id,
      ],
      legsByStop: legs,
      geometry: geometry,
      totalDistanceM: (json['total_distance_m'] as num?)?.toDouble() ?? 0,
      totalDurationS: (json['total_duration_s'] as num?)?.toDouble() ?? 0,
    );
  }
}

class RouteLeg {
  const RouteLeg({
    required this.stopId,
    required this.distanceM,
    required this.durationS,
    required this.pinMissing,
  });

  final String stopId;
  final double distanceM;
  final double durationS;
  final bool pinMissing;

  factory RouteLeg.fromJson(Map<String, dynamic> json) => RouteLeg(
    stopId: json['stop_id']?.toString() ?? '',
    distanceM: (json['distance_m'] as num?)?.toDouble() ?? 0,
    durationS: (json['duration_s'] as num?)?.toDouble() ?? 0,
    pinMissing: json['pin_missing'] == true,
  );
}

double haversineMeters(LatLng a, LatLng b) {
  const r = 6371000.0;
  final dLat = (b.latitude - a.latitude) * math.pi / 180;
  final dLng = (b.longitude - a.longitude) * math.pi / 180;
  final h =
      math.sin(dLat / 2) * math.sin(dLat / 2) +
      math.cos(a.latitude * math.pi / 180) *
          math.cos(b.latitude * math.pi / 180) *
          math.sin(dLng / 2) *
          math.sin(dLng / 2);
  return 2 * r * math.asin(math.sqrt(h));
}

/// Nearest-vertex distance to a polyline (cheap off-route proxy; the server
/// route geometry is dense, so vertex distance tracks segment distance).
double nearestDistanceToLineM(LatLng point, List<LatLng> line) {
  if (line.isEmpty) return double.infinity;
  var best = double.infinity;
  for (final vertex in line) {
    final d = haversineMeters(point, vertex);
    if (d < best) best = d;
  }
  return best;
}

String formatRouteDistance(double meters) {
  if (meters < 1000) return '${meters.round()} m';
  final km = meters / 1000;
  return km >= 10
      ? '${km.toStringAsFixed(1)} km'
      : '${km.toStringAsFixed(2).replaceFirst(RegExp(r'0$'), '')} km';
}

String formatRouteDuration(double seconds) {
  if (seconds < 45) return 'under 1 min';
  final mins = (seconds / 60).round();
  if (mins < 60) return 'approx. $mins min';
  return 'approx. ${mins ~/ 60} h ${mins % 60} min';
}

LatLng? stopLatLng(Map<String, dynamic> stop) {
  final lat = (stop['lat'] as num?)?.toDouble();
  final lng = (stop['lng'] as num?)?.toDouble();
  if (lat == null || lng == null || (lat == 0 && lng == 0)) return null;
  return LatLng(lat, lng);
}
