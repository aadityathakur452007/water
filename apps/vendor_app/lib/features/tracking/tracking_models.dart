import 'package:flutter/foundation.dart';

enum VendorRiderFreshness { live, stale, offline, stopped, idle }

VendorRiderFreshness parseVendorFreshness(String? raw) => switch (raw) {
      'live' => VendorRiderFreshness.live,
      'stale' => VendorRiderFreshness.stale,
      'offline' => VendorRiderFreshness.offline,
      'stopped' => VendorRiderFreshness.stopped,
      _ => VendorRiderFreshness.idle,
    };

@immutable
class VendorLiveRider {
  const VendorLiveRider({
    required this.riderId,
    required this.riderName,
    this.riderPhone,
    required this.vendorId,
    this.dutyStatus = 'off_duty',
    this.pendingStops = 0,
    this.completedStops = 0,
    this.activeOrderId,
    this.activeStopId,
    this.lat,
    this.lng,
    this.trail = const [],
    this.accuracyM,
    this.headingDeg,
    this.speedMps,
    this.trackingState,
    this.connectivity,
    this.isMock = false,
    this.trackingReason,
    this.batteryPct,
    this.lastSeq,
    this.sessionId,
    this.serverTs,
    this.freshness = VendorRiderFreshness.idle,
    this.ageSeconds,
    this.hasLocation = false,
  });

  final String riderId;
  final String riderName;
  final String? riderPhone;
  final String vendorId;
  final String dutyStatus;
  final int pendingStops;
  final int completedStops;
  final String? activeOrderId;
  final String? activeStopId;
  final double? lat;
  final double? lng;
  final List<List<double>> trail;
  final double? accuracyM;
  final double? headingDeg;
  final double? speedMps;
  final String? trackingState;
  final String? connectivity;
  final bool isMock;
  final String? trackingReason;
  final int? batteryPct;
  final int? lastSeq;
  final String? sessionId;
  final String? serverTs;
  final VendorRiderFreshness freshness;
  final int? ageSeconds;
  final bool hasLocation;

  bool get hasCoordinates =>
      hasLocation && lat != null && lng != null && !(lat == 0 && lng == 0);

  String get ageLabel {
    final s = ageSeconds;
    if (s == null) return 'No GPS yet';
    if (s < 10) return 'Just now';
    if (s < 60) return '${s}s ago';
    final m = s ~/ 60;
    if (m < 60) return '${m}m ago';
    return '${m ~/ 60}h ago';
  }

  factory VendorLiveRider.fromJson(Map<String, dynamic> j) {
    final name = (j['rider_name'] ?? j['name'] ?? '').toString().trim();
    return VendorLiveRider(
      riderId: (j['rider_id'] ?? '').toString(),
      riderName: name.isEmpty ? 'Rider' : name,
      riderPhone: j['rider_phone']?.toString(),
      vendorId: (j['vendor_id'] ?? '').toString(),
      dutyStatus: (j['duty_status'] ?? 'off_duty').toString(),
      pendingStops: (j['pending_stops'] as num?)?.toInt() ?? 0,
      completedStops: (j['completed_stops'] as num?)?.toInt() ?? 0,
      activeOrderId: j['active_order_id']?.toString(),
      activeStopId: j['active_stop_id']?.toString(),
      lat: (j['lat'] as num?)?.toDouble(),
      lng: (j['lng'] as num?)?.toDouble(),
      trail: _parseTrail(j['trail']),
      accuracyM: (j['accuracy_m'] as num?)?.toDouble(),
      headingDeg: (j['heading_deg'] as num?)?.toDouble(),
      speedMps: (j['speed_mps'] as num?)?.toDouble(),
      trackingState: j['tracking_state']?.toString(),
      connectivity: j['connectivity']?.toString(),
      isMock: j['is_mock'] == true || j['is_mock'] == 1,
      trackingReason: j['tracking_reason']?.toString(),
      batteryPct: (j['battery_pct'] as num?)?.toInt(),
      lastSeq: (j['last_seq'] as num?)?.toInt(),
      sessionId: j['session_id']?.toString(),
      serverTs: j['server_ts']?.toString(),
      freshness: parseVendorFreshness(j['freshness']?.toString()),
      ageSeconds: (j['age_seconds'] as num?)?.toInt(),
      hasLocation: j['has_location'] == true ||
          (j['lat'] != null && j['lng'] != null),
    );
  }

  VendorLiveRider copyWith({
    double? lat,
    double? lng,
    List<List<double>>? trail,
    double? accuracyM,
    double? headingDeg,
    double? speedMps,
    String? trackingState,
    String? connectivity,
    bool? isMock,
    String? trackingReason,
    int? batteryPct,
    int? lastSeq,
    String? sessionId,
    String? serverTs,
    VendorRiderFreshness? freshness,
    int? ageSeconds,
    bool? hasLocation,
    String? activeOrderId,
    String? activeStopId,
  }) {
    return VendorLiveRider(
      riderId: riderId,
      riderName: riderName,
      riderPhone: riderPhone,
      vendorId: vendorId,
      dutyStatus: dutyStatus,
      pendingStops: pendingStops,
      completedStops: completedStops,
      activeOrderId: activeOrderId ?? this.activeOrderId,
      activeStopId: activeStopId ?? this.activeStopId,
      lat: lat ?? this.lat,
      lng: lng ?? this.lng,
      trail: trail ?? this.trail,
      accuracyM: accuracyM ?? this.accuracyM,
      headingDeg: headingDeg ?? this.headingDeg,
      speedMps: speedMps ?? this.speedMps,
      trackingState: trackingState ?? this.trackingState,
      connectivity: connectivity ?? this.connectivity,
      isMock: isMock ?? this.isMock,
      trackingReason: trackingReason ?? this.trackingReason,
      batteryPct: batteryPct ?? this.batteryPct,
      lastSeq: lastSeq ?? this.lastSeq,
      sessionId: sessionId ?? this.sessionId,
      serverTs: serverTs ?? this.serverTs,
      freshness: freshness ?? this.freshness,
      ageSeconds: ageSeconds ?? this.ageSeconds,
      hasLocation: hasLocation ?? this.hasLocation,
    );
  }

  static List<List<double>> _parseTrail(dynamic raw) {
    if (raw is! List) return const [];
    final out = <List<double>>[];
    for (final pt in raw) {
      if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num) {
        final la = (pt[0] as num).toDouble();
        final ln = (pt[1] as num).toDouble();
        if (!(la == 0 && ln == 0)) out.add([la, ln]);
      }
    }
    return out;
  }
}

const String kDefaultOsmRasterTileUrl =
    'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png';

@immutable
class VendorTrackingMapConfig {
  const VendorTrackingMapConfig({
    this.rasterTileUrl = kDefaultOsmRasterTileUrl,
    this.staleAfterS = 120,
    this.offlineAfterS = 300,
  });

  final String rasterTileUrl;
  final int staleAfterS;
  final int offlineAfterS;

  factory VendorTrackingMapConfig.fromJson(Map<String, dynamic>? j) {
    if (j == null) return const VendorTrackingMapConfig();
    final rawUrl = (j['raster_tile_url'] ?? '').toString().trim();
    return VendorTrackingMapConfig(
      rasterTileUrl: rawUrl.isNotEmpty ? rawUrl : kDefaultOsmRasterTileUrl,
      staleAfterS: (j['stale_after_s'] as num?)?.toInt() ?? 120,
      offlineAfterS: (j['offline_after_s'] as num?)?.toInt() ?? 300,
    );
  }
}
