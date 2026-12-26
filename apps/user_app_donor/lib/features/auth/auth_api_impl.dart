// User auth seams over the Workers API (034). Password register/login.
// Legacy phone-code sign-in was retired server-side (410) and has no
// client method here by design.

import '../../core/api_client.dart';
import 'auth_controller.dart';

/// Contract §4.1/§6.5 over [ApiClient].
class ApiBackedAuthApi implements AuthApi {
  ApiBackedAuthApi(this._api);

  final ApiClient _api;

  AuthSession _toSession(Map<String, dynamic> raw) {
    // Absolute 30-day cap backstop: the server always sends expires_at, but
    // a missing/invalid field must never strand the user as instantly-expired.
    final expiresAt =
        DateTime.tryParse((raw['expires_at'] ?? '').toString()) ??
        DateTime.now().add(const Duration(days: 30));
    return AuthSession(
      accessToken: (raw['access_token'] ?? '').toString(),
      refreshToken: (raw['refresh_token'] ?? '').toString(),
      expiresAt: expiresAt,
      role: (raw['role'] ?? 'user').toString(),
      mustChangePassword: raw['must_change_password'] == true,
    );
  }

  Future<String> requestAssistedReset(String phone) async {
    final raw = await _api.send(
      'POST',
      '/auth/assisted-reset-request',
      body: {'phone': phone},
      authed: false,
    );
    if (raw is Map && raw['message'] != null) {
      return raw['message'].toString();
    }
    return 'If an account matches this number, your reset request has been sent to support and your vendor.';
  }

  Future<void> changeOwnPassword(String newPassword) async {
    await _api.send(
      'POST',
      '/auth/change-password',
      body: {'new_password': newPassword},
      authed: true,
    );
  }

  Map<String, dynamic> _requireMap(dynamic raw, String label) {
    if (raw is Map<String, dynamic>) return raw;
    throw ApiException(
      code: 'UNKNOWN',
      message: 'Malformed $label response',
      statusCode: 0,
    );
  }

  @override
  Future<AuthSession> register({
    required String name,
    required String email,
    required String phone,
    required String password,
    required String deviceId,
    String? referrerPhone,
  }) async {
    final raw = await _api.send(
      'POST',
      '/auth/user/register',
      body: {
        'name': name,
        'email': email,
        'phone': phone,
        'password': password,
        if (referrerPhone != null && referrerPhone.trim().isNotEmpty)
          'referrer_phone': referrerPhone.trim(),
        'device': {'id': deviceId},
      },
      authed: false,
    );
    return _toSession(_requireMap(raw, 'register'));
  }

  @override
  Future<AuthSession> login({
    required String phone,
    required String password,
    required String deviceId,
  }) async {
    final raw = await _api.send(
      'POST',
      '/auth/user/login',
      body: {
        'phone': phone,
        'password': password,
        'device': {'id': deviceId},
      },
      authed: false,
    );
    return _toSession(_requireMap(raw, 'login'));
  }

  @override
  Future<void> logout(String accessToken) async {
    // The controller clears the local session first, so the live token getter
    // is already empty. Send the captured token explicitly for the revoke.
    await _api.send(
      'POST',
      '/auth/logout',
      body: null,
      authed: true,
      bearerToken: accessToken,
      notifyUnauthorized: false,
    );
  }

  @override
  Future<AuthSession> refresh({required String refreshToken}) async {
    final raw = await _api.refreshSession(refreshToken: refreshToken);
    final map = _requireMap(raw, 'refresh');
    final access = (map['access_token'] ?? '').toString();
    if (access.isEmpty) {
      throw ApiException(
        code: 'UNKNOWN',
        message: 'Malformed refresh response',
        statusCode: 0,
      );
    }
    final rotated = (map['refresh_token'] ?? '').toString();
    final expiresAt =
        DateTime.tryParse((map['expires_at'] ?? '').toString()) ??
        DateTime.now().add(const Duration(days: 30));
    return AuthSession(
      accessToken: access,
      refreshToken: rotated.isEmpty ? refreshToken : rotated,
      expiresAt: expiresAt,
      role: (map['role'] ?? 'user').toString(),
    );
  }
}
