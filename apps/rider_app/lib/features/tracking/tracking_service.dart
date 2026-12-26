// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io' show Platform, WebSocket;
import 'dart:math' as math;
import 'dart:ui' show DartPluginRegistrant;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_foreground_task/flutter_foreground_task.dart';
import 'package:geolocator/geolocator.dart';

import '../../core/api_client.dart';
import 'location_buffer.dart';
import 'tracking_state.dart';

@pragma('vm:entry-point')
void startRiderTrackingCallback() {
  FlutterForegroundTask.setTaskHandler(_RiderForegroundTaskHandler());
}

class _RiderForegroundTaskHandler extends TaskHandler {
  StreamSubscription<Position>? _sub;

  @override
  Future<void> onStart(DateTime timestamp, TaskStarter starter) async {
    DartPluginRegistrant.ensureInitialized();
    _sub = Geolocator.getPositionStream(
      locationSettings: AndroidSettings(
        accuracy: LocationAccuracy.high,
        distanceFilter: 12,
        intervalDuration: const Duration(seconds: 10),
      ),
    ).listen((pos) {
      FlutterForegroundTask.sendDataToMainIsolate({
        'lat': pos.latitude,
        'lng': pos.longitude,
        'accuracy_m': pos.accuracy,
        'heading_deg': pos.heading,
        'speed_mps': pos.speed,
        'device_ts': pos.timestamp.toUtc().toIso8601String(),
        'is_mock': pos.isMocked,
      });
    });
  }

  @override
  void onRepeatEvent(DateTime timestamp) {}

  @override
  Future<void> onDestroy(DateTime timestamp, bool isTimeout) async {
    await _sub?.cancel();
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
  Timer? _staleTimer;
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _syncDebounce;
  VoidCallback? onSyncSignal;

  WebSocket? _ws;
  bool get isWsConnected => _ws != null;
  // ADR-292: socket generation — stale closes/connects from a superseded
  // socket must not schedule reconnects or leak (connection-abort fix).
  int _wsGen = 0;
  int _reconnectAttempt = 0;
  DateTime? _lastTransmitAt;
  double? _lastSentLat;
  double? _lastSentLng;
  bool _fgInitialized = false;
  bool _fgRunning = false;
  bool _fgDataRegistered = false;
  Map<String, dynamic>? _lastEvent;
  bool _permissionAskedInSession = false;
  bool _disposed = false;
  String? _activeOrderId;
  String? _activeStopId;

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
    if (!enableHardwarePlugins) return false;
    final perm = await currentPermissionLevel();
    if (perm == null) return false;
    return perm != LocationPermission.always;
  }

  Future<void> recheckPermissionsIfEligible() async {
    if (_disposed || !enableHardwarePlugins) return;
    final perm = await currentPermissionLevel();
    if (perm != null) {
      final bgGranted = perm == LocationPermission.always;
      if (bgGranted != _snapshot.backgroundGranted) {
        _updateSnapshot(_snapshot.copyWith(backgroundGranted: bgGranted));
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
    if (_posSub != null) return;
    _updateSnapshot(
      _snapshot.copyWith(state: RiderTrackingState.waitingForGps),
    );
    _watchServiceStatus();

    if (isPlatformAndroid) {
      if (!_fgInitialized) {
        FlutterForegroundTask.init(
          androidNotificationOptions: AndroidNotificationOptions(
            channelId: 'shodasha_rider_tracking',
            channelName: 'Delivery Location Sharing',
            channelDescription: 'Keeps morning delivery GPS updates accurate while screen is off.',
            onlyAlertOnce: true,
          ),
          iosNotificationOptions: const IOSNotificationOptions(
            showNotification: true,
            playSound: false,
          ),
          foregroundTaskOptions: ForegroundTaskOptions(
            eventAction: ForegroundTaskEventAction.nothing(),
            autoRunOnBoot: false,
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
          // Foreground stream continues even if notification channel is restricted.
        }
      }
    }

    // Background isolate produces fixes when the foreground service runs;
    // main-isolate stream is the fallback for non-Android / failed start.
    if (!(isPlatformAndroid && _fgRunning)) {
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
        _onPosition,
        onError: (_) {
          if (_disposed) return;
          _updateSnapshot(
            _snapshot.copyWith(state: RiderTrackingState.locationStale),
          );
        },
      );
    }

    _startStaleMonitor();
    unawaited(_connectWs());
  }

  Future<void> _onPosition(Position pos) async {
    await _processFix(
      lat: pos.latitude,
      lng: pos.longitude,
      accuracyM: pos.accuracy,
      headingDeg: pos.heading,
      speedMps: pos.speed,
      deviceTs: pos.timestamp.toUtc(),
      isMock: pos.isMocked,
    );
  }

  void _onFgData(Object data) {
    if (data is! Map) return;
    final m = Map<String, dynamic>.from(data);
    final lat = (m['lat'] as num?)?.toDouble();
    final lng = (m['lng'] as num?)?.toDouble();
    if (lat == null || lng == null) return;
    unawaited(_processFix(
      lat: lat,
      lng: lng,
      accuracyM: (m['accuracy_m'] as num?)?.toDouble() ?? 0,
      headingDeg: (m['heading_deg'] as num?)?.toDouble() ?? -1,
      speedMps: (m['speed_mps'] as num?)?.toDouble() ?? -1,
      deviceTs: DateTime.tryParse(m['device_ts']?.toString() ?? '') ??
          DateTime.now().toUtc(),
      isMock: m['is_mock'] == true,
    ));
  }

  Future<void> _processFix({
    required double lat,
    required double lng,
    required double accuracyM,
    required double headingDeg,
    required double speedMps,
    required DateTime deviceTs,
    required bool isMock,
  }) async {
    if (_disposed || !_snapshot.eligible) return;

    final now = DateTime.now().toUtc();
    if (!_shouldTransmit(lat, lng, speedMps, now)) return;

    _lastTransmitAt = now;
    _lastSentLat = lat;
    _lastSentLng = lng;

    final seq = await _buffer.nextSeq();
    final event = <String, dynamic>{
      'lat': lat,
      'lng': lng,
      'accuracy_m': accuracyM,
      'heading_deg': headingDeg >= 0 ? headingDeg : 0.0,
      'speed_mps': speedMps >= 0 ? speedMps : 0.0,
      'device_ts': deviceTs.toUtc().toIso8601String(),
      'seq': seq,
      'session_id': _buffer.sessionId,
      'tracking_state': 'transmitting',
      'connectivity': _ws != null ? 'online' : 'buffered',
      'is_mock': isMock,
      if (_activeOrderId != null) 'active_order_id': _activeOrderId,
      if (_activeStopId != null) 'active_stop_id': _activeStopId,
    };
    _lastEvent = event;

    _updateSnapshot(
      _snapshot.copyWith(
        lastLat: lat,
        lastLng: lng,
        lastAccuracyM: accuracyM,
        seq: seq,
      ),
    );

    await _transmitOrBuffer(event);
  }

  bool _shouldTransmit(double lat, double lng, double speedMps, DateTime now) {
    if (_lastTransmitAt == null ||
        _lastSentLat == null ||
        _lastSentLng == null) {
      return true;
    }
    final elapsed = now.difference(_lastTransmitAt!).inSeconds;
    final movedM = _distanceMeters(
      _lastSentLat!,
      _lastSentLng!,
      lat,
      lng,
    );
    final moving = (speedMps >= 0.8) || (movedM >= _snapshot.distanceFilterM);
    if (moving) {
      return elapsed >= math.max(5, _snapshot.movingIntervalS);
    }
    return elapsed >= math.max(15, _snapshot.stationaryIntervalS);
  }

  Future<void> _transmitOrBuffer(Map<String, dynamic> event) async {
    final sock = _ws;
    if (sock != null) {
      try {
        sock.add(jsonEncode(event));
        _updateSnapshot(
          _snapshot.copyWith(
            state: RiderTrackingState.transmitting,
            lastSentAt: DateTime.now(),
            bufferedCount: _buffer.length,
          ),
        );
        if (isPlatformAndroid && _fgRunning) {
          unawaited(
            FlutterForegroundTask.updateService(
              notificationTitle: 'Morning Delivery Active',
              notificationText:
                  'Live location active · ${_snapshot.pendingStops} stops left',
            ),
          );
        }
        return;
      } catch (_) {
        _onWsClosed();
      }
    }

    try {
      await _api.sendTrackingPing(event);
      _updateSnapshot(
        _snapshot.copyWith(
          state: RiderTrackingState.transmitting,
          lastSentAt: DateTime.now(),
          bufferedCount: _buffer.length,
        ),
      );
      if (isPlatformAndroid && _fgRunning) {
        unawaited(
          FlutterForegroundTask.updateService(
            notificationTitle: 'Morning Delivery Active',
            notificationText:
                'Live location active · ${_snapshot.pendingStops} stops left',
          ),
        );
      }
    } catch (_) {
      await _buffer.push(event);
      _updateSnapshot(
        _snapshot.copyWith(
          state: RiderTrackingState.connectionInterrupted,
          bufferedCount: _buffer.length,
        ),
      );
    }
  }

  Future<void> _connectWs() async {
    if (_disposed || !_snapshot.eligible) return;
    final token = _api.accessToken;
    if (token == null || token.isEmpty) return;
    _closeWs();
    final gen = _wsGen;

    try {
      String? ticket;
      try {
        ticket = await _api.issueTrackingWsTicket();
      } catch (_) {
        if (!_api.isAuthenticated || _disposed) return;
        ticket = null;
      }
      if (gen != _wsGen ||
          _disposed ||
          !_snapshot.eligible ||
          !_api.isAuthenticated) {
        return;
      }
      final pending = WebSocket.connect(
        _api.wsTrackingUri(ticket: ticket).toString(),
        headers: ticket == null ? {'Authorization': 'Bearer $token'} : null,
      );
      WebSocket sock;
      try {
        sock = await pending.timeout(const Duration(seconds: 8));
      } catch (_) {
        // Timed-out connect may still complete later: close that socket
        // instead of leaking it (server-side connection aborts).
        unawaited(pending.then<void>((s) => s.close()).catchError((_) {}));
        if (gen == _wsGen) _onWsClosed();
        return;
      }
      if (gen != _wsGen || _disposed || !_snapshot.eligible) {
        await sock.close();
        return;
      }
      _ws = sock;
      _reconnectAttempt = 0;
      _heartbeatTimer?.cancel();
      _heartbeatTimer = Timer.periodic(const Duration(seconds: 40), (_) {
        try {
          _ws?.add('{"type":"ping"}');
        } catch (_) {
          // Closed socket handled below.
        }
      });

      sock.listen(
        (raw) async {
          if (_disposed || raw is! String) return;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is! Map) return;
            final type = decoded['type']?.toString();
            if (type == 'sync') {
              _syncDebounce?.cancel();
              _syncDebounce = Timer(const Duration(milliseconds: 400), () {
                if (!_disposed) onSyncSignal?.call();
              });
            } else if (type == 'ack') {
              _lastEvent = null;
            } else if (type == 'error') {
              final failed = _lastEvent;
              _lastEvent = null;
              if (failed != null) {
                await _buffer.push(failed);
                if (!_disposed) {
                  _updateSnapshot(
                    _snapshot.copyWith(
                      state: RiderTrackingState.connectionInterrupted,
                      bufferedCount: _buffer.length,
                    ),
                  );
                }
              }
            }
          } catch (_) {
            // Ignore malformed frames.
          }
        },
        onError: (_) {
          if (gen == _wsGen) _onWsClosed();
        },
        onDone: () {
          if (gen == _wsGen) _onWsClosed();
        },
        cancelOnError: true,
      );

      // Restore the latest valid buffered point first, avoid backfill floods.
      final latest = await _buffer.takeLatestAndPrune();
      if (latest != null) {
        latest['connectivity'] = 'reconnecting';
        await _transmitOrBuffer(latest);
      } else if (_snapshot.lastLat != null) {
        _updateSnapshot(
          _snapshot.copyWith(
            state: RiderTrackingState.transmitting,
            bufferedCount: _buffer.length,
          ),
        );
      }
    } catch (_) {
      if (gen == _wsGen) _onWsClosed();
    }
  }

  void _onWsClosed() {
    _closeWs();
    if (_disposed || !_snapshot.eligible) return;
    _updateSnapshot(_snapshot.copyWith(state: RiderTrackingState.reconnecting));
    _reconnectAttempt += 1;
    final delayS = (2 * (1 << (_reconnectAttempt.clamp(0, 4)))).clamp(2, 30);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delayS), () {
      if (!_disposed && _snapshot.eligible) unawaited(_connectWs());
    });
  }

  void _startStaleMonitor() {
    _staleTimer?.cancel();
    _staleTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_disposed || !_snapshot.eligible) return;
      final last = _snapshot.lastSentAt;
      final staleAfterS =
          (_snapshot.stationaryIntervalS * 2).clamp(60, 300);
      if (last != null &&
          DateTime.now().difference(last).inSeconds >= staleAfterS &&
          _snapshot.state == RiderTrackingState.transmitting) {
        _updateSnapshot(
          _snapshot.copyWith(state: RiderTrackingState.locationStale),
        );
      }
    });
  }

  Future<void> stopTracking({
    RiderTrackingState targetState = RiderTrackingState.trackingStopped,
  }) async {
    await _posSub?.cancel();
    _posSub = null;
    await _svcSub?.cancel();
    _svcSub = null;
    _staleTimer?.cancel();
    _staleTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _closeWs();
    _lastEvent = null;

    if (_fgDataRegistered) {
      FlutterForegroundTask.removeTaskDataCallback(_onFgData);
      _fgDataRegistered = false;
    }

    if (isPlatformAndroid && _fgRunning) {
      try {
        await FlutterForegroundTask.stopService();
      } catch (_) {
        // Ignore stop errors if service already terminated.
      }
      _fgRunning = false;
    }

    _updateSnapshot(_snapshot.copyWith(state: targetState));
  }

  void _closeWs() {
    _wsGen++;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _syncDebounce?.cancel();
    _syncDebounce = null;
    final sock = _ws;
    _ws = null;
    if (sock != null) unawaited(sock.close());
  }

  void _updateSnapshot(RiderTrackingSnapshot next) {
    if (_disposed) return;
    _snapshot = next;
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

  static double _distanceMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const r = 6371000.0;
    final dLat = _deg2rad(lat2 - lat1);
    final dLon = _deg2rad(lon2 - lon1);
    final a =
        math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(_deg2rad(lat1)) *
            math.cos(_deg2rad(lat2)) *
            math.sin(dLon / 2) *
            math.sin(dLon / 2);
    return r * 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  }

  static double _deg2rad(double deg) => deg * (math.pi / 180.0);
}
