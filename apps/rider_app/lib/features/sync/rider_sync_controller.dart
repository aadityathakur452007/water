// Offline outbox for rider doorstep PoD completions.
// Queued items persist in SharedPreferences and flush via POST /v1/rider/sync
// with stable per-stop idempotency keys (safe across request-timeout replays).

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show ApiException, friendlyErrorText, newIdempotencyKey;

import '../../core/api_client.dart';

@immutable
class QueuedRiderPod {
  const QueuedRiderPod({
    required this.stopId,
    required this.idempotencyKey,
    required this.queuedAtIso,
    required this.pod,
    this.cashAmountPaise = 0,
  });

  final String stopId;
  final String idempotencyKey;
  final String queuedAtIso;
  final Map<String, dynamic> pod;
  final int cashAmountPaise;

  Map<String, dynamic> toJson() => {
    'stop_id': stopId,
    'idempotency_key': idempotencyKey,
    'queued_at': queuedAtIso,
    'cash_amount': cashAmountPaise,
    'pod': pod,
  };

  static QueuedRiderPod fromJson(Map<String, dynamic> j) => QueuedRiderPod(
    stopId: (j['stop_id'] ?? '') as String,
    idempotencyKey: (j['idempotency_key'] ?? '') as String,
    queuedAtIso: (j['queued_at'] ?? '') as String,
    cashAmountPaise: (j['cash_amount'] as num?)?.toInt() ?? 0,
    pod: Map<String, dynamic>.from((j['pod'] ?? const {}) as Map),
  );

  Map<String, dynamic> toSyncItem() => {
    'stop_id': stopId,
    'idempotency_key': idempotencyKey,
    'pod': true,
    ...pod,
    if (cashAmountPaise > 0) 'cash_amount': cashAmountPaise,
  };
}

enum RiderSyncTone { none, success, networkError, serverError }

class RiderSyncController extends ChangeNotifier {
  RiderSyncController({required ApiClient api}) : _api = api;

  static const storageKey = 'rider.outbox.v1';
  static const rejectedKey = 'rider.outbox.rejected.v1';

  /// Terminal rejection codes that must be quarantined instead of retried.
  static const terminalRejectionCodes = {
    'STALE_STOP',
    'ALREADY_COMPLETED',
    'CONFLICT',
    'NOT_FOUND',
    'POD_LOCKED',
    'WRONG_OTP',
    'DELIVERY_CODE_EXPIRED',
    'VALIDATION_ERROR',
    'PAYLOAD_MISMATCH',
  };

  final ApiClient _api;

  List<QueuedRiderPod> _queue = const [];
  List<Map<String, dynamic>> _rejected = const [];
  bool _syncing = false;
  bool _loaded = false;
  String? _result;
  RiderSyncTone _tone = RiderSyncTone.none;

  List<QueuedRiderPod> get queue => _queue;
  List<Map<String, dynamic>> get rejected => _rejected;
  bool get syncing => _syncing;
  bool get loaded => _loaded;
  String? get result => _result;
  RiderSyncTone get tone => _tone;

  bool hasPendingStop(String stopId) => _queue.any((q) => q.stopId == stopId);

  Future<void> load() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(storageKey);
    if (raw == null || raw.isEmpty) {
      _queue = const [];
    } else {
      try {
        final list = jsonDecode(raw) as List;
        _queue = list
            .whereType<Map<String, dynamic>>()
            .map(QueuedRiderPod.fromJson)
            .toList();
      } catch (_) {
        _queue = const [];
      }
    }
    final rawRejected = prefs.getString(rejectedKey);
    if (rawRejected == null || rawRejected.isEmpty) {
      _rejected = const [];
    } else {
      try {
        final list = jsonDecode(rawRejected) as List;
        _rejected = list.whereType<Map<String, dynamic>>().toList();
      } catch (_) {
        _rejected = const [];
      }
    }
    _loaded = true;
    notifyListeners();
  }

  Future<void> _persist() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(
      storageKey,
      jsonEncode(_queue.map((q) => q.toJson()).toList()),
    );
    await prefs.setString(rejectedKey, jsonEncode(_rejected));
  }

  Future<void> clearAll() async {
    _queue = const [];
    _rejected = const [];
    _result = null;
    _tone = RiderSyncTone.none;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storageKey);
    await prefs.remove(rejectedKey);
    notifyListeners();
  }

  Future<void> enqueuePod({
    required String stopId,
    required Map<String, dynamic> pod,
    String? idempotencyKey,
    int cashAmountPaise = 0,
  }) async {
    final idem = (idempotencyKey ?? '').trim().isNotEmpty
        ? idempotencyKey!.trim()
        : newIdempotencyKey();
    _queue = [
      ..._queue.where((q) => q.stopId != stopId),
      QueuedRiderPod(
        stopId: stopId,
        idempotencyKey: idem,
        queuedAtIso: DateTime.now().toIso8601String(),
        pod: Map<String, dynamic>.from(pod),
        cashAmountPaise: cashAmountPaise,
      ),
    ];
    await _persist();
    notifyListeners();
  }

  Future<bool> syncNow() async {
    if (_syncing || _queue.isEmpty) return false;
    _syncing = true;
    _result = null;
    _tone = RiderSyncTone.none;
    notifyListeners();
    var flushedAny = false;
    try {
      final raw = await _api.syncBatch(
        _queue.map((q) => q.toSyncItem()).toList(),
      );
      final applied = ((raw['applied'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet();
      final replayed = ((raw['replayed'] as List?) ?? const [])
          .map((e) => e.toString())
          .toSet();
      final done = {...applied, ...replayed};
      flushedAny = done.isNotEmpty;

      final rawRejected = ((raw['rejected'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();
      final queueByStop = {for (final q in _queue) q.stopId: q};
      final newRejected = <Map<String, dynamic>>[];
      final terminalIds = <String>{};

      for (final r in rawRejected) {
        final sid = (r['stop_id'] ?? '').toString();
        final code = (r['code'] ?? '').toString();
        final item = Map<String, dynamic>.from(r);
        final queued = queueByStop[sid];
        if (queued != null && queued.cashAmountPaise > 0) {
          final rupees = (queued.cashAmountPaise / 100).toStringAsFixed(0);
          item['cash_amount'] = queued.cashAmountPaise;
          item['cash_warning'] =
              '₹$rupees cash collected offline — settle with vendor/admin';
        }
        newRejected.add(item);
        if (terminalRejectionCodes.contains(code) || code.isNotEmpty) {
          terminalIds.add(sid);
        }
      }

      final mergedRejected = <String, Map<String, dynamic>>{
        for (final prev in _rejected) (prev['stop_id'] ?? '').toString(): prev,
        for (final item in newRejected)
          (item['stop_id'] ?? '').toString(): item,
      };
      _rejected = mergedRejected.values.toList();
      _queue = _queue
          .where(
            (q) => !done.contains(q.stopId) && !terminalIds.contains(q.stopId),
          )
          .toList();
      await _persist();
      _result =
          '${done.length} synced • ${_rejected.length} rejected • ${_queue.length} pending';
      _tone = _rejected.isNotEmpty
          ? RiderSyncTone.serverError
          : RiderSyncTone.success;
    } on ApiException catch (e) {
      _tone = e.isNetwork
          ? RiderSyncTone.networkError
          : RiderSyncTone.serverError;
      _result = e.isNetwork
          ? 'Offline — will retry when signal returns'
          : friendlyErrorText(e, fallback: 'Sync failed. Try again.');
    } finally {
      _syncing = false;
      notifyListeners();
    }
    return flushedAny;
  }

  Future<void> discardRejected(String stopId) async {
    _queue = _queue.where((q) => q.stopId != stopId).toList();
    _rejected = _rejected.where((r) => r['stop_id'] != stopId).toList();
    await _persist();
    notifyListeners();
  }

  void clearResult() {
    _result = null;
    _tone = RiderSyncTone.none;
    notifyListeners();
  }
}
