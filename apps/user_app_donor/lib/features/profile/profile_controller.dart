// S8 — Profile identity: GET /v1/auth/me (read) + PATCH /v1/auth/me (edit).
//
// States.md coverage: initial, loading (skeleton), loaded, error (message +
// retry), guest/empty (log-in CTA), submitting (save spinner), validation
// error (inline), success (sheet pops + snackbar), unauthorized (session
// copy; the transport's 401/403 hook wipes the local session).
//
// Wallet / ledger / payments / returns belong to S7. This slice never fetches
// money data — ProfileScreen only exposes navigation callbacks for them.

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';
import '../auth/auth_controller.dart'
    show isValidUserEmail, normalizeIndianPhone;

/// Copy shared by the controller and the edit sheet (English v1, per ADR-120).
const String kProfileOfflineError = 'No internet — please try again.';
const String kProfileServerError =
    'Server is having trouble — please try again.';
const String kProfileSessionError = 'Session expired. Please log in again.';
const String kProfileLoadError = 'Could not load your profile.';
const String kProfileSaveError =
    'Could not save your profile. Please try again.';
const String kProfilePhoneError = 'Enter a valid 10-digit mobile number.';
const String kProfileEmailError = 'Enter a valid email address.';
const String kProfileNameError = 'Enter your name.';

/// Optional profile fields: empty email is allowed (the server clears it).
/// 034 removed the provider-only rule; any valid address is accepted.
String? validateProfilePhone(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return 'Mobile number is required.';
  return normalizeIndianPhone(value) == null ? kProfilePhoneError : null;
}

String? validateProfileEmail(String raw) {
  final value = raw.trim();
  if (value.isEmpty) return null;
  return isValidUserEmail(value) ? null : kProfileEmailError;
}

String? validateProfileName(String raw) {
  final value = raw.trim();
  return value.isEmpty || value.runes.length > 100 ? kProfileNameError : null;
}

enum ProfileStatus { initial, loading, loaded, error }

class ProfileController extends ChangeNotifier {
  // ignore: prefer_initializing_formals — public ctor name is the API seam.
  ProfileController({required ApiClient api}) : _api = api;

  final ApiClient _api;

  ProfileStatus _status = ProfileStatus.initial;
  Map<String, dynamic>? _user;
  String? _errorMessage;
  bool _saving = false;
  bool _disposed = false;

  /// User boundary: bumped by [reset]; async completions from a previous
  /// account are discarded.
  int _generation = 0;

  ProfileStatus get status => _status;
  Map<String, dynamic>? get user => _user;
  String? get errorMessage => _errorMessage;
  bool get saving => _saving;
  bool get requireDeliveryOtp => (_user?['require_delivery_otp'] as bool?) ?? true;

  /// GET /auth/me. Best-effort identity read — money data is S7's job.
  Future<void> load() async {
    if (_status == ProfileStatus.loading) return;
    _status = ProfileStatus.loading;
    _errorMessage = null;
    _notify();
    final gen = _generation;
    try {
      final res = await _api.me();
      if (gen != _generation) return; // reset mid-flight (logout/user switch)
      _user = (res['user'] as Map<String, dynamic>?) ?? res;
      _status = ProfileStatus.loaded;
    } on ApiException catch (e) {
      if (gen != _generation) return;
      _status = ProfileStatus.error;
      _errorMessage = _loadError(e);
    } catch (_) {
      if (gen != _generation) return;
      _status = ProfileStatus.error;
      _errorMessage = kProfileLoadError;
    }
    _notify();
  }

  /// User boundary: drops the cached identity so the next account never sees
  /// the previous user's name/phone.
  void reset() {
    _generation++;
    _user = null;
    _status = ProfileStatus.initial;
    _errorMessage = null;
    _saving = false;
    _notify();
  }

  /// POST /account/deletion-request (055). Throws ApiException on blockers
  /// (dues/jars/advance/open work) — the privacy sheet maps friendly copy.
  Future<Map<String, dynamic>> requestAccountDeletion() =>
      _api.requestAccountDeletion();

  /// PATCH /auth/me {name, phone, email}. Returns the server message on
  /// failure (passthrough: real validation copy beats a generic wall), null
  /// on success. The sheet owns the inline field validation.
  Future<String?> updateProfile({
    required String name,
    required String phone,
    required String email,
  }) async {
    if (_saving) return null;
    _saving = true;
    _notify();
    final gen = _generation;
    try {
      final digits = normalizeIndianPhone(phone);
      final res = await _api.patchMe({
        'name': name.trim(),
        'phone': digits == null ? phone.trim() : '+91$digits',
        'email': email.trim(),
      });
      if (gen != _generation) return null;
      _user = (res['user'] as Map<String, dynamic>?) ?? res;
      _status = ProfileStatus.loaded;
      _errorMessage = null;
      return null;
    } on ApiException catch (e) {
      if (e.code == 'NETWORK') return kProfileOfflineError;
      if (e.statusCode >= 500) return kProfileServerError;
      if (e.statusCode == 401 || e.statusCode == 403) {
        return kProfileSessionError;
      }
      return kProfileSaveError;
    } catch (_) {
      return kProfileSaveError;
    } finally {
      _saving = false;
      _notify();
    }
  }

  /// PATCH /auth/me {require_delivery_otp}. Returns error copy or null.
  Future<String?> setDeliveryOtpRequired(bool required) async {
    if (_saving) return null;
    _saving = true;
    _notify();
    final gen = _generation;
    try {
      final res = await _api.patchMe({'require_delivery_otp': required});
      if (gen != _generation) return null;
      _user = (res['user'] as Map<String, dynamic>?) ?? res;
      _status = ProfileStatus.loaded;
      _errorMessage = null;
      return null;
    } on ApiException catch (e) {
      if (e.code == 'NETWORK') return kProfileOfflineError;
      if (e.statusCode >= 500) return kProfileServerError;
      return kProfileSaveError;
    } catch (_) {
      return kProfileSaveError;
    } finally {
      _saving = false;
      _notify();
    }
  }

  String _loadError(ApiException e) {
    if (e.code == 'NETWORK') return kProfileOfflineError;
    if (e.statusCode >= 500) return kProfileServerError;
    if (e.statusCode == 401 || e.statusCode == 403) {
      return kProfileSessionError;
    }
    return kProfileLoadError;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
