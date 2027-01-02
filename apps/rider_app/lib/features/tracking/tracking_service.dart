// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:battery_plus/battery_plus.dart';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/api_client.dart';
import 'location_buffer.dart';
import 'tracking_engine.dart';
import 'tracking_state.dart';

class RiderTrackingController extends ChangeNotifier {
  RiderTrackingController({
    required ApiClient api,
    LocationPingBuffer? buffer,
    this.enableHardwarePlugins = true,
  }) : _api = api,
       _buffer = buffer ?? LocationPingBuffer();

  final ApiClient _api;
  final LocationPingBuffer _buffer;
  final bool enableHardwarePlugins;

  RiderTrackingSnapshot _snapshot = const RiderTrackingSnapshot();
  RiderTrackingSnapshot get snapshot => _snapshot;

  StreamSubscription<Position>? _posSub;
  StreamSubscription<ServiceStatus>? _svcSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  RiderTrackingEngine? _engine;
  final Battery _battery = Battery();
  VoidCallback? onSyncSignal;

  bool get isWsConnected => _engine?.isWsConnected ?? false;
  bool _permissionAskedInSession = false;
  bool _disposed = false;
  String? _activeOrderId;
  String? _activeStopId;
  List<String> _activeOrderIds = const [];

  static const MethodChannel _bgPermissionChannel = MethodChannel(
    'shodasha/rider_location_settings',
  );

  bool get isPlatformAndroid =>
      enableHardwarePlugins && !kIsWeb && Platform.isAndroid;

  Future<void> syncFromRoutePayload(
    Map<String, dynamic> routeData, {
    bool allowPermissionPrompt = false,
  }) async {
    if (_disposed) return;
    await _buffer.ensureLoaded();

    final dutyStatus = (routeData['duty_status'] ?? 'off_duty').toString();
    final stops = (routeData['stops'] as List<dynamic>? ?? const [])
        .whereType<Map>()
        .toList(growable: false);
    final pendingStops = stops
        .where((s) => (s['status'] ?? 'pending').toString() == 'pending')
        .toList(growable: false);
    final nextPending = pendingStops.firstOrNull;
    _activeOrderId = nextPending?['order_id']?.toString();
    _activeStopId = nextPending?['id']?.toString();
    _activeOrderIds = pendingStops
        .map((s) => s['order_id']?.toString() ?? '')
        .where((id) => id.isNotEmpty)
        .toSet()
        .toList(growable: false);

    final policyWrap = routeData['tracking_policy'];
    bool armed = _snapshot.trackingArmed;
    bool eligible = false;
    bool withinWindow = _snapshot.withinWindow;
    String? blockReason;
    var winStart = _snapshot.windowStartIst;
    var winEnd = _snapshot.windowEndIst;
    var movingS = _snapshot.movingIntervalS;
    var stationaryS = _snapshot.stationaryIntervalS;
    var distM = _snapshot.distanceFilterM;

    if (policyWrap is Map) {
      eligible = policyWrap['eligible'] == true;
      armed = policyWrap['tracking_armed'] == true;
      withinWindow = policyWrap['within_window'] == true;
      blockReason = policyWrap['reason']?.toString();
      final p = policyWrap['policy'];
      if (p is Map) {
        winStart = (p['window_start_ist'] ?? winStart).toString();
        winEnd = (p['window_end_ist'] ?? winEnd).toString();
        movingS = (p['moving_interval_s'] as num?)?.toInt() ?? movingS;
        stationaryS =
            (p['stationary_interval_s'] as num?)?.toInt() ?? stationaryS;
        distM = (p['distance_filter_m'] as num?)?.toInt() ?? distM;
      }
    } else {
      try {
        final res = await _api.getTrackingPolicy();
        eligible = res['eligible'] == true;
        armed = res['tracking_armed'] == true;
        withinWindow = res['within_window'] == true;
        blockReason = res['reason']?.toString();
        final p = res['policy'];
        if (p is Map) {
          winStart = (p['window_start_ist'] ?? winStart).toString();
          winEnd = (p['window_end_ist'] ?? winEnd).toString();
          movingS = (p['moving_interval_s'] as num?)?.toInt() ?? movingS;
          stationaryS =
              (p['stationary_interval_s'] as num?)?.toInt() ?? stationaryS;
          distM = (p['distance_filter_m'] as num?)?.toInt() ?? distM;
        }
      } catch (_) {
        // Keep last known policy when offline.
      }
    }

    var batteryExempt = _snapshot.batteryOptimizationIgnored;
    if (isPlatformAndroid) {
      try {
        batteryExempt =
            await FlutterForegroundTask.isIgnoringBatteryOptimizations;
      } catch (_) {}
    }

    _updateSnapshot(
      _snapshot.copyWith(
        dutyStatus: dutyStatus,
        trackingArmed: armed,
        eligible: eligible,
        withinWindow: withinWindow,
        pendingStops: pendingStops.length,
        blockReason: blockReason,
        clearBlockReason: blockReason == null,
        windowStartIst: winStart,
        windowEndIst: winEnd,
        movingIntervalS: movingS,
        stationaryIntervalS: stationaryS,
        distanceFilterM: distM,
        bufferedCount: _buffer.length,
        seq: _buffer.currentSeq,
        batteryOptimizationIgnored: batteryExempt,
      ),
    );

    if (!eligible) {
      await stopTracking(
        targetState: _inactiveStateForReason(
          dutyStatus: dutyStatus,
          armed: armed,
          pendingCount: pendingStops.length,
          withinWindow: withinWindow,
          reason: blockReason,
        ),
      );
      return;
    }

    await _ensureHardwareAndStart(allowPrompt: allowPermissionPrompt);
  }

  RiderTrackingState _inactiveStateForReason({
    required String dutyStatus,
    required bool armed,
    required int pendingCount,
    required bool withinWindow,
    String? reason,
  }) {
    if (dutyStatus != 'on_duty' || !armed) {
      return RiderTrackingState.trackingStopped;
    }
    if (pendingCount == 0 && reason == 'no_active_stops') {
      return RiderTrackingState.deliveryCompleted;
    }
    if (!withinWindow) {
      return RiderTrackingState.readyForDuty;
    }
    return RiderTrackingState.shiftActive;
  }

  Future<bool>? _hardwareInFlight;

  Future<LocationPermission?> currentPermissionLevel() async {
    if (!enableHardwarePlugins) return LocationPermission.always;
    try {
      return await Geolocator.checkPermission();
    } catch (_) {
      return null;
    }
  }

  Future<bool> needsPermissionPrimer() async {
    if (!enableHardwarePlugins) return false;
    if (_snapshot.state == RiderTrackingState.permissionRequired) return true;
    final perm = await currentPermissionLevel();
    if (perm == null) return false;
    return perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever;
  }

  Future<bool> needsBackgroundPermission() async {
    return false;
  }

  Future<bool> requestBatteryOptimizationExemption() async {
    if (!isPlatformAndroid) return true;
    try {
      final ok = await FlutterForegroundTask.requestIgnoreBatteryOptimization();
      _updateSnapshot(_snapshot.copyWith(batteryOptimizationIgnored: ok));
      return ok;
    } catch (_) {
      return false;
    }
  }

  Future<void> recheckPermissionsIfEligible() async {
    if (_disposed || !enableHardwarePlugins) return;
    final perm = await currentPermissionLevel();
    var batteryExempt = _snapshot.batteryOptimizationIgnored;
    if (isPlatformAndroid) {
      try {
        batteryExempt =
            await FlutterForegroundTask.isIgnoringBatteryOptimizations;
      } catch (_) {}
    }
    if (perm != null) {
      final bgGranted = perm == LocationPermission.always;
      if (bgGranted != _snapshot.backgroundGranted ||
          batteryExempt != _snapshot.batteryOptimizationIgnored) {
        _updateSnapshot(
          _snapshot.copyWith(
            backgroundGranted: bgGranted,
            batteryOptimizationIgnored: batteryExempt,
          ),
        );
      }
    }
    if (_snapshot.eligible &&
        (_snapshot.state == RiderTrackingState.permissionRequired ||
            _snapshot.state == RiderTrackingState.locationServicesDisabled)) {
      await _ensureHardwareAndStart(allowPrompt: false);
    }
  }

  Future<bool> requestPermissionsAndStart() async {
    _permissionAskedInSession = false;
    return _ensureHardwareAndStart(allowPrompt: true);
  }

  Future<bool> requestAlwaysLocationPermission() async {
    if (!enableHardwarePlugins) return true;
    var perm = await currentPermissionLevel();
    if (perm == LocationPermission.denied) {
      perm = await Geolocator.requestPermission();
    }
    if (perm == LocationPermission.deniedForever) {
      await openAppSettings();
      return false;
    }
    if (perm == LocationPermission.always) {
      _updateSnapshot(_snapshot.copyWith(backgroundGranted: true));
      return true;
    }
    if (perm == LocationPermission.whileInUse) {
      if (isPlatformAndroid) {
        try {
          await _bgPermissionChannel.invokeMethod<bool>(
            'requestAlwaysLocation',
          );
        } catch (_) {
          await openAppSettings();
        }
      } else {
        await openAppSettings();
      }
      final after = await currentPermissionLevel();
      final bgGranted = after == LocationPermission.always;
      _updateSnapshot(
        _snapshot.copyWith(
          backgroundGranted: bgGranted,
          permissionPermanentlyDenied:
              after == LocationPermission.deniedForever,
        ),
      );
      return bgGranted;
    }
    return false;
  }

  Future<void> openLocationSettings() async {
    if (!enableHardwarePlugins) return;
    await Geolocator.openLocationSettings();
  }

  Future<void> openAppSettings() async {
    if (!enableHardwarePlugins) return;
    await Geolocator.openAppSettings();
  }

  Future<bool> _ensureHardwareAndStart({required bool allowPrompt}) {
    final running = _hardwareInFlight;
    if (running != null) return running;
    final fut = _ensureHardwareAndStartInner(allowPrompt: allowPrompt);
    _hardwareInFlight = fut;
    fut.whenComplete(() {
      if (identical(_hardwareInFlight, fut)) _hardwareInFlight = null;
    });
    return fut;
  }

  Future<bool> _ensureHardwareAndStartInner({required bool allowPrompt}) async {
    if (!enableHardwarePlugins) {
      _updateSnapshot(
        _snapshot.copyWith(state: RiderTrackingState.shiftActive),
      );
      return true;
    }

    final serviceEnabled = await Geolocator.isLocationServiceEnabled();
    if (!serviceEnabled) {
      _watchServiceStatus();
      await stopTracking(
        targetState: RiderTrackingState.locationServicesDisabled,
      );
      return false;
    }

    var perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied &&
        allowPrompt &&
        !_permissionAskedInSession) {
      _permissionAskedInSession = true;
      perm = await Geolocator.requestPermission();
    }

    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) {
      _updateSnapshot(
        _snapshot.copyWith(
          state: RiderTrackingState.permissionRequired,
          permissionPermanentlyDenied: perm == LocationPermission.deniedForever,
          backgroundGranted: false,
        ),
      );
      return false;
    }

    final bgGranted = perm == LocationPermission.always;
    _updateSnapshot(
      _snapshot.copyWith(
        permissionPermanentlyDenied: false,
        backgroundGranted: bgGranted,
      ),
    );

    if (!_snapshot.eligible) {
      return false;
    }

    await _startForegroundAndStream();
    return true;
  }

  void _watchServiceStatus() {
    if (_svcSub != null || !enableHardwarePlugins) return;
    _svcSub = Geolocator.getServiceStatusStream().listen((status) {
      if (_disposed) return;
      if (status == ServiceStatus.enabled && _snapshot.eligible) {
        unawaited(_ensureHardwareAndStart(allowPrompt: false));
      } else if (status == ServiceStatus.disabled) {
        unawaited(
          stopTracking(
            targetState: RiderTrackingState.locationServicesDisabled,
          ),
        );
      }
    });
  }

  Future<void> _startForegroundAndStream() async {
    _watchServiceStatus();

    // Single-isolate execution with Geolocator's native ForegroundNotificationConfig
    // (WakeLock + WifiLock + ongoing notification) eliminates dual-isolate token
    // refresh races while surviving screen-off / Google Maps navigation.
    if (_posSub != null) {
      _engine?.configure(
        eligible: true,
        movingIntervalS: _snapshot.movingIntervalS,
        stationaryIntervalS: _snapshot.stationaryIntervalS,
        distanceFilterM: _snapshot.distanceFilterM,
        pendingStops: _snapshot.pendingStops,
        activeOrderId: _activeOrderId,
        activeStopId: _activeStopId,
        activeOrderIds: _activeOrderIds,
      );
      return;
    }

    _updateSnapshot(
      _snapshot.copyWith(state: RiderTrackingState.waitingForGps),
    );

    _engine ??= RiderTrackingEngine(
      api: _api,
      buffer: _buffer,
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
        _updateSnapshot(
          _snapshot.copyWith(
            state: state,
            lastLat: lastLat,
            lastLng: lastLng,
            lastAccuracyM: lastAccuracyM,
            lastSentAt: lastSentAt,
            bufferedCount: bufferedCount,
            seq: seq,
            pendingStops: pendingStops,
          ),
        );
      },
      onSyncSignal: onSyncSignal,
      readBatteryPct: () async {
        try {
          return await _battery.batteryLevel;
        } catch (_) {
          return null;
        }
      },
    );
    _engine!.configure(
      eligible: true,
      movingIntervalS: _snapshot.movingIntervalS,
      stationaryIntervalS: _snapshot.stationaryIntervalS,
      distanceFilterM: _snapshot.distanceFilterM,
      pendingStops: _snapshot.pendingStops,
      activeOrderId: _activeOrderId,
      activeStopId: _activeStopId,
      activeOrderIds: _activeOrderIds,
    );
    _engine!.start();

    _connSub ??= Connectivity().onConnectivityChanged.listen((results) {
      if (_disposed) return;
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(_engine?.flushBuffered());
      }
    });

    final settings = isPlatformAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: math.max(5, _snapshot.distanceFilterM ~/ 2),
            intervalDuration: Duration(
              seconds: math.max(5, _snapshot.movingIntervalS),
            ),
            foregroundNotificationConfig: ForegroundNotificationConfig(
              notificationTitle: 'Morning Delivery Active',
              notificationText:
                  'Live route active (${_snapshot.pendingStops} stops left)',
              notificationChannelName: 'Delivery Location Sharing',
              enableWakeLock: true,
              enableWifiLock: true,
              setOngoing: true,
            ),
          )
        : LocationSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: math.max(5, _snapshot.distanceFilterM ~/ 2),
          );

    _posSub = Geolocator.getPositionStream(locationSettings: settings).listen(
      (pos) {
        if (_disposed) return;
        unawaited(
          _engine?.onRawPosition(
            lat: pos.latitude,
            lng: pos.longitude,
            accuracyM: pos.accuracy,
            headingDeg: pos.heading,
            speedMps: pos.speed,
            deviceTs: pos.timestamp.toUtc(),
            isMock: pos.isMocked,
          ),
        );
      },
      onError: (_) {
        if (_disposed) return;
        _updateSnapshot(
          _snapshot.copyWith(state: RiderTrackingState.locationStale),
        );
      },
    );

    unawaited(_seedInitialFix());
  }

  /// Google-Maps-style instant cold-start seeding:
  /// 1) emit cached `getLastKnownPosition()` immediately when non-zero,
  /// 2) fetch a balanced `LocationAccuracy.medium` Wi-Fi/cell fix (4s cap)
  ///    if missing or old so indoor starts appear right away while GPS warms.
  Future<void> _seedInitialFix() async {
    if (_disposed || !enableHardwarePlugins) return;
    Position? initial;
    try {
      initial = await Geolocator.getLastKnownPosition();
      if (initial != null &&
          !(initial.latitude == 0 && initial.longitude == 0) &&
          !_disposed) {
        await _engine?.onRawPosition(
          lat: initial.latitude,
          lng: initial.longitude,
          accuracyM: initial.accuracy,
          headingDeg: initial.heading,
          speedMps: initial.speed,
          deviceTs: initial.timestamp.toUtc(),
          isMock: initial.isMocked,
        );
      }
    } catch (_) {}

    final isFresh = initial != null &&
        DateTime.now().toUtc().difference(initial.timestamp.toUtc()).inMinutes <
            2 &&
        initial.accuracy <= 150;
    if (isFresh || _disposed) return;

    try {
      final quick = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 4),
        ),
      );
      if (!(quick.latitude == 0 && quick.longitude == 0) && !_disposed) {
        await _engine?.onRawPosition(
          lat: quick.latitude,
          lng: quick.longitude,
          accuracyM: quick.accuracy,
          headingDeg: quick.heading,
          speedMps: quick.speed,
          deviceTs: quick.timestamp.toUtc(),
          isMock: quick.isMocked,
        );
      }
    } catch (_) {
      // High-accuracy stream already active and will deliver the fix outdoors.
    }
  }

  Future<void> stopTracking({
    RiderTrackingState targetState = RiderTrackingState.trackingStopped,
  }) async {
    await _posSub?.cancel();
    _posSub = null;
    await _svcSub?.cancel();
    _svcSub = null;
    await _connSub?.cancel();
    _connSub = null;
    _engine?.stop();

    _updateSnapshot(_snapshot.copyWith(state: targetState));
  }

  void _updateSnapshot(RiderTrackingSnapshot next) {
    if (_disposed) return;
    final lat = next.lastLat;
    final lng = next.lastLng;
    var updated = next;
    if (lat != null && lng != null && !(lat == 0 && lng == 0)) {
      final prevTrail = _snapshot.trail;
      final shouldAppend =
          prevTrail.isEmpty ||
          Geolocator.distanceBetween(
                prevTrail.last[0],
                prevTrail.last[1],
                lat,
                lng,
              ) >=
              20.0;
      if (shouldAppend) {
        final nextTrail = [...prevTrail, [lat, lng]];
        updated = next.copyWith(
          trail: nextTrail.length > 120
              ? nextTrail.sublist(nextTrail.length - 120)
              : nextTrail,
        );
      }
    }
    _snapshot = updated;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    unawaited(_svcSub?.cancel());
    _svcSub = null;
    unawaited(stopTracking());
    super.dispose();
  }
}
