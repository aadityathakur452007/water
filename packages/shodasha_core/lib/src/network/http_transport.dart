import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'api_exception.dart';

/// Shared HTTP transport for Shodasha API clients:
/// - 12s request timeout
/// - Bearer token + X-Device-Id + Idempotency-Key headers
/// - Single-flight token refresh on 401/403
/// - Unified Workers API error envelope parsing
class HttpTransport {
  HttpTransport({
    http.Client? client,
    required this.baseUrl,
    this.accessToken,
    this.accessTokenGetter,
    this.deviceId = 'unknown-device',
    this.onUnauthorized,
    this.tryRefresh,
    this.timeout = const Duration(seconds: 12),
  }) : _http = client ?? http.Client() {
    final okUrl = baseUrl.startsWith('https://') ||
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
    assert(
      okUrl,
      'ApiClient baseUrl must be https (or loopback for dev): $baseUrl',
    );
  }

  final http.Client _http;
  final String baseUrl;
  String? accessToken;
  String? Function()? accessTokenGetter;
  String deviceId;
  VoidCallback? onUnauthorized;
  Future<bool> Function()? tryRefresh;
  final Duration timeout;

  Future<bool>? _refreshInFlight;

  String? get effectiveToken {
    final fromGetter = accessTokenGetter?.call();
    return (fromGetter != null && fromGetter.isNotEmpty)
        ? fromGetter
        : accessToken;
  }

  Future<bool> runSingleFlightRefresh() {
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    final fn = tryRefresh;
    if (fn == null) return Future.value(false);
    final future = fn().whenComplete(() {
      _refreshInFlight = null;
    });
    _refreshInFlight = future;
    return future;
  }

  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool auth = true,
    String? idempotencyKey,
    bool retriedAfterRefresh = false,
  }) async {
    final uri = _buildUri(path, query);
    final headers = <String, String>{
      'Accept': 'application/json',
      'X-Device-Id': deviceId,
    };
    if (body != null) {
      headers['Content-Type'] = 'application/json';
    }
    if (idempotencyKey != null && idempotencyKey.isNotEmpty) {
      headers['Idempotency-Key'] = idempotencyKey;
    }
    if (auth) {
      final token = effectiveToken;
      if (token != null && token.isNotEmpty) {
        headers['Authorization'] = 'Bearer $token';
      }
    }

    late http.Response res;
    try {
      final encoded = body == null ? null : jsonEncode(body);
      final reqFuture = switch (method.toUpperCase()) {
        'GET' => _http.get(uri, headers: headers),
        'POST' => _http.post(uri, headers: headers, body: encoded),
        'PATCH' => _http.patch(uri, headers: headers, body: encoded),
        'PUT' => _http.put(uri, headers: headers, body: encoded),
        'DELETE' => _http.delete(uri, headers: headers, body: encoded),
        _ => throw ArgumentError('Unsupported HTTP method: $method'),
      };
      res = await reqFuture.timeout(timeout);
    } on TimeoutException catch (e) {
      throw ApiException(
        code: 'NETWORK',
        message: 'Request timed out: $e',
        statusCode: 0,
      );
    } catch (e) {
      throw ApiException(
        code: 'NETWORK',
        message: 'Network error: $e',
        statusCode: 0,
      );
    }

    if (auth && !retriedAfterRefresh && res.statusCode == 401) {
      final refreshed = await runSingleFlightRefresh();
      if (refreshed) {
        return send(
          method,
          path,
          body: body,
          query: query,
          auth: auth,
          idempotencyKey: idempotencyKey,
          retriedAfterRefresh: true,
        );
      }
      accessToken = null;
      onUnauthorized?.call();
    }

    if (res.statusCode >= 200 && res.statusCode < 300) {
      if (res.body.isEmpty) return <String, dynamic>{};
      return jsonDecode(res.body);
    }

    throw parseError(res);
  }

  Uri _buildUri(String path, Map<String, String>? query) {
    final normalizedBase =
        baseUrl.endsWith('/') ? baseUrl.substring(0, baseUrl.length - 1) : baseUrl;
    final normalizedPath = path.startsWith('/') ? path : '/$path';
    final uri = Uri.parse('$normalizedBase$normalizedPath');
    if (query == null || query.isEmpty) return uri;
    return uri.replace(queryParameters: query);
  }

  static ApiException parseError(http.Response res) {
    final retryAfter = int.tryParse(res.headers['retry-after'] ?? '');
    try {
      final decoded = jsonDecode(res.body);
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          return ApiException(
            code: (err['code'] as String?) ?? 'HTTP_${res.statusCode}',
            message: (err['message'] as String?) ?? 'Request failed',
            statusCode: res.statusCode,
            retryAfterSeconds: retryAfter,
            details: err['details'] is Map<String, dynamic>
                ? err['details'] as Map<String, dynamic>
                : null,
          );
        }
        final detail = decoded['detail'];
        if (detail is String && detail.isNotEmpty) {
          return ApiException(
            code: 'HTTP_${res.statusCode}',
            message: detail,
            statusCode: res.statusCode,
            retryAfterSeconds: retryAfter,
          );
        }
      }
    } catch (_) {
      // Non-JSON error body; fall through to generic status message.
    }
    return ApiException(
      code: 'HTTP_${res.statusCode}',
      message: 'Request failed (${res.statusCode})',
      statusCode: res.statusCode,
      retryAfterSeconds: retryAfter,
    );
  }
}
