// Customers: today's route grouped by customer (server groups stops —
// the app never invents groupings). Search + detail (stops + totals).

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';

@immutable
class CustomerStop {
  const CustomerStop({
    required this.stopId,
    required this.seq,
    required this.status,
    this.orderId,
  });

  final String stopId;
  final int seq;
  final String status;
  final String? orderId;

  static CustomerStop fromJson(Map<String, dynamic> j) => CustomerStop(
    stopId: (j['stop_id'] ?? '') as String,
    seq: (j['seq'] as num?)?.toInt() ?? 0,
    status: (j['status'] ?? 'pending') as String,
    orderId: j['order_id'] as String?,
  );
}

@immutable
class VendorDuesPickup {
  const VendorDuesPickup({
    required this.id,
    required this.requestedAmountPaise,
    this.note = '',
    this.createdAt = '',
  });

  final String id;
  final int requestedAmountPaise;
  final String note;
  final String createdAt;

  static VendorDuesPickup? tryFromJson(Object? raw) {
    if (raw is! Map<String, dynamic>) return null;
    final id = (raw['id'] ?? '').toString();
    final amt = (raw['requested_amount_paise'] as num?)?.toInt() ?? 0;
    if (id.isEmpty || amt <= 0) return null;
    return VendorDuesPickup(
      id: id,
      requestedAmountPaise: amt,
      note: (raw['note'] ?? '').toString(),
      createdAt: (raw['created_at'] ?? '').toString(),
    );
  }
}

@immutable
class VendorCustomer {
  const VendorCustomer({
    required this.id,
    required this.name,
    this.phone,
    required this.stops,
    required this.fullsExpected,
    required this.emptiesExpected,
    required this.done,
    this.held = 0,
    this.duesPaise = 0,
    this.advancePaise = 0,
    this.containerPaise = 0,
    this.hasCustomRate = false,
    this.dailyLimit = 10,
    this.isOffice = false,
    this.isOfflineCustomer = false,
    this.createdVia = 'app',
    this.isVendorCreated = false,
    this.address = '',
    this.pincode = '',
    this.billingCycle = 'monthly',
    this.paidThroughDate,
    this.paidDaysRemaining = 0,
    this.dailyRatePaise = 0,
    this.subscriptionId,
    this.subscriptionStatus,
    this.subscriptionSchedule = 'daily',
    this.subscriptionQty = 1,
    this.subscriptionSkuMix = 'container',
    this.billingMode = 'monthly_postpaid',
    this.pendingDuesPickup,
  });

  final String id;
  final String name;
  final String? phone;
  final List<CustomerStop> stops;
  final int fullsExpected;
  final int emptiesExpected;
  final int done;

  final int held;
  final int duesPaise;
  final int advancePaise;
  final int containerPaise;
  final bool hasCustomRate;
  final int dailyLimit;
  final bool isOffice;
  final bool isOfflineCustomer;
  final String createdVia;
  final bool isVendorCreated;
  final String address;
  final String pincode;
  final String billingCycle;
  final String? paidThroughDate;
  final int paidDaysRemaining;
  final int dailyRatePaise;
  final String? subscriptionId;
  final String? subscriptionStatus;
  final String subscriptionSchedule;
  final int subscriptionQty;
  final String subscriptionSkuMix;
  final String billingMode;
  final VendorDuesPickup? pendingDuesPickup;

  bool get hasActiveSubscription => subscriptionStatus == 'active';

  int get total => stops.length;
  int get pending => total - done;

  static VendorCustomer fromJson(Map<String, dynamic> j) => VendorCustomer(
    id: (j['customer_id'] ?? '') as String,
    name: (j['customer_name'] ?? j['customer_id'] ?? 'Customer') as String,
    phone: j['customer_phone'] as String?,
    stops: ((j['stops'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(CustomerStop.fromJson)
        .toList(),
    fullsExpected: (j['fulls_exp'] as num?)?.toInt() ?? 0,
    emptiesExpected: (j['empties_exp'] as num?)?.toInt() ?? 0,
    done: (j['done'] as num?)?.toInt() ?? 0,
    held: (j['held'] as num?)?.toInt() ?? 0,
    duesPaise: (j['dues'] as num?)?.toInt() ?? 0,
    advancePaise: (j['advance_paise'] as num?)?.toInt() ?? 0,
    containerPaise:
        (j['container_paise'] as num?)?.toInt() ??
        (j['refill_paise'] as num?)?.toInt() ??
        0,
    hasCustomRate: j['has_custom_rate'] == true,
    dailyLimit: (j['daily_jar_limit'] as num?)?.toInt() ?? 10,
    isOffice: j['is_office'] == true,
    isOfflineCustomer: j['is_offline_customer'] == true,
    createdVia:
        (j['created_via'] as String?) ??
        (j['is_offline_customer'] == true ? 'vendor' : 'app'),
    isVendorCreated:
        j['is_vendor_created'] == true ||
        j['created_via'] == 'vendor' ||
        j['is_offline_customer'] == true,
    address: (j['customer_address'] as String?) ?? '',
    pincode: (j['customer_pincode'] as String?) ?? '',
    billingCycle: (j['billing_cycle'] as String?) ?? 'monthly',
    paidThroughDate: j['paid_through_date'] as String?,
    paidDaysRemaining: (j['paid_days_remaining'] as num?)?.toInt() ?? 0,
    dailyRatePaise: (j['daily_rate_paise'] as num?)?.toInt() ?? 0,
    subscriptionId: j['subscription_id'] as String?,
    subscriptionStatus: j['subscription_status'] as String?,
    subscriptionSchedule: (j['subscription_schedule'] as String?) ?? 'daily',
    subscriptionQty: (j['subscription_qty'] as num?)?.toInt() ?? 1,
    subscriptionSkuMix: (j['subscription_sku_mix'] as String?) ?? 'container',
    billingMode: (j['billing_mode'] as String?) ?? 'monthly_postpaid',
    pendingDuesPickup: VendorDuesPickup.tryFromJson(j['pending_dues_pickup']),
  );
}

enum CustomersState { loading, loaded, empty, error, offline }

enum CustomerOriginFilter { all, vendorAdded, appUsers }

class CustomersController extends ChangeNotifier {
  CustomersController({required ApiClient api}) : _api = api;

  final ApiClient _api;
  ApiClient get api => _api;

  CustomersState _state = CustomersState.loading;
  String? _error;
  List<VendorCustomer> _items = const [];
  String _query = '';
  CustomerOriginFilter _originFilter = CustomerOriginFilter.all;
  int? _defaultContainerPaise;

  CustomersState get state => _state;
  String? get error => _error;
  String get query => _query;
  CustomerOriginFilter get originFilter => _originFilter;
  int? get defaultContainerPaise => _defaultContainerPaise;

  List<VendorCustomer> get items {
    Iterable<VendorCustomer> list = _items;
    switch (_originFilter) {
      case CustomerOriginFilter.vendorAdded:
        list = list.where((c) => c.isVendorCreated);
      case CustomerOriginFilter.appUsers:
        list = list.where((c) => !c.isVendorCreated);
      case CustomerOriginFilter.all:
        break;
    }
    if (_query.isEmpty) return list.toList(growable: false);
    final q = _query.toLowerCase();
    return list
        .where(
          (c) =>
              c.name.toLowerCase().contains(q) ||
              c.id.toLowerCase().contains(q) ||
              (c.phone ?? '').contains(q),
        )
        .toList(growable: false);
  }

  void setOriginFilter(CustomerOriginFilter filter) {
    if (_originFilter == filter) return;
    _originFilter = filter;
    notifyListeners();
  }

  void setQuery(String q) {
    _query = q.trim();
    notifyListeners();
  }

  Future<void> load() async {
    _state = CustomersState.loading;
    _error = null;
    notifyListeners();
    try {
      final raw = await _api.vendorCustomers();
      try {
        final prof = await _api.vendorProfile();
        final dp =
            (prof['default_container_paise'] as num?)?.toInt() ??
            (prof['customer_sell_paise'] as num?)?.toInt();
        if (dp != null && dp >= 2000) _defaultContainerPaise = dp;
      } catch (_) {}
      final list = (raw['customers'] as List?) ?? const [];
      _items = list
          .whereType<Map<String, dynamic>>()
          .map(VendorCustomer.fromJson)
          .toList();
      _state = _items.isEmpty ? CustomersState.empty : CustomersState.loaded;
    } on ApiException catch (e) {
      if (e.isNetwork) {
        _state = CustomersState.offline;
        _error = 'No network connection — please retry';
      } else {
        _state = CustomersState.error;
        _error = 'Could not load customers';
      }
    }
    notifyListeners();
  }

  Future<Map<String, dynamic>> addCustomer({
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
    final res = await _api.addVendorCustomer(
      name: name,
      phone: phone,
      address: address,
      pincode: pincode,
      lat: lat,
      lng: lng,
      containerPaise: containerPaise,
      openingHeld: openingHeld,
      openingDuesPaise: openingDuesPaise,
      startSubscription: startSubscription,
      isOffice: isOffice,
      scheduleType: scheduleType,
      subQty: subQty,
      subSkuMix: subSkuMix,
      billingCycle: billingCycle,
      initialPaidDays: initialPaidDays,
    );
    await load();
    return res;
  }

  Future<void> deleteCustomer(String customerId) async {
    await _api.deleteCustomer(customerId);
    await load();
  }

  Future<void> collectCustomerDues(
    String customerId, {
    int? amountPaise,
  }) async {
    await _api.collectCustomerDues(customerId, amountPaise: amountPaise);
    await load();
  }

  Future<void> markDailyDelivery({
    required String customerId,
    required bool delivered,
    int fullsGiven = 1,
    int emptiesReturned = 0,
    bool paidToday = true,
    int cashPaise = 0,
  }) async {
    await _api.markDailyDelivery(
      customerId: customerId,
      delivered: delivered,
      fullsGiven: fullsGiven,
      emptiesReturned: emptiesReturned,
      paidToday: paidToday,
      cashPaise: cashPaise,
    );
    await load();
  }

  Future<void> recordPaymentDays({
    required String customerId,
    int daysPaid = 0,
    int cashPaise = 0,
    String? billingCycle,
    bool settleDues = true,
  }) async {
    await _api.recordPaymentDays(
      customerId: customerId,
      daysPaid: daysPaid,
      cashPaise: cashPaise,
      billingCycle: billingCycle,
      settleDues: settleDues,
    );
    await load();
  }

  Future<void> updateRate({
    required String customerId,
    required int containerPaise,
  }) async {
    await _api.updateCustomerRate(
      customerId: customerId,
      containerPaise: containerPaise,
    );
    await load();
  }

  Future<void> updateDailyLimit({
    required String customerId,
    required int dailyLimit,
  }) async {
    await _api.updateCustomerDailyLimit(
      customerId: customerId,
      dailyLimit: dailyLimit,
    );
    await load();
  }

  Future<void> setOfficeFlag({
    required String customerId,
    required bool isOffice,
  }) async {
    await _api.setCustomerOffice(customerId: customerId, isOffice: isOffice);
    await load();
  }

  Future<void> editCustomer({
    required String customerId,
    String? name,
    String? phone,
    String? address,
    String? pincode,
  }) async {
    await _api.editCustomer(
      customerId: customerId,
      name: name,
      phone: phone,
      address: address,
      pincode: pincode,
    );
    await load();
  }

  Future<Map<String, dynamic>> upsertSubscription({
    required String customerId,
    required String status,
    required int qty,
    required String scheduleType,
    required String skuMix,
    required String billingCycle,
    required String billingMode,
    int paidDays = 0,
  }) async {
    final res = await _api.upsertCustomerSubscription(
      customerId: customerId,
      status: status,
      qty: qty,
      scheduleType: scheduleType,
      skuMix: skuMix,
      billingCycle: billingCycle,
      billingMode: billingMode,
      paidDays: paidDays,
    );
    await load();
    return res;
  }
}
