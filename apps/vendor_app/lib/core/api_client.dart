// Vendor API client — mirrors user_app ApiClient (send/headers/envelope),
// trimmed to the vendor surface (contract §4.7 + §4.1/§4.10). Money on the
// wire is integer paise; the server computes everything.

import 'dart:async';
import 'dart:convert';

import 'package:http/http.dart' as http;
import 'package:shodasha_core/shodasha_core.dart';

export 'package:shodasha_core/shodasha_core.dart'
    show ApiException, defaultApiMessage, friendlyErrorText;

const String kApiBaseUrl = String.fromEnvironment(
  'SHODASHA_API_BASE',
  // ADR-292: HTTP goes through water-gateway only (role-isolated workers
  // behind service bindings); WS upgrades connect to the track worker via
  // the server-issued ws_origin (bindings cannot forward WS upgrades).
  defaultValue: 'https://water-gateway.adityathakur452007.workers.dev/v1',
);

const String kApiFallbackBases = String.fromEnvironment(
  'SHODASHA_API_FALLBACK_BASES',
  defaultValue:
      'https://water-gateway-2.adityathakur452007.workers.dev/v1,'
      'https://water-gateway-3.adityathakur452007.workers.dev/v1',
);

const String kSupportPhone = ShodashaSupport.phone;

class ApiClient {
  ApiClient({
    http.Client? client,
    this.baseUrl = kApiBaseUrl,
    List<String>? fallbackBaseUrls,
    this.accessToken,
    this.accessTokenGetter,
    this.deviceId = 'unknown-device',
    this.onUnauthorized,
    this.tryRefresh,
  }) : _http = client ?? http.Client(),
       _bases = _buildBaseList(baseUrl, fallbackBaseUrls) {
    // Fail fast in debug on cleartext prod builds: the release pipeline
    // always passes an https SHODASHA_API_BASE. Localhost stays allowed.
    assert(
      baseUrl.startsWith('https://') ||
          baseUrl.contains('localhost') ||
          baseUrl.contains('127.0.0.1') ||
          baseUrl.contains('10.0.2.2'),
      'ApiClient baseUrl must be https (or loopback for dev): $baseUrl',
    );
  }

  final http.Client _http;
  final String baseUrl;
  final List<String> _bases;
  int _activeBaseIdx = 0;
  String? _d1Bookmark;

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

  final String? accessToken;
  final String? Function()? accessTokenGetter;
  final String deviceId;

  /// Fired once per 401/403 response (suspended / revoked / expired).
  /// The app clears the session and returns to login (never loops: the
  /// hook must not itself call an authed endpoint).
  final Future<void> Function()? onUnauthorized;

  /// Phase 5 §5.1: silent renew — tried once on the first 401 of a call
  /// (never on 403/suspended). True → the failed request retries once
  /// with the rotated Bearer; false/null → [onUnauthorized] fires.
  final Future<bool> Function()? tryRefresh;

  /// In-flight GET dedupe (single-flight): two callers, one socket.
  /// Cleanup uses then/onError (never whenComplete): whenComplete mints a
  /// derived future that rethrows unlistened and trips test-zone guards.
  final Map<String, Future<dynamic>> _inflight = {};

  String? get _token => accessTokenGetter?.call() ?? accessToken;

  String? get currentAccessToken => _token;

  /// Track-worker origin from the latest ws-ticket response (ADR-292).
  String? _wsOrigin;

  Uri trackingWsUri({String? ticket}) {
    final origin = _wsOrigin;
    final uri = Uri.parse(
      (origin != null && origin.isNotEmpty) ? origin : baseUrl,
    );
    final wsScheme = uri.scheme == 'https' ? 'wss' : 'ws';
    final basePath = uri.path.endsWith('/')
        ? uri.path.substring(0, uri.path.length - 1)
        : uri.path;
    final prefix = (origin != null && origin.isNotEmpty)
        ? (basePath.isEmpty ? '/v1' : basePath)
        : basePath;
    return uri.replace(
      scheme: wsScheme,
      path: '$prefix/vendor/tracking/ws',
      queryParameters: (ticket != null && ticket.isNotEmpty)
          ? {'ticket': ticket}
          : null,
    );
  }

  Future<String?> issueTrackingWsTicket() async {
    final raw = await send('POST', '/vendor/tracking/ws-ticket');
    if (raw is Map && raw['ticket'] != null) {
      final origin = raw['ws_origin']?.toString();
      if (origin != null && origin.isNotEmpty) _wsOrigin = origin;
      return raw['ticket'].toString();
    }
    return null;
  }

  Map<String, String> _headers({required bool authed, String? idempotencyKey}) {
    final h = <String, String>{
      'Content-Type': 'application/json',
      'X-Device-Id': deviceId,
    };
    final token = _token;
    if (authed && token != null && token.isNotEmpty) {
      h['Authorization'] = 'Bearer $token';
    }
    if (idempotencyKey != null) h['Idempotency-Key'] = idempotencyKey;
    final bm = _d1Bookmark;
    if (bm != null && bm.isNotEmpty) h['X-D1-Bookmark'] = bm;
    return h;
  }

  Uri _uri(String path, Map<String, String>? query) {
    final base = Uri.parse(_bases[_activeBaseIdx]);
    return base.replace(
      path: base.path.endsWith('/')
          ? '${base.path}${path.substring(1)}'
          : '${base.path}$path',
      queryParameters: (query == null || query.isEmpty) ? null : query,
    );
  }

  /// Single request path: send → decode → typed error. JSON body in/out.
  ///
  /// Resilience (minimum requests, no retry storms):
  /// - GETs are single-flighted (concurrent duplicates join one socket).
  /// - Retried (max 3, backoff 500ms·2ⁿ + jitter, honors Retry-After): only
  ///   NETWORK/timeout, 408, 429, 5xx — and POSTs only when an
  ///   [idempotencyKey] is present or [retryPost] is set (caller guarantees
  ///   the operation is replay-safe: same key + same body, or per-item keys
  ///   as in sync batches). Never retries 400/401/403/404/409.
  /// - 401/403 fires [onUnauthorized] once (session revoked/suspended).
  ///   Phase 5 §5.1: a first-401 runs [tryRefresh] once and retries the
  ///   request with the rotated token (silent renew, no mid-shift bounce);
  ///   [attemptRefresh]=false opts out (the refresh call itself — that
  ///   would recurse).
  Future<dynamic> send(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authed = true,
    String? idempotencyKey,
    bool retryPost = false,
    bool attemptRefresh = true,
    Duration timeout = const Duration(seconds: 12),
  }) {
    if (method == 'GET') {
      final key = 'GET ${_uri(path, query)}';
      final flying = _inflight[key];
      if (flying != null) return flying;
      final fut = _sendWithRetry(
        method,
        path,
        body: body,
        query: query,
        authed: authed,
        idempotencyKey: idempotencyKey,
        retryPost: retryPost,
        attemptRefresh: attemptRefresh,
        timeout: timeout,
      );
      _inflight[key] = fut;
      unawaited(
        fut.then<void>(
          (_) {
            _inflight.remove(key);
          },
          onError: (_) {
            _inflight.remove(key);
          },
        ),
      );
      return fut;
    }
    return _sendWithRetry(
      method,
      path,
      body: body,
      query: query,
      authed: authed,
      idempotencyKey: idempotencyKey,
      retryPost: retryPost,
      attemptRefresh: attemptRefresh,
      timeout: timeout,
    );
  }

  bool _retryable(Object e) {
    if (e is! ApiException) return false;
    if (e.code == 'NETWORK') return true;
    return e.statusCode == 408 || e.statusCode == 429 || e.statusCode >= 500;
  }

  Future<dynamic> _sendWithRetry(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authed = true,
    String? idempotencyKey,
    bool retryPost = false,
    bool attemptRefresh = true,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    // POST without an idempotency key (or explicit replay-safety) must never
    // auto-retry: a timeout may mean the server already applied it
    // (triple/PoD would double-apply).
    final retryableMethod =
        method == 'GET' ||
        method == 'DELETE' ||
        idempotencyKey != null ||
        retryPost;
    var attempt = 0;
    var refreshed = false;
    while (true) {
      attempt += 1;
      try {
        return await _sendOnce(
          method,
          path,
          body: body,
          query: query,
          authed: authed,
          idempotencyKey: idempotencyKey,
          timeout: timeout,
        );
      } on ApiException catch (e) {
        if (e.statusCode == 401 || e.statusCode == 403) {
          // Silent renew first (401 only, once per call): the rotated
          // Bearer may save the shift. 403/suspended never refreshes.
          if (e.statusCode == 401 &&
              attemptRefresh &&
              !refreshed &&
              await tryRefresh?.call() == true) {
            refreshed = true;
            continue;
          }
          await onUnauthorized?.call();
        }
        final canRetry = retryableMethod && attempt < 3 && _retryable(e);
        if (!canRetry) rethrow;
        if (_bases.length > 1 && (e.code == 'NETWORK' || e.statusCode >= 502)) {
          _activeBaseIdx = (_activeBaseIdx + 1) % _bases.length;
        }
        var waitMs = 500 * (1 << (attempt - 1));
        final serverWait = (e.retryAfterSeconds ?? 0) * 1000;
        if (serverWait > waitMs) waitMs = serverWait;
        if (waitMs > 10000) waitMs = 10000;
        // Full jitter: spread retries so fleets don't thunder.
        final jitter = DateTime.now().microsecond % (waitMs + 1);
        await Future<void>.delayed(Duration(milliseconds: jitter));
      }
    }
  }

  Future<dynamic> _sendOnce(
    String method,
    String path, {
    Object? body,
    Map<String, String>? query,
    bool authed = true,
    String? idempotencyKey,
    Duration timeout = const Duration(seconds: 12),
  }) async {
    final uri = _uri(path, query);
    final http.Response resp;
    try {
      final req = http.Request(method, uri)
        ..headers.addAll(
          _headers(authed: authed, idempotencyKey: idempotencyKey),
        );
      if (body != null) req.body = jsonEncode(body);
      resp = await _http
          .send(req)
          .then(http.Response.fromStream)
          .timeout(timeout);
    } on TimeoutException {
      throw ApiException(
        code: 'NETWORK',
        message: 'Request timed out',
        statusCode: 0,
      );
    } catch (_) {
      throw ApiException(
        code: 'NETWORK',
        message: 'Network unavailable',
        statusCode: 0,
      );
    }
    final nextBm = resp.headers['x-d1-bookmark'];
    if (nextBm != null && nextBm.isNotEmpty) {
      _d1Bookmark = nextBm;
    }
    if (resp.statusCode >= 200 && resp.statusCode < 300) {
      return decodeJsonResponseBody(
        resp.bodyBytes,
        contentType: resp.headers['content-type'],
      );
    }
    var code = 'UNKNOWN';
    var message = defaultApiMessage(resp.statusCode);
    Map<String, dynamic>? details;
    int? retryAfter;
    try {
      final decoded = jsonDecode(utf8.decode(resp.bodyBytes));
      if (decoded is Map<String, dynamic>) {
        final err = decoded['error'];
        if (err is Map<String, dynamic>) {
          code = (err['code'] as String?) ?? code;
          final serverMsg = err['message'] as String?;
          if (serverMsg != null &&
              serverMsg.isNotEmpty &&
              resp.statusCode != 401 &&
              resp.statusCode < 500) {
            message = serverMsg;
          }
          final d = err['details'];
          if (d is Map<String, dynamic>) details = d;
        }
      }
    } on FormatException {
      // Non-JSON error body → keep defaults.
    }
    final ra = resp.headers['retry-after'];
    if (ra != null) retryAfter = int.tryParse(ra);
    throw ApiException(
      code: code,
      message: message,
      statusCode: resp.statusCode,
      retryAfterSeconds: retryAfter,
      details: details,
    );
  }

  // ── Vendor ops (§4.7) ────────────────────────────────────────────────
  // NOTE: each method awaits [send] then casts the VALUE — never cast the
  // Future itself (`as Future<Map>` is a runtime type error in Dart).
  Future<Map<String, dynamic>> setDuty(
    bool on, {
    int? declaredPaise,
    String note = '',
  }) async {
    final raw = await send(
      'POST',
      '/vendor/duty',
      body: {
        'on': on,
        'declared_paise': ?declaredPaise,
        if (note.trim().isNotEmpty) 'note': note.trim(),
      },
    );
    return (raw as Map<String, dynamic>);
  }

  /// Emergency SOS: vehicle out of stock mid-shift; repool remaining stops.
  Future<Map<String, dynamic>> reportStockout({String reason = ''}) async {
    final raw = await send(
      'POST',
      '/vendor/stockout',
      body: {'reason': reason},
    );
    return (raw as Map<String, dynamic>);
  }

  /// Planned holidays / leave request.
  Future<Map<String, dynamic>> requestLeave({
    required String startDate,
    required String endDate,
    String reason = '',
  }) async {
    final raw = await send(
      'POST',
      '/vendor/leaves',
      body: {'start_date': startDate, 'end_date': endDate, 'reason': reason},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<List<dynamic>> listLeaves() async {
    final raw = await send('GET', '/vendor/leaves');
    if (raw is List<dynamic>) return raw;
    return ((raw as Map<String, dynamic>)['data'] as List?) ?? [];
  }

  Future<Map<String, dynamic>> todayRoute({String? date}) async {
    final raw = await send(
      'GET',
      '/vendor/routes/today',
      query: date == null ? null : {'date': date},
    );
    return (raw as Map<String, dynamic>);
  }

  /// 015: placed pool for the Pull button (placed orders, no route yet).
  Future<List<dynamic>> placedPool({int limit = 20}) async {
    final raw = await send('GET', '/vendor/placed', query: {'limit': '$limit'});
    if (raw is List<dynamic>) return raw;
    return ((raw as Map<String, dynamic>)['data'] as List?) ?? [];
  }

  /// Phase 5 §5.5: self-accept one zone-scoped placed order (single-touch
  /// placed→assigned + route/stop; replay returns the existing stop).
  /// No idempotency key: a timeout surfaces retry copy instead of risking
  /// a blind auto-retry (server replay is idempotent, the UX is explicit).
  Future<Map<String, dynamic>> acceptPlaced(String orderId) async {
    final raw = await send('POST', '/vendor/placed/$orderId/accept');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getStop(String id) async {
    final raw = await send('GET', '/vendor/stops/$id');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> postTriple({
    required String stopId,
    required Map<String, dynamic> triple,
    required String idempotencyKey,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/$stopId/triple',
      body: triple,
      idempotencyKey: idempotencyKey,
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> postPod({
    required String stopId,
    required Map<String, dynamic> pod,
  }) async {
    final raw = await send('POST', '/vendor/stops/$stopId/pod', body: pod);
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> failStop({
    required String stopId,
    required String reasonCode,
    String note = '',
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/$stopId/fail',
      body: {'reason_code': reasonCode, 'note': note},
    );
    return (raw as Map<String, dynamic>);
  }

  /// F2: doorstep cash → money truth. Replay-safe server-side
  /// (deterministic stop+amount scope), so background retry is allowed.
  Future<Map<String, dynamic>> postStopCash({
    required String stopId,
    required int amountPaise,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/$stopId/cash',
      body: {'amount': amountPaise},
      retryPost: true,
    );
    return (raw as Map<String, dynamic>);
  }

  /// GET /invoices/{orderId} → {amount_due, ...}. The cash button posts the
  /// live remainder (server 422s anything above it as OVERPAY).
  Future<Map<String, dynamic>> invoiceApi(String orderId) async =>
      (await send('GET', '/invoices/$orderId')) as Map<String, dynamic>;

  Future<Map<String, dynamic>> syncBatch(
    List<Map<String, dynamic>> items,
  ) async {
    // Background flush waits longer than interactive calls (Workers cold
    // start + D1 bind on a big batch); attempts stay capped at 3. Replay is
    // safe: dedupe is per-item inside the batch (each item has its own key).
    final raw = await send(
      'POST',
      '/vendor/sync',
      body: {'items': items},
      retryPost: true,
      timeout: const Duration(seconds: 60),
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> earnings({String? shift}) async {
    final raw = await send(
      'GET',
      '/vendor/earnings',
      query: shift == null ? null : {'shift': shift},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> verifyComplaint({
    required String complaintId,
    required bool agree,
    required String note,
  }) async {
    final raw = await send(
      'POST',
      '/complaints/$complaintId/verify',
      body: {'agree': agree, 'note': note},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> vendorCheckQuality({
    required String incidentId,
    required bool agree,
    required String check,
    required String note,
  }) async {
    final raw = await send(
      'POST',
      '/quality/$incidentId/vendor-check',
      body: {'agree': agree, 'check': check, 'note': note},
    );
    return (raw as Map<String, dynamic>);
  }

  // ── Profile ──────────────────────────────────────────────────────────
  Future<Map<String, dynamic>> me() async {
    final raw = await send('GET', '/auth/me');
    return (raw as Map<String, dynamic>);
  }

  /// POST /account/deletion-request → schedules deletion in 20 days (055);
  /// a fresh login before purge_after cancels it server-side.
  Future<Map<String, dynamic>> requestAccountDeletion() async {
    final raw = await send('POST', '/account/deletion-request');
    return (raw as Map<String, dynamic>);
  }

  // ── Server profile + slots (011_port, Slice 1) ─────────────────────────
  Future<Map<String, dynamic>> vendorProfile() async {
    final raw = await send('GET', '/vendor/profile');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> saveVendorProfile(
    Map<String, String> fields,
  ) async {
    final raw = await send('PATCH', '/vendor/profile', body: fields);
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> vendorSlots() async {
    final raw = await send('GET', '/vendor/slots');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> saveVendorSlots(Map<String, bool> slots) async {
    final raw = await send('PUT', '/vendor/slots', body: {'slots': slots});
    return (raw as Map<String, dynamic>);
  }

  // ── Customers + complaint queue (011_port, derived — no new backend) ───
  Future<Map<String, dynamic>> vendorCustomers({String? date}) async {
    final raw = await send(
      'GET',
      '/vendor/customers',
      query: date == null ? null : {'date': date},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> addVendorCustomer({
    required String name,
    required String phone,
    String address = '',
    String pincode = '',
    double? lat,
    double? lng,
    int? containerPaise,
    int openingHeld = 0,
    int openingDuesPaise = 0,
    bool startSubscription = false,
    bool isOffice = false,
    String scheduleType = 'daily',
    int subQty = 1,
    String subSkuMix = 'container',
    String billingCycle = 'monthly',
    int initialPaidDays = 0,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/customers',
      body: {
        'name': name,
        'phone': phone,
        'address': address,
        'pincode': pincode,
        'lat': ?lat,
        'lng': ?lng,
        'container_paise': ?containerPaise,
        'opening_held': openingHeld,
        'opening_dues_paise': openingDuesPaise,
        'start_subscription': startSubscription,
        'is_office': isOffice,
        'schedule_type': scheduleType,
        'sub_qty': subQty,
        'sub_sku_mix': subSkuMix,
        'billing_cycle': billingCycle,
        'initial_paid_days': initialPaidDays,
      },
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getCustomerHistory(
    String customerId, {
    int limit = 30,
  }) async {
    final raw = await send(
      'GET',
      '/vendor/customers/$customerId/history',
      query: {'limit': '$limit'},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> updateCustomerPin({
    required String customerId,
    required double lat,
    required double lng,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/customers/$customerId/pin',
      body: {'lat': lat, 'lng': lng},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> markWhatsappReceipts({
    required List<String> stopIds,
    required String state,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/receipts/mark',
      body: {'stop_ids': stopIds, 'state': state},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> deleteCustomer(String customerId) async {
    final raw = await send('DELETE', '/vendor/customers/$customerId');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> collectCustomerDues(
    String customerId, {
    int? amountPaise,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/customers/$customerId/collect-dues',
      body: amountPaise == null
          ? <String, dynamic>{}
          : {'amount_paise': amountPaise},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> markDailyDelivery({
    required String customerId,
    required bool delivered,
    int fullsGiven = 1,
    int emptiesReturned = 0,
    bool paidToday = true,
    int cashPaise = 0,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/customers/$customerId/daily-delivery',
      body: {
        'delivered': delivered,
        'fulls_given': fullsGiven,
        'empties_returned': emptiesReturned,
        'paid_today': paidToday,
        'cash_paise': cashPaise,
      },
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> recordPaymentDays({
    required String customerId,
    int daysPaid = 0,
    int cashPaise = 0,
    String? billingCycle,
    bool settleDues = true,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/customers/$customerId/payment-days',
      body: {
        'days_paid': daysPaid,
        'cash_paise': cashPaise,
        'billing_cycle': ?billingCycle,
        'settle_dues': settleDues,
      },
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> updateCustomerRate({
    required String customerId,
    required int containerPaise,
  }) async {
    final raw = await send(
      'PATCH',
      '/vendor/customers/$customerId/rate',
      body: {'container_paise': containerPaise},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> vendorComplaints() async {
    final raw = await send('GET', '/vendor/complaints');
    return (raw as Map<String, dynamic>);
  }

  // ── Rider fleet management (ADR-187) ──────────────────────────────────
  Future<List<dynamic>> listRiders() async {
    final raw = await send('GET', '/vendor/riders');
    return (raw as Map<String, dynamic>)['data'] as List<dynamic>? ?? [];
  }

  Future<Map<String, dynamic>> createRider({
    required String name,
    required String phone,
    int? monthlyPayPaise,
    int perStopFeePaise = 0,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/riders',
      body: {
        'name': name,
        'phone': phone,
        'monthly_pay_paise': ?monthlyPayPaise,
        'per_stop_fee_paise': perStopFeePaise,
      },
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> updateRider({
    required String riderId,
    String? name,
    int? monthlyPayPaise,
    bool includeMonthlyPay = false,
    int? perStopFeePaise,
  }) async {
    final body = <String, dynamic>{
      'name': ?name,
      if (includeMonthlyPay) 'monthly_pay_paise': monthlyPayPaise,
      'per_stop_fee_paise': ?perStopFeePaise,
    };
    final raw = await send('PATCH', '/vendor/riders/$riderId', body: body);
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> cashDeclarations({int limit = 50}) async {
    final raw = await send(
      'GET',
      '/vendor/cash-declarations',
      query: {'limit': '$limit'},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> submitVendorCashDeclaration({
    required int declaredPaise,
    String note = '',
  }) async {
    final raw = await send(
      'POST',
      '/vendor/cash-declarations',
      body: {'declared_paise': declaredPaise, 'note': note.trim()},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> reviewRiderCashDeclaration({
    required String declarationId,
    required String action,
    String note = '',
  }) async {
    final raw = await send(
      'POST',
      '/vendor/cash-declarations/$declarationId/review',
      body: {'action': action, 'note': note.trim()},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> reissueRiderCode(String riderId) async {
    final raw = await send('POST', '/vendor/riders/$riderId/code');
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> assignStopRider({
    required String stopId,
    required String? riderId,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/$stopId/assign-rider',
      body: {'rider_id': riderId},
    );
    return (raw as Map<String, dynamic>);
  }

  Future<Map<String, dynamic>> getLiveTracking({String? status}) async {
    final raw = await send(
      'GET',
      '/vendor/tracking/live',
      query: (status != null && status.isNotEmpty) ? {'status': status} : null,
    );
    return Map<String, dynamic>.from(raw as Map);
  }

  /// Road route plan for one of this vendor's riders (ADR-358): shared
  /// server geometry with the rider app; server re-validates fleet scope.
  Future<Map<String, dynamic>> getVendorRoutePlan({
    required String riderId,
    required double originLat,
    required double originLng,
    required List<String> stopIds,
    String? lockedStopId,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/tracking/route-plan',
      body: {
        'rider_id': riderId,
        'origin_lat': originLat,
        'origin_lng': originLng,
        'stop_ids': stopIds,
        'locked_stop_id': lockedStopId,
      },
    );
    return Map<String, dynamic>.from(raw as Map);
  }

  Future<Map<String, dynamic>> deleteRider(String riderId) async {
    final raw = await send('DELETE', '/vendor/riders/$riderId');
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> issueCancelOtp(String stopId) async {
    final raw = await send('POST', '/vendor/stops/$stopId/cancel-otp');
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  // ── Daily jar limits & extra-jar requests ─────────────────────────────
  Future<List<Map<String, dynamic>>> vendorExtraRequests({
    String status = 'pending',
  }) async {
    final raw = await send(
      'GET',
      '/vendor/extra-requests',
      query: {'status': status},
    );
    final list = (raw is Map ? raw['data'] : raw) as List? ?? const [];
    return list.whereType<Map<String, dynamic>>().toList();
  }

  Future<Map<String, dynamic>> decideExtraRequest(
    String requestId, {
    required bool approve,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/extra-requests/$requestId/decide',
      body: {'approve': approve},
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> updateCustomerDailyLimit({
    required String customerId,
    required int dailyLimit,
  }) async {
    final raw = await send(
      'PATCH',
      '/vendor/customers/$customerId/daily-limit',
      body: {'daily_limit': dailyLimit},
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> bulkAssignRiderToStops({
    required List<String> stopIds,
    required String? riderId,
  }) async {
    final raw = await send(
      'POST',
      '/vendor/stops/bulk-assign-rider',
      body: {'stop_ids': stopIds, 'rider_id': riderId},
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> editCustomer({
    required String customerId,
    String? name,
    String? phone,
    String? address,
    String? pincode,
  }) async {
    final body = <String, dynamic>{};
    if (name != null) body['name'] = name;
    if (phone != null) body['phone'] = phone;
    if (address != null) body['address'] = address;
    if (pincode != null) body['pincode'] = pincode;
    final raw = await send(
      'PATCH',
      '/vendor/customers/$customerId',
      body: body,
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> issueCustomerTempPassword(
    String customerId,
  ) async {
    final raw = await send(
      'POST',
      '/vendor/customers/$customerId/temp-password',
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  Future<Map<String, dynamic>> exportMyData() async {
    final raw = await send('GET', '/account/export');
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {};
  }

  Future<Map<String, dynamic>> fetchAppConfig() async {
    final raw = await send(
      'GET',
      '/app-config',
      query: {'app': 'vendor'},
      authed: false,
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {};
  }

  Future<Map<String, dynamic>> fetchNotifications({String? since, int limit = 50}) async {
    final raw = await send(
      'GET',
      '/notifications',
      query: {'limit': '$limit', if (since != null && since.isNotEmpty) 'since': since},
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'items': const [], 'unread_count': 0};
  }

  Future<void> markNotificationsRead({List<String>? ids, bool all = false}) async {
    await send(
      'POST',
      '/notifications/read',
      body: {'ids': ids ?? const <String>[], 'all': all},
    );
  }

  Future<Map<String, dynamic>> setCustomerOffice({
    required String customerId,
    required bool isOffice,
  }) async {
    final raw = await send(
      'PATCH',
      '/vendor/customers/$customerId/office',
      body: {'is_office': isOffice},
    );
    if (raw is Map) return Map<String, dynamic>.from(raw);
    return {'ok': true};
  }

  // ── Subscriptions, Excel daily sheet & real D1 analytics ──────────────
  Future<Map<String, dynamic>> upsertCustomerSubscription({
    required String customerId,
    required String status,
    required int qty,
    required String scheduleType,
    required String skuMix,
    required String billingCycle,
    required String billingMode,
    int paidDays = 0,
  }) async {
    final raw = await send(
      'PUT',
      '/vendor/customers/$customerId/subscription',
      body: {
        'status': status,
        'qty': qty,
        'schedule_type': scheduleType,
        'sku_mix': skuMix,
        'billing_cycle': billingCycle,
        'billing_mode': billingMode,
        'paid_days': paidDays,
      },
    );
    return Map<String, dynamic>.from(raw as Map);
  }

  Future<Map<String, dynamic>> vendorDailySheet({String? date}) async {
    final raw = await send(
      'GET',
      '/vendor/daily-sheet',
      query: (date != null && date.isNotEmpty) ? {'date': date} : null,
    );
    return Map<String, dynamic>.from(raw as Map);
  }

  Future<Map<String, dynamic>> commitDailySheet({
    String? date,
    List<Map<String, dynamic>> customerEntries = const [],
    List<Map<String, dynamic>> guestEntries = const [],
  }) async {
    final raw = await send(
      'POST',
      '/vendor/daily-sheet/commit',
      body: {
        if (date != null && date.isNotEmpty) 'date': date,
        'customer_entries': customerEntries,
        'guest_entries': guestEntries,
      },
    );
    return Map<String, dynamic>.from(raw as Map);
  }

  Future<Map<String, dynamic>> vendorAnalytics({int days = 7}) async {
    final raw = await send(
      'GET',
      '/vendor/analytics',
      query: {'days': '$days'},
    );
    return Map<String, dynamic>.from(raw as Map);
  }
}
