// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';
import 'location_buffer.dart';
import 'tracking_state.dart';

typedef RiderStatusCallback = void Function({
  RiderTrackingState? state,
  double? lastLat,
  double? lastLng,
  double? lastAccuracyM,
  DateTime? lastSentAt,
  int? bufferedCount,
  int? seq,
  bool? wsConnected,
  int? pendingStops,
});

/// Shared location transmission, buffering, WS heartbeat + pong watchdog, and
/// HTTP fallback engine. Runs inside [RiderTrackingController] with Android
/// wake-lock/Wi-Fi-lock foreground notification keeping the isolate alive.
class RiderTrackingEngine {
  RiderTrackingEngine({
    required ApiClient api,
    required LocationPingBuffer buffer,
    required RiderStatusCallback onStatus,
    this.onSyncSignal,
    this.readBatteryPct,
    this.onNotificationUpdate,
  }) : _api = api,
       _buffer = buffer,
       _onStatus = onStatus;

  final ApiClient _api;
  final LocationPingBuffer _buffer;
  final RiderStatusCallback _onStatus;
  final VoidCallback? onSyncSignal;
  final Future<int?> Function()? readBatteryPct;
  final void Function(int pendingStops, String text)? onNotificationUpdate;

  static const Duration _pingInterval = Duration(seconds: 25);
  static const Duration _pongTimeout = Duration(seconds: 10);

  bool eligible = false;
  int movingIntervalS = 10;
  int stationaryIntervalS = 45;
  int distanceFilterM = 25;
  int pendingStops = 0;
  String? activeOrderId;
  String? activeStopId;
  List<String> activeOrderIds = const [];

  WebSocket? _ws;
  bool get isWsConnected => _ws != null;
  int _wsGen = 0;
  int _reconnectAttempt = 0;
  final math.Random _rng = math.Random();
  Timer? _reconnectTimer;
  Timer? _heartbeatTimer;
  Timer? _pongTimer;
  Timer? _staleTimer;
  Timer? _resilientTimer;
  Timer? _syncDebounce;

  DateTime? _lastTransmitAt;
  DateTime? _lastSentAt;
  double? _lastSentLat;
  double? _lastSentLng;
  double _lastSentAccuracyM = 0.0;
  double _lastSentHeadingDeg = 0.0;
  RiderTrackingState _currentState = RiderTrackingState.waitingForGps;
  Map<String, dynamic>? _pendingAckEvent;
  int? _cachedBatteryPct;
  DateTime? _batteryReadAt;
  bool _stopped = false;
  bool _flushing = false;

  void configure({
    required bool eligible,
    required int movingIntervalS,
    required int stationaryIntervalS,
    required int distanceFilterM,
    required int pendingStops,
    String? activeOrderId,
    String? activeStopId,
    List<String> activeOrderIds = const [],
  }) {
    this.eligible = eligible;
    this.movingIntervalS = movingIntervalS;
    this.stationaryIntervalS = stationaryIntervalS;
    this.distanceFilterM = distanceFilterM;
    this.pendingStops = pendingStops;
    this.activeOrderId = activeOrderId;
    this.activeStopId = activeStopId;
    this.activeOrderIds = List<String>.unmodifiable(activeOrderIds);
  }

  void start() {
    _stopped = false;
    _startStaleMonitor();
    _startResilientHeartbeat();
    unawaited(connectWs());
  }

  Future<void> onRawPosition({
    required double lat,
    required double lng,
    required double accuracyM,
    required double headingDeg,
    required double speedMps,
    required DateTime deviceTs,
    required bool isMock,
  }) async {
    if (_stopped || !eligible) return;

    final now = DateTime.now().toUtc();
    if (!_shouldTransmit(lat, lng, speedMps, now)) return;

    await _sendPositionEvent(
      lat: lat,
      lng: lng,
      accuracyM: accuracyM,
      headingDeg: headingDeg,
      speedMps: speedMps,
      deviceTs: deviceTs,
      isMock: isMock,
      now: now,
    );
  }

  Future<void> _sendPositionEvent({
    required double lat,
    required double lng,
    required double accuracyM,
    required double headingDeg,
    required double speedMps,
    required DateTime deviceTs,
    required bool isMock,
    required DateTime now,
  }) async {
    _lastTransmitAt = now;
    _lastSentLat = lat;
    _lastSentLng = lng;
    _lastSentAccuracyM = accuracyM;
    _lastSentHeadingDeg = headingDeg >= 0 ? headingDeg : 0.0;

    final batteryPct = await _sampleBatteryPct(now);
    final seq = await _buffer.nextSeq();
    final event = <String, dynamic>{
      'lat': lat,
      'lng': lng,
      'accuracy_m': accuracyM,
      'heading_deg': _lastSentHeadingDeg,
      'speed_mps': speedMps >= 0 ? speedMps : 0.0,
      'device_ts': deviceTs.toUtc().toIso8601String(),
      'seq': seq,
      'session_id': _buffer.sessionId,
      'tracking_state': 'transmitting',
      'connectivity': _ws != null ? 'online' : 'buffered',
      'is_mock': isMock,
      'battery_pct': ?batteryPct,
      'active_order_id': ?activeOrderId,
      if (activeOrderIds.isNotEmpty) 'active_order_ids': activeOrderIds,
      'active_stop_id': ?activeStopId,
    };

    _onStatus(
      lastLat: lat,
      lastLng: lng,
      lastAccuracyM: accuracyM,
      seq: seq,
      pendingStops: pendingStops,
    );

    await _transmitOrBuffer(event);
  }

  Future<int?> _sampleBatteryPct(DateTime now) async {
    if (readBatteryPct == null) return _cachedBatteryPct;
    if (_batteryReadAt != null &&
        now.difference(_batteryReadAt!).inSeconds < 60 &&
        _cachedBatteryPct != null) {
      return _cachedBatteryPct;
    }
    try {
      final level = await readBatteryPct!.call();
      if (level != null && level >= 0 && level <= 100) {
        _cachedBatteryPct = level;
        _batteryReadAt = now;
      }
    } catch (_) {
      // Ignore unsupported test / emulator environments.
    }
    return _cachedBatteryPct;
  }

  bool _shouldTransmit(double lat, double lng, double speedMps, DateTime now) {
    if (_lastTransmitAt == null ||
        _lastSentLat == null ||
        _lastSentLng == null) {
      return true;
    }
    final elapsed = now.difference(_lastTransmitAt!).inSeconds;
    final movedM = distanceMeters(_lastSentLat!, _lastSentLng!, lat, lng);
    final moving = (speedMps >= 0.8) || (movedM >= distanceFilterM);
    if (moving) {
      return elapsed >= math.max(5, movingIntervalS);
    }
    return elapsed >= math.max(15, stationaryIntervalS);
  }

  Future<void> _transmitOrBuffer(Map<String, dynamic> event) async {
    final sock = _ws;
    if (sock != null) {
      try {
        _pendingAckEvent = Map<String, dynamic>.from(event);
        sock.add(jsonEncode(event));
        return;
      } catch (_) {
        _pendingAckEvent = null;
        _onWsClosed();
      }
    }

    try {
      event['connectivity'] = 'http_fallback';
      await _api.sendTrackingPing(event);
      _markTransmitted();
    } catch (_) {
      event['connectivity'] = 'buffered';
      await _buffer.push(event);
      _currentState = RiderTrackingState.connectionInterrupted;
      _onStatus(
        state: _currentState,
        bufferedCount: _buffer.length,
        wsConnected: false,
      );
    }
  }

  void _markTransmitted() {
    _lastSentAt = DateTime.now();
    _currentState = RiderTrackingState.transmitting;
    _onStatus(
      state: _currentState,
      lastSentAt: _lastSentAt,
      bufferedCount: _buffer.length,
      wsConnected: _ws != null,
    );
    onNotificationUpdate?.call(
      pendingStops,
      'Live location active · $pendingStops stops left',
    );
  }

  Future<void> flushBuffered() async {
    if (_stopped || !eligible || _flushing) return;
    _flushing = true;
    try {
      final latest = await _buffer.takeLatestAndPrune();
      if (latest != null) {
        latest['connectivity'] = _ws != null ? 'reconnected' : 'http_fallback';
        await _transmitOrBuffer(latest);
      } else if (_ws == null) {
        unawaited(connectWs());
      }
    } finally {
      _flushing = false;
    }
  }

  Future<void> connectWs() async {
    if (_stopped || !eligible) return;
    final token = _api.accessToken;
    if (token == null || token.isEmpty) return;
    closeWs();
    final gen = _wsGen;

    try {
      String? ticket;
      try {
        ticket = await _api.issueTrackingWsTicket();
      } catch (_) {
        if (!_api.isAuthenticated || _stopped) return;
        ticket = null;
      }
      if (gen != _wsGen || _stopped || !eligible || !_api.isAuthenticated) {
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
        unawaited(pending.then<void>((s) => s.close()).catchError((_) {}));
        if (gen == _wsGen) _onWsClosed();
        return;
      }
      if (gen != _wsGen || _stopped || !eligible) {
        await sock.close();
        return;
      }
      _ws = sock;
      _reconnectAttempt = 0;
      _onStatus(wsConnected: true);
      _startHeartbeat(gen);

      sock.listen(
        (raw) async {
          if (_stopped || raw is! String) return;
          try {
            final decoded = jsonDecode(raw);
            if (decoded is! Map) return;
            final type = decoded['type']?.toString();
            if (type == 'pong') {
              _pongTimer?.cancel();
              _pongTimer = null;
            } else if (type == 'sync') {
              _syncDebounce?.cancel();
              _syncDebounce = Timer(const Duration(milliseconds: 400), () {
                if (!_stopped) onSyncSignal?.call();
              });
            } else if (type == 'ack') {
              _pongTimer?.cancel();
              _pongTimer = null;
              _pendingAckEvent = null;
              _markTransmitted();
            } else if (type == 'error') {
              final failed = _pendingAckEvent;
              _pendingAckEvent = null;
              if (failed != null) {
                await _buffer.push(failed);
                if (!_stopped) {
                  _currentState = RiderTrackingState.connectionInterrupted;
                  _onStatus(
                    state: _currentState,
                    bufferedCount: _buffer.length,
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

      final latest = await _buffer.takeLatestAndPrune();
      if (latest != null) {
        latest['connectivity'] = 'reconnecting';
        await _transmitOrBuffer(latest);
      } else if (_lastSentLat != null) {
        _currentState = RiderTrackingState.transmitting;
        _onStatus(
          state: _currentState,
          bufferedCount: _buffer.length,
          wsConnected: true,
        );
      }
    } catch (_) {
      if (gen == _wsGen) _onWsClosed();
    }
  }

  void _startHeartbeat(int gen) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(_pingInterval, (_) {
      if (_stopped || gen != _wsGen || _ws == null) return;
      sendHeartbeatPing(gen);
    });
  }

  void sendHeartbeatPing([int? gen]) {
    final g = gen ?? _wsGen;
    final sock = _ws;
    if (_stopped || g != _wsGen || sock == null) return;
    try {
      sock.add('{"type":"ping"}');
      _pongTimer?.cancel();
      _pongTimer = Timer(_pongTimeout, () {
        if (!_stopped && g == _wsGen) {
          // Dead half-open TCP socket: close immediately and fall back cleanly.
          _onWsClosed();
        }
      });
    } catch (_) {
      if (g == _wsGen) _onWsClosed();
    }
  }

  void tickChecks() {
    if (_stopped || !eligible) return;
    checkStale();
    if (_ws != null && _pongTimer == null) {
      sendHeartbeatPing();
    } else if (_ws == null && _reconnectTimer == null) {
      unawaited(connectWs());
    }
  }

  void checkStale() {
    if (_stopped || !eligible) return;
    final last = _lastSentAt;
    final staleAfterS = (stationaryIntervalS * 2).clamp(60, 300);
    if (last != null &&
        DateTime.now().difference(last).inSeconds >= staleAfterS &&
        _currentState == RiderTrackingState.transmitting) {
      _currentState = RiderTrackingState.locationStale;
      _onStatus(state: _currentState);
    }
  }

  void _startStaleMonitor() {
    _staleTimer?.cancel();
    _staleTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      checkStale();
    });
  }

  void _startResilientHeartbeat() {
    _resilientTimer?.cancel();
    _resilientTimer = Timer.periodic(const Duration(seconds: 20), (_) {
      unawaited(resilientPulse());
    });
  }

  /// Runs every 20s while `on_duty` so stationary indoor stops never decay
  /// into false `stale`/`offline` status and buffered pings flush promptly.
  Future<void> resilientPulse() async {
    if (_stopped || !eligible) return;
    if (_buffer.length > 0) {
      await flushBuffered();
    } else if (_ws == null && _reconnectTimer == null) {
      unawaited(connectWs());
    }
    final lat = _lastSentLat;
    final lng = _lastSentLng;
    final lastTx = _lastTransmitAt;
    if (lat == null || lng == null || lastTx == null) return;
    final now = DateTime.now().toUtc();
    final heartbeatThresholdS = math.max(25, stationaryIntervalS - 5);
    if (now.difference(lastTx).inSeconds >= heartbeatThresholdS) {
      await _sendPositionEvent(
        lat: lat,
        lng: lng,
        accuracyM: _lastSentAccuracyM,
        headingDeg: _lastSentHeadingDeg,
        speedMps: 0.0,
        deviceTs: now,
        isMock: false,
        now: now,
      );
    }
  }

  void _onWsClosed() {
    final unacked = _pendingAckEvent;
    _pendingAckEvent = null;
    closeWs();
    if (unacked != null) {
      unawaited(_buffer.push(unacked));
    }
    if (_stopped || !eligible) return;
    _currentState = RiderTrackingState.reconnecting;
    _onStatus(
      state: _currentState,
      bufferedCount: _buffer.length,
      wsConnected: false,
    );
    _reconnectAttempt += 1;
    final baseDelay = (2 * (1 << (_reconnectAttempt.clamp(0, 4)))).clamp(2, 30);
    final jitterMs = _rng.nextInt(1500);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(
      Duration(seconds: baseDelay, milliseconds: jitterMs),
      () {
        _reconnectTimer = null;
        if (!_stopped && eligible) unawaited(connectWs());
      },
    );
  }

  void closeWs() {
    _wsGen++;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pongTimer?.cancel();
    _pongTimer = null;
    _syncDebounce?.cancel();
    _syncDebounce = null;
    final sock = _ws;
    _ws = null;
    if (sock != null) unawaited(sock.close());
    _onStatus(wsConnected: false);
  }

  void stop() {
    _stopped = true;
    _staleTimer?.cancel();
    _staleTimer = null;
    _resilientTimer?.cancel();
    _resilientTimer = null;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    closeWs();
    _pendingAckEvent = null;
  }

  static double distanceMeters(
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
