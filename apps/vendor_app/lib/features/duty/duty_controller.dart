// Duty state: on/off + capacity meter + custody meter.

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';

enum DutyState { loading, off, on, error }

class DutyController extends ChangeNotifier {
  DutyController({required ApiClient api}) : _api = api;

  final ApiClient _api;

  DutyState _state = DutyState.loading;
  String? _error;
  bool _updating = false;
  bool _onDuty = false;
  String? _since;
  int _stopsToday = 0;
  int _maxStops = 25;
  int _jarsAllocated = 0;
  int _maxJars = 250;
  int _cashInHand = 0;

  DutyState get state => _state;
  String? get error => _error;
  bool get updating => _updating;
  bool get onDuty => _onDuty;
  String? get since => _since;
  int get stopsToday => _stopsToday;
  int get maxStops => _maxStops;
  int get jarsAllocated => _jarsAllocated;
  int get maxJars => _maxJars;
  int get cashInHand => _cashInHand;

  /// Phase 5 §5.3: stops returned to the pool by the last duty-off
  /// (server `repooled` count). Shown once, cleared on next load.
  int _lastRepooled = 0;
  int get lastRepooled => _lastRepooled;

  Future<void> load() async {
    _state = DutyState.loading;
    _error = null;
    _lastRepooled = 0;
    notifyListeners();
    try {
      // Phase 5 §5.3: duty truth comes from the server profile — a loaded
      // route no longer implies duty (off-duty vendors keep stale routes).
      final profile = await _api.vendorProfile();
      _onDuty = (profile['on_duty'] as bool?) ?? false;
      final serverMaxStops = (profile['max_stops_per_shift'] as num?)?.toInt();
      if (serverMaxStops != null && serverMaxStops > 0) {
        _maxStops = serverMaxStops;
      }
      final serverMaxJars = (profile['max_jars_per_shift'] as num?)?.toInt();
      if (serverMaxJars != null && serverMaxJars > 0) {
        _maxJars = serverMaxJars == 60 ? 250 : serverMaxJars;
      }
      try {
        final route = await _api.todayRoute();
        _applyRoute(route);
      } on ApiException catch (e) {
        if (e.statusCode == 404) {
          _stopsToday = 0;
          _jarsAllocated = 0;
        } else {
          rethrow;
        }
      }
      try {
        final earnings = await _api.earnings();
        _cashInHand = (earnings['in_hand'] as num?)?.toInt() ?? _cashInHand;
      } catch (_) {
        // Non-fatal; keep prior custody total if earnings fails.
      }
      _state = _onDuty ? DutyState.on : DutyState.off;
    } on ApiException catch (e) {
      _error = e.isNetwork
          ? 'Network unavailable — please try again'
          : 'Server unavailable — please try again';
      _state = DutyState.error;
    }
    notifyListeners();
  }

  void _applyRoute(Map<String, dynamic> route) {
    final stops = (route['stops'] as List?) ?? const [];
    _stopsToday = stops.length;
    final loading = route['loading'] as Map<String, dynamic>?;
    _jarsAllocated = (loading?['take_fulls'] as num?)?.toInt() ?? stops.length;
  }

  Future<bool> setDuty(bool on, {int? declaredPaise, String note = ''}) async {
    if (_updating) return false;
    _updating = true;
    _error = null;
    notifyListeners();
    try {
      final raw = await _api.setDuty(
        on,
        declaredPaise: declaredPaise,
        note: note,
      );
      _onDuty = (raw['duty_on'] as bool?) ?? on;
      _since = raw['since'] as String?;
      // Phase 2 response carries the repool count — surface it on the
      // off-state ("N stops returned to pool"), never silently.
      _lastRepooled = on ? 0 : (raw['repooled'] as num?)?.toInt() ?? 0;
      _state = _onDuty ? DutyState.on : DutyState.off;
      return true;
    } on ApiException catch (e) {
      _error = e.isNetwork
          ? 'Network unavailable — please try again'
          : 'Could not update duty status — please try again';
      return false;
    } finally {
      _updating = false;
      notifyListeners();
    }
  }
}
