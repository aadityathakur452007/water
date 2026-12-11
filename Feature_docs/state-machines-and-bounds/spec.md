# Feature Spec: Explicit State Machines, Price Bounds (₹25–₹100), Live Config & Exact Paise Math

- **Proposed Branch**: `048-state-machines-and-bounds` (branched from `047-payment-module-accuracy` at `ee135d4`)
- **Date**: 2026-12-11
- **Status**: `approve` (pending explicit user approval on this spec + design contract)
- **Skills Loaded**:
  - `.agents/design-patterns/SKILL.md` (explicit state machines, layered architecture, single source of truth, minimal diff)
  - `.agents/ssdlc/SKILL.md` (STRIDE threat model, server-side authz/validation, closing state bypasses, D1 CHECK constraints)
  - `.agents/user-flows/SKILL.md` (cross-app request/response contracts across Admin, Customer, Vendor, and Rider)
  - `.agents/performance_engineering/README.md` (short-TTL isolate config caching + single-flight batching)

---

## 1. Approved Business Decisions (`A1–A5`)

1. **Per-Jar Rate Floor & Ceiling (`A1`)**:
   - All new or updated custom customer rates and base config jar rates (`refill`, `container`) MUST lie within **`₹25` to `₹100` (`2500`–`10000` paise)**.
   - Reject any out-of-range create/update (`< 2500` or `> 10000`) at D1 CHECK, Pydantic schema, repository, and all UI forms (Vendor App & Admin Web App).
   - Historical delivered/paid orders remain frozen; when opening/editing any pre-existing rate below ₹25, UI displays a warning banner and clamps/requires saving a valid `₹25–₹100` rate.
2. **Exact Paise Mathematics & Decimal Rupee Inputs (`A2`)**:
   - Allow decimal rupee entry (up to 2 decimals, e.g., `28.50` -> `2850` paise via `round(double * 100)`) in rate and cash collection inputs across Vendor, Rider, and Admin UIs.
   - Replace all truncating integer divisions (`~/ 100`, `// deposit`, `deposit_paid // held_jars`) and rough rounding mismatches with exact integer-paise math and shared decimal formatters (`formatInr` / `rupees`).
3. **Live DB Config as Single Source of Truth (`A3`)**:
   - `ConfigRepo` (D1 `config` table) becomes the authoritative source of runtime prices/limits (`refill`, `container`, `deposit`, `cap`, `damage`, `cod_max`, `hold_block_limit`, `rate_min`, `rate_max`, `daily_jar_limit`) with `Settings` only supplying initial boot defaults.
   - Remove the `deposit_per_jar_paise or 15000` fallback in `admin/ops_support.py` andJobs `scheduler.py` (`₹0` deposit means `₹0` refund/liability unless explicitly configured in Admin Config).
   - Expose canonical config + user-effective rates via `GET /v1/catalog` and bypass client `readCacheTtl` (300s) on explicit/lifecycle refresh.
4. **Lock Down Implicit Backend State Bypasses (`A4`)**:
   - Restrict `OrderService.confirm_delivery()` strictly to `assigned` / `dispatched`, route state changes through `OrderRepo.transition()`, call `validate_delivery_resolution()`, prevent bypassing `RESCHEDULABLE_ORDER_STATES`, and record cash/held custody properly.
   - Remove `"user"` from `OVERRIDE_ROLES` so post-assign cancel enforces dispatcher/admin/vendor override.
   - Fix D1 CHECK constraints via additive migration `040_state_machines_and_bounds.sql`:
     - `subscriptions.status IN ('active', 'paused', 'canceled')` (unblocking `delete_customer()` & re-subscription after cancel).
     - `returns.status IN ('requested', 'assigned', 'picked', 'refunded', 'rejected')` (matching `LEGAL_RETURN_TRANSITIONS`).
     - Explicit CHECK constraints / transition guards for `routes.status`, `complaints.status`, `payouts.status`, `users.kyc_status`, `users.access_level`, `rider_profile.duty_status`, `vendor_customer_rates` (`2500..10000`), `quality_incidents`, `vendor_leaves`, and `extra_jar_requests`.
   - Preserve stored `billing_mode`, `payment_method`, and `credit_balance_paise` in `SubscriptionService._decorate_sub()`.
5. **Full Synchronized Scope (`A5`)**:
   - Implement across Backend (`workers/api`), Admin Web (`apps/admin_app`), Customer (`apps/user_app_donor`), Vendor (`apps/vendor_app`), Rider (`apps/rider_app`), and shared `packages/shodasha_core`.

---

## 2. Target Architecture & Request/Response Flow

### 2.1 Live Config + Dynamic Catalog Flow

```mermaid
sequenceDiagram
    participant A as Admin Web (config.tsx)
    participant API as Workers API (/v1/admin/config & /v1/catalog)
    participant C as ConfigCache + ConfigRepo (D1 config)
    participant M as Mobile Apps (User / Vendor / Rider)

    A->>API: PATCH /v1/admin/config (key, validated integer value)
    API->>API: Validate bounds (e.g. refill/container 2500..10000 paise)
    API->>C: UPSERT config + audit_log + invalidate isolate ConfigCache
    M->>API: GET /v1/catalog (bypass local 300s readCache on force/resume)
    API->>C: get_live_rates() (single D1 batch, Cache-Control: private, no-store)
    API-->>M: {refill_paise, container_paise, deposit_paise, cap_charge_paise, damage_charge_paise, cod_max_paise, rate_min_paise, rate_max_paise, ...}
```

### 2.2 Authoritative Delivery & Payment State Transitions

- **Orders**:
  - `placed -> {accepted, rejected, cancelled}`
  - `accepted -> {picked, cancelled}`
  - `picked -> {packed, cancelled}`
  - `packed -> {assigned, cancelled}`
  - `assigned -> {dispatched, delivered, failed, cancelled}` (cancel requires `admin`/`vendor`/`dispatcher` override)
  - `dispatched -> {delivered, failed, cancelled}` (same override)
  - `failed -> {dispatched, cancelled}`
  - `confirm_delivery()`: allowed ONLY from `assigned` | `dispatched`, uses `OrderRepo.transition()`, calls `validate_delivery_resolution()`, credits `vendor_profile.in_hand` on COD cash, and updates `ledger.held` for BOTH `refill` and `container` SKUs minus returned empties.
- **Stops**:
  - `pending -> {done, skipped, failed}` (rejects transitions out of `done`/`skipped`/`failed`; `auto_repool()` clears `pod_otp` and bumps `version` before marking `failed`; `assign_rider_to_stop()` validates `status == 'pending'`, active `rider` role & vendor ownership; `sync_batch` requires OTP / offline flag before setting `done`).
- **Routes**:
  - `CHECK (status IN ('open', 'active', 'closed'))`: unify creation (`dispatch_service` & `mark_daily_delivery`) to `'open'` / `'active'` and add route closure transition (`open|active -> closed`).
- **Subscriptions**:
  - `CHECK (status IN ('active', 'paused', 'canceled'))`; `pause()` requires `active`; `resume()` requires `paused`; `cancel()` sets `status = 'canceled'`, `canceled_at = now`.
- **Returns, Refunds, Complaints, Quality Incidents, Payouts, Leaves**:
  - `returns`: `requested -> {assigned, rejected} -> picked -> {refunded, rejected}`. `admin/return_assign` sets `status = 'assigned'`; `pickup_return` validates `assigned` or `requested` via `validate_return_transition()`.
  - `complaints`: `open -> {vendor_confirmed, under_review} -> resolved` (cannot reopen `resolved`).
  - `quality_incidents`: `open -> {confirmed, rejected}` (idempotent guard; never double-create `strikes`).
  - `payouts`: `pending -> {approved, paid, failed}` (Admin adds approve & mark-paid transitions, matching `money_totals()`).
  - `vendor_leaves`: `pending -> {approved, rejected, cancelled}`.
  - `users.access_level`: `active | restricted | suspended` (decoded cleanly instead of prefixing `[restrict]` onto `suspended_reason` while hard-blocking logins).

---

## 3. Mathematical Formulas (Zero `~/` or `//` Truncation)

1. **Money Input Parsing (Decimal Rupee -> Exact Integer Paise)**:
   - Input regex: `^\d+(\.\d{1,2})?$`
   - Formula: parse rupees `r`, `paise = (r * 100).round()` (Flutter) / `round(Decimal(str_val) * 100)` (Python). Display via `formatInr(paise)` / `rupees(paise)` showing decimals only when `paise % 100 != 0` (e.g. `₹28` for `2800`, `₹28.50` for `2850`).
2. **Deposit Calculation (`workers/api/src/app/services/pricing.py`)**:
   - Net new jars needing deposit = `uncovered_jars = max(0, n_container - min(empties, n_container))`
   - Required deposit before prior balance = `gross_deposit = uncovered_jars * deposit_paise`
   - Prior refundable deposit credit = `deposit_held = max(0, deposit_paid - deposit_refunded)`
   - Net deposit due on order = `deposit_due = max(0, gross_deposit - deposit_held)` *(eliminates `deposit_held // deposit` floor loss on partial deposits)*.
   - On subscription/return refund: `net_refundable_cap = max(0, deposit_paid - deposit_refunded)`; refund amount for `q` returned jars uses exact rational formula capped at `min(q * deposit_per_jar, net_refundable_cap)` rather than `deposit_paid // held_jars`.
3. **Advance Payment Days & Dues Split (`fleet_and_profile.py:record_payment_days`)**:
   - Explicitly separate dues settlement (`dues_paid = min(cash_paise, dues_now)` when `settle_dues=True`) from advance-days credit (`advance_cash = cash_paise - dues_paid`), OR enforce exact charge:
     `expected_total = days_paid * sub_qty * effective_daily_rate + (dues_now if settle_dues else 0)`
   - `paid_through_date` advances by **`days_paid` scheduled delivery days** (`+1` calendar day per day for `daily`, `+2` calendar days per scheduled delivery for `alternate`, preserving non-decreasing date), and `cash_paise` cannot exceed `max_collectable` (`422` otherwise). Disallow `days_paid > 0` with `cash_paise == 0` unless an explicit admin/vendor complimentary flag is set.
4. **Missing-Cap Charges (`CAP_PAISE`)**:
   - When `caps_missing > 0` (bounded `0 <= caps_missing <= usable_empties`), compute `cap_charge_added = caps_missing * live_cap_paise` and record on `orders.cap_charge` / `ledger.dues` consistently in both `pod_complete` and `pickup_return`.
5. **Admin Weighted KPIs & Custody / Leak Fixes (`apps/admin_app`)**:
   - `dispatch.tsx`: Show `CustodyRow.in_hand` formatted via `rupees(c.in_hand)` (`"Cash in hand"`), threshold against live config `custody_watch_paise` (default ₹3,000 = `300000` paise), never `"jars"` or `> 30`.
   - `finance/index.tsx`: `leak = jars_out - empties_expected`; always show jar leak status even when `cash === 0`, distinguishing `leak > 0` (shortage) from `leak < 0` (excess empties returned).
   - `analytics/kpi-matrix.tsx`: Weight `on_time_pct` by `delivered` volume: `sum(on_time_pct_i * delivered_i) / sum(delivered_i)`.

---

## 4. Security & Performance Matrix

| Area | Control / Pattern | Mitigation |
|---|---|---|
| **Authz / Integrity (`ssdlc`)** | Server-side guards | Remove `'user'` from `OVERRIDE_ROLES`; restrict `confirm_delivery()` to `assigned`/`dispatched`; block `idempotency_key="sub:..."` quota spoofing by checking order subscription origin; validate `address_id` ownership & serviceability in `POST /orders` and `POST /quotes`; validate vendor ownership on `assign_rider_to_stop`; remove `password_hash == ""` inference when `is_offline_customer` exists; restrict `PATCH /auth/me` phone mutation cleanly |
| **DB Constraints (`ssdlc`)** | SQLite/D1 CHECKs | New migration `040_state_machines_and_bounds.sql` enforces `2500..10000` rates on `vendor_customer_rates`, subscription `'canceled'`, return `'assigned'`, `routes.status`, `complaints.status`, `payouts.status`, `users.kyc_status`, `users.access_level`, `rider_profile.duty_status` |
| **Input Validation (`ssdlc`)** | Pydantic + Form bounds | Upper bounds (`le`) on `TripleIn`, `PodIn`, `CashIn`, `LedgerAdjustIn`, `VendorDetail` capacity save, `ConfigPatchIn` allowlisted keys + numeric bounds |
| **Latency (`performance_engineering`)** | Isolate ConfigCache | Cache `ConfigRepo` rates in worker isolate with explicit invalidation on `PATCH /admin/config` (0 extra D1 roundtrips in steady state; avoids `PRAGMA` probes) |

---

## 5. Cross-App UI Component Plan & Visual Wireframes

### 5.1 Vendor / Admin Customer Rate Sheet (`₹25–₹100` Floor/Ceiling + Warning for Legacy `< ₹25`)

```
+---------------------------------------------------+
| Set Custom Rates — <Customer Name>         [Close]|
+---------------------------------------------------+
| [!] Existing refill rate (₹20) is below ₹25 min.  |  <- shown only if DB rate < 2500 paise
|     Update between ₹25 and ₹100 to save.          |
+---------------------------------------------------+
|  20L Refill (₹/jar)     |  20L + New Jar (₹/jar)  |
|  [ 28.00             ]  |  [ 30.00             ]  |  <- decimal(2) input: 25.00 .. 100.00
|  Min ₹25 · Max ₹100     |  Min ₹25 · Max ₹100     |
+---------------------------------------------------+
| Pending unpaid COD orders will re-price to new    |
| rates; delivered/paid orders stay frozen.         |
+---------------------------------------------------+
|               [ Save Custom Rates ]               |  <- disabled if < 25 or > 100 or invalid
+---------------------------------------------------+
```

### 5.2 Rider & Vendor Cash Handover Input (Decimal Rupees, Exact Paise Caps, Exhaustive State)

```
+---------------------------------------------------+
| HandoverMode / StopPhase Badge                    |
| (Prepaid | Subscription | Advance Paid |          |
|  Month-End Dues | Standard COD | Paid Cash |      |
|  Udhaar Unpaid | Failed | Cancelled | Skipped)    |
+---------------------------------------------------+
| [x] Collect Cash: ₹28.50 Due today                |
|     (Order ₹28.50 + Past Dues ₹0.00)              |
|     Cash Received (₹): [ 28.50               ]    |  <- supports .50; validates 0 <= paise <= amountDue
|     Helper: Max ₹28.50  (or Red inline error)     |
| [ ] Customer did not pay today (Add to Udhaar)    |
+---------------------------------------------------+
```

### 5.3 Admin Dashboard State & Metrics Fixes (`apps/admin_app`)
- `users.tsx` & `user-detail.tsx`: Distinct badges for `Active`, `Pending KYC`, `Restricted` (`access_level = 'restricted'`), `Suspended` (`access_level = 'suspended'`), `Deactivated` (`is_archived = 1`), plus KYC Approve/Reject action.
- `vendors.tsx`: Distinct badges for `Blocked`, `Review Hold`, `Pending KYC`, `Active`; click-isolated `"Review hold"` button (`stopPropagation`); `Edit Custom Rate (₹25–₹100)` action where customer rows appear.
- `orders.tsx` & `order-detail.tsx`: Full 10-state filter & step visualizer + 5 real `payment_status` filters (`unpaid`, `link_sent`, `paid_upi`, `paid_cash`, `partial_dues`); disable Assign/Cancel on terminal states; call `/reassign` when any vendor is already assigned (`accepted`..`dispatched`).
- `config.tsx`: Typed numeric validation matching backend `ConfigPatchIn` rules (`₹25–₹100` for refill/container rates, `>= 0` for deposit/cap/damage).
- `dispatch.tsx` & `finance/index.tsx`: Format `in_hand` via `rupees(c.in_hand)` (`"Cash in hand"`), fix jar leak visibility when `cash === 0`, and enable payout `approve -> mark paid` lifecycle.

---

## 6. Verification Plan (Pre-Exit Checklist)
- Backend `workers/api`: New & updated tests in `tests/test_state_machines.py`, `tests/test_payment_accuracy.py`, `tests/test_pricing_config.py`, `tests/test_vendor_customer_rates.py` + full `pytest -q`.
- Shared packages: `packages/shodasha_core` (`flutter test`, `flutter analyze`), `packages/shodasha_ui` (`flutter analyze`).
- Mobile apps: `flutter analyze` + `flutter test` across `apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app`.
- Admin Web: `npx biome check`, `npx tsc --noEmit`, `pnpm build` in `apps/admin_app`.
- Context Sync: Update `context/progress-tracker.md`, `context/flow.md`, and `context/decision.md` (`ADR-284`).
