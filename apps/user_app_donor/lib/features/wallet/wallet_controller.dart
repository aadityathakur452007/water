// S7 — wallet ledger state, fed only by GET /v1/ledger/me.
//
// States.md coverage: loading (skeleton in wallet_screen), loaded (hero +
// statement), empty (a real all-zero server snapshot — never a placeholder
// hero), error (message + retry), guest (login CTA, zero network). [ledger]
// stays null until the server answers, so a fake ₹0 hero can never flash.

import 'package:flutter/foundation.dart';
import 'package:shodasha_core/shodasha_core.dart'
    show newIdempotencyKey, friendlyErrorText;

import '../../core/api_client.dart';

enum WalletStatus { initial, loading, loaded, error }

@immutable
class DuesPickupRequest {
  const DuesPickupRequest({
    required this.id,
    required this.requestedAmountPaise,
    required this.verificationCode,
    required this.status,
    required this.createdAt,
    this.note = '',
  });

  final String id;
  final int requestedAmountPaise;
  final String verificationCode;
  final String status;
  final String createdAt;
  final String note;

  static DuesPickupRequest? fromApi(Object? raw) {
    if (raw is! Map) return null;
    final id = (raw['id'] ?? '').toString();
    if (id.isEmpty) return null;
    return DuesPickupRequest(
      id: id,
      requestedAmountPaise: _int(raw['requested_amount_paise']),
      verificationCode: (raw['verification_code'] ?? '').toString(),
      status: (raw['status'] ?? 'requested').toString(),
      createdAt: (raw['created_at'] ?? '').toString(),
      note: (raw['note'] ?? '').toString(),
    );
  }
}

@immutable
class DuesCashReceipt {
  const DuesCashReceipt({
    required this.amountPaise,
    required this.collectorName,
    required this.verifiedWithCode,
    required this.saleDate,
    required this.createdAt,
  });

  final int amountPaise;
  final String collectorName;
  final bool verifiedWithCode;
  final String saleDate;
  final String createdAt;

  static DuesCashReceipt? fromApi(Object? raw) {
    if (raw is! Map) return null;
    final amt = _int(raw['amount_paise']);
    if (amt <= 0) return null;
    return DuesCashReceipt(
      amountPaise: amt,
      collectorName: (raw['collector_name'] ?? 'Delivery partner').toString(),
      verifiedWithCode:
          raw['verified_with_code'] == true ||
          _int(raw['verified_with_code']) == 1,
      saleDate: (raw['sale_date'] ?? '').toString(),
      createdAt: (raw['created_at'] ?? '').toString(),
    );
  }
}

@immutable
class LedgerSnapshot {
  const LedgerSnapshot({
    required this.heldJars,
    required this.depositPaidPaise,
    required this.depositRefundedPaise,
    required this.depositHeldPaise,
    required this.duesPaise,
    this.advancePaise = 0,
    this.referralCount = 0,
    this.referralCreditsPaise = 0,
    this.isOffice = false,
    this.dailyJarLimit = 10,
    this.monthlyBillPaise = 0,
    this.monthlyDueDate,
    this.isOverdue = false,
    this.activeRequest,
    this.recentReceipt,
  });

  /// Jars currently with the customer (server `held`).
  final int heldJars;

  /// Lifetime deposit paid (server `deposit_paid`, paise).
  final int depositPaidPaise;

  /// Lifetime deposit already refunded (server `deposit_refunded`, paise).
  final int depositRefundedPaise;

  /// Refundable deposit still held (server `wallet_held`, paise).
  final int depositHeldPaise;

  /// Outstanding dues (server `dues`, paise).
  final int duesPaise;

  /// Stored advance credit (server `advance_paise`, paise): excess doorstep
  /// cash automatically applied to future charges.
  final int advancePaise;
  final int referralCount;
  final int referralCreditsPaise;

  final bool isOffice;
  final int dailyJarLimit;
  final int monthlyBillPaise;
  final String? monthlyDueDate;
  final bool isOverdue;

  /// Active cash pickup request if customer tapped Pay dues.
  final DuesPickupRequest? activeRequest;

  /// Most recent cash dues collection receipt.
  final DuesCashReceipt? recentReceipt;

  /// Nothing outstanding on the jar account. This is the server's answer —
  /// the screen swaps the hero for an honest empty state, never a ₹0 hero.
  bool get isEmpty =>
      heldJars == 0 &&
      depositHeldPaise == 0 &&
      duesPaise == 0 &&
      advancePaise == 0 &&
      activeRequest == null &&
      recentReceipt == null;

  /// GET /v1/ledger/me:
  /// `{held, deposit_paid, deposit_refunded, wallet_held, dues, active_request, recent_receipt}`.
  /// Legacy aliases stay tolerated so older fixtures keep parsing.
  static LedgerSnapshot fromApi(Map<String, dynamic> j) => LedgerSnapshot(
    heldJars: _int(j['held'] ?? j['held_jars'] ?? j['d_held']),
    depositPaidPaise: _int(j['deposit_paid'] ?? j['deposit_paise']),
    depositRefundedPaise: _int(j['deposit_refunded']),
    depositHeldPaise: _int(
      j['wallet_held'] ?? j['deposit_paise'] ?? j['d_deposit'],
    ),
    duesPaise: _int(j['dues'] ?? j['dues_paise'] ?? j['d_dues']),
    advancePaise: _int(j['advance_paise']),
    referralCount: _int(j['referral_count']),
    referralCreditsPaise: _int(j['referral_credits_paise']),
    isOffice: j['is_office'] == true,
    dailyJarLimit: (j['daily_jar_limit'] as num?)?.toInt() ?? 10,
    monthlyBillPaise: _int(j['monthly_bill_paise'] ?? j['dues']),
    monthlyDueDate: j['monthly_due_date'] as String?,
    isOverdue: j['is_overdue'] == true,
    activeRequest: DuesPickupRequest.fromApi(j['active_request']),
    recentReceipt: DuesCashReceipt.fromApi(j['recent_receipt']),
  );
}

int _int(Object? v) => v is num ? v.toInt() : int.tryParse('$v') ?? 0;

class WalletController extends ChangeNotifier {
  WalletController({required this.api});

  final ApiClient api;

  WalletStatus _status = WalletStatus.initial;
  LedgerSnapshot? _ledger;
  String? _errorMessage;
  String? _pickupError;
  bool _refreshing = false;
  bool _requestingPickup = false;
  bool _stale = false;
  bool _isOffline = false;
  bool _isServerError = false;
  bool _disposed = false;
  String _pickupIdemKey = newIdempotencyKey();

  WalletStatus get status => _status;
  LedgerSnapshot? get ledger => _ledger;
  String? get errorMessage => _errorMessage;
  String? get pickupError => _pickupError;
  bool get isRefreshing => _refreshing;
  bool get isRequestingPickup => _requestingPickup;

  /// True when a refresh failed but the previous ledger is still on screen.
  bool get isStale => _stale;
  bool get isOffline => _isOffline;
  bool get isServerError => _isServerError;

  /// Single-flight: a second call while loading joins the first. A failed
  /// refresh keeps the last good ledger visible and marks it stale.
  Future<void> load() async {
    if (_refreshing) return;
    _refreshing = true;
    _errorMessage = null;
    if (_ledger == null) _status = WalletStatus.loading;
    _notify();
    try {
      final beforeDues = _ledger?.duesPaise;
      _ledger = LedgerSnapshot.fromApi(await api.ledgerMe());
      if (_ledger?.duesPaise != beforeDues) {
        _pickupIdemKey = newIdempotencyKey();
      }
      _status = WalletStatus.loaded;
      _stale = false;
      _isOffline = false;
      _isServerError = false;
    } on ApiException catch (e) {
      _isOffline = e.isOffline;
      _isServerError = e.isServerError;
      _errorMessage = friendlyErrorText(
        e,
        fallback: 'Could not load your ledger',
      );
      if (_ledger == null) {
        _status = WalletStatus.error;
      } else {
        _status = WalletStatus.loaded;
        _stale = true;
      }
    } catch (_) {
      _isOffline = false;
      _isServerError = false;
      _errorMessage = 'Could not load your ledger';
      if (_ledger == null) {
        _status = WalletStatus.error;
      } else {
        _status = WalletStatus.loaded;
        _stale = true;
      }
    } finally {
      _refreshing = false;
      _notify();
    }
  }

  /// Notifies the assigned rider to collect pending dues in cash and receives
  /// a 4-digit settlement code to share at the doorstep.
  Future<bool> requestDuesPickup({int? amountPaise}) async {
    if (_requestingPickup) return false;
    _requestingPickup = true;
    _pickupError = null;
    _notify();
    try {
      await api.requestDuesCashPickup(
        amountPaise: amountPaise,
        idempotencyKey: _pickupIdemKey,
      );
      _pickupIdemKey = newIdempotencyKey();
      _requestingPickup = false;
      await load();
      return true;
    } on ApiException catch (e) {
      _pickupError = friendlyErrorText(
        e,
        fallback: 'Could not request cash pickup. Try again.',
      );
      return false;
    } catch (_) {
      _pickupError = 'Could not request cash pickup. Try again.';
      return false;
    } finally {
      _requestingPickup = false;
      _notify();
    }
  }

  Future<bool> cancelDuesPickup(String requestId) async {
    if (_requestingPickup) return false;
    _requestingPickup = true;
    _pickupError = null;
    _notify();
    try {
      await api.cancelDuesCashPickup(requestId);
      _pickupIdemKey = newIdempotencyKey();
      _requestingPickup = false;
      await load();
      return true;
    } on ApiException catch (e) {
      _pickupError = friendlyErrorText(
        e,
        fallback: 'Could not cancel pickup. Try again.',
      );
      return false;
    } catch (_) {
      _pickupError = 'Could not cancel pickup. Try again.';
      return false;
    } finally {
      _requestingPickup = false;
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
