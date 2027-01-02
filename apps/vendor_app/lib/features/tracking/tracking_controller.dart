// ignore_for_file: prefer_initializing_formals

import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';
import 'tracking_models.dart';

enum VendorStreamState { idle, loading, live, polling, error }

class VendorTrackingController extends ChangeNotifier {
  VendorTrackingController({
    required ApiClient api,
    this.enableWebSocket = true,
  }) : _api = api;

  final ApiClient _api;
  final bool enableWebSocket;

  VendorStreamState _state = VendorStreamState.idle;
  List<VendorLiveRider> _riders = const [];
  VendorTrackingMapConfig _mapConfig = const VendorTrackingMapConfig();
  String? _error;
  DateTime? _lastUpdatedAt;

  void Function(String scope)? onSyncScope;

  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _pollTimer;
  Timer? _reconnectTimer;
  Timer? _freshnessTimer;
  Timer? _heartbeatTimer;
  Timer? _pongTimer;
  Timer? _syncDebounce;
  int _reconnectAttempt = 0;
  bool _running = false;
  bool _disposed = false;
  // ADR-292: socket generation — stale closes/connects from a superseded
  // socket must not schedule reconnects or leak (connection-abort fix).
  int _wsGen = 0;

  /// Road route plan for one of this vendor's riders (ADR-358 shared
  /// geometry). Server re-validates fleet ownership of [riderId].
  Future<Map<String, dynamic>> fetchRoutePlan({
    required String riderId,
    required double originLat,
    required double originLng,
    required List<String> stopIds,
    String? lockedStopId,
  }) {
    return _api.getVendorRoutePlan(
      riderId: riderId,
      originLat: originLat,
      originLng: originLng,
      stopIds: stopIds,
      lockedStopId: lockedStopId,
    );
  }

  VendorStreamState get state => _state;
  bool get isLive => _state == VendorStreamState.live && _ws != null;
  List<VendorLiveRider> get riders => _riders;
  VendorTrackingMapConfig get mapConfig => _mapConfig;
  String? get error => _error;
  DateTime? get lastUpdatedAt => _lastUpdatedAt;

  int get liveCount =>
      _riders.where((r) => r.freshness == VendorRiderFreshness.live).length;

  int get staleCount =>
      _riders.where((r) => r.freshness == VendorRiderFreshness.stale).length;

  VendorLiveRider? riderById(String? riderId) {
    if (riderId == null || riderId.isEmpty) return null;
    for (final r in _riders) {
      if (r.riderId == riderId) return r;
    }
    return null;
  }

  Future<void> start() async {
    if (_disposed || _running) return;
    _running = true;
    await refresh();
    if (!_running || _disposed) return;
    _startFreshnessTick();
    _startPolling();
    if (enableWebSocket) {
      unawaited(_connectWs());
    }
  }

  void stop() {
    _running = false;
    _reconnectTimer?.cancel();
    _reconnectTimer = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _freshnessTimer?.cancel();
    _freshnessTimer = null;
    _syncDebounce?.cancel();
    _syncDebounce = null;
    _closeWs();
  }

  Future<void> refresh({bool silent = false}) async {
    if (_disposed) return;
    if (!silent && _riders.isEmpty) {
      _state = VendorStreamState.loading;
      _error = null;
      notifyListeners();
    }
    try {
      final raw = await _api.getLiveTracking();
      if (_disposed) return;
      _applySnapshot(raw);
      _error = null;
      if (_ws != null) {
        _state = VendorStreamState.live;
      } else {
        _state = VendorStreamState.polling;
      }
      notifyListeners();
    } on ApiException catch (e) {
      if (_disposed) return;
      _error = friendlyErrorText(e);
      if (_riders.isEmpty) _state = VendorStreamState.error;
      notifyListeners();
    } catch (_) {
      if (_disposed) return;
      _error = 'Could not load fleet status';
      if (_riders.isEmpty) _state = VendorStreamState.error;
      notifyListeners();
    }
  }

  void _applySnapshot(Map<String, dynamic> raw) {
    final rows = raw['riders'] as List<dynamic>? ?? const [];
    _riders = rows
        .whereType<Map>()
        .map((r) => VendorLiveRider.fromJson(Map<String, dynamic>.from(r)))
        .toList(growable: false);
    final mc = raw['map_config'];
    if (mc is Map) {
      _mapConfig = VendorTrackingMapConfig.fromJson(
        Map<String, dynamic>.from(mc),
      );
    }
    _lastUpdatedAt = DateTime.now();
  }

  Future<void> _connectWs() async {
    if (!_running || _disposed) return;
    final token = _api.currentAccessToken;
    if (token == null || token.isEmpty) {
      _startPolling();
      return;
    }
    _closeWs();
    final gen = _wsGen;
    try {
      String? ticket;
      try {
        ticket = await _api.issueTrackingWsTicket();
      } catch (_) {
        ticket = null;
      }
      if (gen != _wsGen || !_running || _disposed) return;
      final uri = _api.trackingWsUri(ticket: ticket);
      final pending = WebSocket.connect(
        uri.toString(),
        headers: ticket == null ? {'Authorization': 'Bearer $token'} : null,
      );
      WebSocket socket;
      try {
        socket = await pending.timeout(const Duration(seconds: 8));
      } catch (_) {
        // Timed-out connect may still complete later: close that socket
        // instead of leaking it (server-side connection aborts).
        unawaited(pending.then<void>((s) => s.close()).catchError((_) {}));
        if (gen == _wsGen) _onWsClosed();
        return;
      }
      if (gen != _wsGen || !_running || _disposed) {
        await socket.close();
        return;
      }
      _ws = socket;
      _reconnectAttempt = 0;
      _state = VendorStreamState.live;
      _startPolling(interval: const Duration(seconds: 60));
      _startHeartbeat(gen);
      notifyListeners();

      _wsSub = socket.listen(
        _onWsMessage,
        onError: (_) {
          if (gen == _wsGen) _onWsClosed();
        },
        onDone: () {
          if (gen == _wsGen) _onWsClosed();
        },
        cancelOnError: true,
      );
    } catch (_) {
      if (gen == _wsGen) _onWsClosed();
    }
  }

  @visibleForTesting
  void handleWsMessageForTest(Map<String, dynamic> msg) =>
      _onWsMessage(jsonEncode(msg));

  void _onWsMessage(dynamic raw) {
    if (_disposed || raw is! String) return;
    try {
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return;
      final msg = Map<String, dynamic>.from(decoded);
      final type = (msg['type'] ?? '').toString();
      if (type == 'pong') {
        _pongTimer?.cancel();
        _pongTimer = null;
      } else if (type == 'snapshot') {
        _applySnapshot(msg);
        notifyListeners();
      } else if (type == 'location') {
        _applyLocationDelta(msg);
      } else if (type == 'rider_location') {
        final rider = msg['rider'];
        if (rider is Map) {
          _applyLocationDelta(Map<String, dynamic>.from(rider));
        }
      } else if (type == 'rider_stopped' || type == 'rider_paused') {
        final rid = (msg['rider_id'] ?? '').toString();
        _riders = _riders
            .map(
              (r) => r.riderId == rid
                  ? r.copyWith(
                      trackingState: type == 'rider_stopped'
                          ? 'stopped'
                          : 'paused',
                      freshness: type == 'rider_stopped'
                          ? VendorRiderFreshness.stopped
                          : VendorRiderFreshness.stale,
                    )
                  : r,
            )
            .toList(growable: false);
        notifyListeners();
      } else if (type == 'sync') {
        final scope = (msg['scope'] ?? 'orders').toString();
        _syncDebounce?.cancel();
        _syncDebounce = Timer(const Duration(milliseconds: 400), () {
          if (!_disposed && _running) onSyncScope?.call(scope);
        });
      }
    } catch (_) {
      // Ignore malformed frame.
    }
  }

  void _applyLocationDelta(Map<String, dynamic> ev) {
    final rid = (ev['rider_id'] ?? '').toString();
    if (rid.isEmpty) return;
    final idx = _riders.indexWhere((r) => r.riderId == rid);
    if (idx < 0) {
      unawaited(refresh(silent: true));
      return;
    }
    final cur = _riders[idx];
    final nextSeq = (ev['last_seq'] ?? ev['seq']) as num?;
    final incomingSession = ev['session_id']?.toString();
    final sameSession =
        incomingSession == null ||
        incomingSession.isEmpty ||
        cur.sessionId == null ||
        cur.sessionId!.isEmpty ||
        incomingSession == cur.sessionId;
    if (sameSession &&
        nextSeq != null &&
        cur.lastSeq != null &&
        nextSeq.toInt() < cur.lastSeq!) {
      return;
    }
    final nextLat = (ev['lat'] as num?)?.toDouble();
    final nextLng = (ev['lng'] as num?)?.toDouble();
    final rawTrail = ev['trail'];
    List<List<double>>? nextTrail;
    if (rawTrail is List && rawTrail.isNotEmpty) {
      nextTrail = [
        for (final pt in rawTrail)
          if (pt is List && pt.length >= 2 && pt[0] is num && pt[1] is num)
            [(pt[0] as num).toDouble(), (pt[1] as num).toDouble()],
      ];
    } else if (nextLat != null && nextLng != null && !(nextLat == 0 && nextLng == 0)) {
      final baseTrail = sameSession ? cur.trail : const <List<double>>[];
      if (baseTrail.isEmpty ||
          (baseTrail.last[0] - nextLat).abs() + (baseTrail.last[1] - nextLng).abs() >= 0.0002) {
        final appended = [...baseTrail, [nextLat, nextLng]];
        nextTrail = appended.length > 120
            ? appended.sublist(appended.length - 120)
            : appended;
      }
    }
    final updated = cur.copyWith(
      lat: nextLat,
      lng: nextLng,
      trail: nextTrail,
      accuracyM: (ev['accuracy_m'] as num?)?.toDouble(),
      headingDeg: (ev['heading_deg'] as num?)?.toDouble(),
      speedMps: (ev['speed_mps'] as num?)?.toDouble(),
      trackingState: (ev['tracking_state'] ?? 'transmitting').toString(),
      connectivity: (ev['connectivity'] ?? 'online').toString(),
      isMock: ev['is_mock'] == true || ev['is_mock'] == 1,
      batteryPct: (ev['battery_pct'] as num?)?.toInt(),
      lastSeq: nextSeq?.toInt(),
      sessionId: incomingSession ?? cur.sessionId,
      serverTs: ev['server_ts']?.toString(),
      activeOrderId: ev['active_order_id']?.toString(),
      activeStopId: ev['active_stop_id']?.toString(),
      freshness: VendorRiderFreshness.live,
      ageSeconds: 0,
      hasLocation: (nextLat != null && nextLng != null && !(nextLat == 0 && nextLng == 0)) || cur.hasLocation,
    );
    final next = List<VendorLiveRider>.of(_riders);
    next[idx] = updated;
    _riders = next;
    _lastUpdatedAt = DateTime.now();
    notifyListeners();
  }

  void _onWsClosed() {
    _closeWs();
    if (!_running || _disposed) return;
    _state = VendorStreamState.polling;
    notifyListeners();
    _startPolling();
    _reconnectAttempt += 1;
    final delaySec = (2 * (1 << (_reconnectAttempt.clamp(0, 4)))).clamp(2, 30);
    _reconnectTimer?.cancel();
    _reconnectTimer = Timer(Duration(seconds: delaySec), () {
      if (_running && !_disposed) unawaited(_connectWs());
    });
  }

  void _startPolling({Duration interval = const Duration(seconds: 20)}) {
    _pollTimer?.cancel();
    _pollTimer = Timer.periodic(interval, (_) {
      if (_running && !_disposed) {
        unawaited(refresh(silent: true));
      }
    });
  }

  void _startHeartbeat(int gen) {
    _heartbeatTimer?.cancel();
    _heartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_disposed || !_running || gen != _wsGen || _ws == null) return;
      try {
        _ws!.add('{"type":"ping"}');
        _pongTimer?.cancel();
        _pongTimer = Timer(const Duration(seconds: 10), () {
          if (!_disposed && _running && gen == _wsGen) {
            _onWsClosed();
          }
        });
      } catch (_) {
        if (gen == _wsGen) _onWsClosed();
      }
    });
  }

  void _startFreshnessTick() {
    _freshnessTimer?.cancel();
    _freshnessTimer = Timer.periodic(const Duration(seconds: 15), (_) {
      if (_disposed || _riders.isEmpty) return;
      var changed = false;
      final next = _riders
          .map((r) {
            if (!r.hasLocation ||
                r.freshness == VendorRiderFreshness.stopped ||
                r.freshness == VendorRiderFreshness.idle ||
                r.ageSeconds == null) {
              return r;
            }
            final age = r.ageSeconds! + 15;
            final VendorRiderFreshness fresh;
            if (age >= _mapConfig.offlineAfterS) {
              fresh = VendorRiderFreshness.offline;
            } else if (age >= _mapConfig.staleAfterS) {
              fresh = VendorRiderFreshness.stale;
            } else {
              fresh = VendorRiderFreshness.live;
            }
            changed = true;
            return r.copyWith(ageSeconds: age, freshness: fresh);
          })
          .toList(growable: false);
      if (changed) {
        _riders = next;
        notifyListeners();
      }
    });
  }

  void _closeWs() {
    _wsGen++;
    _heartbeatTimer?.cancel();
    _heartbeatTimer = null;
    _pongTimer?.cancel();
    _pongTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    final sock = _ws;
    _ws = null;
    if (sock != null) unawaited(sock.close());
  }

  @override
  void dispose() {
    _disposed = true;
    stop();
    super.dispose();
  }
}
