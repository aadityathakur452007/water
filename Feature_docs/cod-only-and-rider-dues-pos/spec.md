# Feature Spec — COD-Only Across Apps & Rider Money POS for Cash Dues Collection

> Status: **APPROVED — User Locked Decisions A1–A4**

### Approved Decisions
1. **COD-Only Everywhere (`A1`):** Remove UPI/online options across Customer (`BookingSheet`, `Plans` dues UPI intent, `login_screen` copy, `ReturnSheet` deposit refunds -> Cash on Pickup), Rider (`Quick Deliver` `UPI` segment), and Vendor (`DailySheet` `UPI` mode & prepaid selectors). Keep historical UPI figures strictly read-only in Admin Finance/Payments/Vendor legacy analytics so existing past accounting never breaks.
2. **Dues Cap Rule on New Orders (`A2`):** Allow COD orders when overdue dues exist up to `Rs 2,000` (`200000` paise); above `Rs 2,000` block new COD orders until pending dues are collected via cash by the rider (`BookingSheet` guides user directly to request cash dues pickup).
3. **Verification + Server Cap (`A3`):** Tapping `Pay dues` in Customer Wallet/Plans creates an open `dues_collection_requests` row with a 4-digit settlement code displayed in Wallet/Plans. Rider enters the 4-digit code in the `Money` POS tab to verify requested cash pickups (plus verified walk-up dues collection for offline/unrequested customers generating an instant audit + in-app receipt). Server strictly enforces `0 < amount_paise <= live ledger.dues`, rejecting `400 DUES_EXCEEDED` / `NO_DUES_PENDING` / `INVALID_VERIFICATION_CODE`.
4. **Rider Money POS Tab + Full Ecosystem Sync (`A4`):** Add a 4th bottom tab **`Money`** in `RiderShell` (`Route · Customers · Money · Shift`), mirroring Vendor POS clarity (`Pickup Requests`, `Unpaid / Pending`, `Paid`, `Collected Today`, `Collect Cash`), atomically updating Customer `ledger`, Vendor `in_hand` / `vendor_day_rollup` / `Customers`, and Admin Finance / Payments / Users.

---

## 1. Problem Statement & Goals

1. **Enforce Cash on Delivery (COD) Only Across All 3 Flutter Apps:**
   - Remove the unauthorized `Cash on Delivery` vs `UPI / Online` selection in `user_app_donor` (`BookingSheet`), remove `'Pay online or COD'` copy in `user_app_donor/login_screen.dart`, and remove `UPI` payment mode options from `rider_app` (`RiderCustomersScreen` quick deliver) and `vendor_app` (subject to clarification on legacy/prepaid & Admin reports).
2. **Replace "Pay Dues" UPI Link Minting with Rider Cash Collection Request:**
   - Clicking `Pay dues` in Customer `Wallet` / `Plans` must **never** call `POST /v1/payments/dues-intent` or open a Razorpay/UPI link.
   - Instead, tapping `Pay dues` submits a cash-collection request (`dues_collection_requests`) for the customer's exact pending server dues (`ledger.dues`), surfacing in the **Rider App** so the assigned vendor's rider knows *which customer wants to pay pending dues today* and *exact pending amount*.
3. **Dedicated Rider Money / POS Tab (`apps/rider_app`):**
   - Add a `Money` POS section (4th tab in `RiderShell`: `Route · Customers · Money · Shift`, mirroring Vendor's `DailySheet` / POS clarity).
   - Shows:
     - **Collection summary:** Pending receivables (`₹`), collected cash today (`₹`), customers who **Requested Cash Pickup**, **Paid**, and **Unpaid / Dues Pending**.
     - **Customer Dues & Cash POS list:** Per-customer dues balance, paid/unpaid status, requested cash pickup badge, and quick `Collect Cash` sheet.
4. **Strict Backend Verification & Ecosystem Sync:**
   - Rider **cannot** enter an arbitrary or absurd collected cash amount (`400 DUES_EXCEEDED` / `NO_DUES_PENDING` validated against server `ledger.dues`, plus assignment check `rider.assigned_vendor_id == customer.assigned_vendor_id` and customer verification).
   - Recording a cash dues collection atomically updates:
     - **Customer (`ledger` + `ledger_events`):** reduces `dues` (`d_dues = -amount_paise`), updates `dues_collection_requests` (`collected` / `partially_collected`), triggers real-time UI sync.
     - **Rider (`Money` POS):** moves customer into `Paid` / updates collected total & custody tally.
     - **Vendor (`vendor_profile.in_hand`, `vendor_day_rollup`, `Customers` tab):** increments `in_hand` cash and lowers customer pending dues.
     - **Admin (`apps/admin_app` Finance / Users / Vendors / Orders):** reflects updated `custody_in_hand`, `dues_receivable`, and `audit_log` ledger reconciliation without needing manual refresh tricks.

---

## 2. Sitemap Changes

| App | Route / Surface | Change |
|---|---|---|
| `user_app_donor` | Login (`login_screen.dart`) | Replace `'Pay online or COD'` trust pill with `'Cash on delivery · Zero app fees'`. |
| `user_app_donor` | `BookingSheet` (`_payStep`) | Remove `UPI / Online` & mode `ChoiceChip`s; COD-only confirmation banner & summary. |
| `user_app_donor` | `Wallet` (`DonorWalletScreen`) | Replace passive `'Review dues in Plans'` / UPI hint with direct **`Request cash dues pickup`** button showing active pickup status / confirmation code (if enabled). |
| `user_app_donor` | `Plans` (`SubscriptionScreen`) | Replace `_payDues()` (`dues-intent` UPI launcher) with same **`Request cash dues pickup`** action synced with Wallet. |
| `user_app_donor` | `ReturnSheet` (Pending Q) | Decide whether to keep UPI ID refund input or convert jar deposit refunds to Cash on Pickup. |
| `rider_app` | `RiderShell` (`LiquidGlassNavBar`) | 4 tabs: `Route`, `Customers`, **`Money`** (badge count = active dues requests), `Shift`. |
| `rider_app` | `RiderCustomersScreen` (Quick Deliver) | Remove `'UPI'` `ButtonSegment`; keep `'Cash'` and `'Udhaar'`. |
| `vendor_app` | `DailySheetScreen` / `Customers` / `Earnings` | Pending Q1: remove `'UPI'` mode selection in `DailySheet` & clarify read-only historical UPI display. |
| `admin_app` | `Finance` / `Payments` / `Overview` | Pending Q1: show new Rider Cash Dues Collection receipts (`audit_log` / `dues_collection_requests`) and clarify historical UPI metrics. |

---

## 3. Architecture & Data Model (`workers/api`)

### 3.1 New Migration: `045_dues_collection_requests.sql`
- Table `dues_collection_requests`:
  - `id TEXT PRIMARY KEY` (UUIDv7)
  - `customer_id TEXT NOT NULL REFERENCES users(id)`
  - `vendor_id TEXT NOT NULL REFERENCES users(id)`
  - `requested_amount_paise INTEGER NOT NULL CHECK (requested_amount_paise > 0)` (snapshot of requested/pending amount at creation; collection still capped by **live** `ledger.dues` at collection time)
  - `collected_amount_paise INTEGER NOT NULL DEFAULT 0`
  - `status TEXT NOT NULL DEFAULT 'requested' CHECK (status IN ('requested','collected','cancelled','expired'))`
  - `verification_code TEXT` (optional 4-digit customer code if chosen in Q4)
  - `collected_by_rider_id TEXT REFERENCES users(id)`
  - `customer_confirmed_at INTEGER`
  - `note TEXT`
  - `created_at INTEGER NOT NULL`, `updated_at INTEGER NOT NULL`
- Partial/indexed lookup by `(vendor_id, status, created_at DESC)` and `(customer_id, status)`.

### 3.2 API Endpoints (Reuse + Narrow Additions)
1. **Customer:** `POST /v1/billing/dues/request` (`Idempotency-Key` required)
   - Verifies customer has `assigned_vendor_id` and `ledger.dues > 0`.
   - Allows customer to request pickup for `min(requested_paise, ledger.dues)` or full `ledger.dues` (no duplicate open request; returns/updates active request).
   - Returns `{ request, pending_dues_paise, verification_code? }`.
   - `GET /v1/billing/dues` (or `GET /v1/ledger/me`) includes `active_collection_request`.
   - `DELETE /v1/billing/dues/request/{id}` cancels an open `requested` pickup request.
2. **Customer:** Disable/guard `POST /v1/payments/dues-intent`, `POST /v1/payments/upi-intent`, `POST /v1/payments/subscription-intent` with `410 GONE` / `COD_ONLY_ENABLED` (subject to Q1).
3. **Rider Money POS:**
   - `GET /v1/rider/money`
     - Returns `{ summary: { total_pending_dues_paise, collected_today_paise, requested_count, unpaid_count, paid_today_count, vendor_in_hand_paise }, requests: [...], customers: [...] }`
     - Scoped strictly to `rider.assigned_vendor_id` (`users` + `ledger` + `dues_collection_requests` + today's cash deliveries/dues receipts).
   - `POST /v1/rider/money/collect` (`Idempotency-Key` required)
     - Body: `{ customer_id, amount_paise, request_id?, verification_code?, note? }`
     - Server validation (see §5 SSDLC):
       - Rider must be `on_duty` (optional check? Yes, matches `record_counter_sale` / `complete_stop` duty guard) and belong to `customer.assigned_vendor_id`.
       - Query **authoritative server** `ledger.dues` for `customer_id`.
       - Reject `400 NO_DUES_PENDING` if `dues <= 0`.
       - Reject `400 DUES_EXCEEDED` if `amount_paise <= 0` or `amount_paise > dues` (hard block against absurd/over-cap numbers, never blindly trust client totals).
       - Optional verification code match if Q4 = Option B.
       - Atomic batch (`db_batch`):
         1. `ledger.apply_event(customer_id, d_dues=-amount_paise, kind='dues_cash_collected', ref_id=req_or_tx_id, actor_id=rider_id)`
         2. `UPDATE vendor_profile SET in_hand = in_hand + ? WHERE user_id = ?`
         3. Upsert `vendor_day_rollup` / close open `dues_collection_requests` (`collected` if full or updated remainder if partial)
         4. Write `audit_log` + customer notification (`dues_collected`) so Vendor, Customer, and Admin see the exact cash movement immediately.

---

## 4. User Flows & Sequence Diagrams

### 4.1 Customer Requests Dues Cash Pickup -> Rider Money POS Collects -> Full Sync
```mermaid
sequenceDiagram
    actor C as Customer (Wallet/Plans)
    participant API as Workers API (D1)
    actor R as Rider (Money POS Tab)
    actor V as Vendor & Admin

    C->>API: POST /v1/billing/dues/request (Idempotency-Key)
    API->>API: Read ledger.dues > 0, check vendor assignment
    API-->>C: 201 { request (status='requested'), dues_paise, code? }

    R->>API: GET /v1/rider/money
    API-->>R: Pending requests + Paid/Unpaid customers + today's collected cash

    R->>API: POST /v1/rider/money/collect { customer_id, amount_paise, code? }
    API->>API: Validate rider.vendor == customer.vendor & 0 < amount <= ledger.dues
    alt amount_paise > ledger.dues or dues == 0
        API-->>R: 400 DUES_EXCEEDED / NO_DUES_PENDING
    else valid & verified
        API->>API: Batch: ledger(d_dues=-amount) + vendor_profile.in_hand(+amount) + close request + audit_log
        API-->>R: 200 { collected_paise, remaining_dues_paise, summary }
        C->>API: Refresh Wallet/Plans -> dues updated + receipt notice
        V->>API: Refresh Vendor / Admin Finance -> in_hand & dues_receivable updated
    end
```

---

## 5. Wireframes (ASCII)

### 5.1 Customer Wallet — COD Dues Request Card (`user_app_donor`)
```
+----------------------------------------------+
|  [!] Pending Dues                   Rs 360   |
|  Cash collection on your next delivery       |
|                                              |
|  (If not requested yet:)                     |
|  [ Request Cash Dues Pickup (Rs 360) ]       |
|                                              |
|  (If requested:)                             |
|  [v] Rider notified for Rs 360 cash pickup   |
|  Share code at door: [ 4 8 2 9 ]  (Cancel)   |
+----------------------------------------------+
```

### 5.2 Rider App — 4th Tab `Money` POS (`rider_app`)
```
+----------------------------------------------+
|  Money & Dues POS                   [Refresh]|
|  Collected today: Rs 1,420   Pending: Rs 840 |
|  [All (18)] [Pickup Req (2)] [Unpaid (6)] [Paid (12)]
|  ------------------------------------------  |
|  Search customer name or phone...            |
|                                              |
|  -- PICKUP REQUESTED TODAY --                |
|  +----------------------------------------+  |
|  | Priya Sharma  (Requested Rs 360)       |  |
|  | Sector 14 · 402 · Today 09:12          |  |
|  | Dues: Rs 360        [ Collect Cash ]   |  |
|  +----------------------------------------+  |
|                                              |
|  -- UNPAID / PENDING DUES --                 |
|  +----------------------------------------+  |
|  | Amit Verma                             |  |
|  | Unpaid dues: Rs 480 [ Collect Cash ]   |  |
|  +----------------------------------------+  |
|                                              |
|  -- PAID TODAY --                            |
|  | Neha Gupta · Paid Rs 120 cash · Cleared |  |
+----------------------------------------------+
| [ Route ] [ Customers ] [ *Money* ] [ Shift ]|
+----------------------------------------------+
```

---

## 6. Security & Anti-Abuse Design (`ssdlc`)

| Threat (STRIDE) | Control |
|---|---|
| **Tampering / Absurd Amount (`Rs 99,99,999`)** | Server checks authoritative D1 `ledger.dues` inside the endpoint & SQL constraint (`<= dues` / bounded `1..ledger.dues`), returning `400 DUES_EXCEEDED` instead of accepting arbitrary input. |
| **Elevation / Cross-Vendor Collection** | `rider.assigned_vendor_id` must match `customer.assigned_vendor_id`; vendor role also verified for `vendor` endpoints. |
| **Repudiation / Ghost Cash Clear** | Optional 4-digit customer code (from `Pay dues` request) AND/OR mandatory `ledger_events` + `audit_log` + customer in-app receipt notification with dispute visibility in Admin. |
| **Replay / Double Deduction** | Mandatory `Idempotency-Key` via D1 `idempotency_keys` ensures double-taps cannot double-credit `in_hand` or double-clear dues. |

---

## 7. Open Questions (Clarification Required Before Implementation)

1. **Scope of UPI removal across all surfaces:** Should we completely remove UPI/online payment options from **Customer** (`BookingSheet`, `Plans` dues UPI minting, `login_screen` copy), **Rider** (`Quick Deliver` `UPI` segment), AND **Vendor** (`DailySheet` `UPI` mode & prepaid plan labels), while keeping historical UPI values read-only in Admin/Vendor past charts — and for **Customer `ReturnSheet`**, should deposit refunds also become Cash on Pickup (removing the `UPI ID for deposit refund` text field)?
2. **Customer overdue dues rule for new COD orders (`BookingSheet`):** Currently `c.codAllowed` disables COD when `orderTotal > 2000` or customer has overdue dues. Since the entire app is COD-only now, when a customer already has pending dues, should they still be allowed to place a new COD order (or capped at a max unpaid dues limit like `Rs 2,000` with a prompt to clear dues with the rider first)?
3. **Rider-User verification method for dues cash collection:** To prevent a rider from marking cash collected when the user didn't pay (or entering wrong amounts) while keeping doorway UX fast:
   - **Option A (Server Cap + In-App Receipt):** Rider selects full dues or partial amount (`1..dues`) and confirms; customer immediately sees `"Rider collected ₹X cash"` receipt in Wallet with `"Confirm / Report issue"`.
   - **Option B (Customer 4-Digit Cash Code):** Tapping `Pay dues` generates a 4-digit code in Customer Wallet; Rider enters that 4-digit code in the `Money` POS tab to verify and clear the requested dues (plus a fallback `"Walk-up Dues Collection"` for unrequested offline customers with SMS/in-app receipt).
4. **Rider `Money` tab layout:** Add as a **4th bottom tab (`Money`)** in `RiderShell` (`Route · Customers · Money · Shift`), showing Today's Paid vs Unpaid vs Cash-Pickup-Requested customers, running cash collected today, and `Collect Cash` POS drawer — reusing Vendor's `in_hand` & `ledger` sync so Vendor & Admin update automatically?
