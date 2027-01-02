// F3 — Booking rules (pure Dart, no widgets) + server-rate seam.
//
// Contract: Feature_docs/backend/api-contract.md §§4.2/4.4/4.5 + §6 error
// catalog (OVER_LIMIT / HOLD_BLOCKED / STALE_QUOTE).
//
// Money law (032): every rupee value is a server value. There are no
// hardcoded fallback rates in this file — [HttpCatalogApi] either returns
// the server snapshot or throws, and the UI renders an honest loading /
// error / retry state. The only constants here are contract gates.
//
// Holds contract tunables: COD cap Rs 2,000 + hold-block limit 3.
//
// ignore_for_file: prefer_initializing_formals
// WHY: public ctor params (`catalog`, `initialRates`) map to private fields.

import 'package:flutter/foundation.dart';
import 'package:uuid/uuid.dart';

import '../../core/api_client.dart';

import 'package:shodasha_core/shodasha_core.dart';

// ── Contract gates (integer paise) ──────────────────────────────────────
/// COD cap Rs 2,000 → paise (contract tunable §8).
const int kCodCapPaise = 200000;

/// Hold-block limit: held > 3 blocks COD + surfaces the pay-dues path.
const int kHoldBlockLimit = 3;

/// Quote TTL: 15 minutes (contract §4.4 STALE_QUOTE).
const Duration kQuoteTtl = Duration(minutes: 15);

/// Max household jars per order; N > 10 is a tanker stop, never an order.
const int kMaxHouseholdJars = 10;

/// Min bulk-confirm threshold: N 6–10 needs an explicit confirm dialog.
const int kBulkConfirmMin = 6;

/// Stepper clamp (gates: steppers 0–10).
const int kStepperMin = 0;
const int kStepperMax = 10;

/// Fixed morning promise (014): never promise van-times.
const String kFixedWindowLabel = 'Morning 8–12';

/// Paise → display label via the shared formatter (never money math).
String rupeesLabel(int paise) => formatInr(paise);

/// Thrown when the server catalog cannot produce a complete rate snapshot.
/// The UI shows [message] + retry; it never substitutes local prices.
class CatalogUnavailable implements Exception {
  const CatalogUnavailable(this.message);

  final String message;

  @override
  String toString() => 'CatalogUnavailable($message)';
}

/// Thrown when a server response is missing a money field. Never papered
/// over with client math — the caller shows an honest retry state.
class ServerDataException implements Exception {
  const ServerDataException(this.message);

  final String message;

  @override
  String toString() => 'ServerDataException($message)';
}

/// Server rate snapshot (paise). Every field is required: a partial
/// snapshot is a fetch failure, not a fallback opportunity.
@immutable
class CatalogRates {
  const CatalogRates({
    required this.containerPaise,
    required this.depositPaise,
    required this.capPaise,
    this.containerTitle = '20L Water Container',
    this.containerSubtitle,
    this.offerBadge = '',
    this.bannerEnabled = false,
    this.bannerTitle = '',
    this.bannerSubtitle = '',
    this.bannerTone = 'info',
  });

  final int containerPaise;
  final int depositPaise;
  final int capPaise;
  final String containerTitle;
  final String? containerSubtitle;
  final String offerBadge;
  final bool bannerEnabled;
  final String bannerTitle;
  final String bannerSubtitle;
  final String bannerTone;

  /// Parses GET /catalog. Throws [CatalogUnavailable] when any priced
  /// field is absent/invalid — no per-field defaults, no hardcoded rates.
  factory CatalogRates.fromCatalog(Map<String, dynamic> res) {
    int? tryPriceOf(String skuId) {
      final skus = res['skus'];
      if (skus is! List) {
        throw const CatalogUnavailable('Price list is incomplete.');
      }
      for (final item in skus) {
        if (item is Map && item['id'] == skuId) {
          final value = (item['price_paise'] as num?)?.toInt();
          if (value == null || value < 0) {
            throw const CatalogUnavailable('Price list is incomplete.');
          }
          return value;
        }
      }
      return null;
    }

    final containerPrice = tryPriceOf('container');
    if (containerPrice == null) {
      throw const CatalogUnavailable(
        'A product is missing from the price list.',
      );
    }

    final deposit = (res['deposit_per_jar'] as num?)?.toInt();
    final cap = (res['cap_charge'] as num?)?.toInt();
    if (deposit == null || deposit < 0 || cap == null || cap < 0) {
      throw const CatalogUnavailable('Price list is incomplete.');
    }

    final rawTitle = (res['container_title'] as String?)?.trim();
    final rawSub = (res['container_subtitle'] as String?)?.trim();
    final rawBadge = (res['offer_badge'] as String?)?.trim();
    final rawBanner = res['banner'];
    final bannerMap = rawBanner is Map ? rawBanner : null;
    final bannerTitle = (bannerMap?['title'] as String?)?.trim() ?? '';
    final bannerSub = (bannerMap?['subtitle'] as String?)?.trim() ?? '';
    final bannerTone = (bannerMap?['tone'] as String?)?.trim() ?? 'info';

    return CatalogRates(
      containerPaise: containerPrice,
      depositPaise: deposit,
      capPaise: cap,
      containerTitle: (rawTitle != null && rawTitle.isNotEmpty)
          ? rawTitle
          : '20L Water Container',
      containerSubtitle: (rawSub != null && rawSub.isNotEmpty) ? rawSub : null,
      offerBadge: rawBadge ?? '',
      bannerEnabled: bannerMap != null && bannerTitle.isNotEmpty,
      bannerTitle: bannerTitle,
      bannerSubtitle: bannerSub,
      bannerTone: bannerTone.isNotEmpty ? bannerTone : 'info',
    );
  }
}

/// Backend seam: GET /catalog (contract §4.2). Live reads go through
/// [HttpCatalogApi]; there is deliberately no offline fallback.
abstract class CatalogApi {
  Future<CatalogRates> fetchRates();
}

/// Live rates over GET /catalog. The server is the authority — an admin
/// rate change reaches the app on the next refresh. Failures throw.
class HttpCatalogApi implements CatalogApi {
  HttpCatalogApi(this._api);

  final ApiClient _api;

  @override
  Future<CatalogRates> fetchRates() async =>
      CatalogRates.fromCatalog(await _api.catalogFresh());
}

// ── Quote math (server rates passed in; no local price constants) ────────

/// Water bill only: 20L Water Container at the supplied server rate.
int computeWaterBillPaise({
  required int container,
  required CatalogRates rates,
}) => container * rates.containerPaise;

/// Container-only, once-only deposit.
int computeDepositDuePaise({
  required int container,
  required int empties,
  required CatalogRates rates,
  int depositPaidPaise = 0,
}) {
  // Security deposit waived for instant orders per owner requirement
  return 0;
}

/// Full quote total: water + once-only container deposit + missing caps.
/// Used only for the on-screen estimate from server rates; checkout uses
/// the server-issued quote total.
int computeQuoteTotalPaise({
  required int container,
  required int empties,
  required CatalogRates rates,
  int capsMissing = 0,
  int depositPaidPaise = 0,
}) =>
    computeWaterBillPaise(container: container, rates: rates) +
    computeDepositDuePaise(
      container: container,
      empties: empties,
      rates: rates,
      depositPaidPaise: depositPaidPaise,
    ) +
    capsMissing * rates.capPaise;

/// COD gate: dues over cap or quote over cap → UPI only.
/// Held jars no longer block COD (driver collects empties or customer settles).
bool isCodAllowed({
  required int quoteTotalPaise,
  required int duesPaise,
  required int heldJars,
  bool isOffice = false,
}) {
  if (isOffice) return true;
  if (duesPaise > kCodCapPaise) return false;
  if (quoteTotalPaise > kCodCapPaise) return false;
  return true;
}

/// Quote staleness: older than 15 min OR inputs changed since freeze.
bool isQuoteStale({
  required DateTime quoteCreatedAtUtc,
  required String frozenHash,
  required String currentHash,
  required DateTime nowUtc,
}) {
  if (currentHash != frozenHash) return true;
  return nowUtc.difference(quoteCreatedAtUtc) > kQuoteTtl;
}

/// Cheap content hash for quote-freeze comparison (the server hash wins;
/// this is the client-side change detector only).
String quoteHashOf({
  required int container,
  required int empties,
  required int capsMissing,
}) => '$container|$empties|$capsMissing';

/// Idempotency key factory (one per sheet-open, reused on retry).
String newIdempotencyKey() => const Uuid().v4();

/// Standard cutoff for same-day morning delivery: 10:00 AM local time.
const int kSameDayCutoffHour = 10;
const int kSameDayCutoffMinute = 0;

/// Returns true if the given time is at or after today's delivery cutoff.
bool isAfterTodayCutoff([DateTime? now]) {
  final current = now ?? DateTime.now();
  if (current.hour > kSameDayCutoffHour) return true;
  if (current.hour == kSameDayCutoffHour &&
      current.minute >= kSameDayCutoffMinute) {
    return true;
  }
  return false;
}

/// Next serviceable day: all days water (no Sunday skip).
/// If before 10:00 AM cutoff, today is serviceable.
/// If at/after 10:00 AM cutoff, earliest serviceable day is tomorrow.
DateTime nextServiceableDay(DateTime from, {Set<DateTime>? holidays}) {
  DateTime day(DateTime d) => DateTime(d.year, d.month, d.day);
  var cursor = isAfterTodayCutoff(from)
      ? day(from).add(const Duration(days: 1))
      : day(from);
  bool isHoliday(DateTime d) {
    if (holidays == null) return false;
    return holidays.any(
      (h) => h.year == d.year && h.month == d.month && h.day == d.day,
    );
  }

  while (isHoliday(cursor)) {
    cursor = cursor.add(const Duration(days: 1));
  }
  return cursor;
}

enum PaymentMode { upi, cod }

/// Buy path: one-time order vs recurring subscription.
enum DeliveryType { once, daily, alternate }

/// schedule_type wire value ('' for once — no subscription is created).
String scheduleTypeOf(DeliveryType t) => switch (t) {
  DeliveryType.once => '',
  DeliveryType.daily => 'daily',
  DeliveryType.alternate => 'alternate',
};

/// sku_mix wire value for subscription create (single container SKU).
String skuMixOf() => 'container';

/// Order/quote items payload: [{sku, qty}] skipping zero lines.
List<Map<String, dynamic>> orderItemsOf({required int container}) => [
  if (container > 0) {'sku': 'container', 'qty': container},
];

/// Booking state: steppers + quote freeze + gates. UI calls the getters.
class BookingController extends ChangeNotifier {
  BookingController({CatalogApi? catalog, CatalogRates? initialRates})
    : _catalog = catalog,
      rates = initialRates;

  CatalogApi? _catalog;

  /// Last successful server snapshot. Null until GET /catalog succeeds.
  CatalogRates? rates;
  bool ratesLoading = false;
  String? ratesError;
  bool ratesOffline = false;

  bool get hasCatalog => _catalog != null;
  bool get hasRates => rates != null;

  /// Lets the composition root (or HomeScreen when standalone) attach the
  /// live catalog without recreating the controller. First wiring wins.
  void ensureCatalog(CatalogApi catalog) => _catalog ??= catalog;

  int containerQty = 0;
  int emptiesQty = 0;
  int extraEmptiesMax = 0;
  int declaredExtraEmpties = 0;
  int capsMissing = 0;
  bool requireOtp = true;

  void setRequireOtp(bool value) {
    if (requireOtp == value) return;
    requireOtp = value;
    notifyListeners();
  }

  /// Server-known ledger inputs (refreshed from GET /ledger/me).
  int duesPaise = 0;
  int heldJars = 0;
  int depositPaidPaise = 0;
  bool isOffice = false;
  int dailyJarLimit = kMaxHouseholdJars;

  int get effectiveStepperMax =>
      dailyJarLimit > kStepperMax ? dailyJarLimit : kStepperMax;

  /// Wallet already holds safety deposit — display + waive logic.
  bool get walletHoldsDeposit =>
      rates != null && depositPaidPaise >= rates!.depositPaise;

  void applyLedger({
    required int dues,
    required int held,
    required int depositPaid,
    bool? office,
    int? dailyLimit,
  }) {
    duesPaise = dues;
    heldJars = held;
    depositPaidPaise = depositPaid;
    if (office != null) isOffice = office;
    if (dailyLimit != null && dailyLimit >= 1) {
      dailyJarLimit = dailyLimit.clamp(1, 100);
    }
    if (emptiesQty > heldJars) emptiesQty = heldJars;
    _clampEmpties();
    notifyListeners();
  }

  void applyAllowance(Map<String, dynamic>? allowance) {
    if (allowance == null) return;
    if (allowance.containsKey('is_office')) {
      isOffice = allowance['is_office'] == true;
    }
    final lim = (allowance['daily_limit'] as num?)?.toInt();
    if (lim != null && lim >= 1) {
      dailyJarLimit = lim.clamp(1, 100);
    }
    notifyListeners();
  }

  PaymentMode _paymentMode = PaymentMode.cod;
  PaymentMode get paymentMode => _paymentMode;
  set paymentMode(PaymentMode m) {
    if (_paymentMode != m) {
      _paymentMode = m;
      refreshIdempotencyKey();
      notifyListeners();
    }
  }

  DeliveryType _deliveryType = DeliveryType.once;
  DeliveryType get deliveryType => _deliveryType;
  set deliveryType(DeliveryType t) {
    if (_deliveryType != t) {
      _deliveryType = t;
      refreshIdempotencyKey(); // schedule_type is part of the create payload
      notifyListeners();
    }
  }

  /// Server-issued quote snapshot. Checkout never computes these itself.
  String serverQuoteHash = '';
  int? serverTotalPaise;
  int? serverWaterPaise;
  int? serverDepositPaise;
  String serverQuoteRateVersion = '';
  String serverQuoteExpiresAt = '';
  String serverQuoteCapNote = '';
  DateTime? serverQuoteCreatedAtUtc;

  /// Chosen window slot start (ISO string for window_start) + address id.
  String windowStart = '';
  String addressId = '';

  /// Quote freeze (set on sheet-open / re-quote).
  DateTime? quoteCreatedAtUtc;
  String frozenHash = '';

  /// Idempotency key: minted per payload (sheet-open + any input change)
  /// and reused for every retry of that same payload (§4.4).
  String? idempotencyKey;

  /// Default window day (next serviceable morning). Set on sheet-open.
  DateTime? windowDay;

  int get totalJars => containerQty;

  /// Clamp empties to valid bounds without dropping extra-empty returns.
  void _clampEmpties() {
    final maxAllowed = heldJars > totalJars ? heldJars : totalJars;
    if (emptiesQty > maxAllowed) emptiesQty = maxAllowed;
    if (emptiesQty < 0) emptiesQty = 0;
  }

  void setContainer(int v) {
    containerQty = v.clamp(kStepperMin, effectiveStepperMax);
    _clampEmpties();
    clearServerQuote();
    refreshIdempotencyKey();
    notifyListeners();
  }

  void setEmpties(int v) {
    emptiesQty = v.clamp(kStepperMin, effectiveStepperMax);
    _clampEmpties();
    clearServerQuote();
    refreshIdempotencyKey();
    notifyListeners();
  }

  void setReturnedEmpties(int v) {
    final next = v.clamp(0, heldJars);
    if (next == emptiesQty) return;
    emptiesQty = next;
    final base = totalJars < heldJars ? totalJars : heldJars;
    final derivedMax = (heldJars - base).clamp(0, heldJars);
    if (extraEmptiesMax < derivedMax) extraEmptiesMax = derivedMax;
    declaredExtraEmpties = (emptiesQty - base).clamp(0, extraEmptiesMax);
    clearServerQuote();
    refreshIdempotencyKey();
    notifyListeners();
  }

  void setDeclaredExtraEmpties(int v) {
    final next = v.clamp(0, extraEmptiesMax);
    if (next == declaredExtraEmpties) return;
    declaredExtraEmpties = next;
    final base = totalJars < heldJars ? totalJars : heldJars;
    emptiesQty = (base + declaredExtraEmpties).clamp(0, heldJars);
    clearServerQuote();
    refreshIdempotencyKey();
    notifyListeners();
  }

  void applyQuoteCustody({int? held, int? extraMax}) {
    if (held != null && held >= 0) heldJars = held;
    if (extraMax != null && extraMax >= 0) {
      extraEmptiesMax = extraMax;
      if (declaredExtraEmpties > extraEmptiesMax) {
        declaredExtraEmpties = extraEmptiesMax;
      }
    }
    notifyListeners();
  }

  void setCapsMissing(int v) {
    capsMissing = v.clamp(0, totalJars);
    clearServerQuote();
    refreshIdempotencyKey();
    notifyListeners();
  }

  int? get waterBillPaise => rates == null
      ? null
      : computeWaterBillPaise(container: containerQty, rates: rates!);

  int? get depositDuePaise => rates == null
      ? null
      : computeDepositDuePaise(
          container: containerQty,
          empties: emptiesQty,
          rates: rates!,
          depositPaidPaise: depositPaidPaise,
        );

  int? get quoteTotalPaise => rates == null
      ? null
      : computeQuoteTotalPaise(
          container: containerQty,
          empties: emptiesQty,
          rates: rates!,
          capsMissing: capsMissing,
          depositPaidPaise: depositPaidPaise,
        );

  String get currentHash => quoteHashOf(
    container: containerQty,
    empties: emptiesQty,
    capsMissing: capsMissing,
  );

  /// BOOK NOW enabled iff N ≥ 1 (E ≤ N enforced by clamp).
  bool get canBook => totalJars >= 1;

  /// N 6–max → confirm dialog before the sheet (skipped/scaled for office accounts).
  bool get needsBulkConfirm =>
      !isOffice &&
      totalJars >= kBulkConfirmMin &&
      totalJars <= effectiveStepperMax;

  /// N > allowed limit → tanker sheet; never creates an order.
  bool get isTanker => totalJars > effectiveStepperMax;

  /// Hard block removed: driver collects empty jars during delivery.
  bool get holdBlocked => false;

  /// COD is offered only after a server quote exists, then gated exactly.
  bool get codAllowed =>
      serverTotalPaise != null &&
      isCodAllowed(
        quoteTotalPaise: serverTotalPaise!,
        duesPaise: duesPaise,
        heldJars: heldJars,
        isOffice: isOffice,
      );

  bool get serverQuoteExpired {
    final dt = DateTime.tryParse(serverQuoteExpiresAt);
    if (dt == null) return true;
    return DateTime.now().toUtc().isAfter(dt.toUtc());
  }

  /// Stores the server quote verbatim. Throws when the response is
  /// incomplete — the caller shows an honest retry, never local math.
  void applyQuote(Map<String, dynamic> quote) {
    final total = (quote['total'] as num?)?.toInt();
    final hash = (quote['quote_hash'] as String?) ?? '';
    final expires = (quote['expires_at'] as String?) ?? '';
    if (total == null || total < 0 || hash.isEmpty || expires.isEmpty) {
      throw const ServerDataException(
        'Could not load the price. Please retry.',
      );
    }
    serverTotalPaise = total;
    serverWaterPaise = (quote['water_bill'] as num?)?.toInt() ?? 0;
    serverDepositPaise = (quote['deposit_due'] as num?)?.toInt() ?? 0;
    serverQuoteHash = hash;
    serverQuoteRateVersion = (quote['rate_version'] as String?) ?? 'v1';
    serverQuoteExpiresAt = expires;
    serverQuoteCapNote = (quote['cap_note'] as String?) ?? '';
    final qHeld = (quote['held_jars'] as num?)?.toInt();
    if (qHeld != null && qHeld >= 0) heldJars = qHeld;
    final qExtra = (quote['extra_max'] as num?)?.toInt();
    if (qExtra != null && qExtra >= 0) {
      extraEmptiesMax = qExtra;
      if (declaredExtraEmpties > extraEmptiesMax) {
        declaredExtraEmpties = extraEmptiesMax;
      }
    }
    serverQuoteCreatedAtUtc = DateTime.now().toUtc();
    frozenHash = currentHash;
    quoteCreatedAtUtc = serverQuoteCreatedAtUtc;
    notifyListeners();
  }

  void clearServerQuote() {
    serverQuoteHash = '';
    serverTotalPaise = null;
    serverWaterPaise = null;
    serverDepositPaise = null;
    serverQuoteRateVersion = '';
    serverQuoteExpiresAt = '';
    serverQuoteCapNote = '';
    serverQuoteCreatedAtUtc = null;
    frozenHash = '';
  }

  /// Mint once per payload; every retry of that payload reuses the key so
  /// an ambiguous create (network dropped after the server committed) is
  /// replayed, never duplicated. Never rotate between create and retry.
  String ensureIdempotencyKey() => idempotencyKey ??= newIdempotencyKey();

  /// Force-mint for a changed payload (steppers, mode, delivery type,
  /// slots) — the server rejects a key whose body changed.
  String refreshIdempotencyKey() => idempotencyKey = newIdempotencyKey();

  /// Drops every user-scoped field so the next account never sees the
  /// previous user's lines, ledger or pending key. Catalog rates are also
  /// dropped so the next account fetches its own pricing.
  void resetUserScoped() {
    rates = null;
    ratesError = null;
    ratesOffline = false;
    duesPaise = 0;
    heldJars = 0;
    depositPaidPaise = 0;
    _paymentMode = PaymentMode.cod;
    _deliveryType = DeliveryType.once;
    windowStart = '';
    addressId = '';
    windowDay = null;
    resetBookingSession();
  }

  /// Reset booking state and idempotency key after order completion.
  void resetBookingSession() {
    idempotencyKey = null;
    containerQty = 0;
    emptiesQty = 0;
    extraEmptiesMax = 0;
    declaredExtraEmpties = 0;
    capsMissing = 0;
    clearServerQuote();
    frozenHash = '';
    quoteCreatedAtUtc = null;
    notifyListeners();
  }

  /// Freeze a fresh quote (sheet-open + silent re-quote path).
  void freezeQuote(DateTime nowUtc) {
    quoteCreatedAtUtc = nowUtc;
    frozenHash = currentHash;
    notifyListeners();
  }

  /// Silent re-quote pre-confirm: stale (>15 min) or changed → refreeze.
  bool silentRequoteIfNeeded(DateTime nowUtc) {
    final created = quoteCreatedAtUtc;
    if (created == null) {
      freezeQuote(nowUtc);
      return true;
    }
    if (isQuoteStale(
      quoteCreatedAtUtc: created,
      frozenHash: frozenHash,
      currentHash: currentHash,
      nowUtc: nowUtc,
    )) {
      freezeQuote(nowUtc);
      return true;
    }
    return false;
  }

  /// Loads the server rate snapshot. Failures are surfaced (never hidden
  /// behind hardcoded fallback rates) so the UI can offer retry.
  Future<void> refreshRates() async {
    final api = _catalog;
    if (api == null) {
      ratesError = 'Prices are unavailable in this build.';
      notifyListeners();
      return;
    }
    if (ratesLoading) return;
    ratesLoading = true;
    ratesError = null;
    ratesOffline = false;
    notifyListeners();
    try {
      rates = await api.fetchRates();
      ratesError = null;
      ratesOffline = false;
    } on ApiException catch (e) {
      ratesOffline = e.isOffline;
      ratesError = friendlyErrorText(
        e,
        fallback: 'Could not load prices. Try again.',
      );
    } on CatalogUnavailable catch (_) {
      ratesOffline = false;
      ratesError = 'Prices unavailable right now. Try again.';
    } catch (_) {
      ratesOffline = false;
      ratesError = 'Could not load prices. Please retry.';
    } finally {
      ratesLoading = false;
      notifyListeners();
    }
  }
}
