import 'package:flutter/foundation.dart';

enum RiderTrackingState {
  permissionRequired,
  locationServicesDisabled,
  waitingForGps,
  gpsAcquired,
  readyForDuty,
  shiftActive,
  deliveryAssigned,
  transmitting,
  connectionInterrupted,
  reconnecting,
  locationStale,
  deliveryCompleted,
  trackingStopped,
}

@immutable
class RiderTrackingSnapshot {
  const RiderTrackingSnapshot({
    this.state = RiderTrackingState.trackingStopped,
    this.dutyStatus = 'off_duty',
    this.trackingArmed = false,
    this.eligible = false,
    this.withinWindow = false,
    this.pendingStops = 0,
    this.blockReason,
    this.windowStartIst = '05:00',
    this.windowEndIst = '22:00',
    this.movingIntervalS = 10,
    this.stationaryIntervalS = 45,
    this.distanceFilterM = 25,
    this.lastLat,
    this.lastLng,
    this.trail = const [],
    this.lastAccuracyM,
    this.lastSentAt,
    this.bufferedCount = 0,
    this.seq = 0,
    this.permissionPermanentlyDenied = false,
    this.backgroundGranted = false,
    this.batteryOptimizationIgnored = true,
  });

  final RiderTrackingState state;
  final String dutyStatus;
  final bool trackingArmed;
  final bool eligible;
  final bool withinWindow;
  final int pendingStops;
  final String? blockReason;
  final String windowStartIst;
  final String windowEndIst;
  final int movingIntervalS;
  final int stationaryIntervalS;
  final int distanceFilterM;
  final double? lastLat;
  final double? lastLng;
  final List<List<double>> trail;
  final double? lastAccuracyM;
  final DateTime? lastSentAt;
  final int bufferedCount;
  final int seq;
  final bool permissionPermanentlyDenied;
  final bool backgroundGranted;
  final bool batteryOptimizationIgnored;

  String get title => switch (state) {
        RiderTrackingState.permissionRequired => 'Location permission needed',
        RiderTrackingState.locationServicesDisabled => 'Turn on phone GPS',
        RiderTrackingState.waitingForGps => 'Waiting for GPS signal…',
        RiderTrackingState.gpsAcquired => 'GPS lock acquired',
        RiderTrackingState.readyForDuty => 'Ready for morning shift',
        RiderTrackingState.shiftActive => 'Shift active',
        RiderTrackingState.deliveryAssigned => 'Delivery assigned · Starting GPS',
        RiderTrackingState.transmitting => 'Sharing live location',
        RiderTrackingState.connectionInterrupted =>
          'Offline · Buffering location',
        RiderTrackingState.reconnecting => 'Reconnecting live stream…',
        RiderTrackingState.locationStale => 'GPS signal stale',
        RiderTrackingState.deliveryCompleted =>
          'All deliveries completed · GPS stopped',
        RiderTrackingState.trackingStopped => 'Location sharing stopped',
      };

  String get subtitle {
    if (state == RiderTrackingState.permissionRequired) {
      return permissionPermanentlyDenied
          ? 'Open Android App Settings → Permissions → Location to allow tracking during deliveries.'
          : 'Allow location access so dispatch can track active morning deliveries.';
    }
    if (state == RiderTrackingState.locationServicesDisabled) {
      return 'Device Location (GPS) is turned off. Enable Location to continue your route.';
    }
    if (state == RiderTrackingState.readyForDuty) {
      return 'Shift window is $windowStartIst–$windowEndIst IST. GPS will start when stops are assigned.';
    }
    if (state == RiderTrackingState.transmitting) {
      final acc = lastAccuracyM != null ? '±${lastAccuracyM!.round()}m' : '';
      return 'Updating every ${movingIntervalS}s moving / ${stationaryIntervalS}s idle $acc'
          .trim();
    }
    if (state == RiderTrackingState.connectionInterrupted ||
        state == RiderTrackingState.reconnecting) {
      return bufferedCount > 0
          ? '$bufferedCount point(s) queued safely; latest fix syncs first on reconnect.'
          : 'Waiting for mobile network…';
    }
    if (state == RiderTrackingState.locationStale) {
      return 'Waiting for a fresh GPS fix outdoors or near open sky.';
    }
    if (state == RiderTrackingState.deliveryCompleted) {
      return 'No pending deliveries remain. Battery-saving mode active.';
    }
    if (blockReason != null && blockReason!.isNotEmpty) {
      return switch (blockReason) {
        'outside_window' || 'outside_shift_window' =>
          'Outside tracking hours ($windowStartIst–$windowEndIst IST). GPS starts when deliveries are assigned.',
        'no_active_stops' => 'Waiting for delivery stops to be assigned.',
        'not_armed' || 'shift_not_started' =>
          'Tap Start Duty to begin location sharing for today\'s deliveries.',
        'off_duty' || 'rider_off_duty' =>
          'You are off duty. Location sharing is paused.',
        'disabled_by_admin' || 'tracking_disabled_by_admin' =>
          'Tracking paused by operations admin.',
        'unassigned_vendor' =>
          'No vendor assigned yet. Contact your vendor office.',
        _ => 'Tracking runs only during active deliveries.',
      };
    }
    return 'Tracking runs only during active deliveries.';
  }

  bool get needsAction =>
      state == RiderTrackingState.permissionRequired ||
      state == RiderTrackingState.locationServicesDisabled;

  bool get isLive =>
      state == RiderTrackingState.transmitting ||
      state == RiderTrackingState.gpsAcquired;

  RiderTrackingSnapshot copyWith({
    RiderTrackingState? state,
    String? dutyStatus,
    bool? trackingArmed,
    bool? eligible,
    bool? withinWindow,
    int? pendingStops,
    String? blockReason,
    bool clearBlockReason = false,
    String? windowStartIst,
    String? windowEndIst,
    int? movingIntervalS,
    int? stationaryIntervalS,
    int? distanceFilterM,
    double? lastLat,
    double? lastLng,
    List<List<double>>? trail,
    double? lastAccuracyM,
    DateTime? lastSentAt,
    int? bufferedCount,
    int? seq,
    bool? permissionPermanentlyDenied,
    bool? backgroundGranted,
    bool? batteryOptimizationIgnored,
  }) {
    return RiderTrackingSnapshot(
      state: state ?? this.state,
      dutyStatus: dutyStatus ?? this.dutyStatus,
      trackingArmed: trackingArmed ?? this.trackingArmed,
      eligible: eligible ?? this.eligible,
      withinWindow: withinWindow ?? this.withinWindow,
      pendingStops: pendingStops ?? this.pendingStops,
      blockReason:
          clearBlockReason ? null : (blockReason ?? this.blockReason),
      windowStartIst: windowStartIst ?? this.windowStartIst,
      windowEndIst: windowEndIst ?? this.windowEndIst,
      movingIntervalS: movingIntervalS ?? this.movingIntervalS,
      stationaryIntervalS: stationaryIntervalS ?? this.stationaryIntervalS,
      distanceFilterM: distanceFilterM ?? this.distanceFilterM,
      lastLat: lastLat ?? this.lastLat,
      lastLng: lastLng ?? this.lastLng,
      trail: trail ?? this.trail,
      lastAccuracyM: lastAccuracyM ?? this.lastAccuracyM,
      lastSentAt: lastSentAt ?? this.lastSentAt,
      bufferedCount: bufferedCount ?? this.bufferedCount,
      seq: seq ?? this.seq,
      permissionPermanentlyDenied:
          permissionPermanentlyDenied ?? this.permissionPermanentlyDenied,
      backgroundGranted: backgroundGranted ?? this.backgroundGranted,
      batteryOptimizationIgnored:
          batteryOptimizationIgnored ?? this.batteryOptimizationIgnored,
    );
  }
}
