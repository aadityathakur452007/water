# Account Deletion + Delayed Purge — Spec (2026-12-19, ADR-303 implemented & verified locally)

Branch: `055-account-deletion-purge` (off `main`).
Skills loaded: `ssdlc` (`.agents/ssdlc/SKILL.md` — STRIDE + audit-log rule), `design-patterns`
(`.agents/design-patterns/SKILL.md` — minimum code, no layer without a requirement),
`user-flows` (`.agents/user-flows/SKILL.md`), `workers-best-practices` (skill tool).

## User request (verbatim intent)

> We have some service like delete user data — a worker or something like it. It is a very
> rare event. If a user/vendor/rider wants a deletion request, give them 10–20 days; if they
> don't log in again within that time, delete their data from our database. Schema/service:
> a column that says delete + time; scanned each day; whichever rows have the delete flag and
> the time has reached the limit get deleted. Mention this in the privacy page for vendor,
> rider, and user.

## Existing state (verified 2026-12-19)

- **No account-deletion flow exists.** Donor privacy screen
  (`apps/user_app_donor/lib/features/legal/privacy_policy_screen.dart:337`) has a
  "Delete Account & Data" sheet that only tells the user to email the Grievance Cell.
- **Vendor/rider apps have no privacy/legal screen at all** (grep `Privacy|Terms|legal` = 0 hits).
- Vendor "delete customer" (`workers/api/.../fleet_and_profile.py:651`) is a *different*
  feature: soft-archive (`users.is_archived=1`, dues-gated, ADR-279). Unchanged by this spec.
- **Cron already exists**: `water` worker `scheduled` (`workers/api/src/entry.py:42`) →
  `app/jobs/scheduler.py:cron_tick` → `run_all` (due subscriptions, reminders, purges),
  trigger `*/15 * * * *` (`wrangler.jsonc:47`). No new Worker, no new trigger needed.
- `users` row is referenced by FKs in: `sessions`, `addresses`, `ledger` (PK=F K),
  `vendor_profile`, `rider_profile`, `rider_live_status`, `access_codes`,
  `vendor_counter_sales`, `dues_collection_requests/receipts`, `vendor_day_rollup`,
  `vendor_leaves`, `audit_log` subjects. `orders`/`payments`/`ledger_events` carry
  `user_id TEXT NOT NULL` **without** FK (history rows survive a user-row delete).
- Auth gates: `require_active_user` / `require_role` 403 on suspended
  (`api/auth_deps.py:165`). Login paths: customer password, vendor/rider access-code
  (`AuthService.code_login` / password login).

## Design (proposed — approval gate before code)

### Schema — migration `047_account_deletion.sql` (additive, probe-tolerant like 037/046)

```sql
ALTER TABLE users ADD COLUMN deletion_requested_at TEXT;   -- ISO-8601 UTC, NULL = active
ALTER TABLE users ADD COLUMN deletion_purge_after  TEXT;   -- requested + grace days
ALTER TABLE users ADD COLUMN deleted_at            TEXT;   -- tombstone stamp (post-purge)
ALTER TABLE users ADD COLUMN deleted_earnings_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN deleted_orders      INTEGER NOT NULL DEFAULT 0;
CREATE INDEX idx_users_deletion_purge ON users (deletion_purge_after);
```

- Status is **derived**, no status enum column: `deletion_purge_after IS NOT NULL` = pending;
  `purge_after <= now` = due. (YAGNI: one timestamp pair is the whole state machine.)
- Grace days from `config` key `deletion_grace_days` (default per clarification, admin-editable
  later; seeded in migration). Changing it never moves already-scheduled purges
  (`purge_after` is frozen at request time).

### Request flow (all roles: user, vendor, rider — never admin, never for someone else)

```
App (Profile / Privacy) → POST /v1/account/deletion-request   (Bearer = own account only)
  service checks blockers → 409 with plain reason if any:
    • ledger.dues > 0        • ledger.held > 0 (jars not returned)
    • open orders / pending stops   • active subscription (auto-cancelled, not a blocker)
    • vendor: in_hand != 0, or any active rider assigned (Q4)   • rider: on_duty
  → set deletion_requested_at/purge_after, cancel subscriptions,
    revoke ALL sessions, audit_log "account.deletion_requested"
  → 200 { purge_after, grace_days }        idempotent: re-request returns existing schedule
```

### Cancel flow — fresh login cancels (matches "if they don't login again")

- Sessions are revoked at request time, so returning **requires fresh login**
  (password / access code). On every successful login (all 3 surfaces), if a deletion is
  pending: clear both columns + audit `"account.deletion_cancelled_on_login"`, proceed normally.
- Pending-deletion accounts: `require_active_user`/`require_role` also 403 while pending
  (read-only until they log in fresh — which cancels anyway). [Clarify Q2: also offer an
  explicit in-app "Cancel deletion" button reachable after fresh login.]

### Purge job — reuse existing cron, no new Worker

`app/jobs/scheduler.py:run_all` gains one key:

```python
"account_deletions": await purge_due_account_deletions(conn, now, limit=20)
```

- Indexed scan: `WHERE deletion_purge_after IS NOT NULL AND deletion_purge_after <= now`
  (15-min cron tick; effectively daily — rows only become due once). Cap 20/run, oldest first.
- Per user, one `WRITE_LOCK` tx, idempotent; re-check blockers (defer + log if a blocker
  appeared — never silently delete over new dues). Steps (FK-safe order):
  1. `audit_log` "account.purged" (written first; `entity_id` is TEXT, survives user delete)
  2. Delete personal rows: `sessions`, `addresses`, `access_codes` (own), device tokens,
     `vendor_profile`, `rider_profile`, `rider_live_status`
  3. Vendor: customers `assigned_vendor_id=NULL`, riders `assigned_vendor_id=NULL`
     (+ their `rider_profile` vendor link cleared); vendor_day_rollup rows deleted
  4. Financial history per Clarify Q3 (**tombstone**, amended in chat 2026-12-19 after
     approval: keep the `users` row as an anonymized shell — `phone=NULL` (freed for
     re-register), `name='Deleted user'`, `email=''`, `firebase_uid=NULL`,
     `password_hash=''`, `deleted_at=now`, `suspended=1` — instead of deleting the row,
     so every FK/history row stays valid and Admin can still attribute earnings).
     Snapshot at purge: `deleted_earnings_paise` (delivered orders `water_bill` sum for
     this user; for a vendor: billed through their vendor_id; rider: cash collected) +
     `deleted_orders` count stored on the tombstone row.
  5. Phone freed: same number re-registers as a **new** user id; tombstone earnings stay
     with the old id, never merged (privacy-correct, no linkage). Tombstones excluded
     from normal admin user lists; visible under a "Deleted accounts" filter with the
     earnings snapshot (money recon totals unchanged — history is retained).
- Summary added to cron log JSON (`{"purged": n, "deferred": m}`); failures propagate so
  Cloudflare marks the tick failed/retries (same contract as `entry.py:49`).

### API surface

| Endpoint | Who | Notes |
|---|---|---|
| `POST /v1/account/deletion-request` | own account (user/vendor/rider) | 409 blockers w/ code; idempotent |
| `POST /v1/account/deletion/cancel` | own account, after fresh login | only if Q2 says yes; login auto-cancel always on |
| `GET /v1/account/deletion-status` | own account | `{pending, purge_after, grace_days}` for countdown banner |

Mounted on the customer surface (`factory.create_app("customer")`) — gateway routes
`/v1/account/*` to `water` by default; sessions are D1-backed so vendor/rider tokens
validate there identically. Verify in implementation step; if a surface needs its own
mount, add the same router (3 lines).

### Privacy pages (mention the policy in all 3 apps)

- **Donor** (exists): §5 "Right to Erasure" + deletion sheet rewritten — real in-app
  request button (confirm sheet → POST → sign-out state), grace period, login-cancels,
  blockers (dues/jars), what is deleted vs anonymized-retained. Email path kept as fallback.
- **Vendor / Rider** (none exist): add `features/legal/privacy_policy_screen.dart` in each
  app (short form: collect/use, security, deletion section identical in meaning), entry
  point from Profile/More hub, same request action. [Clarify Q5: full page vs deletion-only.]

### STRIDE (ssdlc)

| Threat | Mitigation |
|---|---|
| Spoofing — delete someone else's account | user id **only** from Bearer-session row; no id in payload accepted |
| Tampering — skip grace / purge early | `purge_after` server-computed from config; cron is sole purger; no client timestamps |
| Repudiation — "I never asked" | `audit_log` on request, login-cancel, purge (+ actor role, entity) |
| Info disclosure — blockers leak balances | 409 returns own-account reason only (own dues figure, like existing `DUES_PENDING`) |
| DoS — purge storms / cron overload | limit=20/tick, indexed scan, rare event by design |
| Elevation — admin/self-purge abuse | role `admin` → 403; pending state blocks writes via existing gates |

### Wireframe (donor sheet pattern, reused in vendor/rider)

```
Privacy Policy & Terms
 └─ §5 Your Rights … Right to Erasure: “… request deletion in-app.
     Deletion completes 20 days after request unless you log in again.
     Log in again = request cancelled. Dues/jars must be settled first.”
 └─ [Request Account & Data Deletion] → confirm sheet:
     "Your account will be deleted on <date> unless you log in again.
      Outstanding dues/jars must be settled first. [Cancel] [Request deletion]"
     → success: signed out + toast "Deletion scheduled for <date>"
```

## Verification plan (implementation step)

- `pytest tests/test_account_deletion.py`: request sets schedule + revokes sessions;
  idempotent re-request; blockers 409 (dues>0, held>0, open order, vendor in_hand>0);
  admin 403; cannot target another user; fresh login clears schedule (+audit);
  cron no-op before due, purges after due (sessions/addresses/profiles gone, phone
  reusable, history per Q3); vendor purge unassigns riders/customers.
- Flutter: donor privacy copy + confirm sheet widget test; vendor/rider legal screen test.
- Gates: `uv run pytest -q`, `flutter analyze`/`flutter test` x3 apps touched.
- Context sync: `progress-tracker.md`, `flow.md`, ADR entry in `decision.md`.

## Clarifications — LOCKED (user answers, chat 2026-12-19, all = recommended)

- Q1 Grace period: **20 days** (`config.deletion_grace_days` default 20; frozen per-request).
- Q2 Cancel: **fresh-login auto-cancel only** (sessions revoked at request; no cancel endpoint).
- Q3 Purge depth: **hybrid anonymize** (PII/sessions/addresses/profiles deleted; money
  history kept anonymized for recon/legal).
- Q4 Vendor cascade: **block request (409) while any active rider is assigned**
  (`role='rider' AND assigned_vendor_id=vendor AND suspended=0 AND NOT archived`);
  customers auto-unassigned at purge.
- Q5 Vendor/rider privacy UI: **short privacy page + deletion section** in both apps.
