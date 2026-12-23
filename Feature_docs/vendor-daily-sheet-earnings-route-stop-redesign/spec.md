# Feature Spec — Vendor Daily Jar Sheet (Mobile Card Ledger), Clickable Shodasha/Own-Customer Earnings, Customer Delete & Today/Stop Redesign

**Date:** 2026-12-23
**ADR:** ADR-309
**Status:** Approved via interactive design clarification

---

## 1. Problems Addressed

1. **Daily Jar Sheet (`daily_sheet_screen.dart`):** `754px` wide Excel horizontal grid cuts columns on mobile and forces side-scrolling.
2. **Earnings (`earnings_screen.dart`, `fleet_and_profile.py`, `sheet_and_analytics.py`):**
   - `"Your commission"` renders `done * per_stop_fee` (`₹0` on buy/sell vendors), hiding Vendor Net Share (`₹23/jar` Shodasha + `100%` own-customer sales) vs Shodasha Margin (`₹7/jar`).
   - `_CollectionBarChart` is passive (not clickable, no per-date breakdown of Shodasha vs Vendor-customer jars and money).
3. **Customer Deletion (`fleet_and_profile.py:delete_customer`, `customers_screen.dart`):**
   - `UPDATE subscriptions SET status = 'canceled'` fails `500` against D1's `CHECK(status IN ('active','paused'))` constraint whenever deleting a customer who has a plan.
   - Needs vendor-created-only delete with `status = 'paused', canceled_at = ...` + `is_archived = 1`, keeping all past orders/rollups intact.
4. **Today Route (`route_screen.dart`) & Stop Detail (`stop_detail_screen.dart`):**
   - `Today` stacks Pending, Delivered, Cancelled/Failed, and Skipped down one long scroll below a small summary card.
   - `StopDetailScreen` duplicates jars/empties/amount across two cards and stacks 4 competing differently-colored buttons (`Handover`, `Collect cash`, `Rider Cancel OTP`, `Report Issue RTO`).

---

## 2. Approved Design Decisions

- **A1 Mobile Card Daily Jar Sheet:** Remove the `754px` `SingleChildScrollView(scrollDirection: Axis.horizontal)` table completely. Render full-width mobile customer jar cards (`Name`, `Vendor | Shodasha` tag, rate/dues/held meta, inline `Regular`, `Extra`, `Empties` `-` `[n]` `+` steppers, `Cash | UPI` pill, and `Collected (₹)` field) with sticky summary footer and Guest sheet intact.
- **A2 Earnings Breakdown & Clickable Date Chart (`workers/api` + `vendor_app`):**
  - Enhance `/v1/vendor/earnings` and `/v1/vendor/analytics` (keeping existing keys compatible, adding `vendor_net_today_paise`, `shodasha_margin_today_paise`, `vendor_net_earnings_paise`, `shodasha_margin_paise`, `shodasha_jars`, `vendor_own_jars`, `shodasha_share_paise`, `vendor_own_collected_paise`, and per-day `shodasha_jars`, `vendor_own_jars`, `vendor_net_paise`, `shodasha_margin_paise` in `daily_series`).
  - Overview shows real **Vendor net earnings** (plus `Payable to Shodasha` margin) instead of `₹0`.
  - Chart uses `CustomPaint` + `ValueNotifier<int?>` for tap/drag-scrubbing every bar + a **"Pick date"** button (`showDatePicker`) displaying a live **Selected Date Breakdown Card** (Total Jars, Shodasha vs Own-customer jars & earnings, ₹7/jar Shodasha margin, Cash vs UPI).
- **A3 Vendor Customer Delete (History Preserved):**
  - Reject deleting Shodasha-acquired customers (`403 CUST_MANAGED_BY_ADMIN`), fix `delete_customer()` subscription cancellation to `status = 'paused', canceled_at = ?, cancel_reason = 'deleted_by_vendor'`, keep `is_archived = 1, assigned_vendor_id = NULL`, and show Delete action in `CustomersScreen` cleanly for `isVendorCreated` customers.
- **A4 Today Route Hero + 3 Tabs & Stop Detail Hierarchy:**
  - `RouteScreen`: Broadened **Today's summary** Hero card (delivered vs total jars, progress bar, collected + pending ₹ split, primary Next Delivery CTA) + **3 segmented filter tabs (`Pending (N)` · `Delivered (N)` · `Skipped (N)`)**.
  - `StopDetailScreen`: Single merged customer/jars/empties/amount card + Rider assignment card + **1 Primary CTA (`Delivery Handover`)** + calm secondary row (`Collect cash` subtle action + `More options` sheet containing `Issue Rider Cancellation OTP` and `Report Issue (RTO)`).
