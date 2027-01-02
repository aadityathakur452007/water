// Today route: sequenced stops + loading sheet + SKIP list.
// Read model; the server owns sequencing, pricing, and money.

// ignore_for_file: prefer_initializing_formals

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:shodasha_core/shodasha_core.dart' show WhatsAppReceipt;

import '../../core/api_client.dart';
import '../../core/vendor_locale.dart';

enum RouteState { loading, loaded, empty, error, offline }

@immutable
class RouteStop {
  const RouteStop({
    required this.id,
    required this.seq,
    required this.customerName,
    this.customerId = '',
    this.customerPhone = '',
    required this.address,
    required this.fullsExpected,
    required this.emptiesExpected,
    required this.cashDuePaise,
    required this.version,
    required this.status,
    this.holdBlocked = false,
    this.holdReason,
    this.paymentMode = 'cod',
    this.totalPaise = 0,
    this.paymentStatus = 'unpaid',
    this.paidSum = 0,
    this.returnId = '',
    this.orderId = '',
    this.orderState = '',
    this.depositDuePaise = 0,
    this.windowStart = '',
    this.items = const [],
    this.instructions = '',
    this.lat,
    this.lng,
    this.pinSource = '',
    this.syncedAt,
    this.failureReason = '',
    this.cashCollectedPaise = 0,
    this.riderId = '',
    this.riderName = '',
    this.jarsHeld,
    this.isSubscription = false,
    this.isAdvancePaid = false,
    this.amountDuePaise,
    this.orderAmountDuePaise,
    this.pastDuesPaise,
    this.dailyRatePaise,
    this.unpaidToday = false,
    this.isOfflineCustomer = false,
    this.otpRequired,
    this.receiptState = 'pending',
  });

  final String id;
  final int seq;
  final String customerName;

  /// 016: server stop customer id (today_route selects s.customer_id).
  /// Falls back to the display name for the users-count fold.
  final String customerId;

  /// §3.2: door contact (assigned-vendor need-to-know) for call action.
  final String customerPhone;
  final String address;
  final int fullsExpected;
  final int emptiesExpected;
  final int cashDuePaise;
  final int version;
  final String status;
  final bool holdBlocked;
  final String? holdReason;

  /// 015: payment visibility from server join (UPI/COD + total + status).
  final String paymentMode;
  final int totalPaise;
  final String paymentStatus;

  /// Phase 5 §5.2: paid-to-date (server `paid_sum`; 0 when unknown).
  final int paidSum;

  /// F8: set on empty-jar pickup stops (stops.return_id); else ''.
  final String returnId;

  /// §3.2: order linkage + state + deposit truth (were dropped in fromJson).
  final String orderId;
  final String orderState;
  final int depositDuePaise;

  /// §3.2: promised window + SKU snapshot + delivery note.
  final String windowStart;
  final List<Map<String, dynamic>> items;
  final String instructions;
  final double? lat;
  final double? lng;
  final String pinSource;
  final String? syncedAt;
  final String failureReason;
  final int cashCollectedPaise;
  final String riderId;
  final String riderName;
  final int? jarsHeld;
  final bool isSubscription;
  final bool isAdvancePaid;
  final int? amountDuePaise;
  final int? orderAmountDuePaise;
  final int? pastDuesPaise;
  final int? dailyRatePaise;
  final bool unpaidToday;
  final bool isOfflineCustomer;
  final bool? otpRequired;
  final String receiptState;

  bool get isOtpRequired => otpRequired ?? !isOfflineCustomer;

  bool get isReceiptPending =>
      isDone &&
      returnId.isEmpty &&
      receiptState == 'pending' &&
      WhatsAppReceipt.normalizeIndianDigits(customerPhone) != null;

  RouteStop copyWith({String? receiptState}) => RouteStop(
    id: id,
    seq: seq,
    customerName: customerName,
    customerId: customerId,
    customerPhone: customerPhone,
    address: address,
    fullsExpected: fullsExpected,
    emptiesExpected: emptiesExpected,
    cashDuePaise: cashDuePaise,
    version: version,
    status: status,
    holdBlocked: holdBlocked,
    holdReason: holdReason,
    paymentMode: paymentMode,
    totalPaise: totalPaise,
    paymentStatus: paymentStatus,
    paidSum: paidSum,
    returnId: returnId,
    orderId: orderId,
    orderState: orderState,
    depositDuePaise: depositDuePaise,
    windowStart: windowStart,
    items: items,
    instructions: instructions,
    lat: lat,
    lng: lng,
    pinSource: pinSource,
    syncedAt: syncedAt,
    failureReason: failureReason,
    cashCollectedPaise: cashCollectedPaise,
    riderId: riderId,
    riderName: riderName,
    jarsHeld: jarsHeld,
    isSubscription: isSubscription,
    isAdvancePaid: isAdvancePaid,
    amountDuePaise: amountDuePaise,
    orderAmountDuePaise: orderAmountDuePaise,
    pastDuesPaise: pastDuesPaise,
    dailyRatePaise: dailyRatePaise,
    unpaidToday: unpaidToday,
    isOfflineCustomer: isOfflineCustomer,
    otpRequired: otpRequired,
    receiptState: receiptState ?? this.receiptState,
  );

  bool get isDone => status == 'done';
  bool get isFailed => status == 'failed';
  bool get isCancelled => status == 'cancelled' || orderState == 'cancelled';
  bool get isPaid =>
      paymentStatus == 'paid_upi' || paymentStatus == 'paid_cash';

  /// Phase 5 §5.2: honest money predicates (copied to the web client —
  /// one definition per surface, no shared package).
  bool get isPartial => paymentStatus == 'partial_dues';
  bool get isLinkSent => paymentStatus == 'link_sent';

  /// Still collectable at the door: subscription/advance-paid/paid/link_sent/udhaar → 0;
  /// otherwise server-authoritative amountDuePaise (or total - paidSum fallback).
  int get remainingPaise {
    if (isDone ||
        isCancelled ||
        isFailed ||
        unpaidToday ||
        isPaid ||
        isLinkSent ||
        isSubscription ||
        isAdvancePaid) {
      return 0;
    }
    if (amountDuePaise != null) {
      return amountDuePaise! < 0 ? 0 : amountDuePaise!;
    }
    final due = totalPaise > 0 ? totalPaise : cashDuePaise;
    if (!isPartial) return due;
    final left = due - paidSum;
    return left > 0 ? left : 0;
  }

  static List<Map<String, dynamic>> itemsOf(dynamic raw) {
    if (raw is! List) return const [];
    return raw.whereType<Map<String, dynamic>>().toList();
  }

  static RouteStop fromJson(Map<String, dynamic> j) => RouteStop(
    id: (j['id'] ?? '') as String,
    seq: (j['seq'] as num?)?.toInt() ?? 0,
    customerName:
        (j['customer_name'] ?? j['customer_id'] ?? 'Customer') as String,
    customerId: (j['customer_id'] ?? '') as String,
    customerPhone: (j['customer_phone'] ?? '') as String,
    address:
        (j['address_text'] ?? j['address'] ?? j['formatted'] ?? '') as String,
    fullsExpected: (j['fulls_exp'] as num?)?.toInt() ?? 0,
    emptiesExpected: (j['empties_exp'] as num?)?.toInt() ?? 0,
    cashDuePaise: ((j['total'] ?? j['cash_due']) as num?)?.toInt() ?? 0,
    version: (j['version'] as num?)?.toInt() ?? 1,
    status: (j['status'] ?? 'pending') as String,
    holdBlocked: (j['hold_blocked'] as bool?) ?? false,
    holdReason: j['hold_reason'] as String?,
    paymentMode: (j['payment_mode'] ?? 'cod') as String,
    totalPaise: (j['total'] as num?)?.toInt() ?? 0,
    paymentStatus: (j['payment_status'] ?? 'unpaid') as String,
    paidSum: (j['paid_sum'] as num?)?.toInt() ?? 0,
    returnId: (j['return_id'] ?? '') as String,
    orderId: (j['order_id'] ?? '') as String,
    orderState: (j['order_state'] ?? '') as String,
    depositDuePaise: (j['deposit_due'] as num?)?.toInt() ?? 0,
    windowStart: (j['window_start'] ?? '') as String,
    items: itemsOf(j['items']),
    instructions: (j['instructions'] ?? '') as String,
    lat: (j['lat'] as num?)?.toDouble(),
    lng: (j['lng'] as num?)?.toDouble(),
    pinSource: (j['pin_source'] ?? '') as String,
    syncedAt: j['synced_at']?.toString(),
    failureReason: (j['failure_reason'] ?? '') as String,
    cashCollectedPaise: (j['cash_collected'] as num?)?.toInt() ?? 0,
    riderId: (j['rider_id'] ?? '') as String,
    riderName: (j['rider_name'] ?? '') as String,
    jarsHeld: (j['jars_held'] as num?)?.toInt(),
    isSubscription: j['is_subscription'] == true,
    isAdvancePaid: j['is_advance_paid'] == true,
    amountDuePaise: (j['amount_due'] as num?)?.toInt(),
    orderAmountDuePaise: (j['order_amount_due'] as num?)?.toInt(),
    pastDuesPaise: (j['past_dues'] as num?)?.toInt(),
    dailyRatePaise: (j['daily_rate_paise'] as num?)?.toInt(),
    unpaidToday: j['unpaid_today'] == true,
    isOfflineCustomer: j['is_offline_customer'] == true,
    otpRequired: j['otp_required'] is bool ? j['otp_required'] as bool : null,
    receiptState: (j['receipt_state'] ?? 'pending') as String,
  );
}

class RouteController extends ChangeNotifier {
  RouteController({required ApiClient api}) : _api = api;

  final ApiClient _api;

  RouteState _state = RouteState.loading;
  String? _error;
  List<RouteStop> _stops = const [];
  List<RouteStop> _skipped = const [];
  int _takeFulls = 0;
  int _expectEmpties = 0;
  int _pendingSync = 0;
  List<Map<String, dynamic>> _extraRequests = const [];
  bool _staleOffline = false;
  String? _staleError;

  RouteState get state => _state;
  String? get error => _error;
  bool get staleOffline => _staleOffline;
  String? get staleError => _staleError;
  List<RouteStop> get stops => _stops;
  List<RouteStop> get skipped => _skipped;
  int get takeFulls => _takeFulls;
  int get expectEmpties => _expectEmpties;
  int get pendingSync => _pendingSync;
  List<Map<String, dynamic>> get extraRequests => _extraRequests;
  int get doneCount => _stops.where((s) => s.isDone).length;
  List<RouteStop> get pendingWhatsappReceipts =>
      _stops.where((s) => s.isReceiptPending).toList(growable: false);

  Future<void> markWhatsappReceipts(List<String> stopIds, String state) async {
    if (stopIds.isEmpty) return;
    final idSet = stopIds.toSet();
    _stops = _stops
        .map((s) => idSet.contains(s.id) ? s.copyWith(receiptState: state) : s)
        .toList(growable: false);
    _safeNotify();
    try {
      await _api.markWhatsappReceipts(stopIds: stopIds, state: state);
    } catch (_) {
      // Non-fatal: local optimistic state prevents overwhelming the vendor.
    }
  }

  bool _disposed = false;
  Future<void>? _loadInFlight;

  @override
  void dispose() {
    _disposed = true;
    stopDiscovery();
    super.dispose();
  }

  void _safeNotify() {
    if (!_disposed) notifyListeners();
  }

  set pendingSync(int v) {
    if (_pendingSync == v) return;
    _pendingSync = v;
    _safeNotify();
  }

  Future<void> load({bool silent = false}) {
    final running = _loadInFlight;
    if (running != null) return running;
    final fut = _loadInner(silent: silent);
    _loadInFlight = fut;
    fut.whenComplete(() {
      if (identical(_loadInFlight, fut)) _loadInFlight = null;
    });
    return fut;
  }

  Future<void> _loadInner({bool silent = false}) async {
    if (!silent && _stops.isEmpty && _state != RouteState.loaded) {
      _state = RouteState.loading;
      _error = null;
      _staleOffline = false;
      _staleError = null;
      _safeNotify();
    }
    try {
      final raw = await _api.todayRoute();
      final stopsJson = (raw['stops'] as List?) ?? const [];
      final skipJson = (raw['skip'] as List?) ?? const [];
      _stops =
          stopsJson
              .whereType<Map<String, dynamic>>()
              .map(RouteStop.fromJson)
              .toList()
            ..sort((a, b) => a.seq.compareTo(b.seq));
      _skipped = skipJson
          .whereType<Map<String, dynamic>>()
          .map(RouteStop.fromJson)
          .toList();
      final loading = raw['loading'] as Map<String, dynamic>?;
      _takeFulls = (loading?['take_fulls'] as num?)?.toInt() ?? 0;
      _expectEmpties = (loading?['expect_empties'] as num?)?.toInt() ?? 0;
      _staleOffline = false;
      _staleError = null;
      _state = _stops.isEmpty ? RouteState.empty : RouteState.loaded;
      try {
        _extraRequests = await _api.vendorExtraRequests(status: 'pending');
      } catch (_) {}
    } on ApiException catch (e) {
      final msg = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — पुराना डेटा दिख रहा है',
              'You’re offline — showing last loaded stops',
            )
          : vtr(
              'रूट लोड नहीं हुआ — दोबारा प्रयास करें',
              'Could not refresh route — please try again',
            );
      if (_stops.isNotEmpty) {
        _state = RouteState.loaded;
        _staleOffline = e.isNetwork;
        _staleError = msg;
      } else {
        _state = e.isNetwork ? RouteState.offline : RouteState.error;
        _error = e.isNetwork
            ? vtr(
                'नेटवर्क नहीं — Sync में कतार देखें',
                'Network unavailable — check queued stops in Sync',
              )
            : vtr(
                'रूट लोड नहीं हुआ — दोबारा प्रयास करें',
                'Could not load route — please try again',
              );
      }
    } catch (_) {
      final msg = vtr(
        'रूट लोड नहीं हुआ — दोबारा प्रयास करें',
        'Could not load route — please try again',
      );
      if (_stops.isNotEmpty) {
        _state = RouteState.loaded;
        _staleOffline = false;
        _staleError = msg;
      } else {
        _state = RouteState.error;
        _error = msg;
      }
    }
    _safeNotify();
  }

  Future<bool> decideExtraRequest(String requestId, bool approve) async {
    try {
      await _api.decideExtraRequest(requestId, approve: approve);
      _extraRequests = _extraRequests
          .where((r) => (r['id'] ?? '').toString() != requestId)
          .toList();
      notifyListeners();
      return true;
    } catch (_) {
      return false;
    }
  }

  /// 015: placed pool count for the Pull button (simple, no geo).
  List<Map<String, dynamic>> _placed = const [];
  List<Map<String, dynamic>> get placed => _placed;

  Future<int> refreshPlaced() async {
    try {
      final raw = await _api.placedPool();
      _placed = raw.whereType<Map<String, dynamic>>().toList();
      notifyListeners();
      return _placed.length;
    } catch (_) {
      return _placed.length;
    }
  }

  /// Phase 5 §5.5: accept one placed order → reload route + pool.
  /// Returns an Honest Hindi notice for the caller snackbar; null when the
  /// call itself failed (caller shows the error copy instead).
  String? _acceptNotice;
  String? get acceptNotice => _acceptNotice;

  Future<bool> acceptPlaced(String orderId) async {
    _acceptNotice = null;
    try {
      final out = await _api.acceptPlaced(orderId);
      await load();
      await refreshPlaced();
      _acceptNotice = (out['replay'] == true)
          ? vtr('यह ऑर्डर पहले से रूट में है', 'Order is already on your route')
          : vtr('स्टॉप जुड़ गया — रूट में देखें', 'Stop added to your route');
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _acceptNotice = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — दोबारा प्रयास करें',
              'Network unavailable — please try again',
            )
          : friendlyErrorText(e);
      notifyListeners();
      return false;
    }
  }

  /// Phase 5 §5.4: assignment discovery — 60s poll of route + pool while
  /// on-duty only (battery-conscious; cancelled off-duty, on background,
  /// and on dispose — mobile-native rule). Push stays a documented gap.
  Timer? _discoveryTimer;

  void startDiscovery({Duration interval = const Duration(seconds: 45)}) {
    stopDiscovery();
    _discoveryTimer = Timer.periodic(interval, (_) async {
      try {
        await load(silent: true);
        await refreshPlaced();
      } catch (_) {
        // Next tick retries; poll never crashes the shift.
      }
    });
  }

  void stopDiscovery() {
    _discoveryTimer?.cancel();
    _discoveryTimer = null;
  }
}

/// 016 dashboard §3(a): today-at-a-glance folded client-side from the
/// already-loaded stops. Paid stops leave "collect"; they count in "jama"
/// via earnings, never here. Pure function — unit-tested, no widgets.
@immutable
class TodaySummary {
  const TodaySummary({
    required this.users,
    required this.jars,
    required this.upiCollect,
    required this.codCollect,
    required this.done,
    required this.total,
  });

  final int users;
  final int jars;
  final int upiCollect;
  final int codCollect;
  final int done;
  final int total;

  int get collect => upiCollect + codCollect;
}

TodaySummary summarizeToday(List<RouteStop> stops) {
  final ids = <String>{};
  var jars = 0, upi = 0, cod = 0, done = 0, total = 0;
  for (final s in stops) {
    if (s.isCancelled || s.isFailed) continue;
    total++;
    ids.add(s.customerId.isNotEmpty ? s.customerId : s.customerName);
    jars += s.fullsExpected;
    if (s.isDone) {
      done++;
    } else {
      // Paid/link-sent stops are still visits (jars/users count) but add
      // nothing to collect — money is in or awaiting the webhook. Partial
      // stops add only the remainder (never the full total again).
      final due = s.remainingPaise;
      if (due <= 0) continue;
      if (s.paymentMode == 'upi') {
        upi += due;
      } else {
        cod += due;
      }
    }
  }
  return TodaySummary(
    users: ids.length,
    jars: jars,
    upiCollect: upi,
    codCollect: cod,
    done: done,
    total: total,
  );
}
