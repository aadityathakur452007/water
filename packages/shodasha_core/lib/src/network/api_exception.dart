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
