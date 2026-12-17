// Stops: detail + version-fenced triple + PoD OTP + GPS soft-flag.
// Pure-Dart payload builders are unit-tested (tendered−change=cash).

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';
import 'package:shodasha_core/shodasha_core.dart' show newIdempotencyKey;

export 'package:shodasha_core/shodasha_core.dart' show newIdempotencyKey;

import '../../core/api_client.dart';
import '../../core/vendor_locale.dart';

enum StopDetailState { loading, loaded, error, offline }

/// Builds the triple body the server expects. Throws [ArgumentError] when
/// the cash invariant breaks (tendered − change != cash).
Map<String, dynamic> buildTripleBody({
  required int fullsGiven,
  required int emptiesBack,
  required int cashPaise,
  required int upiPaise,
  required int capsMissing,
  int? tenderedPaise,
  int? changePaise,
  bool sealOk = true,
  int damagedEmpties = 0,
  String? emptyCondition,
  required int version,
}) {
  if (tenderedPaise != null && changePaise != null) {
    if (tenderedPaise - changePaise != cashPaise) {
      throw ArgumentError('tendered - change must equal cash');
    }
  }
  final body = <String, dynamic>{
    'fulls_given': fullsGiven,
    'empties_back': emptiesBack,
    'cash': cashPaise,
    'upi': upiPaise,
    'caps_missing': capsMissing,
    'seal_ok': sealOk,
    'damaged_empties': damagedEmpties,
    'version': version,
  };
  if (emptyCondition != null && emptyCondition.isNotEmpty) {
    body['empty_condition'] = emptyCondition;
  }
  if (tenderedPaise != null) body['tendered'] = tenderedPaise;
  if (changePaise != null) body['change_given'] = changePaise;
  return body;
}

/// Phase 5 §5.5: order-pipeline state → Hindi what-it-means label. Unknown
/// states map to '' (callers hide the row — raw `order_state` never shows).
String orderStateLabelHi(String state) => switch (state) {
  'placed' => vtr(
    'ऑर्डर आया — असाइनमेंट की प्रतीक्षा',
    'Order placed — waiting for assignment',
  ),
      'accepted' => vtr('स्वीकृत — पैक हो रहा है', 'Accepted — preparing'),
      'picked' => vtr('उठाया गया — पैक हो रहा है', 'Picked — packing'),
      'packed' => vtr('पैक हुआ — रूट में जुड़ रहा है', 'Packed — adding to route'),
      'assigned' => vtr('आपके रूट पर असाइन', 'Assigned to your route'),
      'dispatched' => vtr('रास्ते में — डिलीवरी करें', 'Out for delivery'),
      'delivered' => vtr('डिलीवरी हो गई', 'Delivered'),
      'cancelled' => vtr('ऑर्डर रद्द हो गया', 'Order cancelled'),
      'rejected' => vtr('ऑर्डर अस्वीकृत', 'Order rejected'),
      _ => '',
    };

/// Builds the PoD body the server expects (same shape live and offline —
/// the sync worker replays it through POST /vendor/sync).
Map<String, dynamic> buildPodBody({
  required String deliveryOtp,
  required int emptiesCount,
  required int cashPaise,
  bool sealOk = true,
  double? lat,
  double? lng,
  int? fullsGiven,
  int? damagedEmpties,
  int? capsMissing,
  String? emptyCondition,
  bool unpaidToday = false,
}) {
  final body = <String, dynamic>{
    'delivery_otp': deliveryOtp,
    'empties_count': emptiesCount,
    'cash': cashPaise,
    'seal_ok': sealOk,
    if (unpaidToday) 'unpaid_today': true,
  };
  if (lat != null) body['lat'] = lat;
  if (lng != null) body['lng'] = lng;
  if (fullsGiven != null) body['fulls_given'] = fullsGiven;
  if (damagedEmpties != null && damagedEmpties > 0) {
    body['damaged_empties'] = damagedEmpties;
  }
  if (capsMissing != null && capsMissing > 0) {
    body['caps_missing'] = capsMissing;
  }
  if (emptyCondition != null && emptyCondition.isNotEmpty) {
    body['empty_condition'] = emptyCondition;
  }
  return body;
}

class StopsController extends ChangeNotifier {
  StopsController({required ApiClient api}) : _api = api;

  final ApiClient _api;
  ApiClient get api => _api;

  Future<Map<String, dynamic>> issueCancelOtp(String stopId) async {
    return _api.issueCancelOtp(stopId);
  }

  Future<bool> assignRider({
    required String stopId,
    required String? riderId,
  }) async {
    _submitting = true;
    _notice = null;
    _noticeIsError = false;
    notifyListeners();
    try {
      await _api.assignStopRider(stopId: stopId, riderId: riderId);
      await load(stopId);
      _notice = riderId == null ? 'Rider unassigned' : 'Rider assigned';
      _noticeIsError = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _notice = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — दोबारा प्रयास करें',
              'Network unavailable — please try again',
            )
          : e.message;
      _noticeIsError = true;
      notifyListeners();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  StopDetailState _state = StopDetailState.loading;
  String? _error;
  Map<String, dynamic>? _stop;
  bool _submitting = false;
  String? _notice;
  bool _noticeIsError = false;

  StopDetailState get state => _state;
  String? get error => _error;
  Map<String, dynamic>? get stop => _stop;
  bool get submitting => _submitting;
  String? get notice => _notice;
  bool get noticeIsError => _noticeIsError;

  int get version => (_stop?['version'] as num?)?.toInt() ?? 1;
  String get status => (_stop?['status'] ?? 'pending') as String;

  /// F2: last cash-post failure was network (caller may queue offline).
  bool _networkFail = false;
  bool get lastWasNetwork => _networkFail;

  Future<void> load(String stopId) async {
    _state = StopDetailState.loading;
    _error = null;
    _notice = null;
    notifyListeners();
    try {
      _stop = await _api.getStop(stopId);
      _state = StopDetailState.loaded;
    } on ApiException catch (e) {
      if (e.isNetwork) {
        _state = StopDetailState.offline;
        _error = vtr(
          'नेटवर्क नहीं — Sync में कतारबद्ध होगा',
          'Network unavailable — updates will queue in Sync',
        );
      } else {
        _state = StopDetailState.error;
        _error = vtr(
          'स्टॉप लोड नहीं हुआ — दोबारा प्रयास करें',
          'Could not load stop — please try again',
        );
      }
    }
    notifyListeners();
  }

  /// Commits the triple. Returns true on success. 409 STALE_STOP surfaces
  /// a pull-fresh message; the caller reloads the route.
  Future<bool> commitTriple({
    required String stopId,
    required Map<String, dynamic> triple,
    String? idempotencyKey,
  }) async {
    _submitting = true;
    _notice = null;
    _networkFail = false;
    notifyListeners();
    try {
      final raw = await _api.postTriple(
        stopId: stopId,
        triple: triple,
        idempotencyKey: idempotencyKey ?? newIdempotencyKey(),
      );
      _stop = raw;
      _notice = vtr('हैंडओवर सुरक्षित हुआ', 'Handover saved');
      _noticeIsError = false;
      return true;
    } on ApiException catch (e) {
      _noticeIsError = true;
      _networkFail = e.isNetwork;
      if (e.code == 'STALE_STOP' || e.statusCode == 409) {
        _notice = vtr(
          'स्टॉप बदल गया — नया रूट लोड करें',
          'Stop updated elsewhere — please refresh route',
        );
      } else if (e.isNetwork) {
        _notice = vtr(
          'नेटवर्क नहीं — Sync में कतारबद्ध करें',
          'Network unavailable — queue in Sync',
        );
      } else {
        _notice = e.message;
      }
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Completes PoD. GPS drift never blocks: a >200 m flag comes back on the
  /// stop payload for admin review; the delivery still completes.
  Future<bool> completePod({
    required String stopId,
    required String deliveryOtp,
    required int emptiesCount,
    required int cashPaise,
    bool sealOk = true,
    double? lat,
    double? lng,
    int? fullsGiven,
    int? damagedEmpties,
    int? capsMissing,
    String? emptyCondition,
    bool unpaidToday = false,
  }) async {
    _submitting = true;
    _notice = null;
    _networkFail = false;
    notifyListeners();
    try {
      final pod = buildPodBody(
        deliveryOtp: deliveryOtp,
        emptiesCount: emptiesCount,
        cashPaise: cashPaise,
        sealOk: sealOk,
        lat: lat,
        lng: lng,
        fullsGiven: fullsGiven,
        damagedEmpties: damagedEmpties,
        capsMissing: capsMissing,
        emptyCondition: emptyCondition,
        unpaidToday: unpaidToday,
      );
      final raw = await _api.postPod(stopId: stopId, pod: pod);
      _stop = raw;
      _notice = vtr('डिलीवरी पूरी हुई', 'Delivery complete');
      _noticeIsError = false;
      return true;
    } on ApiException catch (e) {
      _noticeIsError = true;
      _networkFail = e.isNetwork;
      if (e.isNetwork) {
        // Offline enqueue is a valid outcome, not an error: the handover
        // sheet emits the info toast once the outbox accepts the PoD.
        _notice = 'Saved offline · Ready to sync';
        _noticeIsError = false;
      } else if (e.statusCode == 404 || e.code == 'NOT_FOUND') {
        _notice = vtr(
          'गलत डिलीवरी OTP — ग्राहक से जांच कर फिर प्रयास करें',
          'Wrong delivery OTP. Please check with customer and try again.',
        );
      } else {
        _notice = e.message.isNotEmpty
            ? e.message
            : vtr('डिलीवरी पूरी नहीं हुई', 'Delivery completion failed.');
      }
      return false;
    } catch (e) {
      _noticeIsError = true;
      _notice = e.toString().replaceFirst('Exception: ', '');
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Reports a delivery failure / RTO (Door Locked, Unreachable, Refused, etc.)
  Future<bool> failStop({
    required String stopId,
    required String reasonCode,
    String note = '',
  }) async {
    _submitting = true;
    _notice = null;
    notifyListeners();
    try {
      final raw = await _api.failStop(
        stopId: stopId,
        reasonCode: reasonCode,
        note: note,
      );
      _stop = raw;
      _notice = 'Delivery issue recorded ($reasonCode)';
      _noticeIsError = false;
      return true;
    } on ApiException catch (e) {
      _noticeIsError = true;
      _notice = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — दोबारा प्रयास करें',
              'Network unavailable — please try again',
            )
          : e.message;
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  void clearNotice() {
    _notice = null;
    _noticeIsError = false;
    notifyListeners();
  }

  /// F8: empty-jar pickup for a return stop. Reloads the stop so the card
  /// flips to done; 409 (already picked) counts as settled truth.
  Future<bool> completePickup({
    required String returnId,
    required String stopId,
    required int emptiesCollected,
    required int capsMissing,
  }) async {
    _submitting = true;
    _notice = null;
    notifyListeners();
    try {
      await _api.pickupReturn(
        returnId: returnId,
        emptiesCollected: emptiesCollected,
        capsMissing: capsMissing,
      );
      await load(stopId);
      _notice = vtr('खाली जार दर्ज हो गए', 'Empties recorded');
      _noticeIsError = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (e.code == 'STATE_CONFLICT' || e.statusCode == 409) {
        await load(stopId);
        _notice = 'Pickup already recorded';
        _noticeIsError = false;
        notifyListeners();
        return true;
      }
      _noticeIsError = true;
      _notice = e.isNetwork
          ? vtr(
              'नेटवर्क नहीं — दोबारा प्रयास करें',
              'Network unavailable — please try again',
            )
          : e.message;
      notifyListeners();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }

  /// Live remainder for the one-tap cash button: the server 422s anything
  /// above it as OVERPAY, so the button posts this (falls back to the card
  /// total when unreadable — the server still guards).
  Future<int?> amountDue(String orderId) async {
    try {
      final inv = await _api.invoiceApi(orderId);
      return (inv['amount_due'] as num?)?.toInt();
    } on ApiException {
      return null;
    }
  }

  /// F2: one-tap cash post → money truth (payment row + dues reconcile).
  /// Returns true when cash is truth (posted now, or 409 already-paid —
  /// same outcome, stop reloaded so the badge flips). Network failure
  /// returns false with [lastWasNetwork] set; the caller queues offline.
  Future<bool> postCash({
    required String stopId,
    required int amountPaise,
  }) async {
    _submitting = true;
    _notice = null;
    _networkFail = false;
    notifyListeners();
    try {
      await _api.postStopCash(stopId: stopId, amountPaise: amountPaise);
      await load(stopId);
      _notice = vtr('कैश दर्ज हो गया', 'Cash recorded');
      _noticeIsError = false;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      if (e.code == 'STATE_CONFLICT' || e.statusCode == 409) {
        await load(stopId);
        _notice = 'Cash already recorded';
        _noticeIsError = false;
        notifyListeners();
        return true;
      }
      _networkFail = e.isNetwork;
      _noticeIsError = true;
      _notice = e.isNetwork
          ? 'Network unavailable — queue cash in Sync'
          : e.message;
      notifyListeners();
      return false;
    } finally {
      _submitting = false;
      notifyListeners();
    }
  }
}
