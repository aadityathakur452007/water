// ignore_for_file: prefer_initializing_formals

import 'dart:convert';
import 'dart:math' as math;

import 'package:shared_preferences/shared_preferences.dart';

/// Bounded FIFO ring buffer (max 100 GPS fixes) stored locally so offline
/// disconnects never lose the rider's latest valid location and never flood
/// D1/Workers with stale breadcrumbs on reconnect.
class LocationPingBuffer {
  LocationPingBuffer({SharedPreferences? prefs}) : _prefs = prefs;

  static const int maxEntries = 100;
  static const String _bufferKey = 'rider_tracking_buffer_v1';
  static const String _seqKey = 'rider_tracking_seq_v1';
  static const String _sessionKey = 'rider_tracking_session_v1';

  SharedPreferences? _prefs;
  final List<Map<String, dynamic>> _items = [];
  int _seq = 0;
  bool _loaded = false;
  Future<void>? _loadFuture;

  int get length => _items.length;
  int get currentSeq => _seq;

  String? _sessionId;
  String? get sessionId => _sessionId;

  Future<void> ensureLoaded() {
    if (_loaded) return Future.value();
    return _loadFuture ??= _loadInner();
  }

  /// Refreshes cached SharedPreferences keys from disk (needed across isolates).
  Future<void> reloadFromDisk() async {
    _loaded = false;
    _loadFuture = null;
    _items.clear();
    _prefs = await SharedPreferences.getInstance();
    await _prefs!.reload();
    await ensureLoaded();
  }

  Future<void> _loadInner() async {
    if (_loaded) return;
    _prefs ??= await SharedPreferences.getInstance();
    _seq = _prefs!.getInt(_seqKey) ?? 0;
    _sessionId = _prefs!.getString(_sessionKey);
    if (_sessionId == null || _sessionId!.isEmpty) {
      _sessionId =
          '${DateTime.now().microsecondsSinceEpoch}-${math.Random().nextInt(1 << 30)}';
      await _prefs!.setString(_sessionKey, _sessionId!);
    }
    final raw = _prefs!.getString(_bufferKey);
    if (raw != null && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        if (decoded is List) {
          for (final item in decoded) {
            if (item is Map) {
              _items.add(Map<String, dynamic>.from(item));
            }
          }
          if (_items.length > maxEntries) {
            _items.removeRange(0, _items.length - maxEntries);
          }
        }
      } catch (_) {
        _items.clear();
      }
    }
    _loaded = true;
  }

  Future<int> nextSeq() async {
    await ensureLoaded();
    _seq += 1;
    await _prefs?.setInt(_seqKey, _seq);
    return _seq;
  }

  Future<void> push(Map<String, dynamic> event) async {
    await ensureLoaded();
    _items.add(Map<String, dynamic>.from(event));
    if (_items.length > maxEntries) {
      _items.removeRange(0, _items.length - maxEntries);
    }
    await _persist();
  }

  /// Restores the latest valid fix first and clears older queued points
  /// to prevent thundering-herd backfill storms.
  Future<Map<String, dynamic>?> takeLatestAndPrune({
    Duration maxAge = const Duration(minutes: 5),
  }) async {
    await ensureLoaded();
    if (_items.isEmpty) return null;
    final cutoff = DateTime.now().toUtc().subtract(maxAge);
    Map<String, dynamic>? latest;
    while (_items.isNotEmpty) {
      final candidate = _items.removeLast();
      final tsRaw = candidate['device_ts']?.toString();
      final dt = tsRaw == null ? null : DateTime.tryParse(tsRaw);
      if (dt != null && !dt.isBefore(cutoff)) {
        latest = Map<String, dynamic>.from(candidate);
        break;
      }
    }
    // Discard older buffered breadcrumbs after capturing the latest fresh fix.
    _items.clear();
    await _persist();
    return latest;
  }

  Future<void> clear() async {
    await ensureLoaded();
    _items.clear();
    await _persist();
  }

  Future<void> _persist() async {
    await _prefs?.setString(_bufferKey, jsonEncode(_items));
  }
}
