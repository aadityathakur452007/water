import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Persists non-secret, in-progress form drafts in [SharedPreferences] so
/// half-typed values survive app background/kill and reopen.
///
/// Keys matching passwords, OTPs, PINs, or verification codes are stripped
/// defensively before serialization.
abstract final class FormDraftStore {
  static const String _prefix = 'shodasha.draft.v1.';

  static bool _isBlockedField(String key) {
    final lower = key.toLowerCase();
    return lower.contains('password') ||
        lower.contains('passwd') ||
        lower.contains('otp') ||
        lower.contains('secret') ||
        lower.contains('token') ||
        lower == 'code' ||
        lower.endsWith('_code') ||
        lower == 'pin';
  }

  static Future<Map<String, dynamic>?> read(String draftId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString('$_prefix$draftId');
      if (raw == null || raw.isEmpty) return null;
      final decoded = jsonDecode(raw);
      if (decoded is! Map) return null;
      return Map<String, dynamic>.from(decoded);
    } catch (_) {
      return null;
    }
  }

  static Future<void> write(String draftId, Map<String, dynamic> values) async {
    try {
      final sanitized = <String, dynamic>{};
      for (final entry in values.entries) {
        if (_isBlockedField(entry.key)) continue;
        final val = entry.value;
        if (val != null) {
          sanitized[entry.key] = val;
        }
      }
      final prefs = await SharedPreferences.getInstance();
      if (sanitized.isEmpty) {
        await prefs.remove('$_prefix$draftId');
        return;
      }
      await prefs.setString('$_prefix$draftId', jsonEncode(sanitized));
    } catch (_) {
      // Best-effort draft save; never crash caller UI.
    }
  }

  static Future<void> clear(String draftId) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('$_prefix$draftId');
    } catch (_) {}
  }
}

/// Lightweight debouncer for typing-driven [FormDraftStore.write] calls.
class DraftDebouncer {
  DraftDebouncer({this.delay = const Duration(milliseconds: 220)});

  final Duration delay;
  Timer? _timer;

  void schedule(VoidCallback action) {
    _timer?.cancel();
    _timer = Timer(delay, action);
  }

  void dispose() {
    _timer?.cancel();
    _timer = null;
  }
}
