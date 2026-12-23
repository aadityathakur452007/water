# Feature Spec: QA Fixes, Wallet Chart Upgrade, Returns Removal, Vendor Relocation & Fresh D1 Seed

## Status
Approved via clarifying questions (2026-12-23) — ready for implementation.

## Scope & Requirements

### 1. Customer Orders Screen Simplification (`apps/user_app_donor`)
- **File:** `apps/user_app_donor/lib/features/orders/my_orders_screen.dart`
- Remove the `"Search by order ID, address, or jar…"` `TextField`, `_searchCtrl`, and `"No matching orders"` search-empty state.
- Use `c.allOrders` directly instead of search-filtered lists, keeping the `Water summary` (`7D | 30D | All`) card, `Active` orders, and collapsible `Past orders` month accordions.

### 2. Plans Rebuild Fix & Button Styling (`workers/api`, `apps/user_app_donor`)
- **Root Cause:** `subscriptions` has `CHECK(status IN ('active','paused'))`, so `SubscriptionBillingMixin.cancel()` sets `status = 'paused', canceled_at = <utc>, billing_status = 'canceled'`. `SubscriptionService.create()` previously checked `status != 'canceled'`, which wrongly matched canceled rows (`status = 'paused'`) and rejected new plan creation with `400`.
- **Backend (`workers/api/src/app/services/subscription_service.py` & `workers/api/src/app/services/vendor/sheet_and_analytics.py`):**
  - Update `SubscriptionService.create()` active-plan guard to:
    `WHERE user_id = ? AND canceled_at IS NULL AND status != 'canceled' AND COALESCE(billing_status, 'active') != 'canceled'`.
  - Ensure `SubscriptionService.list()` preserves canceled plans cleanly (returned with `status: 'canceled'` via `_decorate_sub` + `canceled_at`), and `VendorSheetAnalyticsMixin.upsert_customer_subscription` targets the latest non-canceled plan (or creates a fresh row when only canceled rows exist).
- **Frontend (`apps/user_app_donor/lib/features/subscriptions/`):**
  - Replace the plain `OutlinedButton.icon` for `"Build a plan"` in `subscription_screen.dart` with `AppGradientButton` (Shodasha primary brand pill styling).
  - Update `subStrings['canceledNote']` in `subscription_controller.dart` from `"Canceled. Bottle pickup is scheduled by the server."` to `"Canceled. Future deliveries are stopped."` (consistent with removing standalone pickup).

### 3. Wallet Deduplication (`apps/user_app_donor`)
- **Files:** `apps/user_app_donor/lib/features/wallet/donor_wallet_screen.dart`, `payment_history_screen.dart`
- Remove the duplicate `"Payments & deposits"` `_actionTile` from `DonorWalletScreen`.
- Keep the inline `"Recent receipts"` section (showing the latest 4 payments, dynamically filtered by `_selectedChartDate` when tapping/scrubbing the chart, with `"See all"` opening `PaymentHistoryScreen`).

### 4. Remove Standalone Empty Jar Pickup System (All 3 Apps, Backend & Admin)
Empty jar collection stays tied strictly to deliveries (`empties_count` at doorstep PoD / delivery confirmation) and subscription cancellation summary (`jars_to_return`), with no standalone `"Request empty jar pickup"` flow:
- **Backend (`workers/api`):**
  - Update `workers/api/src/app/api/v1/returns.py` so `POST /v1/returns`, `GET /v1/returns`, and `POST /v1/returns/{return_id}/pickup` return `410 Gone` (`RETURNS_RETIRED`), or unmount them where appropriate — keeping `returns` table compatibility & `SubscriptionService.cancel()`'s internal `return_id` / `jars_to_return` response intact so subscription cancellation tests do not break.
  - Remove standalone `returns` tab/queries from Admin Trust (`apps/admin_app/src/routes/(main)/dashboard/trust/-components/trust.tsx`).
- **Customer App (`apps/user_app_donor`):**
  - Remove `"Request empty jar pickup"` tile and `ReturnSheet` wiring from `donor_wallet_screen.dart` and `_pickReturnAddress` from `donor_shell.dart`.
  - Remove `apps/user_app_donor/lib/features/returns/` (`return_sheet.dart`, `returns_controller.dart`) and `createReturn`/`listReturns` from `api_client.dart` (and update `support_screen.dart` FAQ copy to explain doorstep empty-jar exchange during deliveries).
- **Vendor App (`apps/vendor_app`):**
  - Remove `_PickupCard` (`pickup_card.dart`), `returnId` pickup branch in `stop_detail_screen.dart`, `completePickup` in `stops_controller.dart`, `pickupReturn` in `api_client.dart`, and `Empty jar pickup` card copy in `route_screen.dart`.
- **Rider App (`apps/rider_app`):**
  - Confirm no standalone empty-pickup flow exists; keep delivery-time `empties_count` collection intact.

### 5. Fix Spending & Jars Math & Upgrade Wallet Chart UX (`workers/api`, `apps/user_app_donor`)
- **Backend (`workers/api/src/app/repositories/order_repo.py:customer_analytics`):**
  - Handle `payment_status == 'unpaid'` and `'unpaid_udhaar'` as `dues_p = tot`, and `'partial_dues'` by querying `payments` (`cash` vs `upi` paid sums, remainder = `dues_p`).
  - Include `dues_p` in `pt["total_paise"]` (`cash_p + upi_p + dues_p`) for both `orders` and `vendor_counter_sales`.
  - Include orderless delivered `stops` (`WHERE s.customer_id = ? AND s.order_id IS NULL AND s.status = 'done'`), computing true billed value using DB-resolved `resolve_customer_pricing(conn, user_id)` (`sell_paise`) when `cash + upi == 0` so `N jars × customer_rate` always matches the DB.
- **Frontend (`orders_repositories.dart:buildSummaryFromOrders` & `wallet_spend_chart.dart`):**
  - Fix `buildSummaryFromOrders` to mirror `unpaid`/`unpaid_udhaar`/`partial_dues` and include `dues` in `totalPaise`.
  - Upgrade `WalletSpendChart` (`unslop` + `emil-design-eng` + `flutter-ui-essentials`):
    - Hero displays **Total billed** (`totalCash + totalUpi + totalDues`) with `DewFlow` and tabular numerals, plus `N jars · 7 days / 30 days` and `Paid ₹X · Due ₹Y` chips when due > 0.
    - Stacked bars paint **Cash** (`ShodashaTheme.blue`), **UPI** (`ShodashaTheme.greenDark`), and **Due** (`ShodashaTheme.warning`) on a quiet hairline grid.
    - Interactive 60fps `ValueNotifier<int?>` tap + horizontal drag scrub with haptic tick and non-clipping selected-day callout (`Date · N containers · ₹Total · Cash / UPI / Due breakdown`).

### 6. Vendor App: Remove Daily Jar Sheet, Relocate Components & Color-Code Per-User Actions
- **Remove `DailySheetScreen` (`apps/vendor_app`):**
  - Remove `apps/vendor_app/lib/features/daily_sheet/daily_sheet_screen.dart` and all `"Daily Sheet"` buttons/routes from `route_screen.dart`, `customers_screen.dart`, and `earnings_screen.dart`.
- **Relocate Components Where Actually Useful:**
  - Move **"Add guest or extra order"** (`_openGuestSheet`) into **Today's Route** (`RouteScreen` header action + `GuestSaleSheet` submitting directly via `api.commitDailySheet(guestEntries: [...])`), refreshing Route + Earnings + Customers on save.
  - Reuse `_LabeledJarStepper` + `Cash | UPI` tender controls in **`_CustomerDetailSheet` (`_openMarkDailySheet`)** inside `customers_screen.dart` for fast mobile jar/cash marking.
- **Color-Code Per-User / Stop Action Buttons:**
  - In `StopDetailScreen`: `Delivery Handover` (Primary brand gradient), `Collect cash` (`AppButtonKind.money` green), `More actions` (`AppButtonKind.primary` / tinted blue) opening a color-coded sheet (`Issue Rider Cancellation OTP` in blue `ShodashaTheme.blueTint`/`blueDark`, `Report Issue (RTO)` in amber/red `ShodashaTheme.dangerTint`/`danger`).
  - In `_CustomerDetailSheet` (`customers_screen.dart`): `Set/Edit plan` (Blue `AppButtonKind.primary`), `Mark Today's Jar` (Blue-tinted/emerald primary), `Record cash` (`AppButtonKind.money` green), `Delete customer` (`AppButtonKind.danger` red).

### 7. Wipe Live D1 Non-Admin Data & Seed Fresh QA Dataset
- Preserve **both** admin accounts (`+917828442476` and `+919302190067`) and their `access_codes`/`sessions`.
- Delete all non-admin rows across all operational tables (`users`, `vendor_profile`, `rider_profile`, `subscriptions`, `orders`, `stops`, `routes`, `payments`, `ledger`, `ledger_events`, `vendor_counter_sales`, `vendor_day_rollup`, `vendor_customer_rates`, `dues_collection_requests`, `dues_cash_receipts`, `returns`, etc.).
- Seed **3 Users, 3 Vendors, 3 Riders** with valid access codes / passwords, custom rates, active & canceled subscriptions, 30-day order history (paid Cash, paid UPI, unpaid/due), active today route stops, and pending cash dues covering every QA edge case.

## User Flow (Mermaid Sequence — Plans Rebuild & Wallet Chart)
```mermaid
sequenceDiagram
    participant U as Customer App
    participant A as Workers API
    participant DB as D1 Database

    U->>A: POST /v1/subscriptions/{id}/cancel
    A->>DB: UPDATE subscriptions SET status='paused', canceled_at=now, billing_status='canceled'
    A-->>U: 200 {status: "canceled", jars_to_return, total_dues_paise}
    U->>A: POST /v1/subscriptions (new plan)
    A->>DB: SELECT COUNT(*) FROM subscriptions WHERE user_id=? AND canceled_at IS NULL AND billing_status!='canceled'
    DB-->>A: 0 active plans
    A->>DB: INSERT INTO subscriptions (...)
    A-->>U: 201 {status: "active", first_cycle_estimate}
```
