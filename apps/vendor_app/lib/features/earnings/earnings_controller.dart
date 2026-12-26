// Earnings + Real D1 Analytics controller.

// ignore_for_file: prefer_initializing_formals

import 'package:flutter/foundation.dart';

import '../../core/api_client.dart';

enum EarningsState { loading, loaded, error, offline }

class DailyAnalyticsPoint {
  const DailyAnalyticsPoint({
    required this.date,
    required this.label,
    required this.cashPaise,
    required this.upiPaise,
    required this.udhaarPaise,
    required this.totalCollectedPaise,
    required this.jars,
    required this.guestJars,
    required this.extraJars,
    this.shodashaJars = 0,
    this.vendorOwnJars = 0,
    this.shodashaCollectedPaise = 0,
    this.vendorOwnCollectedPaise = 0,
    this.vendorShodashaSharePaise = 0,
    this.shodashaMarginPaise = 0,
    this.vendorNetPaise = 0,
  });

  final String date;
  final String label;
  final int cashPaise;
  final int upiPaise;
  final int udhaarPaise;
  final int totalCollectedPaise;
  final int jars;
  final int guestJars;
  final int extraJars;
  final int shodashaJars;
  final int vendorOwnJars;
  final int shodashaCollectedPaise;
  final int vendorOwnCollectedPaise;
  final int vendorShodashaSharePaise;
  final int shodashaMarginPaise;
  final int vendorNetPaise;

  static DailyAnalyticsPoint fromJson(Map<String, dynamic> j) =>
      DailyAnalyticsPoint(
        date: (j['date'] ?? '') as String,
        label: (j['label'] ?? '') as String,
        cashPaise: (j['cash_paise'] as num?)?.toInt() ?? 0,
        upiPaise: (j['upi_paise'] as num?)?.toInt() ?? 0,
        udhaarPaise: (j['udhaar_paise'] as num?)?.toInt() ?? 0,
        totalCollectedPaise: (j['total_collected_paise'] as num?)?.toInt() ?? 0,
        jars: (j['jars'] as num?)?.toInt() ?? 0,
        guestJars: (j['guest_jars'] as num?)?.toInt() ?? 0,
        extraJars: (j['extra_jars'] as num?)?.toInt() ?? 0,
        shodashaJars: (j['shodasha_jars'] as num?)?.toInt() ?? 0,
        vendorOwnJars: (j['vendor_own_jars'] as num?)?.toInt() ?? 0,
        shodashaCollectedPaise:
            (j['shodasha_collected_paise'] as num?)?.toInt() ?? 0,
        vendorOwnCollectedPaise:
            (j['vendor_own_collected_paise'] as num?)?.toInt() ?? 0,
        vendorShodashaSharePaise:
            (j['vendor_shodasha_share_paise'] as num?)?.toInt() ?? 0,
        shodashaMarginPaise: (j['shodasha_margin_paise'] as num?)?.toInt() ?? 0,
        vendorNetPaise: (j['vendor_net_paise'] as num?)?.toInt() ?? 0,
      );
}

class VendorAnalyticsData {
  const VendorAnalyticsData({
    required this.windowDays,
    required this.totalCollectedPaise,
    required this.prevCollectedPaise,
    required this.collectedDeltaPct,
    required this.cashCollectedPaise,
    required this.vendorCashPaise,
    required this.riderCashPaise,
    required this.upiCollectedPaise,
    required this.udhaarAddedPaise,
    required this.outstandingDuesPaise,
    required this.jarsHeld,
    required this.totalJars,
    required this.guestJars,
    required this.extraJars,
    required this.subscriptionJars,
    required this.appJars,
    required this.totalCustomers,
    required this.vendorCustomers,
    required this.shodashaCustomers,
    required this.activeSubscriptions,
    required this.newInWindow,
    required this.newPrevWindow,
    required this.newVendorInWindow,
    required this.newAppInWindow,
    required this.counterAndGuestPaise,
    required this.subscriptionPaise,
    required this.appOrderPaise,
    required this.dailySeries,
    this.shodashaJars = 0,
    this.vendorOwnJars = 0,
    this.shodashaCollectedPaise = 0,
    this.vendorOwnCollectedPaise = 0,
    this.vendorShodashaSharePaise = 0,
    this.shodashaMarginPaise = 0,
    this.vendorNetEarningsPaise = 0,
  });

  final int windowDays;
  final int totalCollectedPaise;
  final int prevCollectedPaise;
  final double collectedDeltaPct;
  final int cashCollectedPaise;
  final int vendorCashPaise;
  final int riderCashPaise;
  final int upiCollectedPaise;
  final int udhaarAddedPaise;
  final int outstandingDuesPaise;
  final int jarsHeld;
  final int totalJars;
  final int guestJars;
  final int extraJars;
  final int subscriptionJars;
  final int appJars;

  final int totalCustomers;
  final int vendorCustomers;
  final int shodashaCustomers;
  final int activeSubscriptions;
  final int newInWindow;
  final int newPrevWindow;
  final int newVendorInWindow;
  final int newAppInWindow;

  final int counterAndGuestPaise;
  final int subscriptionPaise;
  final int appOrderPaise;
  final List<DailyAnalyticsPoint> dailySeries;
  final int shodashaJars;
  final int vendorOwnJars;
  final int shodashaCollectedPaise;
  final int vendorOwnCollectedPaise;
  final int vendorShodashaSharePaise;
  final int shodashaMarginPaise;
  final int vendorNetEarningsPaise;

  static VendorAnalyticsData? tryParse(Map<String, dynamic> raw) {
    if (raw['summary'] is! Map || raw['daily_series'] is! List) return null;
    final s = Map<String, dynamic>.from(raw['summary'] as Map);
    final c = Map<String, dynamic>.from((raw['customers'] as Map?) ?? const {});
    final m = Map<String, dynamic>.from(
      (raw['collection_mix'] as Map?) ?? const {},
    );
    final series = (raw['daily_series'] as List)
        .whereType<Map<String, dynamic>>()
        .map(DailyAnalyticsPoint.fromJson)
        .toList();
    return VendorAnalyticsData(
      windowDays: (raw['window_days'] as num?)?.toInt() ?? 7,
      totalCollectedPaise: (s['total_collected_paise'] as num?)?.toInt() ?? 0,
      prevCollectedPaise: (s['prev_collected_paise'] as num?)?.toInt() ?? 0,
      collectedDeltaPct: (s['collected_delta_pct'] as num?)?.toDouble() ?? 0.0,
      cashCollectedPaise: (s['cash_collected_paise'] as num?)?.toInt() ?? 0,
      vendorCashPaise: (s['vendor_cash_paise'] as num?)?.toInt() ?? 0,
      riderCashPaise: (s['rider_cash_paise'] as num?)?.toInt() ?? 0,
      upiCollectedPaise: (s['upi_collected_paise'] as num?)?.toInt() ?? 0,
      udhaarAddedPaise: (s['udhaar_added_paise'] as num?)?.toInt() ?? 0,
      outstandingDuesPaise: (s['outstanding_dues_paise'] as num?)?.toInt() ?? 0,
      jarsHeld: (s['jars_held'] as num?)?.toInt() ?? 0,
      totalJars: (s['total_jars'] as num?)?.toInt() ?? 0,
      guestJars: (s['guest_jars'] as num?)?.toInt() ?? 0,
      extraJars: (s['extra_jars'] as num?)?.toInt() ?? 0,
      subscriptionJars: (s['subscription_jars'] as num?)?.toInt() ?? 0,
      appJars: (s['app_jars'] as num?)?.toInt() ?? 0,
      totalCustomers: (c['total'] as num?)?.toInt() ?? 0,
      vendorCustomers: (c['vendor_created'] as num?)?.toInt() ?? 0,
      shodashaCustomers: (c['shodasha_app'] as num?)?.toInt() ?? 0,
      activeSubscriptions: (c['active_subscriptions'] as num?)?.toInt() ?? 0,
      newInWindow: (c['new_in_window'] as num?)?.toInt() ?? 0,
      newPrevWindow: (c['new_prev_window'] as num?)?.toInt() ?? 0,
      newVendorInWindow: (c['new_vendor_in_window'] as num?)?.toInt() ?? 0,
      newAppInWindow: (c['new_app_in_window'] as num?)?.toInt() ?? 0,
      counterAndGuestPaise:
          (m['counter_and_guest_paise'] as num?)?.toInt() ?? 0,
      subscriptionPaise: (m['subscription_paise'] as num?)?.toInt() ?? 0,
      appOrderPaise: (m['app_order_paise'] as num?)?.toInt() ?? 0,
      dailySeries: series,
      shodashaJars: (s['shodasha_jars'] as num?)?.toInt() ?? 0,
      vendorOwnJars: (s['vendor_own_jars'] as num?)?.toInt() ?? 0,
      shodashaCollectedPaise:
          (s['shodasha_collected_paise'] as num?)?.toInt() ?? 0,
      vendorOwnCollectedPaise:
          (s['vendor_own_collected_paise'] as num?)?.toInt() ?? 0,
      vendorShodashaSharePaise:
          (s['vendor_shodasha_share_paise'] as num?)?.toInt() ?? 0,
      shodashaMarginPaise: (s['shodasha_margin_paise'] as num?)?.toInt() ?? 0,
      vendorNetEarningsPaise:
          (s['vendor_net_earnings_paise'] as num?)?.toInt() ?? 0,
    );
  }
}

class EarningsController extends ChangeNotifier {
  EarningsController({required ApiClient api}) : _api = api;

  final ApiClient _api;
  ApiClient get api => _api;

  EarningsState _state = EarningsState.loading;
  String? _error;
  int _stopsDone = 0;
  int _cashTotal = 0;
  int _riderCashToday = 0;
  int _vendorCashToday = 0;
  int _upiTotal = 0;
  int _counterCashToday = 0;
  int _counterUpiToday = 0;
  int _counterUdhaarToday = 0;
  int _counterJarsToday = 0;
  int _inHand = 0;
  int _perStopFee = 0;
  int _earnedPayout = 0;
  int _vendorNetTodayPaise = 0;
  int _shodashaMarginTodayPaise = 0;
  int _shodashaShareTodayPaise = 0;
  int _vendorOwnTodayPaise = 0;
  int _shodashaJarsToday = 0;
  int _vendorOwnJarsToday = 0;
  int _flaggedStops = 0;
  int _flaggedHold = 0;
  String? _note;

  int _selectedDays = 7;
  bool _analyticsLoading = false;
  VendorAnalyticsData? _analytics;
  List<Map<String, dynamic>> _riderDeclarations = const [];
  List<Map<String, dynamic>> _vendorDeclarations = const [];

  EarningsState get state => _state;
  String? get error => _error;
  int get stopsDone => _stopsDone;
  int get cashTotal => _cashTotal;
  int get riderCashToday => _riderCashToday;
  int get vendorCashToday => _vendorCashToday;
  int get upiTotal => _upiTotal;
  int get counterCashToday => _counterCashToday;
  int get counterUpiToday => _counterUpiToday;
  int get counterUdhaarToday => _counterUdhaarToday;
  int get counterJarsToday => _counterJarsToday;
  int get inHand => _inHand;
  int get perStopFee => _perStopFee;
  int get earnedPayout => _earnedPayout;
  int get vendorNetTodayPaise => _vendorNetTodayPaise;
  int get shodashaMarginTodayPaise => _shodashaMarginTodayPaise;
  int get shodashaShareTodayPaise => _shodashaShareTodayPaise;
  int get vendorOwnTodayPaise => _vendorOwnTodayPaise;
  int get shodashaJarsToday => _shodashaJarsToday;
  int get vendorOwnJarsToday => _vendorOwnJarsToday;
  int get flaggedStops => _flaggedStops;
  int get flaggedHold => _flaggedHold;
  String? get note => _note;

  int get selectedDays => _selectedDays;
  bool get analyticsLoading => _analyticsLoading;
  VendorAnalyticsData? get analytics => _analytics;
  List<Map<String, dynamic>> get riderDeclarations => _riderDeclarations;
  List<Map<String, dynamic>> get vendorDeclarations => _vendorDeclarations;

  Future<void> setWindowDays(int days) async {
    if (_selectedDays == days && _analytics != null) return;
    _selectedDays = days;
    _analyticsLoading = true;
    notifyListeners();
    try {
      final raw = await _api.vendorAnalytics(days: days);
      _analytics = VendorAnalyticsData.tryParse(raw);
    } catch (_) {
      // Keep prior analytics snapshot if refresh fails transiently.
    }
    _analyticsLoading = false;
    notifyListeners();
  }

  Future<void> load({String? shift}) async {
    _state = EarningsState.loading;
    _error = null;
    notifyListeners();
    try {
      final results = await Future.wait([
        _api.earnings(shift: shift),
        _api
            .vendorAnalytics(days: _selectedDays)
            .catchError((_) => <String, dynamic>{}),
        _api.cashDeclarations().catchError((_) => <String, dynamic>{}),
      ]);
      final raw = results[0];
      _stopsDone = (raw['stops_done'] as num?)?.toInt() ?? 0;
      _cashTotal = (raw['cash_total'] as num?)?.toInt() ?? 0;
      _riderCashToday = (raw['rider_cash_today'] as num?)?.toInt() ?? 0;
      _vendorCashToday = (raw['vendor_cash_today'] as num?)?.toInt() ?? 0;
      _upiTotal = (raw['upi_total'] as num?)?.toInt() ?? 0;
      _counterCashToday = (raw['counter_cash_today'] as num?)?.toInt() ?? 0;
      _counterUpiToday = (raw['counter_upi_today'] as num?)?.toInt() ?? 0;
      _counterUdhaarToday = (raw['counter_udhaar_today'] as num?)?.toInt() ?? 0;
      _counterJarsToday = (raw['counter_jars_today'] as num?)?.toInt() ?? 0;
      _inHand = (raw['in_hand'] as num?)?.toInt() ?? _cashTotal;
      _perStopFee = (raw['per_stop_fee'] as num?)?.toInt() ?? 0;
      _earnedPayout = (raw['earned_payout'] as num?)?.toInt() ?? 0;
      _vendorNetTodayPaise =
          (raw['vendor_net_today_paise'] as num?)?.toInt() ?? _earnedPayout;
      _shodashaMarginTodayPaise =
          (raw['shodasha_margin_today_paise'] as num?)?.toInt() ?? 0;
      _shodashaShareTodayPaise =
          (raw['shodasha_share_today_paise'] as num?)?.toInt() ?? 0;
      _vendorOwnTodayPaise =
          (raw['vendor_own_today_paise'] as num?)?.toInt() ?? 0;
      _shodashaJarsToday = (raw['shodasha_jars_today'] as num?)?.toInt() ?? 0;
      _vendorOwnJarsToday =
          (raw['vendor_own_jars_today'] as num?)?.toInt() ?? 0;
      _flaggedStops = (raw['flagged_stops'] as num?)?.toInt() ?? 0;
      _flaggedHold = (raw['flagged_hold'] as num?)?.toInt() ?? 0;
      _note = raw['note'] as String?;

      final parsed = VendorAnalyticsData.tryParse(results[1]);
      if (parsed != null) {
        _analytics = parsed;
      }
      final declRaw = results[2];
      _riderDeclarations =
          ((declRaw['rider_declarations'] as List?) ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
      _vendorDeclarations =
          ((declRaw['vendor_declarations'] as List?) ?? const [])
              .whereType<Map>()
              .map((e) => Map<String, dynamic>.from(e))
              .toList();
      _state = EarningsState.loaded;
    } on ApiException catch (e) {
      if (e.isNetwork) {
        _state = EarningsState.offline;
        _error = 'Network unavailable — retry';
      } else {
        _state = EarningsState.error;
        _error = 'Could not load earnings — retry';
      }
    }
    notifyListeners();
  }

  Future<String?> reviewRiderDeclaration(
    String declarationId, {
    required String action,
    String note = '',
  }) async {
    try {
      await _api.reviewRiderCashDeclaration(
        declarationId: declarationId,
        action: action,
        note: note,
      );
      await load();
      return null;
    } on ApiException catch (e) {
      return friendlyErrorText(e, fallback: 'Could not update declaration.');
    }
  }

  Future<String?> submitDayCloseDeclaration({
    required int declaredPaise,
    String note = '',
  }) async {
    try {
      await _api.submitVendorCashDeclaration(
        declaredPaise: declaredPaise,
        note: note,
      );
      await load();
      return null;
    } on ApiException catch (e) {
      return friendlyErrorText(e, fallback: 'Could not submit declaration.');
    }
  }
}
