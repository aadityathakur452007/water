import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:uuid/uuid.dart';

/// Persistence boundary for auth session tokens.
abstract class SessionStore {
  Future<void> saveSession({
    required String accessToken,
    required String refreshToken,
    required String expiresAtIso,
    required String role,
  });

  Future<String?> readAccessToken();
  Future<String?> readRefreshToken();
  Future<String?> readExpiryIso();
  Future<String?> readRole();
  Future<void> clear();

  Future<void> saveStartedAtIso(String iso) async {}
  Future<String?> readStartedAtIso() async => null;
}

/// Secure-storage implementation of [SessionStore].
class SecureSessionStore implements SessionStore {
  SecureSessionStore({FlutterSecureStorage? storage, this.prefix = 'shodasha'})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  final String prefix;

  String get _kAccess => '$prefix.access';
  String get _kRefresh => '$prefix.refresh';
  String get _kExpiry => '$prefix.expiry';
  String get _kRole => '$prefix.role';
  String get _kStartedAt => '$prefix.started_at';

  @override
  Future<void> saveSession({
    required String accessToken,
    required String refreshToken,
    required String expiresAtIso,
    required String role,
  }) async {
    await _storage.write(key: _kAccess, value: accessToken);
    await _storage.write(key: _kRefresh, value: refreshToken);
    await _storage.write(key: _kExpiry, value: expiresAtIso);
    await _storage.write(key: _kRole, value: role);
  }

  @override
  Future<String?> readAccessToken() => _storage.read(key: _kAccess);

  @override
  Future<String?> readRefreshToken() => _storage.read(key: _kRefresh);

  @override
  Future<String?> readExpiryIso() => _storage.read(key: _kExpiry);

  @override
  Future<String?> readRole() => _storage.read(key: _kRole);

  @override
  Future<void> saveStartedAtIso(String iso) =>
      _storage.write(key: _kStartedAt, value: iso);

  @override
  Future<String?> readStartedAtIso() => _storage.read(key: _kStartedAt);

  @override
  Future<void> clear() async {
    await _storage.delete(key: _kAccess);
    await _storage.delete(key: _kRefresh);
    await _storage.delete(key: _kExpiry);
    await _storage.delete(key: _kRole);
    await _storage.delete(key: _kStartedAt);
  }
}

/// Stable per-install device id (`X-Device-Id`).
Future<String> loadOrCreateDeviceId({
  FlutterSecureStorage? storage,
  String key = 'shodasha.device_id',
}) async {
  final store = storage ?? const FlutterSecureStorage();
  final existing = await store.read(key: key);
  if (existing != null && existing.isNotEmpty) return existing;
  final id = const Uuid().v4();
  await store.write(key: key, value: id);
  return id;
}

/// Generates a unique UUIDv4 idempotency key for mutations.
String newIdempotencyKey() => const Uuid().v4();
