// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform;
import 'dart:math' as math;
import 'dart:ui' show DartPluginRegistrant;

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

const String _kFgCfgKey = 'rider_tracking_cfg_v1';
const String _kFgActiveKey = 'rider_tracking_active_v1';

@pragma('vm:entry-point')
void startRiderTrackingCallback() {
  FlutterForegroundTask.setTaskHandler(_RiderForegroundTaskHandler());
}

/// Runs GPS capture, buffering, WebSocket + pong watchdog, HTTP fallback,
/// and connectivity flush completely inside the Android Foreground Service
/// isolate so screen-off / Google Maps switches never pause live updates.
class _RiderForegroundTaskHandler extends TaskHandler {
  StreamSubscription<Position>? _posSub;
  StreamSubscription<List<ConnectivityResult>>? _connSub;
  ApiClient? _api;
  LocationPingBuffer? _buffer;
  RiderTrackingEngine? _engine;
  final Battery _battery = Battery();
  int _streamMovingS = -1;
  int _streamDistM = -1;
  bool _destroyed = false;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    DartPluginRegistrant.ensureInitialized();
    _destroyed = false;

    final rawCfg = await FlutterForegroundTask.getData<String>(key: _kFgCfgKey);
    final cfg = _decodeCfg(rawCfg);
    if (cfg == null || cfg['eligible'] != true) {
      await FlutterForegroundTask.stopService();
      return;
    }

    final baseUrl = (cfg['base_url']?.toString() ?? '').trim();
    final api = ApiClient(
      baseUrl: baseUrl.isNotEmpty
          ? baseUrl
          : const String.fromEnvironment(
              'SHODASHA_API_BASE',
              defaultValue: 'https://water-gateway.adityathakur452007.workers.dev',
            ),
    );
    await api.init();
    final token = cfg['access_token']?.toString();
    if ((api.accessToken == null || api.accessToken!.isEmpty) &&
        token != null &&
        token.isNotEmpty) {
      await api.adoptTokens(accessToken: token);
    }
    _api = api;

    final buf = LocationPingBuffer();
    await buf.reloadFromDisk();
    _buffer = buf;

    _engine = RiderTrackingEngine(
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
      }) {
        FlutterForegroundTask.sendDataToMain({
          'type': 'status',
          if (state != null) 'state': state.name,
          'last_lat': ?lastLat,
          'last_lng': ?lastLng,
          'last_accuracy_m': ?lastAccuracyM,
          if (lastSentAt != null)
            'last_sent_at': lastSentAt.toUtc().toIso8601String(),
          'buffered_count': ?bufferedCount,
          'seq': ?seq,
          'ws_connected': ?wsConnected,
          'pending_stops': ?pendingStops,
        });
      },
      onSyncSignal: () {
        FlutterForegroundTask.sendDataToMain({'type': 'sync'});
      },
      readBatteryPct: () async {
        try {
          return await _battery.batteryLevel;
        } catch (_) {
          return null;
        }
      },
      onNotificationUpdate: (stopsLeft, text) {
        FlutterForegroundTask.updateService(
          notificationTitle: 'Morning Delivery Active',
          notificationText: text,
        );
      },
    );

    _applyCfg(cfg);
    _engine!.start();

    _connSub = Connectivity().onConnectivityChanged.listen((results) {
      if (_destroyed) return;
      final online = results.any((r) => r != ConnectivityResult.none);
      if (online) {
        unawaited(_engine?.flushBuffered());
      }
    });
  }

  @override
  void onReceiveData(Object data) {
    if (_destroyed || data is! Map) return;
    final m = Map<String, dynamic>.from(data);
    final action = m['action']?.toString();
    if (action == 'stop') {
      _engine?.stop();
      unawaited(_posSub?.cancel());
      _posSub = null;
      return;
    }
    if (action == 'config') {
      final token = m['access_token']?.toString();
      if (token != null && token.isNotEmpty) {
        unawaited(_api?.adoptTokens(accessToken: token));
      }
      _applyCfg(m);
      if (m['eligible'] == true) {
        _engine?.eligible = true;
        if (!(_engine?.isWsConnected ?? false)) {
          unawaited(_engine?.connectWs());
        }
      } else {
        _engine?.stop();
      }
    }
  }

  void _applyCfg(Map<String, dynamic> cfg) {
    final movingS = (cfg['moving_interval_s'] as num?)?.toInt() ?? 10;
    final stationaryS = (cfg['stationary_interval_s'] as num?)?.toInt() ?? 45;
    final distM = (cfg['distance_filter_m'] as num?)?.toInt() ?? 25;
    final pending = (cfg['pending_stops'] as num?)?.toInt() ?? 0;
    final activeOrderId = cfg['active_order_id']?.toString();
    final activeStopId = cfg['active_stop_id']?.toString();
    final rawOrders = cfg['active_order_ids'];
    final activeOrderIds = rawOrders is List
        ? rawOrders.map((e) => e.toString()).where((e) => e.isNotEmpty).toList()
        : const <String>[];

    _engine?.configure(
      eligible: cfg['eligible'] == true,
      movingIntervalS: movingS,
      stationaryIntervalS: stationaryS,
      distanceFilterM: distM,
      pendingStops: pending,
      activeOrderId: activeOrderId,
      activeStopId: activeStopId,
      activeOrderIds: activeOrderIds,
    );

    if (cfg['eligible'] == true &&
        (_posSub == null || _streamMovingS != movingS || _streamDistM != distM)) {
      _startPositionStream(movingS: movingS, distM: distM);
    }
  }

  void _startPositionStream({required int movingS, required int distM}) {
    _streamMovingS = movingS;
    _streamDistM = distM;
    unawaited(_posSub?.cancel());
    _posSub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: math.max(5, distM ~/ 2),
        intervalDuration: Duration(seconds: math.max(5, movingS)),
      ),
    ).listen(
      (pos) {
        if (_destroyed) return;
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
        FlutterForegroundTask.sendDataToMain({
          'type': 'status',
          'state': RiderTrackingState.locationStale.name,
        });
      },
    );
  }

  @override
  void onRepeatEvent(DateTime timestamp) {
    if (_destroyed) return;
    _engine?.tickChecks();
  }

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    _destroyed = true;
    await _posSub?.cancel();
    _posSub = null;
    await _connSub?.cancel();
    _connSub = null;
    _engine?.stop();
    _engine = null;
    await _buffer?.clear();
  }

  static Map<String, dynamic>? _decodeCfg(String? raw) {
    if (raw == null || raw.isEmpty) return null;
    try {
      final decoded = jsonDecode(raw);
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (_) {
      return null;
    }
  }
}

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
  RiderTrackingEngine? _fallbackEngine;
  final Battery _battery = Battery();
  VoidCallback? onSyncSignal;

  bool _fgWsConnected = false;
  bool get isWsConnected =>
      _fgRunning ? _fgWsConnected : (_fallbackEngine?.isWsConnected ?? false);

  bool _fgInitialized = false;
  bool _fgRunning = false;
  bool _fgDataRegistered = false;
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

    await _persistBgConfig(eligible: eligible);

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

  Map<String, dynamic> _buildBgConfigPayload({required bool eligible}) => {
    'action': 'config',
    'eligible': eligible,
    'base_url': _api.baseUrl,
    if (_api.accessToken != null && _api.accessToken!.isNotEmpty)
      'access_token': _api.accessToken,
    'moving_interval_s': _snapshot.movingIntervalS,
    'stationary_interval_s': _snapshot.stationaryIntervalS,
    'distance_filter_m': _snapshot.distanceFilterM,
    'pending_stops': _snapshot.pendingStops,
    'active_order_id': _activeOrderId,
    'active_order_ids': _activeOrderIds,
    'active_stop_id': _activeStopId,
  };

  Future<void> _persistBgConfig({required bool eligible}) async {
    if (!isPlatformAndroid) return;
    try {
      await FlutterForegroundTask.saveData(
        key: _kFgActiveKey,
        value: eligible,
      );
      await FlutterForegroundTask.saveData(
        key: _kFgCfgKey,
        value: jsonEncode(_buildBgConfigPayload(eligible: eligible)),
      );
    } catch (_) {}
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
    if (!enableHardwarePlugins) return false;
    final perm = await currentPermissionLevel();
    if (perm == null) return false;
    return perm != LocationPermission.always;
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

    if (isPlatformAndroid) {
      if (!_fgInitialized) {
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'shodasha_rider_tracking',
            channelName: 'Delivery Location Sharing',
            channelDescription:
                'Keeps delivery GPS updates live even while screen is locked or navigating.',
            onlyAlertOnce: true,
          ),
          iosNotificationOptions: const IOSNotificationOptions(
            showNotification: true,
            playSound: false,
          ),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.repeat(15000),
            autoRunOnBoot: true,
            allowWakeLock: true,
            allowWifiLock: true,
          ),
        );
        _fgInitialized = true;
      }
      if (!_fgDataRegistered) {
        FlutterForegroundTask.addTaskDataCallback(_onFgData);
        _fgDataRegistered = true;
      }
      if (!_fgRunning) {
        _updateSnapshot(
          _snapshot.copyWith(state: RiderTrackingState.waitingForGps),
        );
        try {
          await FlutterForegroundTask.startService(
            serviceId: 4041,
            notificationTitle: 'Morning Delivery Active',
            notificationText:
                'Sharing live location (${_snapshot.pendingStops} stops remaining)',
            callback: startRiderTrackingCallback,
          );
          _fgRunning = true;
        } catch (_) {
          _fgRunning = false;
        }
      }
      if (_fgRunning) {
        FlutterForegroundTask.sendDataToTask(
          _buildBgConfigPayload(eligible: true),
        );
        return;
      }
    }

    // Fallback when running on non-Android platforms or if Android service failed.
    if (_posSub != null) {
      _fallbackEngine?.configure(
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

    _fallbackEngine ??= RiderTrackingEngine(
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
    _fallbackEngine!.configure(
      eligible: true,
      movingIntervalS: _snapshot.movingIntervalS,
      stationaryIntervalS: _snapshot.stationaryIntervalS,
      distanceFilterM: _snapshot.distanceFilterM,
      pendingStops: _snapshot.pendingStops,
      activeOrderId: _activeOrderId,
      activeStopId: _activeStopId,
      activeOrderIds: _activeOrderIds,
    );
    _fallbackEngine!.start();

    _connSub ??= Connectivity().onConnectivityChanged.listen((results) {
      if (_disposed) return;
      if (results.any((r) => r != ConnectivityResult.none)) {
        unawaited(_fallbackEngine?.flushBuffered());
      }
    });

    final settings = isPlatformAndroid
        ? AndroidSettings(
            accuracy: LocationAccuracy.high,
            distanceFilter: math.max(5, _snapshot.distanceFilterM ~/ 2),
            intervalDuration: Duration(
              seconds: math.max(5, _snapshot.movingIntervalS),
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
          _fallbackEngine?.onRawPosition(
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
  }

  void _onFgData(Object data) {
    if (_disposed || data is! Map) return;
    final m = Map<String, dynamic>.from(data);
    final type = m['type']?.toString();
    if (type == 'sync') {
      onSyncSignal?.call();
      return;
    }
    if (type != 'status') return;
    final stateName = m['state']?.toString();
    RiderTrackingState? parsedState;
    if (stateName != null) {
      for (final v in RiderTrackingState.values) {
        if (v.name == stateName) {
          parsedState = v;
          break;
        }
      }
    }
    if (m.containsKey('ws_connected')) {
      _fgWsConnected = m['ws_connected'] == true;
    }
    _updateSnapshot(
      _snapshot.copyWith(
        state: parsedState,
        lastLat: (m['last_lat'] as num?)?.toDouble(),
        lastLng: (m['last_lng'] as num?)?.toDouble(),
        lastAccuracyM: (m['last_accuracy_m'] as num?)?.toDouble(),
        lastSentAt: m['last_sent_at'] != null
            ? DateTime.tryParse(m['last_sent_at'].toString())
            : null,
        bufferedCount: (m['buffered_count'] as num?)?.toInt(),
        seq: (m['seq'] as num?)?.toInt(),
        pendingStops: (m['pending_stops'] as num?)?.toInt(),
      ),
    );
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
    _fallbackEngine?.stop();
    _fgWsConnected = false;

    if (isPlatformAndroid) {
      await _persistBgConfig(eligible: false);
    }

    if (_fgDataRegistered) {
      FlutterForegroundTask.removeTaskDataCallback(_onFgData);
      _fgDataRegistered = false;
    }

    if (isPlatformAndroid && _fgRunning) {
      try {
        FlutterForegroundTask.sendDataToTask(const {'action': 'stop'});
        await FlutterForegroundTask.stopService();
      } catch (_) {
        // Ignore stop errors if service already terminated.
      }
      _fgRunning = false;
    }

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
