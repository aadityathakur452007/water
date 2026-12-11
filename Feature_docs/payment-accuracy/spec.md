# Feature Spec: Payment Module Accuracy, DB-Driven Pricing & Bounds Hardening

**Branch:** `047-payment-module-accuracy`  
**Skills Applied:** `.agents/ssdlc/SKILL.md`, `.agents/skills/impeccable/reference/optimize.md`, `.agents/performance_engineering/README.md`

---

## 1. Problem Statement & Root Causes

Across the backend (`workers/api`) and all three mobile surfaces (`user_app_donor`, `vendor_app`, `rider_app`) plus `admin_app`, payment values are drifting or showing incorrect amounts because:
1. **Stale/Hardcoded UI Prices (`user_app_donor`)**:
   - `PlanBuilderSheet` hardcodes `'₹28 / jar'` (`2800`) and `'₹30 / jar'` (`3000`) on SKU cards and preview fallback instead of reading the customer's `CatalogRates` from `GET /v1/catalog`.
   - `DonorHomeTab` skips `refreshRates()` once `hasRates` is true, missing post-login or vendor-updated custom rates.
   - `GET /v1/catalog` falls through to `Cache-Control: public, max-age=300` for authenticated users whose rates match defaults, allowing stale caching after a vendor customizes their rate.
   - `BookingSheet` `_moneyCard()` uses integer-division `_cachedUnitWaterPaise = w ~/ totalQty` for optimistic steppers instead of SKU-exact server rates.
2. **Broken Dues + Order Aggregation & Silent Overpay (`routes.py`, `rider_service.py`)**:
   - Both `today_route()` and `routes_today()` compute `amount_due = max(order_rem, dues_for_stop)`, hiding the separate breakdown and causing `PaymentRepo.mark_paid_cash_locked()` to raise `OverpayError` (which `pod_complete()` silently swallows!) whenever `dues > order.total`.
   - `VendorRoutesMixin._owned_stop()` (`GET /v1/vendor/stops/{id}`) omits `amount_due`, `order_amount_due`, `past_dues`, `is_advance_paid`, `is_offline_customer`, `cash_collected`, and `unpaid_today`.
   - `OrderRepo._post_postpaid_dues_stmts()` posts `d_dues` on delivered subscription orders even when the delivery date is already covered by `subscriptions.paid_through_date`.
3. **Wrong UI Overrides & Missing Collection Bounds (`vendor_app`, `rider_app`)**:
   - `RouteScreen._stopCard()` and `StopDetailScreen` read raw `totalPaise` instead of server-computed `remainingPaise` / `isSubscription` / `isAdvancePaid` / `unpaidToday`.
   - `HandoverSheet` allows unbounded 6-digit manual cash entry (up to ₹9,99,999), has an unused `_upi` field in `_RecapStat`, and disables `Complete Delivery` for `isOfflineCustomer` (whose OTP input is hidden).
   - `Rider` `DeliveryScreen` renders `"Collect ₹X Cash"` on completed Udhaar (`unpaid_today`) stops (`HandoverMode` lacks an `unpaidUdhaar` state), and `PodSheet._openRiderPaymentDaysSheet()` reads `order_amount` (which is `0` on advance-paid stops) instead of `daily_rate_paise`.
   - `mark_daily_delivery()` and `record_payment_days()` allow unbounded `cash_paise` overrides.
4. **Pending Orders & Vendor Rate Updates**:
   - When a vendor changes `vendor_customer_rates`, pending/unpaid COD orders still carry old `water_bill`/`total` in D1.
5. **Admin `in_hand` Display**:
   - `vendors.tsx`, `leaderboards.tsx`, and `vendor-detail.tsx` display `vendor_profile.in_hand` (stored in paise) via `num(...)` under `"Jars in hand"` instead of `rupees(...)` under `"Cash in hand"`.

---

## 2. Requirements & Exact Calculation Contract

1. **Single Source of Truth (D1)**:
   - Every stop response (`GET /vendor/routes/today`, `GET /vendor/stops/{id}`, `GET /rider/routes/today`) MUST return:
     - `order_amount_due`: remaining unpaid COD amount for *this* order (`0` for `is_subscription`, `is_advance_paid`, `paid_*`, `link_sent`, `unpaid_today`, `cancelled`, `failed`).
     - `past_dues`: customer's pending `ledger.dues` (`0` if already surfaced on an earlier pending stop or if `is_subscription && !is_advance_paid`? Wait: for active subscription stops, past dues from previous billing/Udhaar are surfaced once per customer or separately; see §3). Wait: let's make sure `past_dues` is surfaced cleanly once per customer across pending stops, and `amount_due = order_amount_due + past_dues`!
     - `amount_due`: `order_amount_due + past_dues` (total collectable cap at door).
     - `daily_rate_paise`: `qty * effective_unit_rate` from `vendor_customer_rates` (or base settings), so `Mark Days Paid` always knows the exact daily jar rate even when `order_amount_due == 0`.
2. **Dynamic Re-pricing of Pending Unpaid COD Orders**:
   - Delivered, cancelled, failed, rejected, or paid (`paid_upi`, `paid_cash`, `partial_dues`, `link_sent`) orders remain frozen forever.
   - When `set_customer_rates()` updates `vendor_customer_rates`, any pending unpaid COD orders (`state NOT IN ('delivered','cancelled','failed','rejected') AND payment_mode = 'cod' AND payment_status = 'unpaid'`) for that customer are atomically repriced (`water_bill`, `total`) from `items` + the new `refill_paise` / `container_paise` (preserving `deposit_due`).
3. **Cash Collection Allocation & Bounds (No Unbounded Overrides)**:
   - On PoD (`pod_complete` and `complete_stop`), `cash` MUST satisfy `0 <= cash <= order_amount_due + past_dues` (server rejects over-cap with `422 ValidationError`).
   - Allocation order when `0 < cash <= order_amount_due + past_dues`:
     1. Up to `order_amount_due` settles this order via `PaymentRepo.mark_paid_cash_locked(order_id, order_pay, actor)`.
     2. Remainder `dues_pay = cash - order_pay` (up to `ledger.dues`) clears `ledger.dues` via `LedgerRepo.apply_event(d_dues=-dues_pay)`.
     3. Total `cash` (if not already credited by `cash_post`) increments `vendor_profile.in_hand` exactly once.
   - `OrderRepo._post_postpaid_dues_stmts()`: skip posting `d_dues` when `subscriptions.paid_through_date >= win_day`.
   - `mark_daily_delivery()`: cap `cash_paise <= charge_paise + cur_dues` (422 if exceeded); if `cash_paise > charge_paise`, apply excess to `cur_dues`.
   - `record_payment_days()`: cap `cash_paise <= days_paid * daily_rate + cur_dues + max_buffer` (actually strictly `days_paid * daily_rate + (cur_dues if settle_dues else 0)` when `days_paid > 0` or `cur_dues > 0`; if `days_paid == 0 and settle_dues`, `cash_paise <= cur_dues`).
   - `VendorFleetMixin.earnings()`: include `daily_mark`, `vendor_dues`, and `payment_days` cash collections alongside `stops.triple` so `cash_total` and `in_hand` stay reconcilable.

---

## 3. SSDLC Security & STRIDE Threat Model

| Threat | Vector | Mitigation |
|---|---|---|
| **Spoofing** | Unauthenticated `/catalog` or cross-tenant stop read | Auth-scoped `get_effective_rates(uid)`; `_owned_stop` + rider `assigned_vendor_id` enforcement. |
| **Tampering** | Client sends `cash = 999999` or negative amount or overrides `total` | Server recomputes `order_amount_due` & `past_dues` from D1; rejects `cash < 0` or `cash > cap` with `422`; ignores client-supplied unit prices. |
| **Repudiation** | Cash collected without audit/ledger link | Every cash collection writes `audit_log`, `payments` (for orders), and `ledger_events` (for dues) inside `WRITE_LOCK`. |
| **Information Disclosure** | CDN/proxy caches authenticated `/catalog` custom rate | Set `Cache-Control: private, no-store` whenever `user` is present on `GET /v1/catalog`. |
| **Denial of Service** | Unbounded batch re-pricing or N+1 queries | Bound pending-order re-pricing to `user_id = ?` with indexed state filter; use `D1Conn.batch()` in `today_route`, `routes_today`, and `get_stop`. |
| **Elevation of Privilege** | Rider/Vendor modifying another vendor's customer rate or dues | Ownership check `assigned_vendor_id == vendor_id` on every mutation. |

**Secrets Hygiene:** Live Cloudflare tokens pasted in chat must NEVER be committed to the repository and must be rotated by the user after production cleanup.

---

## 4. Performance Engineering Plan

- Keep D1 roundtrips minimal (`D1Conn.batch()`) in `today_route()`, `routes_today()`, and `_owned_stop()`.
- Eliminate `Cache-Control: public` leakage on authenticated `/catalog` while keeping unauthenticated `/catalog` cached.
- Refresh `CatalogRates` in `user_app_donor` only on auth change, Home pull-to-refresh, or sheet open (no polling storm).
