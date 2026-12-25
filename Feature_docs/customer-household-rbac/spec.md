# Spec — Customer Household Role-Based Access Control (RBAC)

> **Status:** DRAFT SPEC — pending explicit owner approval (`Agent.md` Step 6 hard gate). **Zero implementation code written.**
> **Target Surfaces:** `workers/api`, `apps/user_app_donor`, `apps/admin_app`, `apps/vendor_app` / `apps/rider_app` (continuity verified)
> **Skills Loaded & Applied:** `ssdlc` (data classification, STRIDE, service-layer authz, anti-enumeration), `design-patterns` (layered Controller-Service-Repo, write-fences, DTO boundary), `user-flows` (end-to-end journeys, sequence diagrams, route maps), `flutter-ui-essentials` (`BottomPadding`, `Scrollbar`, `autofillHints`, `orPlaceholder`, `HitTestBehavior.opaque`), `ui-checklist` (loading/empty/error/confirmation/states), `design-basics` & `emil-design-eng` (48dp targets, `ShodashaTheme`, `AppButton` state motion, `prefers-reduced-motion`).
> **Migration Coordination:** Claims **`050_household_rbac.sql`** (current head on disk is `049_customer_margin_override.sql`). *Note:* unimplemented `Feature_docs/growth-deposit-ops-expansion/spec.md` (ADR-315) must renumber its planned `050`/`051` migrations to `051`/`052` when implemented; §10 documents exact cross-feature invariants.

---

## 1. Locked Product Decisions (Confirmed)

1. **5-Phone Household Entity Cap:** One customer (`Head`, including vendor-added customers with `created_via='vendor'` and custom `vendor_customer_rates`) can appoint up to **4 family members** (`5 phones total per single entity`: `1 Head + <= 4 active/pending members`). Pending invites consume a slot immediately.
2. **Single Billing & Quota Entity (`entity_user_id`):** Head + active members resolve to one `entity_user_id` (`head_user_id`) for `orders`, `delivery_otp`, `subscriptions`, `addresses`, custody `held`, `ledger`, `resolve_customer_pricing(entity_user_id)`, `daily_jar_limit`, unpaid `dues`, `suspended`, and referral/deposit rules.
3. **Onboarding (OTP + Explicit Consent):** Head enters phone + assigns role (`manager` or `receiver`); invite enters `pending_invite` (`48h` default TTL, configurable `24–48h`). The invitee signs in via their own phone OTP in `apps/user_app_donor` and explicitly taps **Accept Invite** (or **Decline**) before gaining entity access.
4. **Strict Uniform Conflict Policy:** Any phone already existing anywhere in `users` (`user`, vendor-added customer, `vendor`, `rider`, `admin`) or already `active` / `pending_invite` in any household MUST be rejected with **one uniform, role-blind error message** (`"This phone number already exists or cannot be added."`, HTTP `409 HOUSEHOLD_PHONE_CONFLICT`) — never disclosing actor role or account type — protected by multi-layer anti-enumeration throttling.
5. **Service-Layer RBAC Enforcement:** Flutter UI hiding is UX only; every backend customer route enforces `require_household_scope(...)` from server-derived `actor_user_id` and `household_role`.
6. **Non-Repudiable Attribution & Instant Revocation:** Every order/delivery/audit mutation records `actor_user_id`. Removing a member, changing a role, or suspending Head revokes affected sessions in D1 and fires a cross-worker write-fence (`actor_fp:<hash16>`) so the `10s` `_session_cache` cannot grant stale access across Cloudflare isolates or D1 read replicas.

---

## 2. Data Classification & STRIDE Threat Model (`ssdlc`)

### 2.1 Data Classification

| Data Asset | Classification | Storage / Transit | Handling Rule |
|---|---|---|---|
| `users.phone`, `household_members.invited_phone` | **PII (High)** | D1 (`TEXT`), TLS in transit | Never stored raw in Bloom bitset, Edge Cache, or KV. Masked (`+91 ••••• 43210`) in unaccepted/public views and logs. |
| `sessions.token_hash`, `refresh_hash`, `otp_codes.code_hash` | **Secret / Credential (Critical)** | D1 (`SHA-256` hex only) | Never returned in API responses or logs. Bearer compared via hash lookup; OTP compared via constant-time `hmac.compare_digest`. |
| `BLOOM_PEPPER_SECRET` | **Cryptographic Key (Critical)** | Cloudflare Worker Secret (`env.BLOOM_PEPPER_SECRET`) | Minimum 32-byte random key; never in `wrangler*.jsonc`, git, or logs. Rotatable via Bloom epoch bump. |
| `ledger`, `orders`, `payments`, `vendor_customer_rates` | **Financial / Custody (High)** | D1 (`entity_user_id` keyed) | Only `head` mutates wallet/dues/plans/addresses. `manager` only places COD/extra orders within `entity_user_id` server-truth pricing & `daily_jar_limit`. |
| `order_events.actor_id`, `audit_log.actor`, `household_members` | **Audit / Non-Repudiation (High)** | D1 append-only | Derived strictly from authenticated session (`actor_user_id`), never from request body/headers. |

### 2.2 Trust Boundaries

```
[Untrusted Client: apps/user_app_donor]
   │  TLS + Bearer token + X-Device-Id + X-D1-Bookmark
   ▼
[Edge Gateway: water-gateway*]  ── IP body-cap (2MB) & edge rate limit (60/min auth, 300/min API)
   │  Internal Cloudflare Service Binding
   ▼
[Customer Worker: water / water-2]
   ├─ get_db_conn()        ── checks write-fence (`actor_fp:<16>`, `pricing:global`) → `first-primary` vs replica
   ├─ get_current_user()   ── resolves `actor_user_id`, `entity_user_id`, `household_id`, `household_role`
   ├─ require_household_scope(...) ── hard RBAC gate before any service mutation/read
   ├─ EdgeBloomFilter      ── HMAC-SHA256 bitset in L1 / caches.default / KV + dirty-tail D1 check
   └─ D1 / KV / SMS Adapter
```

### 2.3 STRIDE Threat Matrix

| Threat | Attack Vector | Mitigation & Chosen Control |
|---|---|---|
| **S — Spoofing** | Invitee tries to accept another user's invite; client sends spoofed `entity_user_id` or `role` in body/headers. | `entity_user_id`, `actor_user_id`, and `household_role` are derived solely server-side from `sessions JOIN users LEFT JOIN household_members`. Invite acceptance binds `invited_phone == verified_phone` (from `otp_codes` consume) and requires explicit user tap on `POST /v1/household/invites/{id}/accept`. |
| **T — Tampering** | Race condition: Head fires 5 parallel `POST /household/invites` requests to bypass the 4-member cap; member tampers with order price or plan. | Atomic conditional `INSERT ... SELECT ... WHERE (SELECT COUNT(*) FROM household_members WHERE household_id=? AND status IN ('pending_invite','active')) < 4` inside `WRITE_LOCK`, plus trigger/check fallback. All pricing/quotes stay server-side via `resolve_customer_pricing(entity_user_id)`. |
| **R — Repudiation** | Manager places an extra order or Receiver confirms delivery, then Head or Member disputes who acted. | `order_events.actor_id` and `orders.actor_user_id` record `actor_user_id`; `order_events.actor_role` records `household:manager` / `household:receiver` / `user`; `audit_log.actor` records `actor_user_id` on every invite, accept, decline, role-change, remove, leave, order, and delivery confirmation. |
| **I — Information Disclosure** | Attacker uses "Appoint Member" input as a phone oracle to discover whether a number belongs to a vendor, rider, admin, or customer; or Bloom filter bitset leaks phones if KV dumps. | (1) Bloom filter hashes normalized E.164 with `HMAC-SHA256(BLOOM_PEPPER_SECRET, phone)` — offline dictionary attack impossible without Worker secret. (2) Any match (`users` any role OR `household_members` active/pending) returns identical `409 HOUSEHOLD_PHONE_CONFLICT` (`"This phone number already exists or cannot be added."`) with identical JSON shape. (3) Invitee `otp/start` returns uniform `200` masked response even if no invite exists (sends SMS only when valid `pending_invite` exists). (4) `Receiver` is denied `orders` list/history, `ledger/me`, `payments/me`, `subscriptions`, and `addresses` CRUD (`403`). |
| **D — Denial of Service** | Botnet probes millions of phones via invite endpoint; abusive Head repeatedly invites/removes members; stale Bloom hits D1. | (1) Bloom == False + clean dirty-tail short-circuits unregistered checks in memory/KV with 0 `users` index lookups. (2) Multi-layer D1+L1 `rate_counters`: `5/day` per Head (`hh-invite:head:{id}`), `20/hr` per IP (`hh-invite:ip:{ip}`), `8 additions / 30 days` per household, `7-day` rejoin cooldown per `(household_id, phone)`. (3) Invite OTP start limited `5/phone/hr` and `20/ip/hr`. |
| **E — Elevation of Privilege** | Removed member or downgraded `manager -> receiver` exploits `10s` `_session_cache` or D1 read replica lag; `manager` calls `POST /billing/dues/request` or `POST /subscriptions`; `receiver` calls `POST /orders`. | (1) Every customer endpoint guarded by `require_household_scope(...)` in FastAPI deps + service checks. (2) Removal / role-change / leave / Head-suspend revokes member `sessions` AND writes `rwfence:actor_fp:{token_hash[:16]}` in KV + L1; `get_db_conn` routes fenced requests to `first-primary` and `get_current_user` bypasses `_session_cache` on active fence. (3) `users.suspended=1` on Head blocks all household writes (`require_active_user`) and revokes member sessions on Admin suspend. |

---

## 3. Identity Separation, Session Caching & Write-Fence Design (`design-patterns`)

### 3.1 Naming Invariant (Never Reuse `family_id`)
- `sessions.family_id` already exists in `002_auth.sql` for refresh-token rotation reuse detection (`burned_refresh_tokens`).
- Household RBAC strictly uses **`household_id`**, **`households`**, and **`household_members`**.

### 3.2 Authenticated Context Split (`auth_deps.py` + `http_utils.py`)

`SessionRepo.find_session_user_by_access_hash(token_hash)` will LEFT JOIN `household_members` (`status = 'active'`) and `households` (`h.head_user_id`, `hu.suspended AS head_suspended`, `hu.deletion_purge_after AS head_deletion_purge_after`) in the same single D1 roundtrip!

`get_current_user()` returns:
```python
user = {
    "id": su["user_id"],                          # ALWAYS actor_user_id (preserves /auth/me, /auth/logout, /account/*, /devices)
    "actor_user_id": su["user_id"],               # Explicit logged-in human's users.id
    "entity_user_id": entity_user_id,             # head_user_id if active household member, else su["user_id"]
    "household_id": su.get("household_id"),       # None if standalone customer
    "household_role": resolved_household_role,    # 'head' | 'manager' | 'receiver' (standalone role='user' => 'head')
    "head_suspended": bool(su.get("head_suspended")),
    "head_deletion_purge_after": su.get("head_deletion_purge_after"),
    "role": su["role"],                           # 'user' | 'vendor' | 'rider' | 'admin'
    "phone": su["phone"],
    "name": su.get("name"),
    "suspended": bool(su.get("suspended")) or bool(su.get("head_suspended")),
    "suspended_reason": su.get("suspended_reason") or su.get("head_suspended_reason"),
    "deletion_purge_after": su.get("deletion_purge_after") or su.get("head_deletion_purge_after"),
    "deleted_at": su.get("deleted_at"),
    "session_id": su["session_id"],
    "family_id": su["family_id"],                 # Refresh-token reuse family (002_auth.sql)
    "device_fp": su["device_fp"],
}
```

Helpers in `app/core/http_utils.py`:
- `actor_id(user) -> str`: returns `user["actor_user_id"]` (fallback `user["id"]`).
- `entity_id(user) -> str`: returns `user["entity_user_id"]` (fallback `user["id"]`).
- `household_role(user) -> str`: returns `user.get("household_role") or "head"`.

**Why `user["id"]` remains `actor_user_id` (and entity routes explicitly call `entity_id(user)`):**
- Shared/identity routes (`POST /v1/auth/logout`, `GET/PATCH /v1/auth/me`, `POST/DELETE /v1/devices`, `POST /v1/account/deletion-request`, `GET /v1/household/invites/pending`, `POST /v1/household/invites/{id}/accept|decline`) MUST operate on `actor_id(user)`. If `user["id"]` were silently aliased to `head_user_id`, a member calling `/auth/logout`, `/auth/me`, or `/account/deletion-request` would act on the Head's account!
- Customer entity routes (`orders`, `quotes`, `subscriptions`, `addresses`, `payments`, `billing`, `ledger/me`, `invoices`, `complaints`, `ratings`, `catalog`) explicitly resolve `entity_id(user)` for business/data scoping and pass `actor_id=actor_id(user)` for attribution.
- Staff roles (`vendor`, `rider`, `admin`) can NEVER belong to a household (`household_id=None`, `entity_user_id == actor_user_id`).

### 3.3 Instant Revocation Across `_session_cache` (10s) & D1 Replicas

**The Problem:** `auth_deps.py` caches non-admin sessions in `_session_cache` for `_SESSION_TTL_DEFAULT_S = 10.0` seconds per Worker isolate, and `deps.py:get_db_conn` routes normal `GET`s to D1 read replicas (`first-unconstrained`). When Head removes Member M (or changes M's role `manager -> receiver`, or Admin suspends Head), M's isolate might still serve cached `user` or read a lagging D1 replica.

**The Solution (Zero-Lag Fence Using Existing `token_hash` Fingerprints):**
1. Note from `deps.py:25` that `_bearer_fingerprint(request)` computes `hashlib.sha256(token.encode()).hexdigest()[:16]` — which is **identical** to `sessions.token_hash[:16]` stored in D1!
2. Whenever any household membership/role mutation or Head suspension/deletion occurs:
   - Query active session `token_hash` values for all affected `user_id`s (`SELECT token_hash FROM sessions WHERE user_id IN (...) AND revoked_at IS NULL`) inside `WRITE_LOCK`.
   - Revoke sessions (`UPDATE sessions SET revoked_at = ? WHERE user_id IN (...) AND revoked_at IS NULL`) on role removal, leave, or Head suspend/deletion (and also on role downgrade `manager -> receiver`, or fence `actor_fp` on any role change so the next request reloads the new role cleanly from D1 primary).
   - Pop matching keys from local `_session_cache`.
   - Call `await edge_cache.mark_write_fence(*[f"actor_fp:{th[:16]}" for th in hashes], f"household:{household_id}", ttl_s=15.0, env=env)` (writes both L1 `_write_fences` and KV `rwfence:actor_fp:<16>`).
3. In `deps.py:get_db_conn`: already checks `await has_write_fence(f"actor_fp:{fp}", env=env)` — so the affected member's very next request (`GET` or `POST`) automatically pins `DB.withSession("first-primary")`!
4. In `auth_deps.py:get_current_user`: **before** returning a hit from `_session_cache`, check `await edge_cache.has_write_fence(f"actor_fp:{token_hash[:16]}", f"household:{hit_hh_id}", env=env)`. If `True`, skip `_session_cache` and execute `SessionRepo.find_session_user_by_access_hash(token_hash)` against the primary-pinned `conn`!
   - If session was revoked → immediate `401 UNAUTH` across all 13 Workers.
   - If role changed → immediate reload of new `household_role` (`receiver` / `manager`) and enforcement of `403 HOUSEHOLD_FORBIDDEN` on restricted endpoints.

---

## 4. Complete Endpoint × Role RBAC Matrix

Dependency helper in `auth_deps.py`:
```python
def require_household_scope(*allowed_hh_roles: str):
    """Customer entity RBAC gate: requires role=='user', active Head/actor,
    and household_role in allowed_hh_roles (standalone user defaults to 'head')."""
```
All non-public customer endpoints verify `user["role"] == "user"` (staff accounts cannot invoke customer household flows), `not user["suspended"]` (for writes), and `household_role in allowed_hh_roles`. Unauthorized household roles receive `403` with `{error: {code: "HOUSEHOLD_FORBIDDEN", message: "Your household role does not permit this action.", details: {"role": ..., "required": [...]}}}`.

### 4.1 Customer Surface Endpoints (`water` / `water-2`)

| Route | Method | Scope / Data Key | `head` (or standalone) | `manager` | `receiver` | `pending_invite` (no entity yet) | Notes |
|---|---|---|---|---|---|---|---|
| `/v1/catalog` | GET | `entity_user_id` (if authed) | Allow (entity pricing) | Allow (entity pricing) | Deny (`403`) | Allow (anon/default pricing only) | Receiver doesn't browse/order catalog; pending invitee sees public/default pricing (`entity_user_id == actor_user_id`). |
| `/v1/windows`, `/v1/serviceability` | GET | Public | Allow | Allow | Allow | Allow | Public read. |
| `/v1/quotes` | POST | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Uses `resolve_customer_pricing(entity_user_id)` and entity `deposit_paid`. |
| `/v1/orders` | POST | `entity_user_id` | Allow | Allow (`cod` only, <= entity `daily_jar_limit`) | Deny (`403`) | Deny (`403`) | Records `orders.actor_user_id` + `order_events.actor_id = actor_user_id`. |
| `/v1/orders` | GET | `entity_user_id` | Allow (all) | Allow (all) | Allow (**active + today only, money redacted**) | Deny (`403`) | Receiver sees active (`placed..dispatched`) + today's delivered/failed orders (`delivery_otp`, `tracking`, `items`, `n`, `window_start`, `rider`, `is_extra_jar_order`) with financial fields (`total`, `water_bill`, `deposit_due`, `cap_charge`, `payment_status`, `payment_mode`) redacted/`null`. |
| `/v1/orders/daily-allowance` | GET | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Returns entity `daily_limit`, `used_today`, `remaining`. |
| `/v1/orders/extra-requests` | POST | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Attributed to `actor_user_id`. |
| `/v1/orders/stats`, `/v1/orders/summary` | GET | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Analytics/spend summary. |
| `/v1/orders/{id}` | GET | `entity_user_id` | Allow | Allow | Allow (active/today only, money redacted; else `403`) | Deny (`403`) | Exposes `delivery_otp` at doorstep without financial totals for `receiver`. |
| `/v1/orders/{id}/tracking` | GET | `entity_user_id` | Allow | Allow | Allow | Deny (`403`) | Live tracking + `delivery_otp`. |
| `/v1/orders/{id}/tracking/ws-ticket` | POST | `entity_user_id` | Allow | Allow | Allow | Deny (`403`) | Doorstep WS live tracking. |
| `/v1/orders/{id}/confirm-delivery` | POST | `entity_user_id` | Allow | Allow | Allow | Deny (`403`) | Prompt: *"confirm delivery receipt (`Yes, received`)"* for Receiver & Manager; records `actor_user_id` in `order_events`. |
| `/v1/orders/{id}/delivery-code/reissue` | POST | `entity_user_id` | Allow | Allow | Allow | Deny (`403`) | Doorstep OTP reissue when expired/locked (`actor_user_id` audited). |
| `/v1/orders/{id}/instructions` | PATCH | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Pre-dispatch delivery note. |
| `/v1/orders/{id}/cancel`, `/reschedule` | POST | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Pre-dispatch order controls; attributed to `actor_user_id`. |
| `/v1/orders/{id}/rating`, `/v1/complaints` | POST / GET | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Prompt: *"submit support/ratings"* for Manager; denied for Receiver. |
| `/v1/subscriptions` | GET | `entity_user_id` | Allow | Allow (view plan + skip) | Allow (**today schedule/OTP view only, billing redacted**) | Deny (`403`) | Feeds today's scheduled delivery card on Home (`qty`, `schedule_type`, `status`, `next_run`, `today_order` with `delivery_otp` & `rider_name`); billing fields (`due_today_paise`, `monthly_estimate_paise`, `credit_balance_paise`) redacted/`null` for `receiver`. `POST /subscriptions`, `/estimate`, `/pause`, `/resume`, `/cancel` are **`head` ONLY (`403` for `manager`/`receiver`)**, and `POST /subscriptions/{id}/skips` is **`head` + `manager` ONLY (`403` for `receiver`)**. |
| `/v1/subscriptions`, `/estimate`, `/{id}/pause`, `/{id}/resume`, `/{id}/cancel` | POST | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Prompt: *"Denied (403): plan create/modify/cancel"* for Manager & Receiver. |
| `/v1/subscriptions/{id}/skips` | POST | `entity_user_id` | Allow | Allow | Deny (`403`) | Deny (`403`) | Prompt: *"skip today's scheduled delivery"* for Manager; denied for Receiver. |
| `/v1/addresses` | GET | `entity_user_id` | Allow | Allow (read-only for order/tracking) | Deny (`403`) | Deny (`403`) | Manager reads addresses to book orders (`403` on add/edit/delete). Receiver gets `address_label` inside active/today order view only. |
| `/v1/addresses`, `/addresses/{id}` | POST / PATCH / DELETE | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Head-only address CRUD. |
| `/v1/ledger/me`, `/v1/billing/dues`, `/v1/payments/me`, `/v1/invoices/{id}` | GET | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Wallet/financials restricted to Head. |
| `/v1/payments/*`, `/v1/billing/dues/request*`, `/v1/orders/{id}/cod-confirm`, `/switch-to-cod` | POST / DELETE | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Prompt: *"Denied (403): wallet/UPI/refunds"* for Manager & Receiver. |
| `/v1/auth/me` | GET / PATCH | `actor_user_id` | Allow | Allow | Allow | Allow | Personal name/language of the logged-in actor. Response adds `household: {household_id, role, entity_user_id, head_name, member_count, pending_invite}` so shell/UI knows capability set immediately! |
| `/v1/auth/logout`, `/v1/devices` | POST / DELETE | `actor_user_id` | Allow | Allow | Allow | Allow | Own session / device token only. |
| `/v1/account/deletion-request`, `/deletion-status` | POST / GET | `actor_user_id` | Allow (`409 HOUSEHOLD_MEMBERS_ACTIVE` while active members exist; auto-expires `pending_invite`s) | Deny (`403` — must Leave Household first) | Deny (`403` — must Leave Household first) | Allow | Matches `ACTIVE_RIDERS` blocker pattern in `account_deletion.py`: prevents silently locking out up to 4 family members; active members must Leave Household before deleting their own account. |
| `/v1/household` | GET | `entity_user_id` / `actor_user_id` | Allow (full member list + slots) | Allow (summary: own role + Head name) | Allow (summary: own role + Head name) | Allow (returns `pending_invite` details) | Never leaks other members' private fields to non-Head. |
| `/v1/household/invites` | POST | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Appoint member (`manager` or `receiver`). |
| `/v1/household/invites/{id}` | DELETE | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Head cancels a pending invite (frees slot). |
| `/v1/household/members/{member_id}/role` | PATCH | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Change `manager <-> receiver` + fence. |
| `/v1/household/members/{member_id}` | DELETE | `entity_user_id` | Allow | Deny (`403`) | Deny (`403`) | Deny (`403`) | Remove member + revoke sessions + fence + cooldown. |
| `/v1/household/leave` | POST | `actor_user_id` | Deny (`409` — Head cannot leave) | Allow | Allow | Deny (`409`) | Member voluntarily exits household + revokes session + 7d rejoin cooldown. |
| `/v1/household/invites/{id}/accept`, `/decline` | POST | `actor_user_id` | Deny (`409`) | Deny (`409`) | Deny (`409`) | Allow (invitee phone match) | Explicit consent gate before entity access. |
| `/v1/auth/household-invite/otp/start`, `/verify` | POST | Public (throttled) | N/A | N/A | N/A | Allow (OTP login for invited phone) | Scoped household-invite OTP sign-in (see §6.3 & §11 Q1). |

### 4.2 Backend, Vendor, Rider & Admin Continuity

- **Orders & Subscriptions (`order_service.py`, `subscription_service.py`, `scheduler.py`):** Orders created by a `manager` store `orders.user_id = entity_user_id` AND `orders.actor_user_id = actor_user_id`. Therefore `DispatchService`, `VendorFleetMixin`, `RiderService.routes_today` / `pod_complete`, `VendorService.today_route`, `LedgerRepo`, and `scheduler.run_due_subscriptions` automatically resolve Head's `assigned_vendor_id`, `vendor_customer_rates`, `daily_jar_limit`, `delivery_otp`, `held`, and `dues` with **zero changes to vendor/rider operational math**!
- **Vendor-Added Customer as Head:** When a vendor-added customer (`created_via='vendor'`, custom `vendor_customer_rates`) claims their app account (`claim_precreated_user`) and appoints family members, `resolve_customer_pricing(entity_user_id)` resolves the Head's custom vendor rate for quotes/orders made by `manager`. Vendors still see the **single Head customer row** in `VendorCustomersScreen` and `DailySheet`; orders placed by `manager` show up normally on the vendor's route.
- **Admin Visibility & Cascade (`admin/users.py`, `admin_read_repo.py`, `apps/admin_app`):**
  - `AdminReadRepo.user_detail(user_id)` adds a `household` summary block: `role` (`head` / `manager` / `receiver` / `null`), `household_id`, `head_user` (if member), `members` list (if Head: `member_user_id`, `name`, `phone`, `role`, `status`, `created_at`, `accepted_at`), and `recent_orders` includes `actor_user_id` / `actor_name` attribution!
  - `POST /v1/admin/users/{user_id}/suspend` (on a Head): cascades session revocation + `actor_fp` write-fences to all active household members in the same `WRITE_LOCK` transaction, so a suspended Head cannot bypass a suspension through a Manager's or Receiver's phone.
  - `account_deletion.py` (cron purge / request): if Head is purged/suspended, active household members are detached/revoked cleanly (see §11 Q2).

---

## 5. Edge Bloom Filter + Anti-Enumeration Architecture & Scaling Math

### 5.1 Design Goals
1. **Zero raw PII in edge bitsets / KV / Edge Cache:** Bitsets hold only bit probes derived from `HMAC-SHA256(BLOOM_PEPPER_SECRET, normalized_e164_phone)`.
2. **Zero false negatives across 13 Cloudflare Workers:** Even though `water` and `water-2` run in separate isolates and `vendor` / `water-ops` / `admin` add users independently, a phone created 50ms ago MUST NOT pass the Bloom check as "unregistered".
3. **Constant-path, role-blind `409` rejection:** Whether a conflicting phone belongs to `admin`, `vendor`, `rider`, vendor-added customer, app customer, or another household (`pending_invite` or `active`), the API returns the exact same status, code, and message:
   - Status: `409 Conflict`
   - Code: `HOUSEHOLD_PHONE_CONFLICT`
   - Message: `"This phone number already exists or cannot be added."`

### 5.2 Parameters & Scaling Math

| Parameter | Formula / Value | Notes |
|---|---|---|
| Target capacity $n$ | `100,000` phones (scales to `250,000`) | Total registered `users` + active/pending `household_members.invited_phone`. |
| Target False Positive Rate $p$ | `0.001` (`0.1%`) | 99.9% of genuinely unused phones avoid an `idx_users_phone` lookup. |
| Bit array size $m$ | $m = \lceil -\frac{n \ln p}{(\ln 2)^2} \rceil = 1{,}437{,}759\text{ bits} \approx 1{,}440{,}000\text{ bits}$ | **`180,000` bytes (`175.8 KB`)** at $n=100\text{k}$ (`450 KB` at $n=250\text{k}$). Fits comfortably in Worker memory (`128 MB` limit), `caches.default`, and KV (`25 MB` max value). |
| Hash functions $k$ | $k = \lceil \frac{m}{n} \ln 2 \rceil = 10$ probes | Kirsch–Mitzenmacher double-hashing from one 32-byte HMAC-SHA256 digest (10 probes = microseconds in Python). |
| Actual FPR check | $(1 - e^{-kn/m})^k = (1 - e^{-10 \times 100000 / 1440000})^{10} \approx 0.00097$ (`< 0.1%`) | Meets `< 0.1%` requirement. |

### 5.3 Cryptographic Double-Hashing
```python
digest = hmac.new(pepper_bytes, normalized_e164_phone.encode("utf-8"), hashlib.sha256).digest()
h1 = int.from_bytes(digest[0:8], "big")
h2 = int.from_bytes(digest[8:16], "big") | 1  # odd step guarantees coprime traversal over 2-power or even m
probes = [(h1 + i * h2) % m for i in range(k)]
```

### 5.4 Multi-Worker Snapshot + Dirty-Tail Protocol (Zero False Negatives)

```
POST /v1/household/invites {phone, role}
  │
  ├─ 1. Rate limits (L1 + D1 rate_counters):
  │     - Head daily invite/lookup cap: 5 / 24h (`hh-invite:head:{head_id}`)
  │     - IP hourly invite/lookup cap:  20 / 1h (`hh-invite:ip:{ip}`)
  │     - Household 30d churn cap:      <= 8 member rows created in last 30d
  │     - Active+pending slot cap:      < 4 non-head members
  │     - Rejoin cooldown check:        no cooldown_until > now for (household_id, phone)
  │
  ├─ 2. Load Bloom Snapshot (L1 isolate -> L2 caches.default -> KV `bloom:phones:v1` -> D1 build fallback)
  │     Snapshot = {epoch, bloom_built_at, m, k, bitset_bytes}
  │
  ├─ 3. Probe Bloom bitset(normalized_phone):
  │     ├─ If ALL k bits == 1 (Bloom == True, ~0.1% FP + true positives):
  │     │     └─► Authoritative D1 check:
  │     │         SELECT 1 FROM users WHERE phone = ? LIMIT 1
  │     │         UNION ALL
  │     │         SELECT 1 FROM household_members WHERE invited_phone = ? AND status IN ('pending_invite','active') LIMIT 1
  │     │         └─ Match? -> 409 HOUSEHOLD_PHONE_CONFLICT (uniform, role-blind)
  │     │
  │     └─ If ANY bit == 0 (Bloom == False):
  │           └─► Narrow Indexed Dirty-Tail Check (eliminates cross-worker race!):
  │               SELECT 1 FROM users WHERE created_at >= ? AND phone = ? LIMIT 1   (uses idx_users_created_at)
  │               UNION ALL
  │               SELECT 1 FROM household_members WHERE created_at >= ? AND invited_phone = ? AND status IN ('pending_invite','active') LIMIT 1
  │               └─ Match? -> 409 HOUSEHOLD_PHONE_CONFLICT (uniform, role-blind)
  │               └─ Clean? -> Definitively unregistered! Proceed to insert `pending_invite`.
  │
  └─ 4. After inserting `pending_invite`:
        - Update local L1 Bloom bits in-place (optional optimization) + `mark_write_fence("bloom:dirty")`.
        - Cron (`scheduler.run_all`, every 15 min) & `purge_due_account_deletions` rebuild the full snapshot from D1 (`users.phone` + active/pending `household_members.invited_phone`), bump `epoch`, update `bloom_built_at`, write KV + `caches.default` so deleted/declined/expired phones age out cleanly!
```

*Why this works across all 13 Workers:*
- `users`, `vendor`, `rider`, `admin` Workers don't even have to rebuild the Bloom on every registration — any row inserted after `bloom_built_at` is caught deterministically by `created_at >= bloom_built_at` using `idx_users_created_at` (already present from `041_perf_uuid7_and_indexes.sql`), and `bloom_built_at` advances every 15 minutes on the `water` cron.
- **Anti-Timing Oracle Note:** To prevent timing side-channels between `Bloom == True` (fast D1 point hit) and `Bloom == False` (dirty-tail scan + insert), the endpoint enforces strict `rate_counters` (`5/day` per Head) so statistical timing attacks are mathematically infeasible (`<= 5` samples/day/account).

---

## 6. Exact D1 Migration (`050_household_rbac.sql`) & API Contracts

### 6.1 Migration `workers/api/src/app/db/migrations/050_household_rbac.sql`

```sql
-- 050_household_rbac.sql: Customer Household RBAC (5 phones total = 1 Head + <= 4 members).
-- Strictly uses household_id / households / household_members (never family_id, which belongs to sessions.family_id).

CREATE TABLE IF NOT EXISTS households (
    id TEXT PRIMARY KEY,
    head_user_id TEXT NOT NULL UNIQUE REFERENCES users(id),
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended')),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_households_head ON households(head_user_id);

CREATE TABLE IF NOT EXISTS household_members (
    id TEXT PRIMARY KEY,
    household_id TEXT NOT NULL REFERENCES households(id),
    head_user_id TEXT NOT NULL REFERENCES users(id),
    member_user_id TEXT REFERENCES users(id),          -- NULL while pending_invite until invitee OTP sign-in/accept
    invited_phone TEXT NOT NULL,                       -- Normalized E.164 (+91XXXXXXXXXX)
    role TEXT NOT NULL DEFAULT 'receiver' CHECK (role IN ('manager', 'receiver')),
    status TEXT NOT NULL DEFAULT 'pending_invite'
        CHECK (status IN ('pending_invite', 'active', 'declined', 'expired', 'removed', 'left')),
    invited_by_user_id TEXT NOT NULL REFERENCES users(id),
    invite_expires_at TEXT NOT NULL,
    accepted_at TEXT,
    removed_at TEXT,
    removed_by_user_id TEXT,
    cooldown_until TEXT,                               -- 7-day rejoin cooldown after left/removed
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

-- Lookup by actor (auth_deps LEFT JOIN on every authenticated request)
CREATE INDEX IF NOT EXISTS idx_hm_member_status
    ON household_members(member_user_id, status);

-- Lookup by invited phone for OTP sign-in & conflict check
CREATE INDEX IF NOT EXISTS idx_hm_phone_status
    ON household_members(invited_phone, status);

-- Household member list, 4-member cap count, and 30d churn count
CREATE INDEX IF NOT EXISTS idx_hm_household_status_created
    ON household_members(household_id, status, created_at);

-- Dirty-tail Bloom check + cron expiry sweep
CREATE INDEX IF NOT EXISTS idx_hm_created_at
    ON household_members(created_at);
CREATE INDEX IF NOT EXISTS idx_hm_pending_expires
    ON household_members(status, invite_expires_at);

-- Structural guard: a phone cannot hold two active/pending slots simultaneously
CREATE UNIQUE INDEX IF NOT EXISTS idx_hm_unique_live_phone
    ON household_members(invited_phone)
    WHERE status IN ('pending_invite', 'active');

-- Structural guard: an actor user cannot be active in two households simultaneously
CREATE UNIQUE INDEX IF NOT EXISTS idx_hm_unique_active_user
    ON household_members(member_user_id)
    WHERE member_user_id IS NOT NULL AND status = 'active';

-- Non-repudiable attribution on orders (nullable; falls back to user_id when NULL)
ALTER TABLE orders ADD COLUMN actor_user_id TEXT;
```

*Note on `orders.actor_user_id`:* Existing `order_events.actor_id`, `order_events.actor_role`, and `audit_log.actor` columns already exist (`004_orders.sql`, `010_config_audit.sql`). Queries on `orders` remain probe-tolerant for pre-050 test DBs via `table_cols(conn, "orders")`.

### 6.2 Household Config Keys (Seeded in `config` via `050` or defaults)
- `household_max_non_head_members`: `4` (total 5 phones including Head)
- `household_invite_ttl_hours`: `48` (clamped `24..48`)
- `household_daily_invite_limit`: `5`
- `household_monthly_churn_limit`: `8`
- `household_rejoin_cooldown_days`: `7`

### 6.3 API Contracts (`workers/api` under `/v1`)

1. **`GET /v1/household`** (Auth: `role=='user'`)
   - **Head / Standalone:** Returns `{household_id, role: "head", entity_user_id, max_total_phones: 5, active_count, pending_count, slots_used, slots_remaining, daily_invites_remaining, members: [{id, member_user_id, name, phone, role, status, invite_expires_at, accepted_at, created_at}]}`.
   - **Active Member (`manager` / `receiver`):** Returns `{household_id, role, entity_user_id, head_name, head_phone_masked, accepted_at, permissions: [...]}` (never exposes other members' phones).
   - **Pending Invitee (`pending_invite`):** Returns `{household_id: null, role: null, entity_user_id: actor_id, pending_invite: {id, household_id, head_name, assigned_role, permissions_summary, expires_at}}`.

2. **`POST /v1/household/invites`** (Auth: `head` only, `require_active_user`)
   - Request: `{ "phone": "9876543210", "role": "receiver" | "manager" }` (strict DTO `extra="forbid"`).
   - Success (`201`): `{ "invite": { "id", "invited_phone", "role", "status": "pending_invite", "invite_expires_at" }, "slots_used": N, "slots_remaining": 4 - non_head }`.
   - Errors:
     - `400 VALIDATION` (invalid phone or role)
     - `403 HOUSEHOLD_FORBIDDEN` (non-head caller)
     - `409 HOUSEHOLD_CAP_REACHED` (`>= 4` active/pending non-head members, or monthly churn `>= 8`)
     - `409 HOUSEHOLD_PHONE_CONFLICT` (`"This phone number already exists or cannot be added."` — uniform for all roles/existing users/other households)
     - `409 HOUSEHOLD_REJOIN_COOLDOWN` (`"This member can only be re-invited after DD MMM YYYY."`)
     - `429 RATE_LIMITED` (`Retry-After` header)

3. **`DELETE /v1/household/invites/{invite_id}`** (Auth: `head` only, `require_active_user`)
   - Cancels a `pending_invite` (marks `expired`/`declined` or deletes unaccepted slot), frees slot immediately, triggers Bloom epoch dirty/rebuild, audits `household.invite_cancelled`.

4. **`PATCH /v1/household/members/{member_id}/role`** (Auth: `head` only, `require_active_user`)
   - Request: `{ "role": "manager" | "receiver" }`.
   - Updates `household_members.role`, collects active session `token_hash`es for `member_user_id`, fires `mark_write_fence("actor_fp:...", "household:...")`, audits `household.role_changed`.
   - Response (`200`): updated member object.

5. **`DELETE /v1/household/members/{member_id}`** (Auth: `head` only, `require_active_user`)
   - Marks member `status = 'removed'`, sets `removed_at`, `removed_by_user_id`, `cooldown_until = now + 7d`.
   - Revokes all `sessions` for `member_user_id`, drops `_session_cache`, fires `mark_write_fence("actor_fp:...", "household:...")`, audits `household.member_removed`.
   - Response (`200`): `{ "ok": true, "member_id": member_id }`.

6. **`POST /v1/household/leave`** (Auth: `manager` | `receiver`)
   - Marks own active membership `status = 'left'`, sets `cooldown_until = now + 7d`, revokes own sessions (or fences + downgrades session context to standalone), audits `household.member_left`.

7. **`POST /v1/auth/household-invite/otp/start`** (Public, IP + phone rate-limited)
   - Request: `{ "phone": "9876543210" }`.
   - **Anti-Enumeration:** Queries `household_members` for non-expired `pending_invite` on `normalized_phone`. If found, generates 6-digit OTP (`OtpRepo.issue`, 5-min TTL, max 5 attempts) and dispatches via `get_sms_provider().send_otp(...)`. Regardless of whether an invite existed, returns **identical** `200 { "sent_to_masked": "+91******3210", "resend_after_s": 30 }` (so attackers cannot probe pending invites!).

8. **`POST /v1/auth/household-invite/otp/verify`** (Public, device + IP rate-limited)
   - Request: `{ "phone": "9876543210", "code": "123456", "name": "Priya", "password": "<8+ chars, letter+digit+symbol>", "device": { "id": "..." } }` (**password mandatory**, validated with `validate_password` + `hash_password`).
   - Validates OTP (`OtpRepo.consume`) AND checks valid non-expired `pending_invite` exists for `phone`.
   - Creates `users` row (`role='user', created_via='household_invite', password_hash=...`), links `household_members.member_user_id = user.id` (still `status='pending_invite'` — NO entity access yet!), issues session (`_issue_session`) returning `{ access_token, refresh_token, ..., pending_invite: {...} }`.
   - *Cross-surface guard:* `VendorFleetMixin.add_customer()` rejects any phone with an active/pending `household_members` slot (`409`), preventing vendor onboarding from hijacking a pending invite.

9. **`POST /v1/household/invites/{invite_id}/accept`** & **`/decline`** (Auth: `actor_user_id`, matches `invited_phone`)
   - **Accept:** Re-verifies invite is `pending_invite`, not expired, and `active`+`pending` cap not breached; transitions `status = 'active'`, `accepted_at = now`, `member_user_id = actor_user_id`; marks `actor_fp` write fence so next request resolves `entity_user_id = head_user_id`; audits `household.invite_accepted`.
   - **Decline:** Transitions `status = 'declined'`, frees slot immediately, audits `household.invite_declined`.

10. **Enriched `GET /v1/auth/me`:** Adds `household` summary block:
    ```json
    "household": {
      "household_id": "hh_...",
      "role": "head" | "manager" | "receiver" | null,
      "entity_user_id": "usr_...",
      "head_name": "Rahul",
      "member_count": 3,
      "pending_invite": null | { "id": "...", "head_name": "Rahul", "role": "receiver", "expires_at": "..." }
    }
    ```

---

## 7. User Flows & Sequence Diagrams (`user-flows`)

### 7.1 Head Appoints Member → Invitee OTP Onboarding → Explicit Accept

```mermaid
sequenceDiagram
    participant H as Head (Donor App)
    participant API as water Worker
    participant BF as EdgeBloom + KV
    participant DB as D1 Primary
    participant SMS as SMS Adapter
    participant I as Invitee (Donor App)

    H->>API: POST /v1/household/invites {phone, role: "manager"}
    API->>DB: Check rate_counters (5/day Head, 20/hr IP)
    API->>BF: Check HMAC-SHA256(pepper, phone)
    alt Bloom == False
        API->>DB: Narrow dirty-tail check (created_at >= bloom_built_at)
    else Bloom == True
        API->>DB: Point lookup users(phone) + household_members(invited_phone)
    end
    alt Conflict (any role in users OR active/pending invite)
        API-->>H: 409 HOUSEHOLD_PHONE_CONFLICT ("This phone number already exists or cannot be added.")
    else Clean & slots < 4
        API->>DB: Atomic INSERT household_members (status='pending_invite', ttl=48h)
        API-->>H: 201 {invite, slots_used, slots_remaining}
    end

    I->>API: POST /v1/auth/household-invite/otp/start {phone}
    API->>DB: Check valid pending_invite -> issue OTP if found
    API->>SMS: Send 6-digit OTP (only if pending_invite exists)
    API-->>I: 200 {sent_to_masked, resend_after_s: 30} (uniform response)

    I->>API: POST /v1/auth/household-invite/otp/verify {phone, code, name, device}
    API->>DB: Consume OTP + create user + link member_user_id (still pending_invite)
    API-->>I: 200 {tokens, pending_invite}

    I->>API: POST /v1/household/invites/{id}/accept
    API->>DB: Set status='active', accepted_at=now + write audit + fence actor_fp
    API-->>I: 200 {household: {role: "manager", entity_user_id: head_id}}
```

### 7.2 Instant Revocation / Role Downgrade Across Isolates

```mermaid
sequenceDiagram
    participant H as Head
    participant W1 as Worker Isolate A
    participant KV as KV rwfence + D1 Primary
    participant W2 as Worker Isolate B
    participant M as Removed Member

    H->>W1: DELETE /v1/household/members/{id}
    W1->>KV: Revoke member sessions + mark_write_fence("actor_fp:<hash16>")
    W1-->>H: 200 {ok: true}
    M->>W2: POST /v1/orders (within 2s, while _session_cache TTL < 10s)
    W2->>KV: get_db_conn sees rwfence -> first-primary; auth_deps sees rwfence -> skip _session_cache
    W2->>KV: Query sessions JOIN users -> revoked_at IS NOT NULL
    W2-->>M: 401 UNAUTH (triggers clean sign-out / refresh wipe in Donor App)
```

---

## 8. Frontend Feature Architecture & UI System (`apps/user_app_donor`)

### 8.1 Feature-First Layered Folder Structure (`Agent.md` / `folder-structure`)

No flat `components/` folders. New self-contained feature under `apps/user_app_donor/lib/features/household/`:
```
apps/user_app_donor/lib/features/household/
├── model/
│   └── household_models.dart        # HouseholdState, HouseholdMember, PendingInvite, HouseholdRole enum
├── config/
│   └── household_strings.dart       # Copy constants & permission descriptions (no emoji, plain English)
├── repository/
│   └── household_repository.dart    # Wraps ApiClient household & invite OTP calls
├── controller/
│   └── household_controller.dart    # ChangeNotifier managing state, loading/error/conflict/rate-limit timers
├── widgets/
│   ├── appoint_member_sheet.dart    # AppSheet + sticky AppButton footer, phone validation, role cards, 409/429 inline errors
│   ├── household_invite_banner.dart # Calm consent card (Head name, role, allowed/denied list, Accept/Decline AppButtons)
│   ├── household_member_tile.dart   # Member card with StatusPill, role chip, role-switch & Remove actions
│   └── capability_locked_banner.dart# Calm informational banner shown to Manager/Receiver on Head-only tabs
├── household_screen.dart            # Main Household & Members management screen (Scrollbar + BottomPadding.of)
└── index.ts / household.dart        # Public barrel export (no deep imports from other features)
```
*(In Dart, `household.dart` acts as the barrel export matching `index.ts`.)*

### 8.2 Visual Wireframe & Component Tree (`ui-context.md` + `ui-checklist` + `flutter-ui-essentials`)

#### A. Profile Entry (`donor_profile_screen.dart`)
- Add `Household & Members` card right above `Saved addresses` under `Account`:
  - Leading `Icons.group_outlined` in `40×40` `blueTint` container (`ShodashaTheme.tealTint` / `#E0F2FE` per `shodasha_theme.dart`).
  - Title: `Household & Members`
  - Subtitle:
    - Head: `Head · N / 5 phones used` (with `StatusPill` `Head`)
    - Manager: `Co-Manager · Rahul's household`
    - Receiver: `Delivery Receiver · Rahul's household`
    - Pending invite: `Invite pending · Tap to review` (solar `StatusPill`)
  - `minHeight: 48dp` (`ShodashaTheme.minTarget`).

#### B. `HouseholdScreen` (Head View — Mobile 360×800)
```
┌──────────────────────────────────────────┐
│ SkyWaterBackdrop (240dp)                 │
│ [←]  Household & Members          [↻]    │
├──────────────────────────────────────────┤
│ ┌──────────────────────────────────────┐ │
│ │ Entity Summary Card (AppCard)        │ │
│ │ Your Role: [Head]                    │ │
│ │ Family slots used:  3 / 5            │ │
│ │ [█████░░░░░]  2 slots available      │ │
│ │ Daily invites left today: 4 / 5      │ │
│ └──────────────────────────────────────┘ │
│                                          │
│ SectionHeader: "Family members"          │
│ ┌──────────────────────────────────────┐ │
│ │ Priya Sharma            [Co-Manager] │ │
│ │ +91 ••••• 12345         [Active ✓]   │ │
│ │ [Change role]              [Remove]  │ │
│ └──────────────────────────────────────┘ │
│ ┌──────────────────────────────────────┐ │
│ │ Amit Verma        [Delivery Receiver]│ │
│ │ +91 ••••• 67890 [Pending · 42h left] │ │
│ │                       [Cancel invite]│ │
│ └──────────────────────────────────────┘ │
│                                          │
│ Sticky / Primary CTA:                    │
│ [ + Appoint family member ] (AppButton   │
│   kind: primary, teal/blue, 52dp, or     │
│   locked helper note when 5/5 used)      │
└──────────────────────────────────────────┘
```

#### C. `AppointMemberSheet` (`AppSheet` + sticky `AppButton` footer)
- **Phone field (`AppTextField`):** `keyboardType: TextInputType.phone`, `autofillHints: [AutofillHints.telephoneNumber]`, `textInputAction: TextInputAction.done`, `+91` prefix, `autocorrect: false`, validates 10-digit Indian mobile (`normalizeIndianPhone`).
- **Role selector cards (Radio cards, min 48dp tap target, `HitTestBehavior.opaque`):**
  1. `Delivery Receiver` *(Default)* — *"See today's delivery status, live tracking & delivery OTP, and confirm receipt."*
  2. `Co-Manager` — *"Everything Receiver can do, plus place extra water orders, skip today's plan delivery, and contact support."*
  - Explicit note: *"Wallet, UPI, plans, saved addresses, and member controls stay Head-only."*
- **Error Handling Inside Sheet:**
  - `409 HOUSEHOLD_PHONE_CONFLICT` → inline error panel under phone field: *"This phone number already exists or cannot be added."* (never clears input, never mentions role).
  - `409 HOUSEHOLD_CAP_REACHED` → warning banner + disabled submit.
  - `429 RATE_LIMITED` → inline countdown (`retryAfterSeconds` ticker).
- **Motion (`058-button-state-motion`):** Submit uses `AppButton(kind: AppButtonKind.primary, busy: submitting, busyLabel: 'Sending invite…', success: sent, successLabel: 'Invite sent')` with `480ms` success dwell before popping (`PopScope` locked while busy/success).
- **Destructive Actions (`Remove`, `Cancel invite`, `Leave household`):** Always gated by `showConfirmSheet(..., destructive: true)` (`AppButtonKind.danger` `#B91C1C` / `#DC2626`). `Leave Household` explicitly warns of the `7-day` rejoin cooldown.

#### D. Invitee Consent Flow (`DonorLoginScreen` + `HouseholdInviteBanner`)
- **`DonorLoginScreen`:** Adds a clean secondary button/link `"Have a family invite? Sign in with phone OTP"` → opens OTP invite sub-mode (phone input → `Send OTP` → 6-digit OTP input `TextInputType.number`, `AutofillHints.oneTimeCode` + Name & Password setup → mints session).
- **`HouseholdInviteBanner` (Home & Profile when `pendingInvite != null`):**
  - Displays Head's name, assigned role badge (`Co-Manager` / `Delivery Receiver`), expiry countdown, and clear bullet summary of permitted & restricted actions.
  - Two explicit 48dp+ CTAs: **`Accept Invite`** (`AppButtonKind.primary`, `busyLabel: 'Joining…'`, `successLabel: 'Joined'`) and **`Decline`** (`AppButtonKind.secondary` → `showConfirmSheet`).

#### E. Member Experience on Existing Tabs (`Home`, `Orders`, `Plans`, `Wallet`, `Profile`)
- **Home (`DonorHomeTab`):** Displays calm role badge pill in top header (`Co-Manager` or `Delivery Receiver · Rahul's household`). Full `delivery_otp` + live tracking + `"Yes, received"` confirmation card works identically at the doorstep. If `receiver`, quick-order/plan CTAs show a calm note (`"Only Head or Co-Manager can book extra orders"`).
- **Orders (`DonorOrdersScreen`):** `Manager` sees orders + can place/cancel/reschedule/rate; `Receiver` sees today's active/delivered doorstep orders + OTP & tracking, with spend analytics hidden behind calm role notice.
- **Plans (`SubscriptionScreen`):** `Manager` can view plans & tap `Skip today`, while `Build a plan` / `Pause` / `Resume` / `Cancel` render a calm `CapabilityLockedBanner` (`"Plans are managed by your household Head"`). `Receiver` sees read-only today's scheduled status + `CapabilityLockedBanner`.
- **Wallet (`DonorWalletScreen`):** Both `Manager` and `Receiver` render `CapabilityLockedBanner` (`"Wallet, deposits, and dues are managed by your household Head"`), with zero `/ledger/me` or `/payments/me` API calls fired by the UI (eliminating spurious `403`s on tab visit!).
- **Addresses (`AddressScreen`):** `Manager` sees read-only saved addresses with `CapabilityLockedBanner` (Add/Edit/Delete hidden; backend still enforces `403`).

### 8.3 Complete UI State Matrix (`States.md` & `ui-context.md`)

| State | Behavior in `HouseholdScreen` & `AppointMemberSheet` |
|---|---|
| `loading` | Skeleton cards (`ShodashaTheme.skeleton`), never fake `0 / 5` before fetch completes. |
| `empty` (0 members) | Clear empty state explaining up to 4 family members can share water deliveries + `Appoint family member` CTA. |
| `offline` / `stale` | Keeps last loaded `HouseholdState`, displays `AppBanner.stale` / offline copy with one Retry button. |
| `401` / `403` revoked | Transport `onUnauthorized` or `HOUSEHOLD_REVOKED` triggers clean session refresh / sign-out to login with honest message (`"Your household access was updated. Please sign in again."`), or cleanly downgrades UI on role change. |
| `409` conflict | Role-blind inline validation copy (`"This phone number already exists or cannot be added."`). |
| `429` rate-limited | Disables invite CTA with live `mm:ss` / seconds countdown from `Retry-After`. |
| `5xx` | Generic server-problem message + in-place Retry (`friendlyErrorText`, zero raw status codes). |
| `reducedMotion` | `AppMotion.responsive(context, ...)` & `MediaQuery.disableAnimationsOf(context)` respected by `AppButton`, `AppSheet`, and transitions. |

---

## 9. Security & Regression Test Plan

### 9.1 Backend Pytest Suite (`workers/api/tests/test_household_rbac.py`)
1. **Unit & Bloom Filter Tests:**
   - Bloom math & bit-probe determinism (`HMAC-SHA256`, `m=1,440,000`, `k=10`, FPR empirical verification `< 0.002` over 10,000 random non-member phones).
   - Zero raw phone substrings in serialized Bloom KV payload.
   - Dirty-tail catch: insert a user *after* `bloom_built_at` -> `Bloom == False` STILL detects conflict via `created_at >= bloom_built_at` and returns `409 HOUSEHOLD_PHONE_CONFLICT`.
   - Cron rebuild expires old `pending_invite`s and removes deleted/declined phones from refreshed Bloom snapshot.
2. **Conflict & Anti-Enumeration Tests (`409` Role-Blind & `429` Throttling):**
   - Appointing an existing `user` (app signup), `vendor`-added customer (`created_via='vendor'`), `vendor`, `rider`, `admin`, or phone already `pending_invite`/`active` in another household ALL return **identical** status `409`, code `HOUSEHOLD_PHONE_CONFLICT`, and message `"This phone number already exists or cannot be added."`.
   - `otp/start` returns identical `200` masked payload for invited and non-invited phones (only dispatches SMS to `FakeSmsProvider` when `pending_invite` exists).
   - Per-Head daily cap (`5/day`), per-IP cap (`20/hr`), monthly churn cap (`8/30d`), and `7-day` rejoin cooldown all return `429` / `409`.
3. **Concurrency & Cap Race Tests:**
   - Concurrent `asyncio.gather` of 5 invite creations on an empty household commits **at most 4** non-head members (`5 total`) and rejects the 5th with `409 HOUSEHOLD_CAP_REACHED`.
   - Pending invites count toward the 4-member cap; cancelling/declining frees the slot immediately.
4. **Full RBAC `403` / `401` Matrix Tests:**
   - `receiver`: allowed `GET /orders/{id}/tracking`, `POST /orders/{id}/confirm-delivery`; **denied (`403`)** on `POST /orders`, `POST /quotes`, `POST /subscriptions/*/skips`, `POST /addresses`, `POST /billing/dues/request`, `POST /household/invites`, `POST /orders/{id}/rating`, `POST /complaints`.
   - `manager`: allowed `POST /quotes`, `POST /orders` (under Head's `vendor_customer_rates` & `daily_jar_limit`), `POST /subscriptions/*/skips`, `POST /orders/{id}/confirm-delivery`, `POST /orders/{id}/rating`, `POST /complaints`; **denied (`403`)** on `POST /subscriptions`, `pause/resume/cancel`, `POST/PATCH/DELETE /addresses`, `POST /billing/dues/request`, `GET /ledger/me`, `POST /payments/*`, `POST /household/invites`, `DELETE /household/members/*`, `POST /account/deletion-request`.
   - `pending_invite` (before tapping Accept): denied (`403`) on all Head entity orders/tracking/quotes until `POST /household/invites/{id}/accept`.
5. **Single-Entity & Attribution Continuity Tests:**
   - Vendor-added Head (`created_via='vendor'`, custom ₹35 rate) + `manager` places order → billed at ₹35, increments Head's `daily_jar_limit` usage and `ledger.held`, records `orders.actor_user_id = manager_id` and `order_events.actor_id = manager_id`.
   - Rider PoD completion (`pod_complete`) & customer `confirm_delivery` credit Head's `ledger` and clear `delivery_otp` cleanly.
   - Admin `GET /admin/users/{head_id}/detail` returns household members; `POST /admin/users/{head_id}/suspend` revokes both Head and all active member sessions immediately.
6. **Cache & Write-Fence Revocation Tests:**
   - With `AUTH_SESSION_CACHE_TTL_S=10`, member makes a request (populating `_session_cache`), Head removes member -> member's immediate next request (< 1s later) returns `401 UNAUTH` (does not leak via `_session_cache`).
   - Head downgrades `manager -> receiver` -> immediate next `POST /orders` returns `403 HOUSEHOLD_FORBIDDEN`.

### 9.2 Flutter Widget & Controller Tests (`apps/user_app_donor/test/household_rbac_test.dart`)
- `ProfileScreen` displays `Household & Members` card with role badge and `N / 5` count.
- `HouseholdScreen` renders loading skeleton, empty state, member list, role switch confirmation, remove `showConfirmSheet` (`destructive: true`), and `5/5` cap lock.
- `AppointMemberSheet` validates phone format, handles `409` role-blind error inline, handles `429` countdown, and exercises `AppButton` busy/success states.
- `HouseholdInviteBanner` renders permissions summary and calls Accept / Decline cleanly.
- `DonorWalletScreen` & `SubscriptionScreen` render `CapabilityLockedBanner` for `manager` / `receiver` without firing unauthorized Head-only API calls.
- `flutter analyze`, `dart format --output=none --set-exit-if-changed lib test`, and `flutter test` all pass with 0 warnings/errors.

---

## 10. Coordination with `Feature_docs/growth-deposit-ops-expansion/spec.md` (ADR-315)

Because `growth-deposit-ops-expansion/spec.md` is unimplemented (`2026-12-25`):
1. `customer-household-rbac` claims **`050_household_rbac.sql`**; `growth-deposit-ops-expansion` shifts to `051`/`052`.
2. When `growth-deposit-ops-expansion` is later implemented:
   - `users.is_office` & `daily_jar_limit` checks operate on **`entity_user_id`**.
   - `referral_credits` triggers once per **`entity_user_id`** (household), not per individual family member phone.
   - `notifications` feed routes delivery/order notifications to `entity_user_id` (and optionally fan-out to active household members with tracking permission) while role-change/invite notifications go to `actor_user_id`.
   - `assisted_reset` resets password for `actor_user_id` only.

---

## 11. Resolved Edge-Case Decisions (Locked 2026-12-25)

All four design edge cases have been resolved and locked into §§4–8 above:

1. **Invitee OTP Sign-In + Mandatory Password (`034` Continuity):** Keep `/v1/auth/otp/*` at `410 OTP_RETIRED`. Add scoped `/v1/auth/household-invite/otp/start` (uniform `200` anti-enumeration response) and `/verify` requiring a mandatory 8+ char password (`name`, `phone`, `code`, `password`, `device`) so every customer account can subsequently sign in via standard phone + password.
2. **Head Account Deletion Blocker (`ssdlc` + `account_deletion.py`):** Block `POST /v1/account/deletion-request` with `409 HOUSEHOLD_MEMBERS_ACTIVE` (`"Remove active household members before deleting your account."`) while active members exist (mirrors `ACTIVE_RIDERS` blocker in `account_deletion.py`), while auto-expiring any unaccepted `pending_invite` rows.
3. **Receiver Delivery-Focused Visibility (User-First UX):** `Receiver` reads active + today's orders (`delivery_otp`, `tracking`, `items`, `n`, `window_start`, `rider`, `confirm-delivery`) and today's subscription schedule status with all financial/billing fields redacted (`null`), while `GET /orders/summary`, `stats`, `invoices`, `ledger/me`, `billing/dues`, `payments/me`, and `addresses` return `403 HOUSEHOLD_FORBIDDEN`.
4. **Rejoin Cooldown & Strict Conflict Policy (`ssdlc` + `design-patterns`):** Any existing `users` phone (`user`, `vendor`-added, `vendor`, `rider`, `admin`) or live `household_members` slot returns the uniform `409 HOUSEHOLD_PHONE_CONFLICT`. The `7-day` rejoin cooldown (`cooldown_until`) permits re-inviting ONLY (a) declined/expired invite phones, or (b) former `created_via='household_invite'` members with **zero** standalone orders, ledger events, addresses, or subscriptions returning to their **same** `household_id` after `cooldown_until <= now`; all other cases remain strictly `409`.
