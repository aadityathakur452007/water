// ignore_for_file: prefer_initializing_formals

import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

/// Bounded FIFO ring buffer (max 100 GPS fixes) stored locally so offline
/// disconnects never lose the rider's latest valid location and never flood
/// D1/Workers with stale breadcrumbs on reconnect.
class LocationPingBuffer {
  LocationPingBuffer({SharedPreferences? prefs}) : _prefs = prefs;

  static const int maxEntries = 100;
  static const String _bufferKey = 'rider_tracking_buffer_v1';
  static const String _seqKey = 'rider_tracking_seq_v1';

  SharedPreferences? _prefs;
  final List<Map<String, dynamic>> _items = [];
  int _seq = 0;
  bool _loaded = false;

  int get length => _items.length;
  int get currentSeq => _seq;

  Future<void> ensureLoaded() async {
    if (_loaded) return;
    _prefs ??= await SharedPreferences.getInstance();
    _seq = _prefs!.getInt(_seqKey) ?? 0;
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
  /// (> 5 minutes) to prevent thundering-herd backfill storms.
  Future<Map<String, dynamic>?> takeLatestAndPrune({
    Duration maxAge = const Duration(minutes: 5),
  }) async {
    await ensureLoaded();
    if (_items.isEmpty) return null;
    final latest = Map<String, dynamic>.from(_items.removeLast());
    final cutoff = DateTime.now().toUtc().subtract(maxAge);
    _items.removeWhere((e) {
      final tsRaw = e['device_ts']?.toString();
      if (tsRaw == null) return true;
      final dt = DateTime.tryParse(tsRaw);
      return dt == null || dt.isBefore(cutoff);
    });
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
