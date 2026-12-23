# Feature Spec — Customer Orders POS Summary, Wallet Chart, and Dues/Delivery Consistency

**Date:** 2026-12-23
**ADR:** ADR-308
**Status:** Approved via interactive design clarification

---

## 1. Problems Addressed

1. **Stale delivery ₹50 & `confirm_delivery` zero-jar bug:**
   - `order_service.confirm_delivery` computed `refill_qty` with `if "container" not in sku`, adding `0` jars to `ledger.held` after ADR-305 unified orders on `sku = 'container'`.
   - Pre-ADR-305 stale `assigned` cron orders (`₹50`) remained in D1, causing `_StaleDeliveryReconciliationCard` to record `5000` paise instead of `3000` paise and without displaying the order amount upfront before tapping `"Yes, received"`.
2. **Plans "Pending water bill" vs "Pay dues" 422 mismatch + button clutter:**
   - `GET /v1/billing/dues` summed `ledger.dues + order_due` (including in-transit/today/stale COD orders), while `POST /v1/billing/dues/request` checked only `ledger.dues`, throwing `422 "No pending dues to clear."`.
   - `_DuesStrip` duplicated Wallet's cash-pickup CTA and stacked a `Wallet` button underneath.
3. **Orders page repetition & infinite scroll:**
   - Dozens of identical `"1 × 20L Water Container"` cards scrolled forever with `"Load older orders"`.
4. **Wallet repeated receipts & lack of visual spending/delivery feedback:**
   - Wallet rendered plain stacked receipt cards instead of a scannable mobile-first payment & container chart.

---

## 2. Approved Design Decisions

- **Dues Separation (A1):** `GET /v1/billing/dues` returns `payable_dues` (`ledger.dues`) and `upcoming_order_due` (`order_due`) alongside `dues` (kept for compatibility). Plans & Wallet only treat `payable_dues > 0` as payable cash dues; in-transit/today COD orders appear clearly under Active/Today's Delivery with upfront total preview. `confirm_delivery` counts all `container` SKUs into `ledger.held`.
- **Single Dues Hub (A2):** Wallet owns the full Pay Dues / 4-digit settlement code workflow. Plans displays a compact single-action banner (`"View in Wallet"`) when `payable_dues > 0`, removing duplicate stacked `Pay dues` + `Wallet` buttons.
- **Orders POS Summary + Month Accordions (A3):** Add `GET /v1/orders/summary` (`7d`, `30d`, `all_time` containers/spent/deliveries/cancelled + 30-day daily cash/UPI/jars series). `DonorOrdersScreen` shows a compact `7D | 30D | All` POS summary card on top, Active orders pinned above, and Past orders grouped in collapsible month accordions with compact 1-line expandable rows.
- **Mobile-First Wallet Chart (A4):** Zero-bloat `CustomPainter` + `ValueNotifier<int?>` `WalletSpendChart` (`7D | 30D` toggle) showing stacked Cash vs UPI bars, horizontal scrub + tap with haptic selection tick, dynamic date/rupees/jars callout, and tap-to-filter activity rows below.

---

## 3. UI/UX Laws Applied

- **Miller's Law & Chunking:** Group repetitive daily container deliveries into period aggregates (`7D/30D/All`) and collapsible monthly chunks.
- **Progressive Disclosure:** Compact 1-line rows reveal order ref, payment status, and `View bill` only on tap.
- **Hick's & Fitts's Law:** One primary action per card/banner; minimum `44dp/48dp` interactive targets; direct touch-scrub bar selection.
- **Unslop / Flutter UI Essentials:** 4px spacing grid, `tabular-nums`, calm single accent with semantic Cash/UPI distinction, `Scrollbar` + bottom padding, zero layout-animation jank.
