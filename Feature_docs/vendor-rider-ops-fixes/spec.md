# Feature Spec: Vendor & Rider Operations Overhaul (8+1 Interconnected Fixes)

**Status:** Draft — Awaiting User Approval  
**Affects:** `workers/api`, `apps/vendor_app`, `apps/rider_app`, `apps/user_app_donor`, `apps/admin_app`

---

## 1. Problem Map & Interconnections

1. **Vendor Customer Lifecycle (#1, #2, #8):**
   - **#1 Delete Customer:** Vendor can add customers but cannot remove/archive them. Must check `ledger.dues` first and prompt Vendor to collect dues before deleting.
   - **#2 Uneducated / Non-App Monthly Customers:** Vendor-added customers without an app account (`password_hash` empty) cannot read a 4-digit Delivery OTP.
   - **#8 Daily Delivery Marking:** Vendor needs a direct way to mark daily delivery status (Delivered / Not Delivered, Jars Delivered, Jars Returned) for their added customers.
2. **Empty Jar Returns on ₹28 Refill (#3):**
   - `RiderService.routes_today()` sets `max_empties = jars_held`. When `ledger.held == 0` (e.g., paper-register customer with physical jar at home), the Rider cannot record returned jars on a ₹28 refill order.
3. **Unpaid Delivery Khata & Flexible Payment Cycles (#4, #5):**
   - **#4 "Customer did not pay today":** Rider is currently hard-blocked from completing COD delivery if cash isn't collected. Needs a "Not paid today" toggle that completes delivery and adds the unpaid amount to `ledger.dues`.
   - **#5 Payment Cycles & Paid-Days Tracking:** Both Rider and Vendor need to mark how many days of payment have been received (supporting both advance payment and past-dues settlement) across `Daily`, `Weekly`, `15 Days`, and `Monthly` cycles, and only prompt to collect after those paid days.
4. **Cash & Custody Reconciliation (#6, #7):**
   - **#6 COD Mismatch (₹88 vs ₹81):** Unify today's cash/COD calculation across Rider PoD, Vendor `RouteScreen`, and Vendor `EarningsScreen` (`r.date = day OR substr(o.window_start, 1, 10) = day`), and fix any hardcoded/stale `710` / `in_hand` discrepancy.
   - **#7 "Agency cash (in hand)":** Explicitly show the breakdown of cash held by **Vendor + Riders** minus cash **Submitted to Agency/Admin** (`in_hand = rider_cash + vendor_cash - agency_submitted`).
5. **Refill-Only vs. New-Jar-Only Vendors (New Requirement):**
   - Some vendors only supply **20L + New Jar (`container`)** and do **not** supply **20L Refill (`refill`)**.

---

## 2. Proposed Solution Architecture (Minimum-Code, Single Source of Truth in D1)

### A. Database Changes (`workers/api/migrations/037_vendor_ops_and_cycles.sql`)
1. `users`: add `is_archived INTEGER NOT NULL DEFAULT 0` (soft-delete preserves historical orders & ledger integrity).
2. `vendor_profile`: add `supports_refill INTEGER NOT NULL DEFAULT 1` (Admin/Vendor configurable; when `0`, vendor only supplies `container` / new jars).
3. `subscriptions`:
   - Re-enable `billing_cycle` (`daily`, `weekly`, `15_days`, `monthly`) alongside `monthly_postpaid` / `cod`.
   - Add `paid_through_date TEXT` (IST `YYYY-MM-DD`, nullable) and `paid_days_count INTEGER NOT NULL DEFAULT 0` to track advance/settled days.
4. `vendor_customer_rates` (or `users` metadata): no new table needed; `password_hash IS NULL/empty` already identifies offline/uneducated customers who have not claimed the app.

### B. Backend (`workers/api`)
1. **Delete / Archive Customer (`DELETE /v1/vendor/customers/{customer_id}`):**
   - Verify `assigned_vendor_id == vendor_id`.
   - Check `ledger.dues` (and active unpaid orders): if `dues > 0`, return `409 DUES_PENDING` with `{ dues_paise }` so the Vendor app prompts *"Collect ₹X dues first before deleting this customer"*.
   - Also allow `POST /v1/vendor/customers/{id}/collect-dues` (records cash collected into `in_hand` and clears `ledger.dues` to `0`).
   - Once `dues == 0`, set `users.is_archived = 1`, cancel any active subscription, and hide from Vendor's active customer list.
2. **Offline / Uneducated Customer OTP Bypass & Vendor Daily Marking (#2, #8):**
   - Expose `is_offline_customer` (`password_hash` empty) on `today_route` (Vendor & Rider).
   - In `VendorService.pod_complete()` and `RiderService.complete_stop()`: if `is_offline_customer` is true, allow completing delivery **without** `delivery_otp`.
   - Add `POST /v1/vendor/customers/{customer_id}/daily-delivery` so a Vendor can directly mark today's delivery (`delivered: bool`, `fulls_delivered: int`, `empties_returned: int`, `cash_collected_paise: int`) for any added customer — creating/completing today's stop + updating `ledger.held` and `ledger.dues` atomically.
3. **Empty Jar Returns on ₹28 Refill (#3):**
   - In `RiderService.routes_today()` and `VendorService.today_route()`: set `max_empties = max(jars_held, qty)` (or `jars_held + qty` when `qty > 0`), and in `pod_complete()` / `triple_commit()` compute `new_held = max(0, held + fulls_given - empties_count)` so `ledger.held` never goes negative even if a paper-register customer returns an existing jar when `held == 0`.
4. **"Customer Did Not Pay Today" & Payment Cycles / Paid Days (#4, #5):**
   - In `RiderService.complete_stop()` and `VendorService.pod_complete()`: accept `payment_collected: bool = True` (or `cash < amount_due` with `unpaid_today: bool`).
   - When `unpaid_today == True`: complete the delivery normally, add `amount_due` to `ledger.dues`, set `stops.triple.cash = 0`, `order.payment_status = 'unpaid_udhaar'`, and do **not** increment `vendor_profile.in_hand`.
   - Add `POST /v1/ops/customers/{customer_id}/payment-days` (accessible by both **Rider** and **Vendor**):
     - Supports setting `billing_cycle` (`daily` | `weekly` | `15_days` | `monthly` — Vendor) and recording `days_paid` + `cash_paise` received.
     - **Past dues mode:** reduces `ledger.dues` by `cash_paise` (and credits `in_hand`).
     - **Advance mode:** advances `subscriptions.paid_through_date` by `days_paid` days from `max(ist_today, current paid_through_date)`.
     - While `ist_today <= paid_through_date`, Rider/Vendor stops show **`₹0 due (Paid for X more days)`**; starting the day after `paid_through_date`, normal collection resumes.
5. **Cash & "Agency Cash (In Hand)" Reconciliation (#6, #7):**
   - Unify `VendorFleetMixin.earnings()` query to `(r.date = ? OR substr(o.window_start, 1, 10) = ?)` (matching `today_route`).
   - Return explicit breakdown in `/v1/vendor/earnings`:
     - `rider_cash_today`: sum of `cash` collected by riders today.
     - `vendor_cash_today`: sum of `cash` collected by vendor today.
     - `total_cash_today`: `rider_cash_today + vendor_cash_today`.
     - `in_hand`: exact cumulative `vendor_profile.in_hand` (total cash collected by Vendor + Riders minus Admin/Agency handovers).
   - Audit & clean up any hardcoded/stale `710` / `in_hand` discrepancy in D1 & `vendor_app`.
6. **Non-Refill Vendor Handling (New Requirement):**
   - `vendor_profile.supports_refill` (`1` default, `0` for jar-only vendors).
   - When a customer's assigned vendor has `supports_refill = 0` (or when checking catalog/quote/order):
     - `GET /v1/catalog` hides/disables `refill` (shows `Only 20L + New Jar available from your vendor`).
     - `POST /v1/orders` & `POST /v1/subscriptions` return a clear `422 VENDOR_NO_REFILL` error if `refill` is requested for a jar-only vendor, prompting the customer to order `20L + New Jar` (or contact support/admin to reassign).

---

### C. Key UI Changes
- **`apps/vendor_app`:**
  - `CustomersScreen` / `_CustomerDetailSheet`: Add **Delete Customer** (checks dues first -> offers `Collect ₹X & Delete`), **Billing Cycle** (`Daily` / `Weekly` / `15 Days` / `Monthly`), **Mark Days Paid**, and **Mark Today's Delivery** (Delivered / Not Delivered, Jars Given, Jars Returned).
  - `AddCustomerSheet`: Allow setting `Billing Cycle` + `Initial Paid Days`.
  - `HandoverSheet`: Allow `Offline Customer` 1-tap completion without OTP, and `Unpaid Today (Udhaar)` option.
  - `EarningsScreen`: Show explicit breakdown: `Rider Cash Today` + `Vendor Cash Today` = `Total Collected`, and `Agency Cash (In Hand)` = `Total Collected (All-Time) - Submitted to Agency`.
- **`apps/rider_app`:**
  - `PodSheet`:
    - Allow `Return Jar` stepper up to `max(jars_held, qty)` (never locked at 0 on ₹28 refill).
    - Add **"Customer did not pay today"** toggle on COD stops (adds to Udhaar/dues, completes delivery).
    - Skip OTP input for `is_offline_customer == true`.
    - Add **"Mark Days Paid"** action for cycle customers (`Daily` / `Weekly` / `15 Days` / `Monthly`).
