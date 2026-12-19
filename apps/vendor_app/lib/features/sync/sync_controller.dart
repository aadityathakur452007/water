// Offline outbox: queued triples (+ PoD closes) persist in SharedPreferences
// and replay through POST /vendor/sync with per-stop idempotency keys.
// Server-wins on ledger; stale entries surface individually, never fail the
// batch. PoD items ride the same queue with the live body shape; the server
// treats a same-OTP retry of a completed close as the stored outcome.

// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show newIdempotencyKey, friendlyErrorText;

import '../../core/api_client.dart';
import '../../core/vendor_locale.dart';

@immutable
class QueuedTriple {
  const QueuedTriple({
    required this.stopId,
    required this.triple,
    required this.idempotencyKey,
    required this.queuedAtIso,
    this.cashAmountPaise = 0,
    this.pod = const {},
  });

  final String stopId;
  final Map<String, dynamic> triple;
  final String idempotencyKey;
  final String queuedAtIso;

  /// F2: cash collected with an offline triple — posted right after the
  /// triple applies in sync_batch (server dedupes on stop+amount).
  final int cashAmountPaise;

  /// §2.7: offline PoD close in the live body shape (empty for triples).
  final Map<String, dynamic> pod;

  Map<String, dynamic> toJson() => {
    'stop_id': stopId,
    'triple': triple,
    'idempotency_key': idempotencyKey,
    'queued_at': queuedAtIso,
    'cash_amount': cashAmountPaise,
    'pod': pod,
  };

  static QueuedTriple fromJson(Map<String, dynamic> j) => QueuedTriple(
    stopId: (j['stop_id'] ?? '') as String,
    triple: Map<String, dynamic>.from((j['triple'] ?? {}) as Map),
    idempotencyKey: (j['idempotency_key'] ?? '') as String,
    queuedAtIso: (j['queued_at'] ?? '') as String,
    cashAmountPaise: (j['cash_amount'] as num?)?.toInt() ?? 0,
    pod: Map<String, dynamic>.from((j['pod'] ?? {}) as Map),
  );

  Map<String, dynamic> toSyncItem() => {
    'stop_id': stopId,
    'idempotency_key': idempotencyKey,
    ...triple,
    if (pod.isNotEmpty) 'pod': true,
    ...pod,
    if (cashAmountPaise > 0) 'cash_amount': cashAmountPaise,
  };
}

enum SyncResultTone { none, success, networkError, serverError }

class SyncController extends ChangeNotifier {
  SyncController({required ApiClient api}) : _api = api;

  static const storageKey = 'vendor.outbox.v1';
  static const rejectedKey = 'vendor.outbox.rejected.v1';

  /// Terminal rejection codes that cannot succeed on blind retry.
  /// These are quarantined from the active queue to prevent infinite replay loops.
  static const terminalRejectionCodes = {
    'STALE_STOP',
    'ALREADY_COMPLETED',
    'CONFLICT',
    'NOT_FOUND',
    'POD_LOCKED',
    'DELIVERY_CODE_EXPIRED',
    'VALIDATION_ERROR',
    'PAYLOAD_MISMATCH',
  };

  final ApiClient _api;

  List<QueuedTriple> _queue = const [];
  bool _syncing = false;
  bool _loaded = false;
  String? _result;
  List<Map<String, dynamic>> _rejected = const [];
  SyncResultTone _tone = SyncResultTone.none;

  List<QueuedTriple> get queue => _queue;
  bool get syncing => _syncing;

  /// S12: distinguishes "still loading" from "synced, nothing pending".
  bool get loaded => _loaded;
  String? get result => _result;
  List<Map<String, dynamic>> get rejected => _rejected;
  SyncResultTone get tone => _tone;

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
            .map(QueuedTriple.fromJson)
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

  /// Drops the whole outbox (logout path: the next login must never inherit
  /// another vendor's stops + cash amounts on a shared device).
  Future<void> clearAll() async {
    _queue = const [];
    _rejected = const [];
    _result = null;
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(storageKey);
    await prefs.remove(rejectedKey);
    notifyListeners();
  }

  Future<void> enqueue({
    required String stopId,
    required Map<String, dynamic> triple,
    String? idempotencyKey,
    int cashAmountPaise = 0,
  }) async {
    _queue = [
      ..._queue,
      QueuedTriple(
        stopId: stopId,
        triple: triple,
        idempotencyKey: idempotencyKey ?? newIdempotencyKey(),
        queuedAtIso: DateTime.now().toIso8601String(),
        cashAmountPaise: cashAmountPaise,
      ),
    ];
    await _persist();
    notifyListeners();
  }

  /// §2.7: offline PoD close in the live body shape (+ optional cash ride,
  /// posted after the close applies — same contract as triples).
  Future<void> enqueuePod({
    required String stopId,
    required Map<String, dynamic> pod,
    int cashAmountPaise = 0,
  }) async {
    _queue = [
      ..._queue,
      QueuedTriple(
        stopId: stopId,
        triple: const {},
        idempotencyKey: newIdempotencyKey(),
        queuedAtIso: DateTime.now().toIso8601String(),
        cashAmountPaise: cashAmountPaise,
        pod: pod,
      ),
    ];
    await _persist();
    notifyListeners();
  }

  /// Replays the queue. Applied/replayed ids leave the queue; rejected stay
  /// listed with their server code (STALE_STOP → pull fresh route first).
  Future<void> syncNow() async {
    if (_syncing || _queue.isEmpty) return;
    _syncing = true;
    _result = null;
    _tone = SyncResultTone.none;
    notifyListeners();
    try {
      final raw = await _api.syncBatch(
        _queue.map((q) => q.toSyncItem()).toList(),
      );
      final applied = ((raw['applied'] as List?) ?? const []).toSet();
      final replayed = ((raw['replayed'] as List?) ?? const []).toSet();
      final done = {...applied, ...replayed};
      final rawRejected = ((raw['rejected'] as List?) ?? const [])
          .whereType<Map<String, dynamic>>()
          .toList();

      final queueByStop = {for (final q in _queue) q.stopId: q};
      final newRejected = <Map<String, dynamic>>[];
      final terminalRejectedIds = <String>{};

      for (final r in rawRejected) {
        final sid = (r['stop_id'] ?? '').toString();
        final code = (r['code'] ?? '').toString();
        final item = Map<String, dynamic>.from(r);
        final queued = queueByStop[sid];
        if (queued != null && queued.cashAmountPaise > 0) {
          final rupees = (queued.cashAmountPaise / 100).toStringAsFixed(0);
          item['cash_amount'] = queued.cashAmountPaise;
          item['cash_warning'] =
              '₹$rupees cash collected offline — hand over to admin';
        }
        newRejected.add(item);
        if (terminalRejectionCodes.contains(code) || code.isNotEmpty) {
          terminalRejectedIds.add(sid);
        }
      }

      // Preserve previously quarantined rejections (and their cash_warning)
      // until the vendor explicitly dismisses them; newer rejections for the
      // same stop_id replace older ones.
      final mergedRejected = <String, Map<String, dynamic>>{
        for (final prev in _rejected) (prev['stop_id'] ?? '').toString(): prev,
        for (final item in newRejected)
          (item['stop_id'] ?? '').toString(): item,
      };
      _rejected = mergedRejected.values.toList();
      // Succeeded items leave the queue. Terminal rejections are quarantined
      // (dropped from active queue to avoid infinite retry loops) and surfaced in _rejected.
      _queue = _queue
          .where(
            (q) =>
                !done.contains(q.stopId) &&
                !terminalRejectedIds.contains(q.stopId),
          )
          .toList();
      await _persist();
      _result = vtr(
        '${done.length} सिंक • ${_rejected.length} अस्वीकृत • ${_queue.length} बाकी',
        '${done.length} synced • ${_rejected.length} rejected • ${_queue.length} pending',
      );
      _tone = _rejected.isNotEmpty
          ? SyncResultTone.serverError
          : SyncResultTone.success;
    } on ApiException catch (e) {
      _tone = e.isNetwork
          ? SyncResultTone.networkError
          : SyncResultTone.serverError;
      _result = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — बाद में फिर कोशिश करें',
              'Network unavailable — try again later',
            )
          : friendlyErrorText(e, fallback: 'Sync failed. Try again.');
    } finally {
      _syncing = false;
      notifyListeners();
    }
  }

  void clearResult() {
    _result = null;
    _tone = SyncResultTone.none;
    notifyListeners();
  }

  /// Phase 5 §5.5: discard a stuck reject (e.g. STALE_STOP after a fresh
  /// route pull already superseded it). Drops that stop's queue entries +
  /// reject rows; everything else stays. The server already holds truth —
  /// discarding a local replay never deletes server state.
  Future<void> discardRejected(String stopId) async {
    _queue = _queue.where((q) => q.stopId != stopId).toList();
    _rejected = _rejected.where((r) => r['stop_id'] != stopId).toList();
    await _persist();
    notifyListeners();
  }
}
