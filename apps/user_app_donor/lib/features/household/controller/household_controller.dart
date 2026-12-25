import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../../core/api_client.dart';
import '../model/household_models.dart';
import '../repository/household_repository.dart';

String? _normalizeIndianPhone(String raw) {
  var digits = raw.replaceAll(RegExp(r'\D'), '');
  if (digits.startsWith('91') && digits.length == 12) {
    digits = digits.substring(2);
  } else if (digits.startsWith('0') && digits.length == 11) {
    digits = digits.substring(1);
  }
  if (RegExp(r'^[6-9]\d{9}$').hasMatch(digits)) return digits;
  return null;
}

enum HouseholdLoadStatus { initial, loading, loaded, error }

class HouseholdController extends ChangeNotifier {
  HouseholdController({required ApiClient api})
    : _repo = HouseholdRepository(api: api);

  final HouseholdRepository _repo;

  HouseholdLoadStatus _status = HouseholdLoadStatus.initial;
  HouseholdState _state = HouseholdState.defaultHead;
  bool _hasLoaded = false;
  bool _busy = false;
  bool _isOffline = false;
  String? _errorMessage;
  String? _mutationError;
  int _rateLimitRemainingS = 0;
  Timer? _rateTimer;
  int _generation = 0;
  bool _disposed = false;

  HouseholdLoadStatus get status => _status;
  HouseholdState get state => _state;
  bool get hasLoaded => _hasLoaded;
  bool get busy => _busy;
  bool get isOffline => _isOffline;
  String? get errorMessage => _errorMessage;
  String? get mutationError => _mutationError;

  int get rateLimitSecondsRemaining => _rateLimitRemainingS;

  /// Applies the `household` summary block returned inside `GET /v1/auth/me`
  /// so tab capability gates update immediately without a duplicate network call.
  void applySummaryFromMe(Map<String, dynamic>? raw) {
    if (raw == null) return;
    final parsed = HouseholdState.fromApi(raw);
    _state = HouseholdState(
      householdId: parsed.householdId ?? _state.householdId,
      role: parsed.role,
      entityUserId: parsed.entityUserId,
      headName: parsed.headName,
      headPhoneMasked: parsed.headPhoneMasked ?? _state.headPhoneMasked,
      maxTotalPhones: parsed.maxTotalPhones,
      activeCount: parsed.role == HouseholdRole.head && _hasLoaded
          ? _state.activeCount
          : parsed.activeCount,
      pendingCount: parsed.role == HouseholdRole.head && _hasLoaded
          ? _state.pendingCount
          : parsed.pendingCount,
      slotsUsed: parsed.role == HouseholdRole.head && _hasLoaded
          ? _state.slotsUsed
          : parsed.slotsUsed,
      slotsRemaining: parsed.role == HouseholdRole.head && _hasLoaded
          ? _state.slotsRemaining
          : parsed.slotsRemaining,
      members: parsed.role == HouseholdRole.head && _hasLoaded
          ? _state.members
          : parsed.members,
      pendingInvite: parsed.pendingInvite,
      permissions: parsed.permissions,
    );
    _notify();
  }

  Future<void> load({bool silent = false}) async {
    if (!silent) {
      _status = HouseholdLoadStatus.loading;
      _errorMessage = null;
      _notify();
    }
    final gen = _generation;
    try {
      final next = await _repo.fetchHousehold();
      if (gen != _generation) return;
      _state = next;
      _hasLoaded = true;
      _status = HouseholdLoadStatus.loaded;
      _isOffline = false;
      _errorMessage = null;
    } on ApiException catch (e) {
      if (gen != _generation) return;
      _isOffline = e.isOffline;
      _status = HouseholdLoadStatus.error;
      _errorMessage = friendlyErrorText(
        e,
        fallback: 'Could not load household members.',
      );
    } catch (_) {
      if (gen != _generation) return;
      _status = HouseholdLoadStatus.error;
      _errorMessage = 'Could not load household members.';
    }
    _notify();
  }

  void clearMutationError() {
    if (_mutationError == null) return;
    _mutationError = null;
    _notify();
  }

  Future<bool> appointMember({
    required String rawPhone,
    required HouseholdRole role,
  }) async {
    if (_busy) return false;
    final digits = _normalizeIndianPhone(rawPhone);
    if (digits == null) {
      _mutationError = 'Enter a valid 10-digit mobile number.';
      _notify();
      return false;
    }
    _busy = true;
    _mutationError = null;
    _notify();
    try {
      await _repo.createInvite(
        phone: '+91$digits',
        role: role == HouseholdRole.manager ? 'manager' : 'receiver',
      );
      await load(silent: true);
      return true;
    } on ApiException catch (e) {
      if (e.statusCode == 429) {
        final wait = (e.retryAfterSeconds ?? 60).clamp(1, 86400);
        _startRateLimit(wait);
      }
      _mutationError = friendlyErrorText(
        e,
        fallback: 'Could not send household invite.',
      );
      return false;
    } catch (_) {
      _mutationError = 'Could not send household invite.';
      return false;
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<String?> cancelInvite(String inviteId) =>
      _mutate(() => _repo.cancelInvite(inviteId), 'Could not cancel invite.');

  Future<String?> changeRole(String memberId, HouseholdRole role) => _mutate(
    () => _repo.changeMemberRole(
      memberId: memberId,
      role: role == HouseholdRole.manager ? 'manager' : 'receiver',
    ),
    'Could not update member role.',
  );

  Future<String?> removeMember(String memberId) =>
      _mutate(() => _repo.removeMember(memberId), 'Could not remove member.');

  Future<String?> leaveHousehold() =>
      _mutate(() => _repo.leaveHousehold(), 'Could not leave household.');

  Future<String?> acceptInvite(String inviteId) async {
    if (_busy) return null;
    _busy = true;
    _mutationError = null;
    _notify();
    try {
      _state = await _repo.acceptInvite(inviteId);
      _hasLoaded = true;
      _status = HouseholdLoadStatus.loaded;
      return null;
    } on ApiException catch (e) {
      return friendlyErrorText(e, fallback: 'Could not accept invite.');
    } catch (_) {
      return 'Could not accept invite.';
    } finally {
      _busy = false;
      _notify();
    }
  }

  Future<String?> declineInvite(String inviteId) =>
      _mutate(() => _repo.declineInvite(inviteId), 'Could not decline invite.');

  Future<String?> _mutate(
    Future<void> Function() action,
    String fallback,
  ) async {
    if (_busy) return null;
    _busy = true;
    _mutationError = null;
    _notify();
    try {
      await action();
      await load(silent: true);
      return null;
    } on ApiException catch (e) {
      return friendlyErrorText(e, fallback: fallback);
    } catch (_) {
      return fallback;
    } finally {
      _busy = false;
      _notify();
    }
  }

  void _startRateLimit(int seconds) {
    _rateTimer?.cancel();
    _rateLimitRemainingS = seconds;
    _rateTimer = Timer.periodic(const Duration(seconds: 1), (t) {
      if (_disposed) {
        t.cancel();
        return;
      }
      if (_rateLimitRemainingS > 0) {
        _rateLimitRemainingS--;
      }
      if (_rateLimitRemainingS <= 0) {
        _rateLimitRemainingS = 0;
        t.cancel();
      }
      _notify();
    });
  }

  void reset() {
    _generation++;
    _rateTimer?.cancel();
    _rateLimitRemainingS = 0;
    _status = HouseholdLoadStatus.initial;
    _state = HouseholdState.defaultHead;
    _hasLoaded = false;
    _busy = false;
    _isOffline = false;
    _errorMessage = null;
    _mutationError = null;
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _rateTimer?.cancel();
    super.dispose();
  }
}
