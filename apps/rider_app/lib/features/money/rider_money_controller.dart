import 'package:flutter/foundation.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show newIdempotencyKey, friendlyErrorText;

import '../../core/api_client.dart';

enum RiderMoneyFilter { all, requested, unpaid, paid }

@immutable
class RiderMoneySummary {
  const RiderMoneySummary({
    required this.dutyStatus,
    required this.totalPendingDuesPaise,
    required this.duesCollectedTodayPaise,
    required this.deliveryCashTodayPaise,
    required this.totalCashCollectedTodayPaise,
    required this.requestedCount,
    required this.unpaidCount,
    required this.paidTodayCount,
    required this.vendorInHandPaise,
  });

  final String dutyStatus;
  final int totalPendingDuesPaise;
  final int duesCollectedTodayPaise;
  final int deliveryCashTodayPaise;
  final int totalCashCollectedTodayPaise;
  final int requestedCount;
  final int unpaidCount;
  final int paidTodayCount;
  final int vendorInHandPaise;

  factory RiderMoneySummary.fromJson(Map<String, dynamic> j) =>
      RiderMoneySummary(
        dutyStatus: (j['duty_status'] ?? 'on_duty').toString(),
        totalPendingDuesPaise: _int(j['total_pending_dues_paise']),
        duesCollectedTodayPaise: _int(j['dues_collected_today_paise']),
        deliveryCashTodayPaise: _int(j['delivery_cash_today_paise']),
        totalCashCollectedTodayPaise: _int(
          j['total_cash_collected_today_paise'],
        ),
        requestedCount: _int(j['requested_count']),
        unpaidCount: _int(j['unpaid_count']),
        paidTodayCount: _int(j['paid_today_count']),
        vendorInHandPaise: _int(j['vendor_in_hand_paise']),
      );
}

@immutable
class ActivePickupRequestInfo {
  const ActivePickupRequestInfo({
    required this.id,
    required this.requestedAmountPaise,
    required this.hasVerificationCode,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final int requestedAmountPaise;
  final bool hasVerificationCode;
  final String note;
  final String createdAt;

  static ActivePickupRequestInfo? fromJson(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return ActivePickupRequestInfo(
      id: id,
      requestedAmountPaise: _int(raw['requested_amount_paise']),
      hasVerificationCode: raw['has_verification_code'] == true,
      note: (raw['note'] ?? '').toString(),
      createdAt: (raw['created_at'] ?? '').toString(),
    );
  }
}

@immutable
class RiderMoneyCustomer {
  const RiderMoneyCustomer({
    required this.customerId,
    required this.name,
    required this.phone,
    required this.address,
    required this.origin,
    required this.isSubscribed,
    required this.heldJars,
    required this.duesPaise,
    this.advancePaise = 0,
    required this.paidTodayPaise,
    required this.duesPaidTodayPaise,
    required this.paymentState,
    this.lastCollectedAt,
    this.activeRequest,
  });

  final String customerId;
  final String name;
  final String phone;
  final String address;
  final String origin;
  final bool isSubscribed;
  final int heldJars;
  final int duesPaise;
  final int advancePaise;
  final int paidTodayPaise;
  final int duesPaidTodayPaise;
  final String paymentState;
  final String? lastCollectedAt;
  final ActivePickupRequestInfo? activeRequest;

  bool get hasOpenRequest => activeRequest != null && duesPaise > 0;
  bool get hasDues => duesPaise > 0;
  bool get paidToday => paidTodayPaise > 0 || paymentState == 'paid_today';

  factory RiderMoneyCustomer.fromJson(Map<String, dynamic> j) =>
      RiderMoneyCustomer(
        customerId: (j['customer_id'] ?? '').toString(),
        name: (j['name'] ?? 'Customer').toString(),
        phone: (j['phone'] ?? '').toString(),
        address: (j['address'] ?? 'Delivery address').toString(),
        origin: (j['origin'] ?? 'app').toString(),
        isSubscribed: j['is_subscribed'] == true,
        heldJars: _int(j['held_jars']),
        duesPaise: _int(j['dues_paise']),
        advancePaise: _int(j['advance_paise']),
        paidTodayPaise: _int(j['paid_today_paise']),
        duesPaidTodayPaise: _int(j['dues_paid_today_paise']),
        paymentState: (j['payment_state'] ?? 'clear').toString(),
        lastCollectedAt: j['last_collected_at']?.toString(),
        activeRequest: ActivePickupRequestInfo.fromJson(j['active_request']),
      );
}

@immutable
class DuesReceiptItem {
  const DuesReceiptItem({
    required this.id,
    required this.customerId,
    required this.customerName,
    required this.collectorName,
    required this.actorRole,
    required this.amountPaise,
    required this.duesAfterPaise,
    required this.verifiedWithCode,
    required this.note,
    required this.createdAt,
  });

  final String id;
  final String customerId;
  final String customerName;
  final String collectorName;
  final String actorRole;
  final int amountPaise;
  final int duesAfterPaise;
  final bool verifiedWithCode;
  final String note;
  final String createdAt;

  factory DuesReceiptItem.fromJson(Map<String, dynamic> j) => DuesReceiptItem(
    id: (j['id'] ?? '').toString(),
    customerId: (j['customer_id'] ?? '').toString(),
    customerName: (j['customer_name'] ?? 'Customer').toString(),
    collectorName: (j['collector_name'] ?? 'Delivery partner').toString(),
    actorRole: (j['actor_role'] ?? 'rider').toString(),
    amountPaise: _int(j['amount_paise']),
    duesAfterPaise: _int(j['dues_after_paise']),
    verifiedWithCode:
        j['verified_with_code'] == true || _int(j['verified_with_code']) == 1,
    note: (j['note'] ?? '').toString(),
    createdAt: (j['created_at'] ?? '').toString(),
  );
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

class RiderMoneyController extends ChangeNotifier {
  RiderMoneyController({required this.api});

  final ApiClient api;

  bool _loading = true;
  bool _submitting = false;
  String? _error;
  RiderMoneySummary? _summary;
  List<RiderMoneyCustomer> _customers = const [];
  List<DuesReceiptItem> _recentCollections = const [];
  RiderMoneyFilter _filter = RiderMoneyFilter.all;
  String _query = '';
  bool _disposed = false;

  bool get loading => _loading;
  bool get submitting => _submitting;
  String? get error => _error;
  RiderMoneySummary? get summary => _summary;
  List<RiderMoneyCustomer> get customers => _customers;
  List<DuesReceiptItem> get recentCollections => _recentCollections;
  RiderMoneyFilter get filter => _filter;
  String get query => _query;

  List<RiderMoneyCustomer> get filteredCustomers {
    final q = _query.trim().toLowerCase();
    return _customers.where((c) {
      final matchesFilter = switch (_filter) {
        RiderMoneyFilter.all => true,
        RiderMoneyFilter.requested => c.hasOpenRequest,
        RiderMoneyFilter.unpaid => c.hasDues,
        RiderMoneyFilter.paid => c.paidToday,
      };
      if (!matchesFilter) return false;
      if (q.isEmpty) return true;
      return c.name.toLowerCase().contains(q) ||
          c.phone.toLowerCase().contains(q) ||
          c.address.toLowerCase().contains(q);
    }).toList();
  }

  void setFilter(RiderMoneyFilter f) {
    if (_filter == f) return;
    _filter = f;
    _notify();
  }

  void setQuery(String q) {
    if (_query == q) return;
    _query = q;
    _notify();
  }

  Future<void> load({bool silent = false}) async {
    if (!silent) {
      _loading = true;
      _error = null;
      _notify();
    }
    try {
      final raw = await api.getRiderMoneyPos();
      final sMap = raw['summary'];
      _summary = sMap is Map
          ? RiderMoneySummary.fromJson(Map<String, dynamic>.from(sMap))
          : null;
      final cList = (raw['customers'] as List?) ?? const [];
      _customers = cList
          .whereType<Map>()
          .map((e) => RiderMoneyCustomer.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      final rList = (raw['recent_collections'] as List?) ?? const [];
      _recentCollections = rList
          .whereType<Map>()
          .map((e) => DuesReceiptItem.fromJson(Map<String, dynamic>.from(e)))
          .toList();
      _error = null;
    } catch (e) {
      _error = friendlyErrorText(e);
    } finally {
      _loading = false;
      _notify();
    }
  }

  /// Collects cash dues strictly bounded by customer.duesPaise and reloads.
  Future<Map<String, dynamic>> collectCash({
    required RiderMoneyCustomer customer,
    required int amountPaise,
    String? verificationCode,
    String? note,
  }) async {
    if (_submitting) {
      throw const FormatException('Already submitting');
    }
    if (customer.duesPaise <= 0) {
      throw const FormatException('Customer has no pending dues.');
    }
    if (amountPaise <= 0 || amountPaise > customer.duesPaise) {
      throw FormatException(
        'Amount cannot exceed pending dues (₹${customer.duesPaise ~/ 100}).',
      );
    }
    _submitting = true;
    _notify();
    try {
      final res = await api.collectDuesCash(
        customerId: customer.customerId,
        amountPaise: amountPaise,
        requestId: customer.activeRequest?.id,
        verificationCode: verificationCode,
        note: note,
        idempotencyKey: newIdempotencyKey(),
      );
      await load(silent: true);
      return res;
    } finally {
      _submitting = false;
      _notify();
    }
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}
