# Customer Origin & Vendor-Entered Separation

## Goal
Permanently separate vendor-entered customers from self-registered app customers across D1, `workers/api`, `apps/admin_app`, and `apps/vendor_app` without duplicating user rows or breaking foreign keys (`orders`, `addresses`, `ledger`, `subscriptions`).

## Database Design (`042_customer_origin.sql`)
- Add two immutable provenance columns to `users`:
  - `created_via TEXT NOT NULL DEFAULT 'app'` (`'app'` | `'vendor'`)
  - `created_by_vendor_id TEXT` (vendor `users.id` that onboarded the customer, or `NULL`)
- Keep `is_offline_customer` (`038`) as the mutable OTP-bypass flag: `1` while offline, cleared to `0` when the customer claims their account in `UserRepo.claim_precreated_user()`.
- Keep `created_via` and `created_by_vendor_id` untouched during `claim_precreated_user()` and `admin_assign_user_vendor()`, so vendor-origin provenance survives app signup and vendor reassignment.
- Backfill existing rows from `is_offline_customer = 1`, empty `password_hash` + `assigned_vendor_id`, `ledger_events` (`ref_id LIKE 'vendor_onboard:%'`), and `audit_log` (`action = 'vendor.customer.onboard'`).
- Index: `idx_users_created_via ON users(created_via, created_by_vendor_id)`.

## SSDLC & Invariants
- `created_via` and `created_by_vendor_id` are server-derived only (from authenticated vendor session `_uid(user)` in `VendorFleetMixin.add_customer()`) — never accepted from client payloads.
- Cross-vendor reads remain strictly scoped (`assigned_vendor_id = vendor_id`).

## API & UI Surface
1. **`workers/api`**:
   - `VendorFleetMixin.add_customer()`: sets `created_via = 'vendor'`, `created_by_vendor_id = vendor_id` for new rows (`is_new = True`).
   - `VendorFleetMixin.today_customers()`: emits `created_via` and `created_by_vendor_id` alongside `is_offline_customer`.
   - `AdminReadRepo`:
     - `users_page()` supports `source` (`"" | "vendor" | "app"`) and emits `created_via`, `created_by_vendor_id`, `created_by_vendor_name`, `is_offline_customer`.
     - `user_detail()` emits `created_via`, `created_by_vendor_id`, `created_by_vendor_name`, `is_offline_customer`.
     - `vendor_detail()` emits `customers` summary + list (`created_via`, `is_offline_customer`, `held`, `dues`, `custom_refill_paise`, `custom_container_paise`, `is_vendor_created`) for customers owned/onboarded by `vendor_id`.
2. **`apps/admin_app`**:
   - `/dashboard/users`: `Source` column badge (`Vendor · Offline`, `Vendor · App`, `App signup`) and `Source` filter dropdown.
   - `/dashboard/vendors/$vendorId`: dedicated **Customers** panel showing vendor-entered vs app-assigned customers, offline/app status, custom rates, held jars, and dues.
3. **`apps/vendor_app`**:
   - `CustomersScreen`: clear status chip per customer (`Offline` vs `App` + `Added by you` indicator when `createdByVendorId` / `createdVia == 'vendor'`).
