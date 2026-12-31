import 'dart:convert';

/// Thrown for every non-2xx or network failure from the Workers API.
class ApiException implements Exception {
  ApiException({
    required this.code,
    required this.message,
    required this.statusCode,
    this.retryAfterSeconds,
    this.details,
  });

  final String code;
  final String message;
  final int statusCode;
  final int? retryAfterSeconds;
  final Map<String, dynamic>? details;

  /// True only for socket/timeout failures. 5xx is a server problem, not offline.
  bool get isOffline => code == 'NETWORK';

  bool get isServerError => statusCode >= 500;

  bool get isNetwork => isOffline || isServerError;

  @override
  String toString() => 'ApiException($code, $statusCode, $message)';
}

/// Default human message for an HTTP status when the server sent no usable
/// message. Never contains the numeric code.
String defaultApiMessage(int statusCode) {
  if (statusCode == 401 || statusCode == 403) {
    return 'Session expired. Sign in again.';
  }
  if (statusCode == 404) return 'Not found. Refresh and try again.';
  if (statusCode == 409) return 'Already saved. Refresh and try again.';
  if (statusCode == 429) {
    return 'Too many tries. Wait a moment and try again.';
  }
  if (statusCode == 400 || statusCode == 422) {
    return 'Check the details and try again.';
  }
  if (statusCode >= 500) return 'Server problem. Try again in a minute.';
  return 'Something went wrong. Try again.';
}

/// Plain-words message for any thrown error, safe to show in UI.
/// ApiException text is mapped by status/code (server sentences for
/// 400/403/404/409/422 are kept — the backend writes them for people;
/// 401 always reads as session expired, 5xx never leak server text);
/// anything else falls back to [fallback]. Never returns codes or
/// `toString()` dumps.
String friendlyErrorText(
  Object e, {
  String fallback = 'Something went wrong. Try again.',
}) {
  if (e is ApiException) {
    if (e.isOffline) {
      return 'No network. Check your connection and try again.';
    }
    if (e.statusCode == 429) {
      final wait = e.retryAfterSeconds;
      return (wait != null && wait > 0)
          ? 'Too many tries. Wait $wait seconds and try again.'
          : 'Too many tries. Wait a moment and try again.';
    }
    if (e.statusCode == 401) {
      return defaultApiMessage(e.statusCode);
    }
    // 400/403/404/409/422: backend writes these sentences for people
    // (e.g. "This rider belongs to another vendor."). Keep them.
    if (e.statusCode == 400 ||
        e.statusCode == 403 ||
        e.statusCode == 404 ||
        e.statusCode == 409 ||
        e.statusCode == 422) {
      final m = e.message.trim();
      return m.isNotEmpty ? m : defaultApiMessage(e.statusCode);
    }
    if (e.statusCode >= 500) {
      return defaultApiMessage(e.statusCode);
    }
    return fallback;
  }
  return fallback;
}

/// Decodes a 2xx HTTP body as JSON and maps captive-portal HTML or truncated
/// proxy payloads into an offline [ApiException] instead of throwing an
/// uncaught [FormatException].
dynamic decodeJsonResponseBody(List<int> bodyBytes, {String? contentType}) {
  if (bodyBytes.isEmpty) return null;
  final raw = utf8.decode(bodyBytes, allowMalformed: true);
  if (raw.trim().isEmpty) return null;
  final ct = (contentType ?? '').toLowerCase();
  if (ct.contains('text/html')) {
    throw ApiException(
      code: 'NETWORK',
      message:
          'Network blocked by Wi-Fi login or proxy. Switch to mobile data and try again.',
      statusCode: 0,
    );
  }
  try {
    return jsonDecode(raw);
  } on FormatException {
    throw ApiException(
      code: 'NETWORK',
      message:
          'Network blocked by Wi-Fi login or proxy. Switch to mobile data and try again.',
      statusCode: 0,
    );
  }
}
