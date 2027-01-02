import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:shodasha_core/shodasha_core.dart';

export 'package:shodasha_core/shodasha_core.dart'
    show ApiException, defaultApiMessage, friendlyErrorText;

const String kApiFallbackBases = String.fromEnvironment(
  'SHODASHA_API_FALLBACK_BASES',
  defaultValue:
      'https://water-gateway-2.adityathakur452007.workers.dev,'
      'https://water-gateway-3.adityathakur452007.workers.dev',
);

class ApiClient {
  ApiClient({
    this.baseUrl = const String.fromEnvironment(
      'SHODASHA_API_BASE',
      // ADR-292: HTTP via water-gateway only; WS via server ws_origin.
      defaultValue: 'https://water-gateway.adityathakur452007.workers.dev',
    ),
    List<String>? fallbackBaseUrls,
    http.Client? client,
    FlutterSecureStorage? storage,
    this.onUnauthorized,
  }) : _client = client ?? http.Client(),
       _storage = storage ?? const FlutterSecureStorage(),
       _bases = _buildBaseList(baseUrl, fallbackBaseUrls) {
    final okUrl =
        baseUrl.startsWith('https://') ||
        baseUrl.contains('localhost') ||
        baseUrl.contains('127.0.0.1') ||
        baseUrl.contains('10.0.2.2');
    if (kReleaseMode && !okUrl) {
      throw ArgumentError.value(
        baseUrl,
        'baseUrl',
        'ApiClient baseUrl must be https in release builds',
      );
    }
  }

  final String baseUrl;
  final List<String> _bases;
  int _activeBaseIdx = 0;
  String? _d1Bookmark;
  final http.Client _client;

  static List<String> _buildBaseList(
    String primary,
    List<String>? customFallbacks,
  ) {
    final out = <String>[primary];
    final uri = Uri.tryParse(primary);
    final host = (uri?.host ?? '').toLowerCase();
    final isLoopback =
        host == 'localhost' ||
        host == '127.0.0.1' ||
        host == '10.0.2.2' ||
        host == '::1';
    if (customFallbacks != null) {
      for (final f in customFallbacks) {
        if (f.isNotEmpty && !out.contains(f)) out.add(f);
      }
    } else if (!isLoopback && host.contains('water-gateway.')) {
      for (final item in kApiFallbackBases.split(',')) {
        final s = item.trim();
        if (s.isNotEmpty && !out.contains(s)) out.add(s);
      }
    }
    return out;
  }

  String get _activeBase => _bases[_activeBaseIdx];
  final FlutterSecureStorage _storage;
  VoidCallback? onUnauthorized;
  static const Duration _timeout = Duration(seconds: 12);

  String? _accessToken;
  String? _refreshToken;
  String _deviceId = 'rider-device-default';
  Map<String, dynamic>? _riderUser;
  Future<_RefreshOutcome>? _refreshInFlight;
  bool _unauthorizedFired = false;

  String? get accessToken => _accessToken;
  String? get refreshToken => _refreshToken;
  Map<String, dynamic>? get riderUser => _riderUser;
  bool get isAuthenticated => _accessToken != null && _accessToken!.isNotEmpty;

  static const _tokenKey = 'rider_access_token_v1';
  static const _refreshTokenKey = 'rider_refresh_token_v1';
  static const _userKey = 'rider_user_data_v1';
  static const _deviceIdKey = 'rider_device_id_v1';

  Future<void> init() async {
    var devId = await _storage.read(key: _deviceIdKey);
    var access = await _storage.read(key: _tokenKey);
    var refresh = await _storage.read(key: _refreshTokenKey);
    var userJson = await _storage.read(key: _userKey);

    // Seamless one-time migration from legacy plaintext SharedPreferences.
    try {
      final prefs = await SharedPreferences.getInstance();
      if (devId == null || devId.isEmpty) {
        final legacyDev = prefs.getString(_deviceIdKey);
        if (legacyDev != null && legacyDev.isNotEmpty) {
          devId = legacyDev;
          await _storage.write(key: _deviceIdKey, value: devId);
        }
      }
      if ((access == null || access.isEmpty) && prefs.containsKey(_tokenKey)) {
        access = prefs.getString(_tokenKey);
        refresh = prefs.getString(_refreshTokenKey);
        userJson = prefs.getString(_userKey);
        if (access != null) await _storage.write(key: _tokenKey, value: access);
        if (refresh != null) {
          await _storage.write(key: _refreshTokenKey, value: refresh);
        }
        if (userJson != null) {
          await _storage.write(key: _userKey, value: userJson);
        }
      }
      await prefs.remove(_deviceIdKey);
      await prefs.remove(_tokenKey);
      await prefs.remove(_refreshTokenKey);
      await prefs.remove(_userKey);
    } catch (_) {
      // Best-effort legacy cleanup; secure storage remains authoritative.
    }

    if (devId == null || devId.isEmpty) {
      final rng = Random.secure();
      final bytes = List<int>.generate(8, (_) => rng.nextInt(256));
      devId =
          'rider-${bytes.map((b) => b.toRadixString(16).padLeft(2, '0')).join()}';
      await _storage.write(key: _deviceIdKey, value: devId);
    }
    _deviceId = devId;
    _accessToken = access;
    _refreshToken = refresh;
    if (userJson != null) {
      try {
        _riderUser = jsonDecode(userJson) as Map<String, dynamic>;
      } catch (_) {
        _riderUser = null;
      }
    }
  }

  Future<Map<String, dynamic>> loginRider({
    required String phone,
    required String name,
    required String code,
    String? deviceId,
  }) async {
    final effectiveDeviceId = deviceId ?? _deviceId;
    final url = Uri.parse('$_activeBase/v1/auth/rider/login');
    late http.Response res;
    try {
      res = await _client
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'X-Device-Id': effectiveDeviceId,
            },
            body: jsonEncode({
              'phone': phone.trim(),
              'name': name.trim(),
              // Vendor-issued sign-in code; the phone number alone is not enough.
              'code': code.trim(),
              'device': {'id': effectiveDeviceId},
            }),
          )
          .timeout(_timeout);
    } on TimeoutException {
      throw ApiException(
        code: 'NETWORK',
        message: 'Request timed out. Check connection and try again.',
        statusCode: 0,
      );
    } catch (_) {
      throw ApiException(
        code: 'NETWORK',
        message: 'Network unavailable. Check connection and try again.',
        statusCode: 0,
      );
    }

    final data = _parseResponse(res);
    final prevAccess = _accessToken;
    final prevRefresh = _refreshToken;
    _accessToken = data['access_token'] as String?;
    _refreshToken = data['refresh_token'] as String?;
    _unauthorizedFired = false;

    try {
      // Fetch profile before persisting tokens so failed profile load rolls back cleanly.
      final meRes = await getRiderMe();
      _riderUser = meRes;
    } catch (_) {
      _accessToken = prevAccess;
      _refreshToken = prevRefresh;
      rethrow;
    }

    if (_accessToken != null) {
      await _storage.write(key: _tokenKey, value: _accessToken!);
    }
    if (_refreshToken != null) {
      await _storage.write(key: _refreshTokenKey, value: _refreshToken!);
    }
    if (_riderUser != null) {
      await _storage.write(key: _userKey, value: jsonEncode(_riderUser));
    }

    return data;
  }

  Future<void> adoptTokens({required String accessToken, String? refreshToken}) async {
    _accessToken = accessToken;
    if (refreshToken != null && refreshToken.isNotEmpty) {
      _refreshToken = refreshToken;
    }
    _unauthorizedFired = false;
  }

  Future<bool> refreshSession() async =>
      (await _refreshSessionOutcome()) == _RefreshOutcome.refreshed;

  Future<_RefreshOutcome> _refreshSessionOutcome() {
    final inflight = _refreshInFlight;
    if (inflight != null) return inflight;
    final fut = _doRefreshSession();
    _refreshInFlight = fut;
    fut.whenComplete(() {
      if (identical(_refreshInFlight, fut)) _refreshInFlight = null;
    });
    return fut;
  }

  Future<_RefreshOutcome> _doRefreshSession() async {
    // Re-read secure storage first: the background tracking isolate may have
    // already rotated this single-use refresh token while the UI isolate slept.
    try {
      final diskAccess = await _storage.read(key: _tokenKey);
      final diskRefresh = await _storage.read(key: _refreshTokenKey);
      if (diskAccess != null &&
          diskAccess.isNotEmpty &&
          diskAccess != _accessToken) {
        _accessToken = diskAccess;
        if (diskRefresh != null && diskRefresh.isNotEmpty) {
          _refreshToken = diskRefresh;
        }
        return _RefreshOutcome.refreshed;
      }
      if (diskRefresh != null && diskRefresh.isNotEmpty) {
        _refreshToken = diskRefresh;
      }
    } catch (_) {
      // Fall back to in-memory refresh token in tests/unsupported platforms.
    }
    final ref = _refreshToken;
    if (ref == null || ref.isEmpty) return _RefreshOutcome.authRejected;
    try {
      final res = await _client
          .post(
            Uri.parse('$_activeBase/v1/auth/refresh'),
            headers: {
              'Content-Type': 'application/json',
              'X-Device-Id': _deviceId,
            },
            body: jsonEncode({
              'refresh_token': ref,
              'device': {'id': _deviceId},
            }),
          )
          .timeout(_timeout);
      if (res.statusCode >= 200 && res.statusCode < 300) {
        final decoded = decodeJsonResponseBody(
          res.bodyBytes,
          contentType: res.headers['content-type'],
        );
        final data = decoded is Map<String, dynamic>
            ? decoded
            : <String, dynamic>{};
        _accessToken = data['access_token'] as String?;
        final rotated = data['refresh_token'] as String?;
        if (rotated != null && rotated.isNotEmpty) {
          _refreshToken = rotated;
        }
        if (_accessToken != null) {
          await _storage.write(key: _tokenKey, value: _accessToken!);
        }
        if (_refreshToken != null) {
          await _storage.write(key: _refreshTokenKey, value: _refreshToken!);
        }
        return _RefreshOutcome.refreshed;
      }
      if (res.statusCode == 401 || res.statusCode == 403) {
        return _RefreshOutcome.authRejected;
      }
      return _RefreshOutcome.networkFailed;
    } catch (_) {
      return _RefreshOutcome.networkFailed;
    }
  }

  Future<Map<String, dynamic>> _sendAuthed(
    Future<http.Response> Function(Map<String, String> headers) request,
  ) async {
    late http.Response res;
    try {
      res = await request(_headers).timeout(_timeout);
      if (res.statusCode >= 502 && _bases.length > 1) {
        _activeBaseIdx = (_activeBaseIdx + 1) % _bases.length;
      }
    } on TimeoutException {
      if (_bases.length > 1) {
        _activeBaseIdx = (_activeBaseIdx + 1) % _bases.length;
      }
      throw ApiException(
        code: 'NETWORK',
        message: 'Request timed out. Check connection and try again.',
        statusCode: 0,
      );
    } catch (_) {
      if (_bases.length > 1) {
        _activeBaseIdx = (_activeBaseIdx + 1) % _bases.length;
      }
      throw ApiException(
        code: 'NETWORK',
        message: 'Network unavailable. Check connection and try again.',
        statusCode: 0,
      );
    }

    if (res.statusCode == 401) {
      final outcome = await _refreshSessionOutcome();
      if (outcome == _RefreshOutcome.refreshed) {
        try {
          res = await request(_headers).timeout(_timeout);
        } on TimeoutException {
          throw ApiException(
            code: 'NETWORK',
            message: 'Request timed out. Check connection and try again.',
            statusCode: 0,
          );
        } catch (_) {
          throw ApiException(
            code: 'NETWORK',
            message: 'Network unavailable. Check connection and try again.',
            statusCode: 0,
          );
        }
      } else if (outcome == _RefreshOutcome.networkFailed) {
        // Offline / server hiccup during refresh: preserve session instead of logging out mid-shift.
        throw ApiException(
          code: 'NETWORK',
          message: 'Connection lost. Reconnect and retry.',
          statusCode: 0,
        );
      }
    }

    if (res.statusCode == 401) {
      await logout();
      if (!_unauthorizedFired) {
        _unauthorizedFired = true;
        onUnauthorized?.call();
      }
    }
    return _parseResponse(res);
  }

  Future<Map<String, dynamic>> getRiderMe() async {
    final url = Uri.parse('$_activeBase/v1/rider/me');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  /// POST /account/deletion-request → schedules deletion in 20 days (055);
  /// a fresh login before purge_after cancels it server-side.
  Future<Map<String, dynamic>> requestAccountDeletion() async {
    final url = Uri.parse('$_activeBase/v1/account/deletion-request');
    return _sendAuthed((headers) => _client.post(url, headers: headers));
  }

  Future<Map<String, dynamic>> getDuty() async {
    final url = Uri.parse('$_activeBase/v1/rider/duty');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> setDuty(String status) async {
    final url = Uri.parse('$_activeBase/v1/rider/duty');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({'status': status}),
      ),
    );
  }

  Future<Map<String, dynamic>> getCashDeclarationPreview() async {
    final url = Uri.parse('$_activeBase/v1/rider/cash-declaration/preview');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> submitCashDeclaration({
    required int declaredPaise,
    String note = '',
    bool dutyOff = true,
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/cash-declaration');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'declared_paise': declaredPaise,
          'note': note.trim(),
          'duty_off': dutyOff,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> getRiderEarnings() async {
    final url = Uri.parse('$_activeBase/v1/rider/earnings');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> getTodayRoute() async {
    final url = Uri.parse('$_activeBase/v1/rider/routes/today');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> getTrackingPolicy() async {
    final url = Uri.parse('$_activeBase/v1/rider/tracking/policy');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> setTrackingSession(String action) async {
    final url = Uri.parse('$_activeBase/v1/rider/tracking/session');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({'action': action}),
      ),
    );
  }

  Future<Map<String, dynamic>> sendTrackingPing(
    Map<String, dynamic> event,
  ) async {
    final url = Uri.parse('$_activeBase/v1/rider/tracking/ping');
    return _sendAuthed(
      (headers) => _client.post(url, headers: headers, body: jsonEncode(event)),
    );
  }

  /// Road route plan for own pending stops (ADR-358): server validates stop
  /// ownership, may silently re-sequence (auto-optimize), and degrades to
  /// straight-line geometry in-band when routing is unavailable.
  Future<Map<String, dynamic>> getRoutePlan({
    required double originLat,
    required double originLng,
    required List<String> stopIds,
    String? lockedStopId,
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/tracking/route-plan');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'origin_lat': originLat,
          'origin_lng': originLng,
          'stop_ids': stopIds,
          'locked_stop_id': lockedStopId,
        }),
      ),
    );
  }

  /// Track-worker origin from the latest ws-ticket response (ADR-292).
  String? _wsOrigin;

  Future<String?> issueTrackingWsTicket() async {
    final url = Uri.parse('$_activeBase/v1/rider/tracking/ws-ticket');
    final res = await _sendAuthed(
      (headers) => _client.post(url, headers: headers),
    );
    final origin = res['ws_origin']?.toString();
    if (origin != null && origin.isNotEmpty) _wsOrigin = origin;
    return res['ticket']?.toString();
  }

  Uri wsTrackingUri({String? ticket}) {
    final origin = _wsOrigin;
    final base = Uri.parse(
      (origin != null && origin.isNotEmpty) ? origin : baseUrl,
    );
    final scheme = base.scheme == 'https' ? 'wss' : 'ws';
    final cleanPath = base.path.endsWith('/')
        ? base.path.substring(0, base.path.length - 1)
        : base.path;
    final prefix = (origin != null && origin.isNotEmpty)
        ? (cleanPath.isEmpty ? '/v1' : cleanPath)
        : '$cleanPath/v1';
    return base.replace(
      scheme: scheme,
      path: '$prefix/rider/tracking/ws',
      queryParameters: (ticket != null && ticket.isNotEmpty)
          ? {'ticket': ticket}
          : null,
    );
  }

  Future<Map<String, dynamic>> completeDelivery({
    required String stopId,
    required String deliveryOtp,
    int emptiesCount = 0,
    int cash = 0,
    bool unpaidToday = false,
    int? fullsGiven,
    int damagedEmpties = 0,
    int capsMissing = 0,
    String? emptyCondition,
    bool? sealOk,
    String? idempotencyKey,
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/stops/$stopId/complete');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: {
          ...headers,
          if (idempotencyKey != null && idempotencyKey.isNotEmpty)
            'Idempotency-Key': idempotencyKey,
        },
        body: jsonEncode({
          'delivery_otp': deliveryOtp.trim(),
          'empties_count': emptiesCount,
          'cash': cash,
          if (unpaidToday) 'unpaid_today': true,
          'fulls_given': ?fullsGiven,
          'damaged_empties': damagedEmpties,
          'caps_missing': capsMissing,
          if (emptyCondition != null && emptyCondition.isNotEmpty)
            'empty_condition': emptyCondition,
          'seal_ok': ?sealOk,
          if (idempotencyKey != null && idempotencyKey.isNotEmpty)
            'idempotency_key': idempotencyKey,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> syncBatch(
    List<Map<String, dynamic>> items,
  ) async {
    final url = Uri.parse('$_activeBase/v1/rider/sync');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({'items': items}),
      ),
    );
  }

  Future<Map<String, dynamic>> recordPaymentDays({
    required String customerId,
    int daysPaid = 0,
    int cashPaise = 0,
    bool settleDues = true,
  }) async {
    final url = Uri.parse(
      '$_activeBase/v1/rider/customers/$customerId/payment-days',
    );
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'days_paid': daysPaid,
          'cash_paise': cashPaise,
          'settle_dues': settleDues,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> failDelivery({
    required String stopId,
    required String reasonCode,
    String note = '',
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/stops/$stopId/fail');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({'reason_code': reasonCode, 'note': note}),
      ),
    );
  }

  Future<Map<String, dynamic>> cancelDelivery({
    required String stopId,
    String? cancelOtp,
    String reason = 'CUSTOMER_UNREACHABLE',
    String note = '',
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/stops/$stopId/cancel');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          if (cancelOtp != null && cancelOtp.trim().isNotEmpty)
            'cancel_otp': cancelOtp.trim(),
          'reason': reason.trim(),
          if (note.trim().isNotEmpty) 'note': note.trim(),
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> getCustomerHistory(
    String customerId, {
    int limit = 30,
  }) async {
    final url = Uri.parse(
      '$_activeBase/v1/rider/customers/$customerId/history?limit=$limit',
    );
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> updateStopPin({
    required String stopId,
    required double lat,
    required double lng,
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/stops/$stopId/pin');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({'lat': lat, 'lng': lng}),
      ),
    );
  }

  Future<Map<String, dynamic>> getVendorCustomers() async {
    final url = Uri.parse('$_activeBase/v1/rider/customers');
    return _sendAuthed((headers) => _client.get(url, headers: headers));
  }

  Future<Map<String, dynamic>> recordCounterSale({
    String saleKind = 'extra_jars',
    String? customerId,
    String customerLabel = '',
    String sku = 'container_20l',
    required int qty,
    int emptiesReturned = 0,
    int? unitPaise,
    String paymentMode = 'cash',
    int? collectedPaise,
    String note = '',
    String? idempotencyKey,
  }) async {
    final url = Uri.parse('$_activeBase/v1/rider/counter-sale');
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'sale_kind': saleKind,
          if (customerId != null && customerId.isNotEmpty)
            'customer_id': customerId,
          'customer_label': customerLabel,
          'sku': sku,
          'qty': qty,
          'empties_returned': emptiesReturned,
          'unit_paise': ?unitPaise,
          'payment_mode': paymentMode,
          'collected_paise': ?collectedPaise,
          'note': note,
          'idempotency_key': ?idempotencyKey,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> createQuickOrder({
    required String customerId,
    String sku = 'container_20l',
    int qty = 1,
    int emptiesReturned = 0,
    String? idempotencyKey,
  }) async {
    final url = Uri.parse(
      '$_activeBase/v1/rider/customers/$customerId/quick-order',
    );
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: headers,
        body: jsonEncode({
          'sku': sku,
          'qty': qty,
          'empties_returned': emptiesReturned,
          'idempotency_key': ?idempotencyKey,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> collectCustomerEmpties({
    required String customerId,
    required int emptiesCollected,
    int damagedEmpties = 0,
    int capsMissing = 0,
    String? emptyCondition,
    String note = '',
    String? idempotencyKey,
  }) async {
    final url = Uri.parse(
      '$_activeBase/v1/rider/customers/$customerId/collect-empties',
    );
    return _sendAuthed(
      (headers) => _client.post(
        url,
        headers: {
          ...headers,
          if (idempotencyKey != null && idempotencyKey.isNotEmpty)
            'Idempotency-Key': idempotencyKey,
        },
        body: jsonEncode({
          'empties_collected': emptiesCollected,
          'damaged_empties': damagedEmpties,
          'caps_missing': capsMissing,
          if (emptyCondition != null && emptyCondition.isNotEmpty)
            'empty_condition': emptyCondition,
          if (note.trim().isNotEmpty) 'note': note.trim(),
          'idempotency_key': ?idempotencyKey,
        }),
      ),
    );
  }

  Future<Map<String, dynamic>> getRiderMoneyPos({String? date}) async {
    final uri = Uri.parse('$_activeBase/v1/rider/money').replace(
      queryParameters: date != null && date.isNotEmpty ? {'date': date} : null,
    );
    return _sendAuthed((headers) => _client.get(uri, headers: headers));
  }

  Future<Map<String, dynamic>> collectDuesCash({
    required String customerId,
    required int amountPaise,
    String? requestId,
    String? verificationCode,
    String? note,
    required String idempotencyKey,
  }) async {
    final uri = Uri.parse('$_activeBase/v1/rider/money/collect');
    return _sendAuthed(
      (headers) => _client.post(
        uri,
        headers: {...headers, 'Idempotency-Key': idempotencyKey},
        body: jsonEncode({
          'customer_id': customerId,
          'amount_paise': amountPaise,
          if (requestId != null && requestId.isNotEmpty)
            'request_id': requestId,
          if (verificationCode != null && verificationCode.isNotEmpty)
            'verification_code': verificationCode,
          if (note != null && note.trim().isNotEmpty) 'note': note.trim(),
          'idempotency_key': idempotencyKey,
        }),
      ),
    );
  }

  Future<void> logout() async {
    _accessToken = null;
    _refreshToken = null;
    _riderUser = null;
    _d1Bookmark = null;
    await Future.wait([
      _storage.delete(key: _tokenKey).catchError((_) {}),
      _storage.delete(key: _refreshTokenKey).catchError((_) {}),
      _storage.delete(key: _userKey).catchError((_) {}),
    ]);
  }

  Map<String, String> get _headers => {
    'Content-Type': 'application/json',
    'X-Device-Id': _deviceId,
    if (_accessToken != null) 'Authorization': 'Bearer $_accessToken',
    if (_d1Bookmark != null && _d1Bookmark!.isNotEmpty)
      'X-D1-Bookmark': _d1Bookmark!,
  };

  Map<String, dynamic> _parseResponse(http.Response res) {
    final nextBm = res.headers['x-d1-bookmark'];
    if (nextBm != null && nextBm.isNotEmpty) {
      _d1Bookmark = nextBm;
    }
    if (res.statusCode >= 200 && res.statusCode < 300) {
      final decoded = decodeJsonResponseBody(
        res.bodyBytes,
        contentType: res.headers['content-type'],
      );
      if (decoded == null) return {};
      if (decoded is Map<String, dynamic>) return decoded;
      return <String, dynamic>{'data': decoded};
    }

    String message = defaultApiMessage(res.statusCode);
    String code = 'HTTP_${res.statusCode}';
    try {
      final err = jsonDecode(res.body);
      if (err is Map) {
        if (err['error'] is Map && err['error']['message'] != null) {
          code = (err['error']['code'] ?? code).toString();
          final serverMsg = err['error']['message'].toString();
          if (serverMsg.isNotEmpty &&
              res.statusCode != 401 &&
              res.statusCode < 500) {
            message = serverMsg;
          }
        } else if (err['detail'] != null && res.statusCode < 500) {
          message = err['detail'].toString();
        }
      }
    } catch (_) {}
    // No global 404 remap: the pod handover catch maps 404 to the OTP
    // message only for delivery completion, not every endpoint.

    int? retryAfter;
    final ra = res.headers['retry-after'];
    if (ra != null) {
      retryAfter = int.tryParse(ra.trim());
    }
    throw ApiException(
      code: code,
      message: message,
      statusCode: res.statusCode,
      retryAfterSeconds: retryAfter,
    );
  }

  Future<Map<String, dynamic>> fetchAppConfig() async {
    final uri = Uri.parse('$baseUrl/app-config?app=rider');
    final res = await _client.get(uri).timeout(_timeout);
    return _parseResponse(res);
  }

  Future<Map<String, dynamic>> fetchNotifications({String? since, int limit = 50}) async {
    final q = (since != null && since.isNotEmpty)
        ? '/notifications?limit=$limit&since=${Uri.encodeQueryComponent(since)}'
        : '/notifications?limit=$limit';
    return _sendAuthed((h) => _client.get(Uri.parse('$baseUrl$q'), headers: h));
  }

  Future<void> markNotificationsRead({List<String>? ids, bool all = false}) async {
    await _sendAuthed(
      (h) => _client.post(
        Uri.parse('$baseUrl/notifications/read'),
        headers: h,
        body: jsonEncode({'ids': ids ?? const <String>[], 'all': all}),
      ),
    );
  }
}

enum _RefreshOutcome { refreshed, authRejected, networkFailed }
