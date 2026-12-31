# Feature Spec: Admin Panel Completeness (RBAC, Broadcast Notifications, Content CMS & Reports)

> Status: **Approved, Implemented, Migrated (`060`) & Pushed to `main` (`ADR-360`)**
> Scope: `workers/api`, `apps/admin_app`, `apps/user_app_donor` (dynamic banner/listing consumer)

---

## 1. Locked Owner Requirements (Clarifying Interview)

1. **Scope (A1):** Implement all 4 missing admin pillars in clean phases:
   - **Phase 1 — Roles & Permissions (Team RBAC)**
   - **Phase 2 — Broadcast Notifications (Offers, Updates, Announcements)**
   - **Phase 3 — Self-Serve Reports Export (Date-Range CSV Downloads)**
   - **Phase 4 — Content Management (No-App-Update Home Banner, Offer Badge & Listing Copy)**
2. **RBAC Model (A2):** Preset roles (`super_admin`, `ops`, `finance`, `viewer`) + per-member permission overrides (`grant` / `revoke`), enforced server-side on every endpoint AND reflected in the Admin sidebar/UI.
3. **Content CMS Scope (A3):** Live editable Customer Home announcement banner, promo/offer badge, and 20L water container listing title/subtitle + support details delivered through existing `/v1/catalog` and `/v1/app-config` without requiring an app update.

---

## 2. Admin Sitemap (Updated)

```
/dashboard                                  [any admin role]
├── /dashboard                              Overview KPIs
├── /dashboard/live                         Live Fleet Map        [ops.dispatch]
├── /dashboard/analytics                    Analytics Charts      [finance.view | reports.export]
├── /dashboard/orders                       Orders                [users.view | ops.dispatch]
├── /dashboard/finance                      Finance & Margin      [finance.view]
├── /dashboard/payments                     Payments & Refunds    [finance.view / refunds.act]
├── /dashboard/ledger                       Jar Ledger            [finance.view]
├── /dashboard/reports            (NEW)     Self-Serve Reports    [reports.export]
├── /dashboard/users                        Users                 [users.view / users.manage]
├── /dashboard/vendors                      Vendors               [vendors.manage]
├── /dashboard/trust                        Trust & Leaves        [ops.dispatch]
├── /dashboard/notifications      (NEW)     Broadcast Center      [notifications.send]
├── /dashboard/content            (NEW)     App Content CMS       [content.edit]
├── /dashboard/dispatch                     Dispatch              [ops.dispatch]
├── /dashboard/zones                        Operating Zones       [ops.dispatch]
├── /dashboard/team               (NEW)     Roles & Permissions   [team.manage]
├── /dashboard/audit                        Audit Log             [audit.view]
└── /dashboard/config                       System Config         [config.edit]
```

---

## 3. Roles & Permissions Matrix (RBAC — Phase 1)

| Permission | `super_admin` | `ops` | `finance` | `viewer` | Controls |
|---|---:|---:|---:|---:|---|
| `users.view` | Yes | Yes | Yes | Yes | Read users, orders, addresses |
| `users.manage` | Yes | Yes | No | No | Create user, suspend/unsuspend, password reset, assign vendor, office tag |
| `vendors.manage` | Yes | Yes | No | No | Create/edit vendor, access codes, attach riders, leaves |
| `ops.dispatch` | Yes | Yes | No | No | Live fleet, dispatch, operating zones, trust queue |
| `finance.view` | Yes | No | Yes | Yes | Finance, ledger, custody, payments read |
| `refunds.act` | Yes | No | Yes | No | Claim/complete/fail refunds, ledger adjust, dues write-off |
| `reports.export` | Yes | Yes | Yes | Yes | Generate & export CSV reports |
| `notifications.send` | Yes | Yes | No | No | Broadcast offers/updates/announcements |
| `content.edit` | Yes | No | No | No | Live banner, offer badge, listing copy |
| `config.edit` | Yes | No | No | No | Pricing rates, margin, damage fees, tracking policy |
| `audit.view` | Yes | Yes | Yes | Yes | View & export audit log |
| `team.manage` | Yes | No | No | No | Create/edit admin team members, roles & permissions |

**Security Invariants (`ssdlc`):**
- Existing `role='admin'` rows default to `admin_role='super_admin'` (zero lockout).
- Every admin route uses `require_admin_perm("<perm>")` on the backend—UI hiding is convenience only, never the security boundary.
- Self-lockout guard: cannot suspend yourself or strip `team.manage` from the last active `super_admin`.

---

## 4. Request / Response Flows & Data Model (`060_admin_rbac_cms_announcements.sql`)

### 4.1 Schema Additions (`060`, expand-only)
1. `users`:
   - `admin_role TEXT NOT NULL DEFAULT 'super_admin'`
   - `admin_permissions_json TEXT NOT NULL DEFAULT '{}'` (`{"grant": [...], "revoke": [...]}`)
2. `admin_announcements`:
   - `id TEXT PRIMARY KEY`
   - `title TEXT NOT NULL`
   - `body TEXT NOT NULL`
   - `kind TEXT NOT NULL DEFAULT 'announcement'` (`announcement` | `offer` | `alert`)
   - `audience TEXT NOT NULL DEFAULT 'user'` (`user` | `vendor` | `rider` | `all`)
   - `recipient_count INTEGER NOT NULL DEFAULT 0`
   - `created_by TEXT NOT NULL`
   - `created_at TEXT NOT NULL`
3. `config` seed keys (no schema change, allowlisted in `/v1/app-config` & `/v1/catalog`):
   - `home_banner_enabled`, `home_banner_title`, `home_banner_subtitle`, `home_banner_tone`, `home_offer_badge`
   - `catalog_container_title`, `catalog_container_subtitle`

### 4.2 Broadcast Flow (`POST /v1/admin/notifications/broadcast`)
```mermaid
sequenceDiagram
    participant A as Admin UI
    participant API as water-admin
    participant DB as D1 Database
    participant Push as Notify Queue / DO
    participant App as Mobile Apps

    A->>API: POST /v1/admin/notifications/broadcast {audience, kind, title, body}
    API->>API: require_admin_perm("notifications.send") + validate lengths
    API->>DB: INSERT admin_announcements + chunked INSERT notifications (target role, active)
    API->>DB: INSERT audit_log (notifications.broadcast)
    API-->>A: 201 {id, recipient_count}
    API-)Push: emit_sync_signal(scope="notifications")
    App->>API: GET /v1/notifications -> shows announcement/offer in bell inbox
```

### 4.3 Self-Serve CSV Reports (`GET /v1/admin/reports/{key}/export?from=...&to=...`)
- Report keys (`reports.export` permission):
  1. `orders` — Order ID, Date, Customer, Phone, Vendor, Jars, Mode, State, Water Bill, Platform Margin, Total
  2. `payments` — Payment/Refund ID, Order ID, Method, Status, Amount, Vendor/Rider, Timestamp
  3. `revenue_commission` — Daily summary (Delivered Orders, Jars, Gross Revenue, Vendor Buy Share, Platform Commission, COD vs UPI)
  4. `custody_dues` — Customer ID, Name, Phone, Vendor, Jars Held, Deposit Held, Outstanding Dues, Office Flag
  5. `vendor_settlement` — Vendor ID, Name, Active, Stops, Delivered, Cash In Hand, COD Margin Owed
- All string cells pass `_csv_safe()` formula-injection neutralization (`= + - @ \t \r`).

---

## 5. Wireframes (Admin Pages & Customer App Hook)

### 5.1 Team & Permissions (`/dashboard/team`)
```
+-----------------------------------------------------------------------+
| Team & Permissions                              [ + Add Team Member ] |
+-----------------------------------------------------------------------+
| Name       | Phone        | Preset Role  | Overrides    | Actions     |
| Aditya     | 93021••••67  | Super Admin  | None         | [Edit]      |
| Priya Ops  | 98261••••12  | Ops/Support  | +refunds.act | [Edit][Block]
| Rahul Fin  | 99812••••40  | Finance      | None         | [Edit][Block]
+-----------------------------------------------------------------------+
  Edit Modal:
  - Preset Role: [ Super Admin | Ops | Finance | Viewer ]
  - Permission Matrix checkboxes (auto-filled from preset, toggle overrides)
```

### 5.2 Broadcast Notifications (`/dashboard/notifications`)
```
+-----------------------------------------------------------------------+
| Send Announcement / Offer                                             |
+-----------------------------------------------------------------------+
| Audience: [ All Customers ]  Type: [ Offer / Update / Alert ]         |
| Title:    [ Summer Hydration Offer — ₹0 Upfront Deposit             ] |
| Message:  [ Order morning 20L jars with live tracking & OTP.        ] |
|                                          [ Send to Target Users -> ]  |
+-----------------------------------------------------------------------+
| Recent Broadcasts                                                     |
| 31 Dec · Offer · Customers (142 sent) — "Summer Hydration Offer..."   |
+-----------------------------------------------------------------------+
```

### 5.3 Content CMS (`/dashboard/content`) -> Customer Home (`DonorHomeTab`)
```
Admin (/dashboard/content):
  - Home Banner: [ ON/OFF ]  Tone: [ Info | Offer | Alert ]
  - Banner Title:    [ Morning Delivery Slot Open: 7 AM – 12 PM       ]
  - Banner Subtitle: [ Zero upfront jar deposit on all new plans.     ]
  - 20L Listing Title:    [ 20L Water Container                       ]
  - 20L Listing Subtitle: [ Pure RO + UV water · Food-grade 20L jar   ]
  - Offer Badge:          [ ₹0 Deposit ]
  [ Save & Publish Live ]  -> invalidates /catalog & /app-config cache

Customer App (DonorHomeTab):
  - Renders calm Banner strip (when enabled) + Offer pill + live Listing copy
```

### 5.4 Self-Serve Reports (`/dashboard/reports`)
```
+-----------------------------------------------------------------------+
| Business Reports                                                      |
| Date Range: [ 2026-12-01 ] to [ 2026-12-31 ]                          |
+-----------------------------------------------------------------------+
| [ Orders & Deliveries ]        [ Revenue & Commission ]               |
| Full filtered order history    Daily revenue, vendor share & margin   |
| [ Download CSV ]               [ Download CSV ]                       |
|                                                                       |
| [ Payments, Failed & Refunds ] [ Custody & Customer Dues ]            |
| All transactions + failures    Jars held, deposits & unpaid dues      |
| [ Download CSV ]               [ Download CSV ]                       |
|                                                                       |
| [ Vendor Settlement ]                                                 |
| Cash in hand & COD margin owed                                        |
| [ Download CSV ]                                                      |
+-----------------------------------------------------------------------+
```
