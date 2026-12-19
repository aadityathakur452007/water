import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show TextEditingController;
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';

enum DailySheetState { loading, loaded, error }

enum DailySheetFilter { all, vendor, app, subscribed }

class DailySheetCustomerRow {
  DailySheetCustomerRow({
    required this.customerId,
    required this.name,
    this.phone,
    required this.createdVia,
    required this.isVendorCreated,
    required this.isOfflineCustomer,
    this.subscriptionStatus,
    required this.subscriptionQty,
    required this.subscriptionSkuMix,
    required this.billingCycle,
    required this.paidDaysRemaining,
    required this.refillPaise,
    required this.containerPaise,
    required this.held,
    required this.duesPaise,
    required this.todayDeliveredJars,
    required this.todayExtraJars,
    required this.todayEmpties,
    required this.todayCashPaise,
    required this.todayUpiPaise,
    required this.todayUdhaarPaise,
  }) : draftPaymentMode = 'cash',
       draftSku = subscriptionSkuMix == 'refill'
           ? 'refill_20l'
           : 'container_20l';

  final String customerId;
  final String name;
  final String? phone;
  final String createdVia;
  final bool isVendorCreated;
  final bool isOfflineCustomer;
  final String? subscriptionStatus;
  final int subscriptionQty;
  final String subscriptionSkuMix;
  final String billingCycle;
  final int paidDaysRemaining;
  final int refillPaise;
  final int containerPaise;
  final int held;
  final int duesPaise;
  final int todayDeliveredJars;
  final int todayExtraJars;
  final int todayEmpties;
  final int todayCashPaise;
  final int todayUpiPaise;
  final int todayUdhaarPaise;

  // Editable spreadsheet draft state. COD derive (046): the only money
  // input is cash actually received (any tender); the backend applies it
  // charge -> dues -> advance. draftPaymentMode is tender only (cash|upi).
  int draftDeliveryQty = 0;
  int draftExtraQty = 0;
  int draftEmpties = 0;
  String draftSku;
  String draftPaymentMode;
  final TextEditingController collectedCtrl = TextEditingController();

  int get draftCollectedPaise =>
      (int.tryParse(collectedCtrl.text.trim()) ?? 0) * 100;
  set draftCollectedPaise(int paise) =>
      collectedCtrl.text = paise > 0 ? '${paise ~/ 100}' : '';

  bool get isDirty =>
      draftDeliveryQty > 0 ||
      draftExtraQty > 0 ||
      draftEmpties > 0 ||
      draftCollectedPaise > 0;

  int get unitPaise =>
      draftSku == 'container_20l' ? containerPaise : refillPaise;

  int get draftDeliveryChargePaise => draftDeliveryQty * unitPaise;

  int get draftExtraChargePaise => draftExtraQty * unitPaise;

  int get draftTotalPaise => draftDeliveryChargePaise + draftExtraChargePaise;

  int get draftCashPaise {
    if (draftPaymentMode != 'cash') return 0;
    return draftCollectedPaise + draftExtraChargePaise;
  }

  int get draftUpiPaise {
    if (draftPaymentMode != 'upi') return 0;
    return draftCollectedPaise + draftExtraChargePaise;
  }

  int get draftUdhaarPaise {
    final shortfall = draftDeliveryChargePaise - draftCollectedPaise;
    return shortfall > 0 ? shortfall : 0;
  }

  void disposeCollected() => collectedCtrl.dispose();

  static DailySheetCustomerRow fromJson(Map<String, dynamic> j) =>
      DailySheetCustomerRow(
        customerId: (j['customer_id'] ?? '') as String,
        name: (j['name'] ?? 'Customer') as String,
        phone: j['phone'] as String?,
        createdVia: (j['created_via'] as String?) ?? 'app',
        isVendorCreated: j['is_vendor_created'] == true,
        isOfflineCustomer: j['is_offline_customer'] == true,
        subscriptionStatus: j['subscription_status'] as String?,
        subscriptionQty: (j['subscription_qty'] as num?)?.toInt() ?? 1,
        subscriptionSkuMix:
            (j['subscription_sku_mix'] as String?) ?? 'container',
        billingCycle: (j['billing_cycle'] as String?) ?? 'monthly',
        paidDaysRemaining: (j['paid_days_remaining'] as num?)?.toInt() ?? 0,
        refillPaise: (j['refill_paise'] as num?)?.toInt() ?? 0,
        containerPaise: (j['container_paise'] as num?)?.toInt() ?? 0,
        held: (j['held'] as num?)?.toInt() ?? 0,
        duesPaise: (j['dues_paise'] as num?)?.toInt() ?? 0,
        todayDeliveredJars: (j['today_delivered_jars'] as num?)?.toInt() ?? 0,
        todayExtraJars: (j['today_extra_jars'] as num?)?.toInt() ?? 0,
        todayEmpties: (j['today_empties'] as num?)?.toInt() ?? 0,
        todayCashPaise: (j['today_cash_paise'] as num?)?.toInt() ?? 0,
        todayUpiPaise: (j['today_upi_paise'] as num?)?.toInt() ?? 0,
        todayUdhaarPaise: (j['today_udhaar_paise'] as num?)?.toInt() ?? 0,
      );
}

class DraftGuestOrder {
  DraftGuestOrder({
    required this.idempotencyKey,
    required this.saleKind,
    required this.customerLabel,
    required this.sku,
    required this.qty,
    required this.emptiesReturned,
    required this.unitPaise,
    required this.paymentMode,
    this.note = '',
  });

  final String idempotencyKey;
  final String saleKind; // guest_order | extra_order
  final String customerLabel;
  final String sku;
  final int qty;
  final int emptiesReturned;
  final int unitPaise;
  final String paymentMode; // cash | upi | udhaar
  final String note;

  int get totalPaise => qty * unitPaise;
  int get cashPaise => paymentMode == 'cash' ? totalPaise : 0;
  int get upiPaise => paymentMode == 'upi' ? totalPaise : 0;
  int get udhaarPaise => paymentMode == 'udhaar' ? totalPaise : 0;

  Map<String, dynamic> toPayload() => {
    'sale_kind': saleKind,
    'customer_label': customerLabel,
    'sku': sku,
    'qty': qty,
    'empties_returned': emptiesReturned,
    'unit_paise': unitPaise,
    'payment_mode': paymentMode,
    'note': note,
    'idempotency_key': idempotencyKey,
  };
}

class SavedCounterSale {
  const SavedCounterSale({
    required this.id,
    required this.saleKind,
    this.customerId,
    required this.customerLabel,
    required this.sku,
    required this.qty,
    required this.totalPaise,
    required this.paymentMode,
    required this.recordedByRole,
  });

  final String id;
  final String saleKind;
  final String? customerId;
  final String customerLabel;
  final String sku;
  final int qty;
  final int totalPaise;
  final String paymentMode;
  final String recordedByRole;

  static SavedCounterSale fromJson(Map<String, dynamic> j) => SavedCounterSale(
    id: (j['id'] ?? '') as String,
    saleKind: (j['sale_kind'] ?? 'guest_order') as String,
    customerId: j['customer_id'] as String?,
    customerLabel: (j['customer_label'] ?? '') as String,
    sku: (j['sku'] ?? 'refill_20l') as String,
    qty: (j['qty'] as num?)?.toInt() ?? 1,
    totalPaise: (j['total_paise'] as num?)?.toInt() ?? 0,
    paymentMode: (j['payment_mode'] ?? 'cash') as String,
    recordedByRole: (j['recorded_by_role'] ?? 'vendor') as String,
  );
}

class DailySheetController extends ChangeNotifier {
  DailySheetController({required this.api});

  final ApiClient api;
  static const _uuid = Uuid();

  DailySheetState _state = DailySheetState.loading;
  String? _error;
  bool _saving = false;
  String _date = '';
  DailySheetFilter _filter = DailySheetFilter.all;
  String _query = '';
  List<DailySheetCustomerRow> _rows = const [];
  List<SavedCounterSale> _savedSales = const [];
  final List<DraftGuestOrder> _draftGuests = [];
  Map<String, int> _savedTotals = const {};

  DailySheetState get state => _state;
  String? get error => _error;
  bool get saving => _saving;
  String get date => _date;
  DailySheetFilter get filter => _filter;
  List<SavedCounterSale> get savedSales => _savedSales;
  List<DraftGuestOrder> get draftGuests => List.unmodifiable(_draftGuests);
  Map<String, int> get savedTotals => _savedTotals;

  List<DailySheetCustomerRow> get visibleRows {
    Iterable<DailySheetCustomerRow> items = _rows;
    switch (_filter) {
      case DailySheetFilter.vendor:
        items = items.where((r) => r.isVendorCreated);
      case DailySheetFilter.app:
        items = items.where((r) => !r.isVendorCreated);
      case DailySheetFilter.subscribed:
        items = items.where((r) => r.subscriptionStatus == 'active');
      case DailySheetFilter.all:
        break;
    }
    if (_query.isNotEmpty) {
      final q = _query.toLowerCase();
      items = items.where(
        (r) =>
            r.name.toLowerCase().contains(q) ||
            (r.phone ?? '').toLowerCase().contains(q),
      );
    }
    return items.toList(growable: false);
  }

  int get dirtyRowCount =>
      _rows.where((r) => r.isDirty).length + _draftGuests.length;

  int get draftTotalJars {
    var total = 0;
    for (final r in _rows) {
      total += r.draftDeliveryQty + r.draftExtraQty;
    }
    for (final g in _draftGuests) {
      total += g.qty;
    }
    return total;
  }

  int get draftCashPaise {
    var total = 0;
    for (final r in _rows) {
      total += r.draftCashPaise;
    }
    for (final g in _draftGuests) {
      total += g.cashPaise;
    }
    return total;
  }

  int get draftUpiPaise {
    var total = 0;
    for (final r in _rows) {
      total += r.draftUpiPaise;
    }
    for (final g in _draftGuests) {
      total += g.upiPaise;
    }
    return total;
  }

  int get draftUdhaarPaise {
    var total = 0;
    for (final r in _rows) {
      total += r.draftUdhaarPaise;
    }
    for (final g in _draftGuests) {
      total += g.udhaarPaise;
    }
    return total;
  }

  void setFilter(DailySheetFilter filter) {
    if (_filter == filter) return;
    _filter = filter;
    notifyListeners();
  }

  void setQuery(String q) {
    _query = q.trim();
    notifyListeners();
  }

  void updateRow(
    DailySheetCustomerRow row,
    void Function(DailySheetCustomerRow) mutate,
  ) {
    mutate(row);
    notifyListeners();
  }

  void addDraftGuest({
    required String saleKind,
    required String customerLabel,
    required String sku,
    required int qty,
    required int emptiesReturned,
    required int unitPaise,
    required String paymentMode,
    String note = '',
  }) {
    _draftGuests.add(
      DraftGuestOrder(
        idempotencyKey: _uuid.v4(),
        saleKind: saleKind,
        customerLabel: customerLabel.trim(),
        sku: sku,
        qty: qty,
        emptiesReturned: emptiesReturned,
        unitPaise: unitPaise,
        paymentMode: paymentMode,
        note: note.trim(),
      ),
    );
    notifyListeners();
  }

  void removeDraftGuest(String key) {
    _draftGuests.removeWhere((g) => g.idempotencyKey == key);
    notifyListeners();
  }

  void _applySnapshot(Map<String, dynamic> raw) {
    for (final r in _rows) {
      r.disposeCollected();
    }
    _date = (raw['date'] as String?) ?? '';
    _rows = ((raw['rows'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(DailySheetCustomerRow.fromJson)
        .toList();
    _savedSales = ((raw['counter_sales'] as List?) ?? const [])
        .whereType<Map<String, dynamic>>()
        .map(SavedCounterSale.fromJson)
        .toList();
    final totRaw = (raw['totals'] as Map<String, dynamic>?) ?? const {};
    _savedTotals = totRaw.map((k, v) => MapEntry(k, (v as num?)?.toInt() ?? 0));
  }

  Future<void> load({String? date}) async {
    _state = DailySheetState.loading;
    _error = null;
    notifyListeners();
    try {
      final raw = await api.vendorDailySheet(date: date);
      _applySnapshot(raw);
      _state = DailySheetState.loaded;
    } on ApiException catch (e) {
      _state = DailySheetState.error;
      _error = e.message.isNotEmpty ? e.message : 'Could not load daily sheet';
    } catch (_) {
      _state = DailySheetState.error;
      _error = 'Could not load daily sheet';
    }
    notifyListeners();
  }

  Future<bool> commit() async {
    if (_saving || dirtyRowCount == 0) return false;
    _saving = true;
    _error = null;
    notifyListeners();
    try {
      final custEntries = _rows
          .where((r) => r.isDirty)
          .map(
            (r) => {
              'customer_id': r.customerId,
              'delivery_qty': r.draftDeliveryQty,
              'extra_qty': r.draftExtraQty,
              'sku': r.draftSku,
              'empties_returned': r.draftEmpties,
              'payment_mode': r.draftPaymentMode,
              'collected_paise': r.draftCollectedPaise,
              'dues_collected_paise': 0,
            },
          )
          .toList();
      final guestEntries = _draftGuests.map((g) => g.toPayload()).toList();
      final raw = await api.commitDailySheet(
        date: _date.isEmpty ? null : _date,
        customerEntries: custEntries,
        guestEntries: guestEntries,
      );
      _draftGuests.clear();
      _applySnapshot(raw);
      _saving = false;
      _state = DailySheetState.loaded;
      notifyListeners();
      return true;
    } on ApiException catch (e) {
      _saving = false;
      _error = e.message.isNotEmpty ? e.message : 'Could not save entries';
      notifyListeners();
      return false;
    } catch (_) {
      _saving = false;
      _error = 'Could not save entries';
      notifyListeners();
      return false;
    }
  }
}
