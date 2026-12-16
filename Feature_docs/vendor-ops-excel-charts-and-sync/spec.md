# Spec: Vendor Ops Excel Ledger, Subscriptions, Rider Sync, Admin Add Customer & Unslop Analytics

## 1. Problem & Scope
Extend the Shodasha platform across Backend API + D1 (`workers/api`), Vendor App (`apps/vendor_app`), Rider App (`apps/rider_app`), and Admin App (`apps/admin_app`) so that:
1. **Vendor-Entered Customer Subscriptions**: Vendors can create, edit, pause, or resume monthly/biweekly/weekly recurring jar plans on *existing* vendor-entered (or vendor-assigned) customers—not only during initial customer creation.
2. **Rider App Vendor-Customer Sync & OTP-less Handover**: Riders clearly see vendor-entered customers (`Vendor customer · No OTP` vs `Shodasha customer`), never get blocked by OTP prompts for vendor-added offline customers, and can view/record deliveries for vendor-added customers and extra/guest jars synced with the vendor ledger.
3. **Admin Add Customer & Source Separation**: Admin can add customers directly from `/dashboard/users` with explicit origin separation (`created_via = 'vendor'` vs `'app'`), vendor assignment, opening jars/dues, and optional subscription.
4. **Vendor App "Excel-like" Daily Entry & Counter/Guest Sales**: Vendors get a high-speed tabular daily sheet to record existing-customer deliveries, extra jars, empties returned, cash/UPI/udhaar, AND walk-in **guest / extra orders** in bulk, updating `vendor_cash_today`, `upi_total`, `in_hand`, customer ledger, and jar inventory in a single batched commit.
5. **Vendor App Real-DB Charts & `unslop` UI Overhaul**: `EarningsScreen` becomes a real operational analytics & custody view backed by query-optimized D1 aggregations (collections trend, vendor vs Shodasha customer split, new customers, cash vs UPI vs udhaar collected, jar volume breakdown), built using the `unslop` skill.

---

## 2. `unslop` Audit & Direction (Vendor App)

### 2.1 Audit Findings (`references/signs.md`)
- **Surfaces & Color**:
  - `apps/vendor_app/lib/features/shell/more_hub_screen.dart:L50, L73-L78` & `apps/vendor_app/lib/features/earnings/earnings_screen.dart`: `EmeraldGlassBackdrop` and `LiquidGlassCard(tinted: true)` apply color washes and glass highlights behind operational data; `customers_screen.dart:L718, L953` uses `AppGradientButton` inside crisp white sheets.
  - `customers_screen.dart:L602-L610` places blue-tinted boxes inside sheets instead of neutral hairline containers.
- **Type**:
  - `earnings_screen.dart:L265, L301, L372, L404` and `customers_screen.dart:L629, L651, L668, L730, L769, L815` overuse `FontWeight.w700` for headings, labels, and numbers instead of `400`/`500` weight + size contrast.
  - `earnings_screen.dart:L266` applies negative `letterSpacing: -0.4` on `24px` text (should be `>= 40px` only).
- **Spacing**:
  - `earnings_screen.dart:L308, L332` (`height: 4`, `height: 2`) and `customers_screen.dart:L603` (`vertical: 14`) deviate from clean group/row rhythm (`4, 8, 12, 16, 20, 24`).
- **Components & Copy**:
  - Zero data visualization on `EarningsScreen` — no time-series trend, no Shodasha vs Vendor customer breakdown, and no comparison period reference (`+X% vs prev 7d`).
  - No multi-row Excel-like tabular ledger for rapid daily deliveries, extra jars, and guest sales.
  - Pill badges (`BorderRadius.circular(999)`) are overused on status metadata where quiet mono/tabular labels read cleaner.

### 2.2 `unslop` 5-Line Direction
- **Product**: Shodasha Vendor Ledger — daily water-jar route bookkeeping, customer subscriptions, walk-in/guest sales, and cash custody for local depot operators.
- **Character**: Crisp utilitarian ledger — dense where numbers live, fast enough to tap through in thirty seconds between deliveries.
- **World**: Cool mineral ink-tinted paper (`#F5F7FA` bg, `#FFFFFF` raised card, `#0F172A` 8% hairline borders) with one water-cobalt accent (`#0284C7`) reserved for the primary CTA and primary series; neutral `#16A34A` / `#B45309` semantic accents only for collected/due deltas.
- **Moments**: Switching `7D` / `30D` timeframes to compare collection bars against prior periods, and tapping `+`/`-` across a spreadsheet-like daily ledger with live cash-in-hand totals pinned to the bottom bar.
- **Signature**: A sticky-footer Excel-style daily jar & cash sheet synced with a single clean collection bar chart + tabular Shodasha-vs-Vendor customer breakdown.

*(Note: Floating bottom navigation `LiquidGlassNavBar` and white sheets from branch `053` remain intact per user rule.)*

---

## 3. Data Model & D1 Query Architecture

### 3.1 Migration `043_vendor_counter_sales.sql`
To avoid polluting `users` with fake customer accounts for anonymous guest/walk-in buyers while keeping `vendor_cash_today`, `upi_total`, `in_hand`, and jar totals 100% SQL-auditable and query-fast:
```sql
CREATE TABLE IF NOT EXISTS vendor_counter_sales (
  id TEXT PRIMARY KEY,
  vendor_id TEXT NOT NULL REFERENCES users(id),
  recorded_by_user_id TEXT NOT NULL REFERENCES users(id),
  recorded_by_role TEXT NOT NULL CHECK (recorded_by_role IN ('vendor', 'rider', 'admin')),
  sale_date TEXT NOT NULL,                  -- YYYY-MM-DD (IST)
  sale_kind TEXT NOT NULL CHECK (sale_kind IN ('guest_order', 'extra_order', 'extra_jars')),
  customer_id TEXT REFERENCES users(id),    -- NULL for walk-in guest; populated for existing customer extra order/jars
  customer_label TEXT NOT NULL DEFAULT '',  -- Guest name/phone/note when customer_id is NULL
  sku TEXT NOT NULL CHECK (sku IN ('refill_20l', 'container_20l')),
  qty INTEGER NOT NULL CHECK (qty >= 1 AND qty <= 100),
  empties_returned INTEGER NOT NULL DEFAULT 0 CHECK (empties_returned >= 0 AND empties_returned <= 100),
  unit_paise INTEGER NOT NULL CHECK (unit_paise >= 2000 AND unit_paise <= 10000),
  total_paise INTEGER NOT NULL CHECK (total_paise >= 0 AND total_paise <= 10000000),
  payment_mode TEXT NOT NULL CHECK (payment_mode IN ('cash', 'upi', 'udhaar')),
  cash_paise INTEGER NOT NULL DEFAULT 0 CHECK (cash_paise >= 0),
  upi_paise INTEGER NOT NULL DEFAULT 0 CHECK (upi_paise >= 0),
  udhaar_paise INTEGER NOT NULL DEFAULT 0 CHECK (udhaar_paise >= 0),
  note TEXT NOT NULL DEFAULT '',
  idempotency_key TEXT UNIQUE,
  created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_vcs_vendor_date ON vendor_counter_sales(vendor_id, sale_date);
CREATE INDEX IF NOT EXISTS idx_vcs_customer_date ON vendor_counter_sales(customer_id, sale_date);
```

### 3.2 Subscription Management on Existing Customers
Reuse `subscriptions` table (`id`, `user_id`, `vendor_id`, `schedule_type`, `sku_mix`, `qty`, `billing_mode`, `billing_cycle`, `paid_through_date`, `paid_days_count`, `status`).
- When a vendor creates or updates a subscription for an existing customer:
  - Upsert active/paused subscription scoped to `vendor_id`.
  - Allow editing `qty` (`1–20`), `schedule_type` (`daily | alternate | weekly`), `sku_mix` (`refill | container`), `billing_cycle` (`monthly | 15_days | weekly`), `billing_mode` (`monthly_postpaid | monthly_prepaid | per_delivery`), and `status` (`active | paused | cancelled`).
  - Only vendor-added or vendor-assigned customers owned by that `vendor_id` can be edited.

### 3.3 Query-Budgeted Analytics & Earnings (`GET /v1/vendor/analytics`)
Keep total SQL calls within 1–2 `conn.batch([...])` round-trips using indexed date bounds (`>= start_date AND <= end_date`):
1. **Daily Cash/UPI/Order Series** (aggregated by date across `stops`/`orders`/`payments` + `vendor_counter_sales`).
2. **Customer Source & Growth Summary**:
   - Count of `vendor`-created vs `app` (Shodasha) assigned customers (`created_via`), active subscriptions count, new customers added in selected window (`7d` / `30d` vs previous window), and total outstanding `dues` (`ledger`).
3. **Earnings Integration**:
   - `vendor_cash_today`, `rider_cash_today`, `upi_total`, `in_hand` in `GET /v1/vendor/earnings` explicitly include `vendor_counter_sales` sums for today (`sale_date = today`), broken out cleanly so custody & guest money never drift.

---

## 4. API & App Changes

### 4.1 Backend (`workers/api`)
- `PUT /v1/vendor/customers/{customer_id}/subscription`: Create or update subscription fields (`status`, `qty`, `schedule_type`, `sku_mix`, `billing_cycle`, `billing_mode`) for an existing customer assigned to/created by this vendor.
- `GET /v1/vendor/daily-sheet?date=YYYY-MM-DD`: Returns flat, spreadsheet-ready rows for today's vendor customers (status, subscription qty, jars held, custom rate, dues, today's stop/delivery summary, extra jars/counter sales) + guest/counter sales list for that date.
- `POST /v1/vendor/daily-sheet/commit`: Atomic idempotent batch commit for multiple customer delivery/extra-jar/payment updates AND/OR guest/walk-in counter orders, updating `vendor_counter_sales`, `ledger`, `ledger_events`, `stops`, and returning updated custody totals.
- `GET /v1/vendor/analytics?days=7|14|30`: Batched real D1 analytics (daily earnings/collections series, Shodasha vs Vendor customer counts, new customers in period, cash/UPI/udhaar split, jar breakdown, period deltas).
- `GET /v1/rider/routes/today`: Include `created_via`, `created_by_vendor_id`, `subscription_status` on each stop, plus `vendor_customers` (or dedicated `GET /v1/rider/customers`) so riders see all vendor-added customers and can log an OTP-less handover or extra jar sync when on duty.
- `POST /v1/rider/counter-sale` (or quick delivery): On-duty rider records extra jars or walk-in/vendor-customer handover tied to `vendor_id`, updating `vendor_counter_sales` + `rider_cash_today`.
- `POST /v1/admin/users`: Admin creates a customer (`name`, `phone`, `address`, `pincode`, `created_via`: `'app' | 'vendor'`, `vendor_id`, `refill_paise`, `container_paise`, optional subscription & opening held/dues). Rejects duplicate active phones cleanly (`409 Conflict`) and sets `created_by_vendor_id` when `created_via == 'vendor'`.

### 4.2 Frontend Surfaces
- **Vendor App (`apps/vendor_app`)**:
  - **Analytics / Money Tab (`EarningsScreen`)**: Period toggle (`7D` / `30D`), compact KPI row (Total Collected, Vendor/Rider Cash In Hand, Direct UPI, Outstanding Dues), **one primary bar/trend chart** (`CustomPainter` stacked/grouped collections by day), **Customer Split & Growth panel** (Shodasha vs Vendor-added customers, active plans, new this period), and **Collection Breakdown** (`Guest & Extra Sales` vs `Scheduled Subscriptions` vs `One-Time App Orders`).
  - **Excel-style Daily Sheet (`DailySheetScreen` accessible from Route / Quick Sheet & Customers)**: Horizontal + vertical tabular grid (`Customer | Plan | Jars | Extra | Empty | Cash/UPI/Due | Paid`) with quick `+`/`-` steppers, **+ Add Guest / Extra Order** row, and sticky bottom totals bar (`Jars`, `Cash ₹`, `UPI ₹`, `Udhaar ₹`) with single `Save sheet` action.
  - **Customer Detail Subscription Editor**: Dedicated subscription card inside `_CustomerDetailSheet` to start/edit/pause monthly plan (`Daily / Alternate / Weekly`, qty, SKU, billing cycle).
- **Rider App (`apps/rider_app`)**:
  - Clear `Vendor customer · No OTP` vs `Shodasha customer` tag on stop cards (`DeliveryScreen`).
  - Sync toggle / drawer for `Vendor Customers` (`GET /v1/rider/customers`) so rider sees newly vendor-added customers even before next-day route generation and can record OTP-less delivery/extra jars on the spot.
- **Admin App (`apps/admin_app`)**:
  - `Add Customer` dialog on `/dashboard/users` (`AddCustomerDialog`), pre-selecting Origin (`Shodasha App` vs `Vendor-Entered`) + Vendor dropdown + rates + optional monthly subscription, refreshing users table and KPIs cleanly.
