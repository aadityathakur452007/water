# Feature Spec: Single-Container Model (Remove ₹28 Refill), Per-Vendor Buy/Sell Margin & Daily/Alternate Subscriptions

**Status:** Awaiting User Approval (Design-First Hard Gate — Step 6 of `Agent.md`)
**Scope:** Backend (`workers/api`), Customer App (`apps/user_app_donor`), Vendor App (`apps/vendor_app`), Rider App (`apps/rider_app`), Super Admin Web (`apps/admin_app`)
**Skills Applied:** `design-patterns`, `ssdlc`, `flutter-ui-essentials`, `flutter-improve-design`, `ui-checklist`

---

## 1. Problem Statement & Root Cause Diagnosis

Migration `046` previously only toggled `vendor_profile.supports_refill = 0` instead of removing the `refill` (₹28) SKU and code paths. As a result:
1. **Two parallel logical branches remain everywhere** (`refill` vs `container`, `supports_refill`, `refill_paise` vs `container_paise`, `refill_20l` vs `container_20l`).
2. **Active pricing bug in Vendor App:** `apps/vendor_app/lib/features/customers/customers_screen.dart` still renders `refillPaise` (₹28) on customer cards, edits `_refillCtrl`, and computes `Mark today's delivery` cash totals using `c.refillPaise` instead of `c.containerPaise`.
3. **Missing Vendor Pricing & Margin Controls:** `platform_margin_paise` is currently a single global config integer, with no per-vendor `vendor_buy_paise` (e.g., ₹23) and `customer_sell_paise` (e.g., ₹30) set by Admin.
4. **Missing Vendor Guardrails:**
   - `VendorFleetMixin.add_customer()` currently allows a vendor to claim/overwrite an existing unassigned app user (or update an existing customer via onboarding) instead of rejecting existing phone numbers.
   - `customer_rate_repo.set_customer_rates()` currently allows a vendor to insert a `vendor_customer_rates` override on a Shodasha-acquired (`created_via = 'app'`) customer, bypassing Admin pricing and margin.
5. **Subscription Schedule Gaps:** `PlanBuilderSheet` (Customer App) and `AddCustomerSheet` (Vendor App) hardcode `daily` instead of offering `Daily` and `Alternate days`, while `BookingSheet` / `customers_screen` still carry `weekly` / `custom` clutter.

---

## 2. Locked Decisions (From User Clarifications)

1. **Single SKU Only (`container` / `container_20l`):** Remove ₹28 `refill` completely from all API contracts, pricing math, catalog, and UI across all 4 apps and backend.
2. **Per-Vendor Buy & Sell Pricing (Config-Defaulted, Never Hardcoded):**
   - Admin sets `vendor_buy_paise` (default `2300` / ₹23 from `config`) and `customer_sell_paise` (default `3000` / ₹30 from `config`) per vendor when onboarding or editing a vendor.
   - Derived Admin margin = `customer_sell_paise - vendor_buy_paise` (e.g., `3000 - 2300 = 700` paise / ₹7).
   - Global `config` keys (`default_vendor_buy_paise`, `default_customer_sell_paise`, and fallback `platform_margin_paise`) act as defaults only when a vendor has no explicit price configured.
3. **Customer Origin Pricing & Vendor Guardrails:**
   - **Shodasha-acquired customers (`created_via != 'vendor'`):** Priced strictly at the assigned vendor's Admin-set `customer_sell_paise` (with Admin margin = `sell - buy`). Vendors **cannot** edit or override their rate (enforced server-side + hidden/read-only in Vendor App).
   - **Vendor-entered offline customers (`created_via == 'vendor'`):** Keep their custom per-customer rate (`vendor_customer_rates.container_paise`) with `₹0` Admin margin and `₹0` vendor buy settlement.
   - **No duplicate/existing customer onboarding by vendors:** `POST /v1/vendor/customers` strictly rejects any phone number that already exists in `users` (`409 Conflict`).
4. **Margin & Cash Custody Accounting (COD):**
   - For Shodasha-acquired orders, snapshot `vendor_buy_paise` and `platform_margin_paise` (`sell - buy`) per jar at order creation.
   - When cash (COD) is collected on a Shodasha-acquired order, the vendor retains their `vendor_buy_paise` share and owes Admin the `platform_margin_paise` share (`in_hand` tracks the Admin margin owed on cash collections for Shodasha orders; vendor-entered customer sales do not owe Admin margin).
   - Admin Finance (`/dashboard/finance`) and Vendor Detail / Payouts surface total `platform_margin`, `vendor_buy_share`, and `margin_owed` (`in_hand`).
5. **Subscriptions (`Daily` + `Alternate days` only):**
   - Support strictly `daily` (30 deliveries/month est.) and `alternate` (15 deliveries/month est.) in `PlanBuilderSheet`, `BookingSheet`, `AddCustomerSheet`, `customers_screen.dart` subscription editor, and `AddCustomerDialog` (Admin).
   - Remove `weekly` and `custom` calendar clutter from active UI & validation.
6. **Customer UI Simplification:**
   - Home screen (`FeaturedProductsShowcase`): single full-width `"20L Water Container"` card with server price (`₹30` default) and direct CTA.
   - `PlanBuilderSheet`: remove jar-type selector; Step 1 = **Delivery schedule (`Daily` / `Alternate days`)** + **Jars per delivery (`1–10`)** + live `DewFlow` monthly estimate; Step 2 = Address + summary + damage terms + Confirm.
   - `BookingSheet`: remove `refillQty` / SKU split; single container quantity stepper + `One-time` / `Daily plan` / `Alternate days` schedule selector.

---

## 3. Data Model & Migration (`048_vendor_pricing_single_container.sql`)

```sql
-- Vendor-level buy/sell pricing (paise). NULL = inherit config defaults (2300 / 3000).
ALTER TABLE vendor_profile ADD COLUMN vendor_buy_paise INTEGER;
ALTER TABLE vendor_profile ADD COLUMN customer_sell_paise INTEGER;

-- Order-level buy/sell snapshot (paise total for the order).
ALTER TABLE orders ADD COLUMN vendor_buy_paise INTEGER NOT NULL DEFAULT 0;

-- Config defaults (never hardcoded in UI).
INSERT OR IGNORE INTO config(key, value) VALUES ('default_vendor_buy_paise', '2300');
INSERT OR IGNORE INTO config(key, value) VALUES ('default_customer_sell_paise', '3000');

-- Normalize remaining refill/weekly subscriptions to container + daily/alternate.
UPDATE vendor_profile SET supports_refill = 0 WHERE supports_refill != 0;
UPDATE subscriptions SET sku_mix = 'container' WHERE lower(COALESCE(sku_mix, '')) != 'container';
UPDATE subscriptions SET schedule_type = 'alternate' WHERE lower(COALESCE(schedule_type, '')) = 'weekly';
```

*Note on D1 compatibility:* Existing columns `vendor_profile.supports_refill` and `vendor_customer_rates.refill_paise` remain physically in SQLite (probe-tolerant) so zero historical migrations break, while all application code stops exposing or branching on `refill`. On `vendor_customer_rates` writes, `refill_paise` is mirrored to `container_paise` to satisfy the `NOT NULL` constraint from migration `035`.

---

## 4. Architecture & Security (STRIDE + Ponytail)

### 4.1 Pricing Resolution (`customer_rate_repo.py`)
Single source of truth function `resolve_customer_pricing(conn, user_id)`:
1. Load `config` defaults: `default_buy = int(default_vendor_buy_paise or 2300)`, `default_sell = int(default_customer_sell_paise or 3000)`.
2. Query `users` (`created_via`, `assigned_vendor_id`), `vendor_profile` (`vendor_buy_paise`, `customer_sell_paise`), and `vendor_customer_rates` (`container_paise`).
3. Branch cleanly on customer origin:
   - If `created_via == 'vendor'`:
     - `sell_paise = r.container_paise if r.container_paise is not None else default_sell`
     - `buy_paise = 0`, `margin_paise = 0`, `is_rate_editable_by_vendor = True`
   - Else (`created_via != 'vendor'`, Shodasha-acquired):
     - If assigned vendor has `customer_sell_paise` / `vendor_buy_paise` set: use them (`buy = vp.vendor_buy_paise ?? default_buy`, `sell = vp.customer_sell_paise ?? default_sell`).
     - Else if global fallback `platform_margin_paise > 0`: `buy = default_buy`, `sell = default_sell + platform_margin_paise` (backward-safe if admin previously set global margin).
     - Else: `buy = default_buy`, `sell = default_sell`.
     - `margin_paise = max(0, sell_paise - buy_paise)`, `is_rate_editable_by_vendor = False`.

### 4.2 STRIDE Security Controls
- **Tampering / Elevation of Privilege (Rate Override):**
  - `customer_rate_repo.set_customer_rates()` checks `users.created_via == 'vendor'` inside `WRITE_LOCK`. Any attempt by a vendor to update rates for a Shodasha-acquired customer returns `403 Forbidden` (`RATE_MANAGED_BY_ADMIN`).
  - `get_catalog_context()` and `get_effective_rates()` ignore any legacy `vendor_customer_rates` row for `created_via != 'vendor'` customers so stale rows can never suppress Admin margin.
- **Spoofing / Customer Hijacking (`add_customer`):**
  - `VendorFleetMixin.add_customer()` normalizes the 10-digit Indian phone and checks `SELECT id, role, assigned_vendor_id FROM users WHERE phone = ?`. If ANY non-deleted row matches, it immediately raises `409 ConflictError("A customer with this mobile number already exists.")` before any write.
- **Tampering (Vendor Pricing):**
  - Only `role == 'admin'` endpoints (`POST /v1/admin/vendors`, `PATCH /v1/admin/vendors/{id}/pricing`, `PATCH /v1/admin/config`) can write `vendor_buy_paise`, `customer_sell_paise`, or defaults, enforcing `2000 <= vendor_buy_paise <= customer_sell_paise <= 10000` (₹20–₹100) and logging `before`/`after` to `audit_log`.
  - When Admin updates a vendor's pricing, `reprice_vendor_pending_orders()` updates only `pending`/`placed` unpaid COD orders for that vendor's Shodasha-acquired customers (`created_via != 'vendor'`); delivered/paid orders remain frozen.

### 4.3 Margin & Custody Math (`routes.py`, `fleet_and_profile.py`, `admin/finance.py`)
- At `OrderService.create()`:
  - `sell_paise, buy_paise, margin_paise = resolve_customer_pricing(...)`
  - `orders.water_bill = n * sell_paise`, `orders.vendor_buy_paise = n * buy_paise`, `orders.platform_margin_paise = n * margin_paise`.
- At Cash PoD (`pod_complete` / `triple_commit` / `mark_daily_delivery`):
  - For **Shodasha-acquired** order (`platform_margin_paise > 0`):
    - Cash collected for the order (`cash_for_order`) settles customer ledger (`order -> dues -> advance`).
    - Vendor custody owed to Admin (`in_hand`) increases by the **Admin margin portion** (`min(cash_for_order, remaining_margin_due)`), while the vendor retains their `vendor_buy_paise` share (`cash_for_order - margin_credited`).
  - For **vendor-entered** offline customers (`platform_margin_paise == 0`): `in_hand` is unchanged by offline cash (vendor owns 100% of their register collections), matching existing vendor-register semantics.
- In `GET /v1/admin/reconciliation` and Admin Finance:
  - Return `platform_margin_today_paise` (delivered Shodasha orders today) and `vendor_buy_today_paise` (vendor share on delivered Shodasha orders today), plus per-vendor `in_hand` (margin owed to Admin).

---

## 5. Cross-Surface Changes & Wireframes

### 5.1 Super Admin Web (`apps/admin_app`)
1. **`AddVendorDialog` (`/dashboard/vendors`):**
   ```text
   +-------------------------------------------------------+
   | Onboard Vendor                                        |
   | Name [____________]   Phone [____________]            |
   | Zone [Select zone v]  Max stops [50]  Max jars [250]  |
   |                                                       |
   | -- Container Pricing (20L Water Container) ---------  |
   | Buy from vendor (Rs) [ 23 ]  Sell to user (Rs) [ 30 ] |
   | Admin margin: Rs 7 / container (auto-calculated)      |
   +-------------------------------------------------------+
   ```
2. **`VendorDetail` (`/dashboard/vendors/$vendorId`):**
   - Header / metrics row adds **Container Pricing** card: `Buy ₹23 · Sell ₹30 · Margin ₹7/jar` + `Edit pricing` dialog (`Buy ₹`, `Sell ₹`, live margin readout, saves via `PATCH /v1/admin/vendors/{id}/pricing`).
   - `VendorDetailPanels` Customers table shows single rate `₹30` (or `Admin ₹30` vs `Custom ₹32`) instead of `₹28 / ₹30`.
3. **`AddCustomerDialog` & `Users` Table (`/dashboard/users`):**
   - Remove `Refill ₹` input; single `Container ₹` input (default from `default_customer_sell_paise` when vendor-entered; disabled/auto-filled with `"Vendor Sell Price"` when `App` origin is selected).
   - Schedule dropdown: `Daily` | `Alternate days` (remove `Weekly`).
4. **`Config` (`/dashboard/config`):**
   - Update top pricing defaults card to manage `default_vendor_buy_paise` (₹23) and `default_customer_sell_paise` (₹30) alongside fallback `platform_margin_paise`.
5. **`Finance` (`/dashboard/finance`):**
   - Update margin card to display both **Admin Margin Today** (`₹...`) and **Vendor Purchase Share Today** (`₹...`) on Shodasha-acquired deliveries.

### 5.2 Customer App (`apps/user_app_donor`)
1. **Home Screen (`FeaturedProductsShowcase`):**
   ```text
   Order 20L Water
   +---------------------------------------------------+
   | [Jar Icon]  20L Water Container            Rs 30  |
   |             RO + UV purified · Food-grade jar     |
   |                                     [ Order now ] |
   +---------------------------------------------------+
   ```
   - Single full-width card; removes `20L Refill` card and `"Your vendor supplies 20L + New Jar only"` text.
2. **Plan Builder (`PlanBuilderSheet`):**
   ```text
   Step 1 of 2: Build your plan          [=====o-----]
   +---------------------------------------------------+
   | Delivery schedule                                 |
   | [  Daily  ]  [  Alternate days  ]                 |
   |                                                   |
   | Jars per delivery                                 |
   | [20L Water Container]               [-]  1  [+]   |
   |                                                   |
   | Est. Rs 450 / month · Alternate days (15 drops)   |
   +---------------------------------------------------+
   [ Continue -> ]
   ```
   - Removes `_PlanSku` picker and `"Choose jar type"` completely.
   - Adds `Daily` vs `Alternate days` segmented selector (`InkSegmentedBar` / option cards) wired to `subscriptionEstimate(scheduleType: ...)`.
3. **Booking Sheet (`BookingSheet`):**
   - Remove `refillQty` / `setRefill` / `SkuId.refill` / `DeliveryType.weekly` / `DeliveryType.custom`.
   - Schedule chips: `One-time` | `Daily plan` | `Alternate days`.
   - Items card shows single `20L Water Container` stepper (`containerQty`) + server `DewFlow` total.
4. **Other Donor Screens:** Clean `"refill"` wording from `product_catalog.dart`, `subscription_screen.dart` / `subscription_cards.dart`, `order_card.dart`, `my_orders_screen.dart`, `home_allowance_widgets.dart`, `support_screen.dart`, `edit_profile_sheet.dart`.

### 5.3 Vendor App (`apps/vendor_app`)
1. **`AddCustomerSheet`:**
   - Remove `Refill ₹` input; single `Rate per jar (₹)` (`_container`, default `30`, ₹20–₹100).
   - When `Start monthly plan` is ON: show `Daily` | `Alternate days` segmented selector (`InkSegmentedBar`) + `Jars per delivery` stepper.
2. **`CustomersScreen` (`_CustomerDetailSheet` + list + `_openMarkDailySheet` + `_openSubscriptionSheet`):**
   - List card shows `c.containerPaise` (`₹30/jar`) — fixes the ₹28 `refillPaise` bug.
   - `_CustomerDetailSheet`:
     - If `!c.isVendorCreated` (Shodasha customer): show **read-only** rate pill (`"Shodasha price · ₹30/jar · Managed by Admin"`) — hide editable rate input & Save button.
     - If `c.isVendorCreated` (Vendor-entered customer): show single `"Rate per jar (₹)"` field updating `container_paise`.
   - `_openMarkDailySheet`: prefill & cap cash using `c.containerPaise` (not `c.refillPaise`).
   - `_openSubscriptionSheet`: `Daily` | `Alternate days` segments only (remove `Weekly`).
3. **`DailySheetController` & `DailySheetScreen`:**
   - Fix `draftSku = 'container_20l'`, use `containerPaise` exclusively, remove `refillPaise` references.

### 5.4 Rider App (`apps/rider_app`)
- Remove remaining `refill` references in `handover_mode.dart` and `api_client.dart` (`container_20l` only).

---

## 6. Verification Plan

1. **Backend (`workers/api`):**
   - Update existing test fixtures using `refill` / `supports_refill` where they tested old 2-SKU behavior, and add dedicated tests for:
     - `refill` rejection (`422`) on `/quotes`, `/orders`, `/subscriptions`
     - `POST /v1/vendor/customers` rejecting existing phone numbers (`409`)
     - `PUT /v1/vendor/customers/{id}/rate` rejecting Shodasha-acquired customers (`403`)
     - Admin vendor create/update Buy/Sell pricing -> derived margin (`sell - buy`) -> `catalog` / `orders` / `reconciliation` / `in_hand` margin custody
     - Subscription `daily` (30x) & `alternate` (15x) estimate & creation
   - Run `uv run pytest -q`.
2. **Flutter (`packages/shodasha_ui`, `apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app`):**
   - Run `flutter analyze` across all workspaces (0 issues) and `flutter test` across all apps + new widget tests for `PlanBuilderSheet` (Daily/Alternate), `FeaturedProductsShowcase` (single container card), and `CustomersScreen` (locked Admin rate for Shodasha customers + container rate math).
3. **Admin Web (`apps/admin_app`):**
   - Run `pnpm exec tsc --noEmit`, `pnpm exec biome check`, and `NITRO_PRESET=cloudflare_module pnpm build`.
4. **Context Sync (`Agent.md` Step 5):**
   - Update `context/progress-tracker.md`, `context/flow.md`, `context/decision.md`, and `context/project-overview.md`.
