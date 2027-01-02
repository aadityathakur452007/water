// S5 — Orders state for the donor-based customer app (032 replacement).
//
// Ported VERBATIM from apps/user_app_legacy_flutter (F4 controller): same
// state enum, mapper, repository seam, paging, polling backoff, visibility
// matrix and copy. Only the transport import is re-pointed at the ported
// core (single ApiClient, Bearer + X-Device-Id + Idempotency-Key).
//
// Backend contract: Feature_docs/backend/api-contract.md §4.4
// (POST /orders idempotent + quote-lock, GET /orders cursor paging,
// GET /orders/{id} + /tracking, POST cancel pre-dispatch only with
// {reason} + Idempotency-Key, POST reschedule pre-dispatch only with
// {window_start}, POST rating once per delivered order).
//
// States.md covered: initial/loading/loaded/error, offline (loaded rows stay
// visible), refreshing, search/no-results, action pending/busy, retry.
//
// Wiring notes: tel:/wa.me launch via url_launcher; a false result is
// surfaced as a SnackBar by the screen (never a dead button).
// - Money is integer paise everywhere; [formatRupees] formats only for
//   display (2dp only when needed). No money is ever computed here.

// ignore_for_file: prefer_initializing_formals
// WHY: public ctor param `repo:` is the API (tests + shell wiring construct
// this); private initializing formals are unusable from other libraries —
// same pattern as features/auth/auth_controller.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:io' show WebSocket;

import 'package:flutter/foundation.dart';
import 'package:latlong2/latlong.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';

part 'order_models.dart';
part 'orders_repositories.dart';

/// English copy for the orders feature (v1, ADR-120). Keys stay stable for a
/// later Hinglish l10n pass.
const Map<String, String> ordersStrings = {
  'ordersTitle': 'My orders',
  'searchHint': 'Search order ID or address',
  'emptyTitle': 'No orders yet',
  'emptyHint': 'Place your first order — delivery tomorrow morning',
  'noResultsTitle': 'No matching orders',
  'noResultsHint': 'Try a different search',
  'errorTitle': 'Could not load orders',
  'offlineTitle': 'Offline — showing older orders',
  'retry': 'Try again',
  'loadMore': 'Load more orders',
  'loadMoreFailed': 'Could not load more orders',
  'cancelTitle': 'Cancel this order?',
  'cancelConfirm': 'Yes, cancel it',
  'cancelKeep': 'Keep it',
  'cancelFailed': 'Could not cancel this order — try again',
  'cancelReasonLabel': 'Choose a cancellation reason',
  'rescheduleTitle': 'Change delivery time',
  'rescheduleConfirm': 'Confirm new time',
  'rescheduled': 'Delivery time updated',
  'rescheduleFailed': 'Could not change the delivery time — try again',
  'whatsappHelp': 'Help on WhatsApp',
  'whatsappFail': 'Could not open WhatsApp — try between 8AM–8PM',
  'callFail': 'Could not open the dialer',
  'callRider': 'Call the rider',
  'deliveredBanner': 'Order delivered',
  'cancelledBanner': 'Order cancelled',
  'failedBanner': 'Delivery failed — contact support',
  'rejectedBanner': 'Order rejected — refund on the way',
  'refundPending': 'Refund pending — amount frozen, will not change',
  'duesNote': 'Remaining amount will be added to your next bill',
  'rateTitle': 'How was the delivery?',
  'rateSubmit': 'Submit rating',
  'rateThanks': 'Rating submitted',
  'rateAgain': 'Already rated',
  'rateFailed': 'Could not submit your rating — try again',
  'complaintShortcut': 'Something wrong? File a complaint',
  'viewBill': 'View bill',
  'autoRefresh': 'Auto-refresh',
  'windowLabel': 'Delivery window',
  'riderLabel': 'Rider',
};

/// Compatibility alias for ordersStrings (DEF-16).
const Map<String, String> ordersStringsHi = ordersStrings;

/// Canonical order lifecycle (contract §4.4 + §9 state machine).
/// Payment is a separate field, never a state.
enum OrdersListStatus { initial, loading, loaded, error }

/// Rating outcome — a 409/“already rated” is not a transport failure and must
/// not close the sheet with retry copy meant for network errors.
enum RateResult { success, alreadyRated, failed }

/// Reissue outcome. Failures stay inline on the delivery-code card; a 429
/// carries the server wait so the UI can show it without inventing a timer.
@immutable
class DeliveryCodeReissueResult {
  const DeliveryCodeReissueResult({
    required this.ok,
    this.message,
    this.retryAfterSeconds = 0,
  });

  const DeliveryCodeReissueResult.success()
    : ok = true,
      message = null,
      retryAfterSeconds = 0;

  const DeliveryCodeReissueResult.failed(
    String this.message, {
    this.retryAfterSeconds = 0,
  }) : ok = false;

  final bool ok;
  final String? message;
  final int retryAfterSeconds;
}

/// Orders lifecycle: list(search client-side) → tracking(poll) → bill(frozen)
/// → rating(once). Covers States.md data/error/network/search/action states.
class OrdersController extends ChangeNotifier {
  OrdersController({required OrdersRepository repo}) : _repo = repo;

  final OrdersRepository _repo;

  OrdersListStatus _status = OrdersListStatus.initial;
  final List<Order> _all = [];
  OrderDeliveryStats? _stats;
  CustomerOrderSummary? _summary;
  String _query = '';
  String? _errorMessage;
  bool _isOffline = false;
  bool _isServerError = false;
  bool _loadMoreFailed = false;
  String? _loadMoreError;
  bool _loadingMore = false;
  String? _cursor;
  bool _hasMore = false;
  bool _actionBusy = false;
  bool _reissueBusy = false;
  bool _detailFailed = false;
  bool _detailOffline = false;
  bool _detailServerError = false;
  bool _detailNotFound = false;

  Timer? _pollTimer;
  WebSocket? _ws;
  StreamSubscription<dynamic>? _wsSub;
  Timer? _wsReconnectTimer;
  int _wsAttempts = 0;
  String? _trackingId;
  bool _trackingPaused = false;
  int _pollSeconds = pollBaseSeconds;
  String? _liveFreshness;
  int? _liveAgeSeconds;
  double? _liveLat;
  double? _liveLng;
  List<LatLng> _liveTrail = const [];
  double? _liveHeadingDeg;
  double? _liveSpeedMps;
  double? _liveDestinationLat;
  double? _liveDestinationLng;
  String? _liveRasterTileUrl;
  bool _liveStreamConnected = false;
  Timer? _wsHeartbeatTimer;
  Timer? _wsPongTimer;
  bool _disposed = false;

  /// User boundary: bumped by [reset]; async completions from the previous
  /// account are discarded instead of repopulating the list.
  int _generation = 0;

  /// Rating auto-popup fires once per delivered order view (approved answer 5).
  final Set<String> _ratingPrompted = {};

  /// Poll cadence: 60s base, exponential backoff, 300s max.
  static const int pollBaseSeconds = 60;
  static const int pollMaxSeconds = 300;

  OrdersListStatus get status => _status;
  OrderDeliveryStats? get deliveryStats => _stats;
  CustomerOrderSummary? get summary => _summary;
  String? get errorMessage => _errorMessage;
  bool get isOffline => _isOffline;
  bool get isServerError => _isServerError;
  bool get loadMoreFailed => _loadMoreFailed;
  String? get loadMoreError => _loadMoreError;
  bool get loadingMore => _loadingMore;
  bool get hasMore => _hasMore;
  bool get actionBusy => _actionBusy;
  bool get reissueBusy => _reissueBusy;
  bool get detailFailed => _detailFailed;
  bool get detailOffline => _detailOffline;
  bool get detailServerError => _detailServerError;
  bool get detailNotFound => _detailNotFound;
  int get pollSeconds => _pollSeconds;
  String? get liveFreshness => _liveFreshness;
  int? get liveAgeSeconds => _liveAgeSeconds;
  double? get liveLat => _liveLat;
  double? get liveLng => _liveLng;
  List<LatLng> get liveTrail => _liveTrail;
  double? get liveHeadingDeg => _liveHeadingDeg;
  double? get liveSpeedMps => _liveSpeedMps;
  double? get liveDestinationLat => _liveDestinationLat;
  double? get liveDestinationLng => _liveDestinationLng;
  String? get liveRasterTileUrl => _liveRasterTileUrl;
  bool get liveStreamConnected => _liveStreamConnected;
  String get query => _query;
  int get totalCount => _all.length;
  List<Order> get allOrders => List.unmodifiable(_all);

  /// Client-side filter over id + address + item summary (no server `q`).
  List<Order> get filteredOrders {
    final q = _query.trim().toLowerCase();
    if (q.isEmpty) return List.unmodifiable(_all);
    return List.unmodifiable(
      _all.where(
        (o) =>
            o.id.toLowerCase().contains(q) ||
            o.addressLabel.toLowerCase().contains(q) ||
            o.itemSummary.toLowerCase().contains(q),
      ),
    );
  }

  Order? findById(String id) {
    for (final o in _all) {
      if (o.id == id) return o;
    }
    return null;
  }

  /// Most recent order whose SKU mix is known -- used for 1-tap reorder.
  /// Returns null when list is empty or all rows are legacy (canReorder==false).
  Order? get reorderCandidate {
    for (final o in _all) {
      if (o.canReorder) return o;
    }
    return null;
  }

  void setQuery(String q) {
    _query = q;
    _notify();
  }

  /// First load (skeleton in the screen while [_status] is loading).
  /// User boundary: clears every row/flag and invalidates in-flight loads so
  /// a response landing after logout can never repopulate the list.
  void reset() {
    _generation++;
    _pollTimer?.cancel();
    _pollTimer = null;
    _closeTrackingWs();
    _trackingId = null;
    _liveFreshness = null;
    _liveAgeSeconds = null;
    _liveLat = null;
    _liveLng = null;
    _liveTrail = const [];
    _liveHeadingDeg = null;
    _liveSpeedMps = null;
    _liveDestinationLat = null;
    _liveDestinationLng = null;
    _liveRasterTileUrl = null;
    _pollSeconds = pollBaseSeconds;
    _all.clear();
    _stats = null;
    _summary = null;
    _query = '';
    _errorMessage = null;
    _isOffline = false;
    _isServerError = false;
    _cursor = null;
    _hasMore = false;
    _loadMoreFailed = false;
    _loadingMore = false;
    _actionBusy = false;
    _reissueBusy = false;
    _detailFailed = false;
    _detailOffline = false;
    _detailServerError = false;
    _detailNotFound = false;
    _status = OrdersListStatus.initial;
    _ratingPrompted.clear();
    _notify();
  }

  Future<void> load({bool silent = false}) async {
    if (_status == OrdersListStatus.loading) return;
    if (!silent) {
      _status = OrdersListStatus.loading;
      _errorMessage = null;
      _loadMoreFailed = false;
      _loadMoreError = null;
      _notify();
    }
    final gen = _generation;
    try {
      final results = await Future.wait([
        _repo.fetchOrders(),
        _repo.fetchStats().catchError((_) => null),
        _repo.fetchSummary().catchError((_) => null),
      ]);
      final page = results[0] as OrdersPage;
      final stats = results[1] as OrderDeliveryStats?;
      final summary = results[2] as CustomerOrderSummary?;
      if (gen != _generation) return; // reset mid-flight (logout/user switch)
      _all
        ..clear()
        ..addAll(page.orders);
      if (stats != null) _stats = stats;
      _summary = summary ?? buildSummaryFromOrders(_all);
      _cursor = page.nextCursor;
      _hasMore = page.nextCursor != null;
      _status = OrdersListStatus.loaded;
      _isOffline = false;
      _isServerError = false;
      _onPollSuccess();
    } catch (e) {
      if (gen != _generation) return;
      if (!silent) {
        _status = _all.isEmpty
            ? OrdersListStatus.error
            : OrdersListStatus.loaded;
        _errorMessage = friendlyErrorText(
          e,
          fallback: ordersStringsHi['errorTitle']!,
        );
        _isOffline = e is ApiException && e.isOffline;
        _isServerError = e is ApiException && e.isServerError;
      }
      _onPollError();
    }
    _notify();
  }

  Future<void> refresh() async {
    _cursor = null;
    await load();
  }

  Future<void> loadMore() async {
    final cursor = _cursor;
    if (!_hasMore ||
        cursor == null ||
        _status == OrdersListStatus.loading ||
        _loadingMore) {
      return;
    }
    _loadingMore = true;
    _loadMoreFailed = false;
    _loadMoreError = null;
    _notify();
    final gen = _generation;
    try {
      final page = await _repo.fetchOrders(cursor: cursor);
      if (gen != _generation) return;
      // Cursor pages can overlap (a new order shifts the window) — dedupe by
      // id so "Load more" never renders the same card twice.
      final seen = _all.map((o) => o.id).toSet();
      for (final order in page.orders) {
        if (seen.add(order.id)) _all.add(order);
      }
      _cursor = page.nextCursor;
      _hasMore = page.nextCursor != null;
      _onPollSuccess();
    } catch (e) {
      if (gen != _generation) return;
      _loadMoreFailed = true;
      _loadMoreError = e is ApiException && e.isOffline
          ? 'No internet — check your connection and retry.'
          : e is ApiException && e.isServerError
          ? 'Server problem — retry in a moment.'
          : 'Could not load more orders.';
      _onPollError();
    } finally {
      if (gen == _generation) {
        _loadingMore = false;
        _notify();
      }
    }
  }

  /// Footer retry for a failed [loadMore].
  Future<void> retryLoadMore() async {
    if (_loadingMore) return;
    _loadMoreFailed = false;
    _loadMoreError = null;
    _notify();
    await loadMore();
  }

  /// Detail refresh for the tracking screen (poll target).
  Future<Order?> refreshOrder(String id) async {
    final gen = _generation;
    try {
      final fresh = await _repo.fetchOrder(id);
      if (gen != _generation) return findById(id);
      final idx = _all.indexWhere((o) => o.id == id);
      if (idx >= 0) {
        _all[idx] = fresh;
      } else {
        _all.add(fresh);
      }
      _detailFailed = false;
      _detailOffline = false;
      _detailServerError = false;
      _detailNotFound = false;
      _onPollSuccess();
      _notify();
      return fresh;
    } catch (e) {
      if (gen != _generation) return findById(id);
      _detailFailed = true;
      _detailOffline = e is ApiException && e.isOffline;
      _detailServerError = e is ApiException && e.isServerError;
      _detailNotFound = e is ApiException && e.statusCode == 404;
      if (_detailNotFound) {
        stopTracking();
      } else {
        _onPollError();
      }
      _notify();
      return findById(id);
    }
  }

  String? cancelErrorMessage;

  Future<bool> cancel(String id, String reasonCode) async {
    if (_actionBusy) return false;
    _actionBusy = true;
    _notify();
    final gen = _generation;
    try {
      cancelErrorMessage = null;
      final updated = await _repo.cancelOrder(id, reasonCode);
      if (gen != _generation) return true;
      _replace(updated);
      return true;
    } on ApiException catch (e) {
      cancelErrorMessage = friendlyErrorText(
        e,
        fallback: 'Could not cancel this order. Try again.',
      );
      return false;
    } catch (e) {
      cancelErrorMessage = 'Could not cancel this order. Try again.';
      return false;
    } finally {
      _actionBusy = false;
      _notify();
    }
  }

  Future<bool> confirmDelivery(
    String id, {
    required bool received,
    bool cashPaid = true,
    String notes = '',
    bool rescheduleToday = false,
  }) async {
    if (_actionBusy) return false;
    _actionBusy = true;
    _notify();
    final gen = _generation;
    try {
      final updated = await _repo.confirmDelivery(
        id,
        received: received,
        cashPaid: cashPaid,
        notes: notes,
        rescheduleToday: rescheduleToday,
      );
      if (gen != _generation) return true;
      _replace(updated);
      return true;
    } catch (_) {
      return false;
    } finally {
      _actionBusy = false;
      _notify();
    }
  }

  Future<bool> reschedule(String id, DateTime windowStart) async {
    if (_actionBusy) return false;
    _actionBusy = true;
    _notify();
    final gen = _generation;
    try {
      final updated = await _repo.rescheduleOrder(id, windowStart);
      if (gen != _generation) return true;
      _replace(updated);
      return true;
    } catch (_) {
      return false;
    } finally {
      _actionBusy = false;
      _notify();
    }
  }

  Future<RateResult> rate(String id, int stars) async {
    if (stars < 1 || stars > 5) return RateResult.failed;
    final gen = _generation;
    try {
      final updated = await _repo.submitRating(id, stars);
      if (gen != _generation) return RateResult.success;
      _replace(updated);
      return RateResult.success;
    } on StateError catch (e) {
      // Local repo guard — anything else (not found / not delivered) failed.
      return e.message == 'already rated'
          ? RateResult.alreadyRated
          : RateResult.failed;
    } on ApiException catch (e) {
      return e.code == 'ALREADY_RATED'
          ? RateResult.alreadyRated
          : RateResult.failed;
    } catch (_) {
      return RateResult.failed;
    }
  }

  /// Owner reissue for an expired/locked/unavailable code. Never called by
  /// polling; only a deliberate tap. Returns copy for the inline card error.
  Future<DeliveryCodeReissueResult> reissueDeliveryCode(String id) async {
    if (_reissueBusy) {
      return const DeliveryCodeReissueResult.failed('Please wait…');
    }
    _reissueBusy = true;
    _notify();
    final gen = _generation;
    try {
      final raw = await _repo.reissueDeliveryCode(id);
      if (gen != _generation) {
        return const DeliveryCodeReissueResult.success();
      }
      final rawState = raw['delivery_otp_state']?.toString() ?? '';
      final state =
          const {
            'none',
            'active',
            'expired',
            'locked',
            'unavailable',
            'used',
          }.contains(rawState)
          ? rawState
          : 'active';
      final rawCode = raw['delivery_otp']?.toString();
      final code = rawCode == null || rawCode.isEmpty ? null : rawCode;
      final resolvedState = state == 'active' && code == null
          ? 'unavailable'
          : state;
      final expiresAt = DateTime.tryParse(
        raw['delivery_otp_expires_at']?.toString() ?? '',
      );
      final reissueAvailable = raw['delivery_otp_reissue_available'] == true;
      final idx = _all.indexWhere((o) => o.id == id);
      if (idx >= 0) {
        _all[idx] = _all[idx].withDeliveryCode(
          code: code,
          expiresAt: expiresAt,
          state: resolvedState,
          reissueAvailable: reissueAvailable,
        );
      } else {
        await refreshOrder(id);
      }
      return const DeliveryCodeReissueResult.success();
    } on ApiException catch (e) {
      if (gen != _generation) {
        return const DeliveryCodeReissueResult.success();
      }
      if (e.code == 'CODE_ACTIVE') {
        // Race with the 24h rollover/clients: sync the truth, then explain.
        await refreshOrder(id);
        return const DeliveryCodeReissueResult.failed(
          'This code is still active. It will show again on refresh.',
        );
      }
      if (e.statusCode == 429) {
        final wait = (e.retryAfterSeconds ?? 60).clamp(1, 3600);
        return DeliveryCodeReissueResult.failed(
          'Too many new codes. Try again in ${wait}s.',
          retryAfterSeconds: wait,
        );
      }
      if (e.statusCode == 404 ||
          (e.statusCode == 409 && e.code != 'CODE_ACTIVE')) {
        return const DeliveryCodeReissueResult.failed(
          'This delivery can no longer get a new code.',
        );
      }
      if (e.isOffline) {
        return const DeliveryCodeReissueResult.failed(
          'No internet — check your connection and try again.',
        );
      }
      if (e.isServerError) {
        return const DeliveryCodeReissueResult.failed(
          'Server problem — retry in a moment.',
        );
      }
      return const DeliveryCodeReissueResult.failed(
        'Could not get a new code. Try again.',
      );
    } catch (_) {
      return const DeliveryCodeReissueResult.failed(
        'Could not get a new code. Try again.',
      );
    } finally {
      if (gen == _generation) {
        _reissueBusy = false;
        _notify();
      }
    }
  }

  /// True on the FIRST delivered view (or manual tap while [Order.canRate]).
  bool shouldAutoPrompt(Order order) {
    return order.state == OrderState.delivered &&
        !order.rated &&
        !_ratingPrompted.contains(order.id);
  }

  void markRatingPrompted(String id) {
    _ratingPrompted.add(id);
  }

  /// tel: dialer via url_launcher (dep landed in F1). false → SnackBar.
  Future<bool> openDialer(String phone) async {
    try {
      return await launchUrl(Uri(scheme: 'tel', path: phone));
    } catch (_) {
      return false;
    }
  }

  /// wa.me deep link with prefilled order context; false → SnackBar.
  Future<bool> openWhatsApp(String orderContext) async {
    final digits = kSupportPhone.replaceAll(RegExp(r'\D'), '');
    final uri = Uri.parse(
      'https://wa.me/$digits?text=${Uri.encodeComponent(orderContext)}',
    );
    try {
      return await launchUrl(uri, mode: LaunchMode.externalApplication);
    } catch (_) {
      return false;
    }
  }

  /// Real-time order tracking: opens order-scoped WebSocket (`order:<id>`)
  /// via single-use signed ticket when available; falls back cleanly to REST poll.
  void startTracking(String id) {
    _trackingId = id;
    _trackingPaused = false;
    _armTracking();
    unawaited(_fetchRestTracking(id));
    unawaited(_connectTrackingWs(id));
  }

  /// Pause while the app is backgrounded; the id is kept so resume can re-arm.
  void pauseTracking() {
    _trackingPaused = true;
    _pollTimer?.cancel();
    _pollTimer = null;
    _closeTrackingWs();
  }

  void resumeTracking() {
    final id = _trackingId;
    if (id == null) return;
    _trackingPaused = false;
    _armTracking();
    unawaited(refreshOrder(id));
    unawaited(_fetchRestTracking(id));
    unawaited(_connectTrackingWs(id));
  }

  void stopTracking() {
    _trackingId = null;
    _trackingPaused = false;
    _liveFreshness = null;
    _liveAgeSeconds = null;
    _liveLat = null;
    _liveLng = null;
    _liveTrail = const [];
    _liveHeadingDeg = null;
    _liveSpeedMps = null;
    _liveDestinationLat = null;
    _liveDestinationLng = null;
    _liveRasterTileUrl = null;
    _pollTimer?.cancel();
    _pollTimer = null;
    _closeTrackingWs();
  }

  static List<LatLng> _parseTrail(dynamic raw) {
    if (raw is! List) return const [];
    final pts = <LatLng>[];
    for (final item in raw) {
      if (item is List && item.length >= 2 && item[0] is num && item[1] is num) {
        final lat = (item[0] as num).toDouble();
        final lng = (item[1] as num).toDouble();
        if (!(lat == 0 && lng == 0)) pts.add(LatLng(lat, lng));
      }
    }
    return pts;
  }

  Future<void> _fetchRestTracking(String id) async {
    final repo = _repo;
    if (_disposed || _trackingPaused || _trackingId != id) return;
    if (repo is! ApiBackedOrdersRepository) return;
    final gen = _generation;
    try {
      final raw = await repo.fetchLiveTracking(id);
      if (_disposed || gen != _generation || _trackingId != id) return;
      _liveFreshness = raw['freshness']?.toString() ?? _liveFreshness;
      _liveAgeSeconds = (raw['age_seconds'] as num?)?.toInt() ?? _liveAgeSeconds;
      final lat = (raw['lat'] as num?)?.toDouble();
      final lng = (raw['lng'] as num?)?.toDouble();
      if (lat != null && lng != null && !(lat == 0 && lng == 0)) {
        _liveLat = lat;
        _liveLng = lng;
      }
      _liveTrail = _parseTrail(raw['trail']);
      _liveHeadingDeg = (raw['heading_deg'] as num?)?.toDouble() ?? _liveHeadingDeg;
      _liveSpeedMps = (raw['speed_mps'] as num?)?.toDouble() ?? _liveSpeedMps;
      final dlat = (raw['destination_lat'] as num?)?.toDouble();
      final dlng = (raw['destination_lng'] as num?)?.toDouble();
      if (dlat != null && dlng != null && !(dlat == 0 && dlng == 0)) {
        _liveDestinationLat = dlat;
        _liveDestinationLng = dlng;
      }
      final tileUrl = raw['map_raster_tile_url']?.toString().trim();
      if (tileUrl != null && tileUrl.isNotEmpty) {
        _liveRasterTileUrl = tileUrl;
      }
      _notify();
    } catch (_) {
      // Best-effort REST sync alongside order detail / WS stream.
    }
  }

  Future<void> _connectTrackingWs(String id) async {
    final repo = _repo;
    if (_disposed || _trackingPaused || _trackingId != id) return;
    if (repo is! ApiBackedOrdersRepository) return;
    _closeTrackingWs();
    try {
      final uri = await repo.issueLiveTrackingWsUri(id);
      if (uri == null || _disposed || _trackingPaused || _trackingId != id) {
        return;
      }
      final socket = await WebSocket.connect(uri.toString())
          .timeout(const Duration(seconds: 8));
      if (_disposed || _trackingPaused || _trackingId != id) {
        await socket.close();
        return;
      }
      _ws = socket;
      _wsAttempts = 0;
      _liveStreamConnected = true;
      _startTrackingHeartbeat(id, socket);
      _notify();

      _wsSub = socket.listen(
        (raw) {
          if (_disposed || raw is! String || _trackingId != id) return;
          try {
            final msg = jsonDecode(raw);
            if (msg is! Map) return;
            final type = msg['type']?.toString() ?? '';
            if (type == 'pong') {
              _wsPongTimer?.cancel();
              _wsPongTimer = null;
            } else if (type == 'order_snapshot' || type == 'order_location') {
              _liveFreshness = msg['freshness']?.toString() ?? _liveFreshness;
              _liveAgeSeconds =
                  (msg['age_seconds'] as num?)?.toInt() ?? _liveAgeSeconds;
              final lat = (msg['lat'] as num?)?.toDouble();
              final lng = (msg['lng'] as num?)?.toDouble();
              if (lat != null && lng != null && !(lat == 0 && lng == 0)) {
                _liveLat = lat;
                _liveLng = lng;
              }
              final parsedTrail = _parseTrail(msg['trail']);
              if (parsedTrail.isNotEmpty) {
                _liveTrail = parsedTrail;
              } else if (_liveLat != null && _liveLng != null) {
                final pt = LatLng(_liveLat!, _liveLng!);
                if (_liveTrail.isEmpty || _liveTrail.last != pt) {
                  _liveTrail = [..._liveTrail, pt];
                }
              }
              _liveHeadingDeg =
                  (msg['heading_deg'] as num?)?.toDouble() ?? _liveHeadingDeg;
              _liveSpeedMps =
                  (msg['speed_mps'] as num?)?.toDouble() ?? _liveSpeedMps;
              _notify();
            } else if (type == 'order_state') {
              unawaited(refreshOrder(id));
            }
          } catch (_) {
            // Ignore malformed socket frames.
          }
        },
        onError: (_) => _onTrackingWsClosed(id),
        onDone: () => _onTrackingWsClosed(id),
        cancelOnError: true,
      );
    } catch (_) {
      _onTrackingWsClosed(id);
    }
  }

  void _startTrackingHeartbeat(String id, WebSocket socket) {
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = Timer.periodic(const Duration(seconds: 25), (_) {
      if (_disposed || _trackingPaused || _trackingId != id || _ws != socket) {
        return;
      }
      try {
        socket.add('{"type":"ping"}');
        _wsPongTimer?.cancel();
        _wsPongTimer = Timer(const Duration(seconds: 10), () {
          if (!_disposed && !_trackingPaused && _ws == socket) {
            _onTrackingWsClosed(id);
          }
        });
      } catch (_) {
        _onTrackingWsClosed(id);
      }
    });
  }

  void _onTrackingWsClosed(String id) {
    _closeTrackingWs();
    if (_disposed || _trackingPaused || _trackingId != id) return;
    _wsAttempts += 1;
    final delayS = (3 * (1 << (_wsAttempts.clamp(0, 4)))).clamp(3, 45);
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = Timer(Duration(seconds: delayS), () {
      if (!_disposed && !_trackingPaused && _trackingId == id) {
        unawaited(_connectTrackingWs(id));
      }
    });
  }

  void _closeTrackingWs() {
    _wsReconnectTimer?.cancel();
    _wsReconnectTimer = null;
    _wsHeartbeatTimer?.cancel();
    _wsHeartbeatTimer = null;
    _wsPongTimer?.cancel();
    _wsPongTimer = null;
    _wsSub?.cancel();
    _wsSub = null;
    _liveStreamConnected = false;
    final sock = _ws;
    _ws = null;
    if (sock != null) unawaited(sock.close());
  }

  void _armTracking() {
    _pollTimer?.cancel();
    final id = _trackingId;
    if (id == null || _trackingPaused || _disposed) return;
    _pollTimer = Timer.periodic(Duration(seconds: _pollSeconds), (_) async {
      if (_disposed || _trackingPaused || _trackingId != id) return;
      final prevInterval = _pollSeconds;
      await refreshOrder(id);
      if (!_liveStreamConnected) {
        await _fetchRestTracking(id);
      }
      // Only re-arm timer if cadence actually changed due to backoff/recovery.
      if (!_disposed && !_trackingPaused && _pollSeconds != prevInterval) {
        _armTracking();
      }
    });
  }

  @visibleForTesting
  void setLiveTrackingForTest({
    String? freshness,
    int? ageSeconds,
    double? lat,
    double? lng,
    double? headingDeg,
    double? speedMps,
    double? destinationLat,
    double? destinationLng,
  }) {
    _liveFreshness = freshness;
    _liveAgeSeconds = ageSeconds;
    _liveLat = lat;
    _liveLng = lng;
    _liveHeadingDeg = headingDeg;
    _liveSpeedMps = speedMps;
    _liveDestinationLat = destinationLat;
    _liveDestinationLng = destinationLng;
    _notify();
  }

  @visibleForTesting
  void simulatePollError() => _onPollError();

  @visibleForTesting
  void simulatePollSuccess() => _onPollSuccess();

  void _onPollError() {
    _pollSeconds = (_pollSeconds * 2).clamp(pollBaseSeconds, pollMaxSeconds);
  }

  void _onPollSuccess() {
    _pollSeconds = pollBaseSeconds;
  }

  void _replace(Order updated) {
    final idx = _all.indexWhere((o) => o.id == updated.id);
    if (idx >= 0) {
      _all[idx] = updated;
    } else {
      _all.add(updated);
    }
    _notify();
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _pollTimer?.cancel();
    _closeTrackingWs();
    super.dispose();
  }
}
