# Spec — Growth, Deposit & Ops Expansion (Guest · Assignment · Office · Referral · Rider Parity · Cash Custody · Notifications)

> **Status:** SPEC written 2026-12-25 after 8 clarification rounds + 2 forensic code audits (see §14 Decision Record).
> **Implementation gate:** pending owner spec approval (Agent.md Step 6). No code before approval.
> **Suggested branch:** `061-growth-deposit-ops-expansion` off `main` (`060` was taken by ADR-316 household RBAC).
> **Prerequisite (re-verified 2026-12-25):** tree is `main` @ `f23e926` (ADR-314 + ADR-316 merged); migrations head = **050** (`050_household_rbac.sql`), so this spec's migrations renumber to **051/052** (§6). §19 reconciliation supersedes §18 where they disagree.
> **Skills applied:** sitemap + user-flows (structure/flows), design-patterns (interaction design, smallest-workable), ssdlc (STRIDE §11), tech-selection (WorkManager/version-gate recorded §9), ui-checklist + States.md (§10), design-basics guardrails (semantic action colors already in repo).

---

## 1. Locked constraints (non-negotiable, owner-decided)

1. **20L jar only.** No new SKUs, no tanker, no accessories this round.
2. **COD stays primary.** Daily/alternate plans, monthly-postpaid billing. UPI code **untouched** (not enabled, not deleted). No GST invoicing/PDF/email receipts.
3. **No WhatsApp integration build.** Existing manual `wa.me` deep links stay as they are.
4. **No photos / no object storage. Ever, this round.** Text/stepper records only (user: *"Don't create this thing at all"*).
5. **No Firebase/FCM.** Notifications = WorkManager polling + local alerts (free, no credit card, no provider).
6. **No forced stock counts.** Water supply is effectively unlimited per vendor; any stock view is derived-from-route only.
7. **Both channels priority:** app-first signup **and** vendor-entered customers. All four growth bets (households, societies/RWAs, offices, vendor onboarding) are priority — sequencing is by dependency/leverage (§12), not by bet.
8. **Rider pay never hardcoded.** Monthly-mostly today, per-stop possible tomorrow — configurable fields only.
9. **Server-truth money** (ADR-302/314): no client money math anywhere new; every total comes from a server quote/response.
10. **Damage-only jar security (owner-corrected 2026-12-25):** no upfront deposit — rate stays ₹0, shipped copy "without advance deposit" stands (`booking_sheet.dart:1743`, Privacy §4). Damaged/contaminated jar → ₹650 posted to dues at PoD; lost/unreturned at exit → ₹650/jar (REQ-A7b). Supersedes the earlier ₹150 deposit-flip decision, which conflicted with the shipped ₹650 damage-agreement terms.
11. **Household entity scoping (ADR-316, mandatory):** every "account/user" operation in this spec resolves the household **entity** (`entity_user_id` = head row) vs actor following `auth_deps.py` `_eid/_aid` pattern — office tag + daily_limit live on the head row; assignment binds the whole household; address writes are head-only (manager can never trigger the assignment hook); referral phone-match targets entity rows; feed audience = entity for customer money events, actor for role events. Vendor-side flows must not create standalone customers from household phones (existing 409 live-slot guard, `fleet_and_profile.py:545-556`).

## 2. Sitemap deltas (access levels explicit — sitemap skill)

### Customer app (`user_app_donor`)
```
PUBLIC (guest, NEW) ── Home browse (real price by pincode) · plan info sections · FAQ/support contacts
   └── any CTA (order / address / build plan / complaint) ──► LOGIN WALL ──► signup|login ──► resume action
AUTH (post-ADR-316: head/manager full · receiver locked read-only · pending_invite capability-limited — guest shell must handle all four states, REQ-A12) ── Home · Orders · Plans · Wallet · Profile (+ Household)
```
New screens: guest-mode home variant, assisted-reset request, referral field (create-account), 1-tap reorder confirm sheet, pin-picker step inside address form, notifications inbox (replaces derived-only list as the backing store; UI shape may stay).

### Vendor app (`vendor_app`) — no new tabs
Route: bulk-assign action. Customers: edit (name/phone/address), office tag, reset-password action. Riders: pay fields + edit. Money: cash-variance confirm list + day-close declaration. Duty screen: day-close entry.

### Rider app (`rider_app`) — no new tabs
PoD sheet: + damaged/caps steppers, + Fail mode. Shift: duty-off cash declaration sheet, earnings card. Customers/Route: offline outbox indicator. Route: stop search.

### Admin web (`apps/admin_app`)
NEW: Riders page, Subscriptions page (read-first + support actions), Leaves section inside Trust page, assignment-queue surface inside Users/Zones, deposit-liability card on Finance, assisted-reset queue surface (Users), public-config keys on Config page (support phones, version floors, deposit rate display).

### Vendor web (`/vendor/*`) — Phase 1 parity
Stop actions unified to app POD-embedded flow (kill divergent triple/cash/POD trio) · Collections collect action · Payouts status + request · Deposits incl. deposit-covered columns. Phase 2 (later spec): riders, tracking, guest sale, duty, add-customer.

## 3. User flows (happy path + branches — user-flows skill)

**F1 Guest browse → login wall → resume.** Guest lands on Home (shell state guest). Pincode inline field optional → real price via least-loaded vendor resolution. Tap Order/Plan/Address/Complaint → login wall (sign-in/create tabs) → success → *resume tapped action* with pincode/referral prefilled. Branches: session restores authenticated → guest shell never shown; pincode unmapped → "not delivering here yet", generic state, CTAs wall to login anyway; logout → return to guest home (not login screen).

**F2 Address save → assignment.** Save address (pin picker gives real lat/lng) → if `assigned_vendor_id IS NULL` and pincode mapped → assign least-loaded vendor in zone (excl. suspended/hold/on-leave; load = stops today, jars today) → invalidate pricing cache → feed events (customer "vendor assigned", vendor "new customer"). Unmapped → stays unassigned, appears in admin assignment queue; orders still creatable → `placed` pool path (today's zone-filtered visibility) unchanged.

**F3 Booking with custody-bounded extra empties.** Checkout pay-step shows extra-empties stepper **only if** `extra_max > 0` where `extra_max = held − min(fulls_today, held)` (server-computed, returned in quote context). `e_wire = min(fulls_today, held) + declared_extra`. Server enforces `e_wire ≤ held`. First-timer / regular-exchange customers never see the stepper. PoD actuals move `held`; declaration never moves custody by itself.

**F4 1-tap reorder.** Repeat card tap → confirm sheet (qty/address/window) → `POST /quotes` (server-total only, ADR-302) → amount shown → Confirm → `POST /orders`. Branches: active order exists → existing incoming-order sheet; price changed → delta + re-review (existing `PriceChangedException` path); COD cap exceeded → existing COD gate copy; no address yet → address step first.

**F5 Rider fail.** PoD sheet → "Couldn't deliver" → reason (locked/unreachable/refused/wrong address — existing RTO set) → submit `failDelivery` (exists, currently dead UI) → stop `failed` → vendor RTO queue + customer feed event. Subscription: tomorrow's generation proceeds normally. One-off: vendor decides reattempt (new stop tomorrow) or cancel (vendor OTP, existing). No OTP at the door for fail itself.

**F6 Rider PoD (parity).** OTP (offline exempt) → fulls (cap = ordered, **actually recorded**) → empties → damaged steppers + reason → missing caps → cash received (existing derive: order → dues → advance) → cap charge `caps × ₹3` posts as separate ledger ref (§5, WS-A4). Works online; offline → outbox (F7).

**F7 Rider offline outbox.** Action (PoD/counter-sale/dues-collect) with no connectivity → queued locally with idempotency key → replay on reconnect via new `POST /v1/rider/sync` → per-item outcome (applied / quarantined with reason, mirror vendor sync codes). Stop completed by vendor meanwhile → backend replay returns stored outcome, no double money move (existing fences).

**F8 Cash custody chain.** Rider duty-off → declaration sheet (system total = delivery cash + dues collected this duty vs physical count) → variance flag. Missed declaration blocks next duty-on until submitted (backend gate, not just UI). Vendor Money tab → confirm (or dispute) each rider declaration. Vendor day-close → same pattern one level up (system `in_hand` vs physical handed to admin) → variance flag on admin Finance close board. Tally-only: `in_hand` already credited at collect time; declarations never move money.

**F9 Leave.** Vendor requests leave (dates + optional cover) → admin approves/rejects in Trust leaves queue (sets cover vendor). Generation: dates inside approved leave → **skip** (advance `next_run` past date, no order, no charge; customer plan card shows resume date) or, if cover set, generate under cover vendor **without rebinding** `assigned_vendor_id`. One-off placed orders on leave dates pool/repool as today; `assign_order` gains leave check (on-leave vendor not assignable).

**F10 Office.** Vendor/admin tags account `is_office` (customer cannot self-tag) → daily_limit raisable to 100 (vendor setter exists; admin setter fixed R5) → plan builder qty cap = daily_limit for tagged accounts → deliveries accrue dues → rider collects dues in slices during deliveries (existing Money POS) → Wallet shows running monthly bill + due date (plan-start day, clamped to month-end). Overdue = warn-only for everyone (no delivery blocks).

**F11 Referral.** Signup (create-account tab) optional referrer-phone field → stored on user row (both fresh + claim-precreated branches) → referee's **first completed delivery** (PoD path or customer self-confirm path) → exactly-once ₹30 `advance` credit to referrer (platform-funded), skip if referrer deleted/deletion-pending. Feed event to referrer.

**F12 Assisted reset.** Customer: login → Forgot → phone → request row created (auth rate-limit bucket) → assigned vendor (own customers) or admin (app-first/unassigned) sets temp password (default-generated, shown once to setter, conveyed by call/visit — no SMS) → all sessions revoked → customer logs in with temp within 24h → forced password change → normal session. Branches: expired temp → new request; deletion-pending account temp-login cancels deletion (existing fresh-login hook — documented, accepted).

**F13 Notifications (free push).** Server events (table §6) → per-user feed rows → apps poll `GET /v1/notifications?since=` via WorkManager (~15 min periodic, Android floor) → local notification → tap deep-links (customer: dispatched→Tracking, delivered→Orders/Bill, failed→Orders, dues-paid→Wallet, referral→Wallet; vendor: placed→Today, dues-request→Money, extra-jar→Today; rider: assigned→Route, dues-request→Money). On-duty vendor/rider also receive near-real-time via existing foreground WS. Weekly dues-reminder event (customer, dues > 0 for >7d, one per ISO week). Feed items mark-read on view; badge = unread count.

**F14 Version gate + support config.** App start fetches `GET /v1/app-config?app=<role>` (allowlist keys only, cached). Below hard floor → blocking update screen; below soft floor → dismissible banner. **Fail-open:** fetch error/timeout/no cache → allow, retry next launch. Support phone/WhatsApp/hours render from config with hard-coded fallback constants (last-known-good cache).

## 4. Risk register → requirements (from forensic audits; REQ IDs are the spec contract)

### Critical
- **REQ-A1 (R1, live bug):** Rider `fulls_given` is dropped by `RiderPodIn` schema — rider partial deliveries record ordered qty and bill full total today. Fix schema (+damaged/caps fields, WS-F1) with regression test: partial rider delivery moves custody/billing by *actuals only*. Historical rows: no backfill.
- **REQ-A2 (R2):** Deposit credited at order insert before payment — second order waives deposit on unpaid credit. DORMANT HYGIENE (damage-only model — no flip depends on it; fix opportunistically in WS-A since same files are touched): move `d_deposit` credit to payment points (`cod-confirm`, PoD cash posting incl. advance-consumed portion); insert records `deposit_due` only. Reversal-on-cancel site updated accordingly.
- **REQ-A3 (R3):** Deposit rate source-of-truth conflict (env Settings live vs DB config seeded-but-unread). Single source = DB `config` via `ConfigRepo.all_rates()` wired into **all** read sites (quotes, catalog, order create, scheduler `_rates()`, subscription estimate/creation); env var becomes seed default only. (Hygiene under damage-only model: also align/retire the `or 15000` refund fallbacks in scheduler reminders + `ops_support.py:95` so dormant deposit paths can't diverge if ever re-enabled.)
- **REQ-A4 (R4):** Cover-vendor generation must not rebind customer (`assign_order` writes `users.assigned_vendor_id`). Cover path assigns route/stop under cover vendor with explicit override param; `assigned_vendor_id` untouched.
- **REQ-A5 (R5):** Admin daily-limit endpoint broken (TypeError param mismatch `admin/users.py:467` vs `jar_limit_repo.py:129`). Fix + test admin setter (office tagging depends on it).

### High
- **REQ-A6 (R6):** Scheduler/estimate use **gross** `deposit_paid`; create uses **net** → `STALE_QUOTE` backoff loop after first refund. All paths use net (`paid − refunded`). (Dormant while rate = 0 — fix opportunistically in WS-A, not flip-gating.)
- **REQ-A7 (R7):** Cap charge posting: ledger event `ref_type='cap', ref_id=stop:{stop_id}` (+`d_dues`) + `orders.cap_charge` bump in same txn as PoD/triple write; idempotent via stop replay fence + SELECT guard. Never a `payments` row (recon would count phantom cash); never ref `order:` (trips `_dues_posted`). Invoice `cap_charge` then reads true.
- **REQ-A7b (damage charge, owner-locked):** `damaged_empties × ₹650 (65000 paise)` posted at PoD/triple in the same txn as cap posting — ledger `ref_type='damage', ref_id=stop:{stop_id}`, `d_dues=+65000×n`; new `orders.damage_charge_paise` column bumped in same txn; invoice/bill surfaces a `damage_charge` line. Fires when damaged > 0 (any `empty_condition`, incl. contaminated/dirty_oil — matching Privacy §4 terms). Lost/unreturned at exit: on subscription-cancel/account-exit settlement with `held > 0` unreturned, post `65000 × held` ref `lost:{user_id}:{exit_id}`, idempotent per exit. Rate from config key `damage_charge_per_jar_paise` (default 65000). Agreement checkbox + Privacy §4 copy unchanged (already shipped). Historical damaged rows before go-live are NOT retro-charged.
- **REQ-A8 (R8):** Referral once-guard: `referral_credits(referee_id UNIQUE, referrer_id, amount_paise, created_at)`; credit inside `pod_complete` WRITE_LOCK **before commit** and in customer self-confirm path; SELECT-under-lock or UNIQUE arbiter. Skip when referrer deleted or deletion-pending. Vendor-triple-only completions excluded v1 (documented).
- **REQ-A9 (R9):** Leave skip = advance-past CAS (reuse skip-table mechanics, `schedule.py:176-178,266-276`), never descriptor-exclusion (retry-loop + past-window generation). Add leave check to `assign_order`/`_check_capacity` (precedent: `least_loaded_vendor` excludes approved leave). Do **not** reuse subscription hold (inherits collapse-to-one on resume).
- **REQ-A10 (R10):** Assignment trigger = address save (PATCH pincode re-evaluates only when unassigned) + existing order-create fallback. Guest `/catalog?pincode=` resolves same least-loaded vendor → price continuity. Assignment write invalidates pricing cache (`customer_rate_repo` write-fence). Unassigned pricing fallback unchanged.
- **REQ-A11 (R11):** Empties bounds: replace `e ≤ n` (schemas `catalog.py:39`, `orders.py:32`; service `order_service.py:187`) with server-computed `e_wire ≤ held`; quotes gain authed held lookup; anon quotes force `e=0`. Client `_clampEmpties` bound becomes `extra_max` formula (display), server authoritative.
- **REQ-A12 (R12):** Guest shell must gate every authed load (`isAuthenticated` guard) — today unguarded loads 401 → `recoverSession` → force-logout bounce. Guest home is a separate widget subtree reusing display widgets with null-user data.
- **REQ-A13 (R13):** Public config: new allowlisted endpoint only (keys: support phones/WhatsApp/hours per role, per-app version floors, `deposit_per_jar_paise` display, `cap_charge_paise`). Never expose raw config table. Add path to `_THROTTLED_PATHS` (120/IP/min) + gateway bucket review.

### Medium (spec-pinned decisions)
- **REQ-A14:** Advance auto-consume pays deposit line (incl. `unpaid_today` stops) — accepted; bill/invoice itemization must show deposit + advance-applied lines so support can explain.
- **REQ-A15:** Customer self-confirm must route through cod-confirm reconciliation (dues posting + advance application) — today inserts full-total cash row with no reconcile (double-post risk, amplified by deposit).
- **REQ-A16:** Reset columns `must_change_password`, `temp_password_expires_at`; temp login forced-change before any other write; vendor endpoint scope = assigned vendor's `role='user'` customers only; reuse admin reset service (revokes all sessions). Document: temp login cancels pending deletion (existing hook); revocation ≤10s cross-isolate lag acceptable.
- **REQ-A17:** New deps (`workmanager`, `flutter_local_notifications`, `package_info_plus` ×3 apps; `flutter_map`/`latlong2`/`geolocator` customer) — APK size gates re-measured in CI (rider 22MB gate precedent ADR-304); size regression = release blocker to resolve, not waive silently.
- **REQ-A18:** Hindi: Latin digits **mandatory** (DewFlow ASCII-only, `dew_flow.dart:71`); money/date formatters unchanged; server-supplied strings remain English in Hindi mode v1 (documented limitation); fill ADR-120 Hi-map seeds, de-const literals behind a root locale notifier (vendor `vtr()` pattern generalized).
- **REQ-A19:** Version gate fail-open (REQ-F14); gate fetch never awaits in rider pre-`runApp` init — fire-and-forget with cached config, enforce on shell mount.

## 5. Workstreams (implementation units, in dependency order)

**WS-A Money integrity (backend first):** REQ-A1 schema (rider fields incl. `idempotency_key`), REQ-A5 admin setter fix, REQ-A7 cap posting + REQ-A7b damage posting, REQ-A15 self-confirm reconcile; REQ-A2/A3/A6 dormant-hygiene fixes opportunistically (same files; refund-fallback alignment). *Ships dark except R1 bugfix + cap ₹3 + damage ₹650 live.*
**WS-B Assignment & guest pricing:** address-save assignment hook (REQ-A10), `lookup_zone` real implementation (pincode→zone via `zones.pincodes`), guest catalog pincode resolution, seed script (derive pincode→zone suggestions from existing addresses; admin confirms in Zones UI), assignment queue = unassigned users with addresses filter (admin Users).
**WS-C Office:** migration `users.is_office`; enforcement points (audit §6 list): DTOs (`orders.py:13`, `catalog.py:25`, `subscriptions.py:26,61` → `le=100` + service-side `qty ≤ office ? daily_limit : 10`), `MAX_JARS_PER_QUOTE/ORDER`, `MAX_PLAN_JARS`, vendor sub clamp, COD cap checks (`order_service.py:286`, `payment_service.py:155` — skip when office). Tag setters: vendor (own customers), admin (any). Expose `is_office` in `/auth/me` + `/ledger/me` for client caps. Plan-builder/stepper caps read `is_office`+`daily_limit` from allowance endpoint (already returns limit).
**WS-D Leave:** Trust leaves queue UI (admin), scheduler skip/cover (REQ-A9/A4), assign-path leave check, customer plan-card resume-date copy, feed event on leave-approved (affected customers' vendor).
**WS-E Referral:** `referral_credits` table + `users.referred_by_user_id`; capture at register (fresh + claim branches); hooks PoD + self-confirm (REQ-A8); referrer-phone must match an existing user (else ignored, no error); wallet/feed copy.
**WS-F Rider ops:** PoD parity UI (damaged/caps steppers mirror vendor handover; seal/GPS soft fields optional parity — include seal checkbox), Fail mode UI (existing endpoint), stop search, outbox (`features/sync/` in rider app, mirror vendor controller; new `POST /v1/rider/sync` reusing `sync_batch` internals with rider ownership checks), cash declaration (endpoint + duty gate REQ below), earnings card + pay fields (`rider_profile.monthly_pay_paise` nullable, `per_stop_fee_paise` default 0; vendor create DTO extend + new `PATCH /vendor/riders/{id}` edit; estimate shown only when fee > 0, labelled estimate).
**WS-G Vendor ops:** bulk assign (unassigned pending stops → rider; sheet lists active riders w/ duty + load), customer edit (name/phone/address; phone 409 guard reuses add-customer rule), office tag toggle (own customers), temp-password action (WS-H door), day-close declaration (Money tab card; insert before duty commit `duty.py:30` ordering), derived stock view = revive Inventory screen as read-only route-derived summary (no manual counts, ship only if nav-worthy — else delete orphan screen; decide in implementation plan).
**WS-H Customer growth:** guest shell + wall/resume (`pendingAction` in AuthGate), pin picker (flutter_map tap + geolocator current-location; save requires real lat/lng — remove Bhopal defaults, keep backend null-island checks), empties stepper (REQ-A11 client bound), 1-tap reorder sheet (quote-then-confirm), assisted-reset request screen + vendor/admin doors (WS-G/H backend REQ-A16), referral field, data export (`GET /v1/account/export`, own rows JSON, all 3 role surfaces), Hindi toggle (REQ-A18).
**WS-I Platform:** notifications feed table + event writers (pod_complete, order create/assign, dues request/collect, subscription generate/pause/cancel, referral credit, leave approve, deposit refund) + per-role feed endpoints (`GET /v1/notifications`, mark-read) + weekly dues-reminder cron check; WorkManager pollers ×3 (separate `@pragma` dispatchers; rider note: second entrypoint beside tracking); public config endpoint (REQ-A13); version gate (REQ-A19); support config consumption (fallback constants retained).
**WS-J Web:** admin Riders page (list/suspend/assign-vendor/activity), Subscriptions page (list + pause/cancel support actions), Trust leaves queue, Finance damage-charges card (new; deposit-liability card pre-exists at `money-cards.tsx:36-42` — fix its stale "refundable ₹150/jar" hint to damage-only reality, keep the card), Zones pincode-confirm affordances (existing UI + seed diff), metrics additions (guest-wall signups via `created_via`/wall-source field if captured, referral credits count/₹, unassigned queue depth); vendor web Phase 1 (unified POD stop actions, collections collect via existing dues endpoint, payouts status + request→admin feed event, deposits covered columns).

## 6. Data model (additive migrations, next numbers after 049)

| Migration | Change |
|---|---|
| 051 | `users.is_office INTEGER 0` (on head/entity row per §1.11), `users.referred_by_user_id`, `users.must_change_password`, `users.temp_password_expires_at`; `referral_credits(referee_id UNIQUE …)`; `notifications(id,user_id,type,entity_type,entity_id,payload_json,read_at,created_at)`; `assisted_reset_requests(id,user_id,phone,status,created_at,handled_by,handled_at)`; `cash_declarations(id,actor_id,actor_role,duty_ref,system_total_paise,declared_paise,variance_paise,confirmed_by,confirmed_at,created_at)` |
| 052 | `rider_profile.monthly_pay_paise NULL`, `per_stop_fee_paise INTEGER 0`; `orders.damage_charge_paise INTEGER 0` (REQ-A7b) |
| — | No table for zones/pincodes (exists), deposit source (config table exists), feed retention (purge read >90d in cron) |

## 7. API delta (N=new, E=existing extended)

| Endpoint | Surface | N/E | Notes |
|---|---|---|---|
| `POST /v1/rider/sync` | rider | N | mirrors vendor sync_batch; rider ownership checks |
| `RiderPodIn` +`fulls_given,damaged_empties,caps_missing,empty_condition,idempotency_key` | rider | E | REQ-A1 bugfix; extra=forbid review |
| `GET /v1/catalog?pincode=` | public | E | anon least-loaded pricing (REQ-A10) |
| `POST /v1/addresses` hook | customer | E | assignment on save (REQ-A10) |
| `GET /v1/notifications`, `POST /v1/notifications/read` | all roles | N | per-user feed (REQ-F13) |
| `GET /v1/app-config?app=` | public | N | allowlist (REQ-A13) |
| `POST /v1/auth/assisted-reset-request` | public(auth bucket) | N | phone → request row |
| `POST /v1/vendor/customers/{id}/temp-password` | vendor | N | assigned-vendor scope (REQ-A16) |
| `GET /v1/account/export` | all surfaces | N | own-data JSON |
| `POST /v1/rider/duty` +declaration gate; declarations endpoints rider/vendor/admin-confirm | rider/vendor/admin | N/E | REQ-F8 (backend pending-gate) |
| `PATCH /v1/vendor/riders/{id}` (edit/pay/office-relevant), rider create DTO +pay fields | vendor | N/E | WS-F/G |
| Scheduler leave skip/cover override; `assign_order` leave check | backend internal | E | REQ-A9/A4 |
| Deposit read sites → config table (5 sites) | backend internal | E | REQ-A3 |
| Admin: riders list/actions, subscriptions list/pause/cancel, leaves review (exists) UI, liability metrics | admin | E (UI N) | WS-J |

## 8. Component trees (new/changed screens — brief; full wireframes at implementation plan)

```
Customer guest home (DonorShell guest branch)
├── TopBar (logo, Sign-in button)
├── PincodeStrip (inline field + Set) ──► price resolves
├── FeaturedProductsShowcase (guest prices, tap → WALL)
├── PlanInfoSections (read-only, CTA → WALL)
└── SupportCard (FAQ list, wa.me/call — allowed guest)
LoginWall (AuthGate pendingAction)
├── DonorLoginScreen(signIn|create, pendingAction, prefilled pincode+referral)
└── on success → navigate pendingAction route

BookingSheet pay step
└── _moneyCard + ExtraEmptiesStepper(visible iff extra_max>0, bound server value)

Rider PodSheet ── +DamagedStepper(reason) +CapsStepper +FailMode(reason)
Rider Shift    ── +EarningsCard(basis, today, month) +DeclarationSheet(on duty-off)
Vendor Money   ── +VarianceConfirmList +DayCloseCard
Admin Trust    ── +LeavesQueue(approve+cover select)
VendorWeb stop ── unified PodActionSheet (mirror app handover 2-step)
```

Folder placement (feature-first, existing homes): guest shell → `features/shell/` + `features/auth/`; pin picker → `features/addresses/` (+`flutter_map` dep customer); empties/1-tap → `features/booking/`; reset/referral/export → `features/auth|profile/`; rider sync → `features/sync/` (new, mirrors vendor); notifications → `features/notifications/` ×3 apps (new, small); version/support config → `core/` per app + `packages/shodasha_core` helper; admin pages → `routes/(main)/dashboard/{riders,subscriptions}` + Trust leaves section; backend → existing service/router layout (no new top-level modules except `services/notifications.py`, referral hook inside existing services).

## 9. Tech choices recorded (tech-selection)

| Choice | Decision | Why / rejected |
|---|---|---|
| Push transport | WorkManager periodic poll + local notifications; existing WS on-duty | Owner constraint: no Firebase, free, no card. ntfy rejected (third-party metadata). FCM rejected (owner). |
| Local notifications lib | `flutter_local_notifications` ×3 | Needed to render WorkManager results; new dep → size gate (REQ-A17) |
| Version source | `package_info_plus` | No runtime version exists today; hardcoded pubspec version unread |
| Maps (pin picker) | `flutter_map` + OSM tiles (copy vendor pattern) | Already proven in vendor app; no API key; backend lat/lng ready |
| Referral once-guard | `referral_credits` UNIQUE table | `ledger_events` has no UNIQUE(ref); SELECT-under-lock alone is race-prone across isolates |
| Damage charge rate | DB config `damage_charge_per_jar_paise` (default 65000) | Reversible without deploy (set 0 stops postings); admin-observable. Deposit rate stays ₹0 dormant (REQ-A3 hygiene) |

## 10. UI states per new/changed screen (ui-checklist + States.md)

Every new screen/sheet must define: loading (skeleton, no spinner-only), empty (guest home no-price state, assignment-queue empty, feed empty), error (friendly text + retry, server sentence kept <500 per ADR-302), offline (rider outbox queued state visible; customer booking offline = existing friendly offline), success per ADR-313 button-motion contract (busy→success morph XOR toast, never both; classify every new CTA F1–F7 with `busyLabel`/`successLabel` — bare `AppButton` submits violate ADR-313), disabled (COD-cap/declaration-blocked states with reason copy), 1.35× text-scale + Devanagari string length (Hindi strings longer — no fixed-height text), 48dp targets, reduced-motion respected (existing tokens).
Screen-specific: guest price-loading skeleton vs generic-price flash (avoid price-jump flicker — hold skeleton until pincode pricing resolves); empties stepper hidden-state (no layout shift surprise — pay step reflows once on quote); declaration variance ≠ error styling (neutral flag, red reserved for unconfirmed >24h).

## 11. STRIDE (ssdlc — security requirements per new surface)

| Surface | Threat | Mitigation (spec'd) |
|---|---|---|
| Guest catalog pincode | Info disclosure (price scraping) | Prices are public by design; throttle exists; no PII; buy/margin never exposed |
| Assisted reset request | Spoofing (request for others' phone) / enumeration | Request creates row only — setter is vendor/admin who verifies identity by known relationship; generic responses; auth-bucket rate limits |
| Temp password | Disclosure (setter knows it) | 24h expiry + forced change + all-session revoke (existing service); audit log actor |
| Referral credit | Tampering/farming | Server-side phone match + UNIQUE once-guard + first-*completed*-delivery gate; deleted-referrer skip |
| Public app-config | Info disclosure | Allowlist keys endpoint; raw config never exposed (R13) |
| Notifications feed | Info disclosure (cross-user) | Rows keyed `user_id`; every read scoped `WHERE user_id = actor`; role surfaces via gateway as today |
| Cash declarations | Repudiation | `audit_log` writes on submit + confirm; variance immutable history |
| Version gate | Tampering | UX-only gate; server authz unchanged (gate is not a security boundary) |
| Data export | Disclosure | Own-rows only, authenticated, all surfaces; no admin export of others |
| Rider sync endpoint | Elevation (rider replaying vendor items) | Rider-role authz + stop-ownership checks mirror `complete_stop` |

## 12. Sequencing & rollout (forced order)

1. **P0 backend integrity (dark):** WS-A (rate still 0). Includes R1 bugfix (rider partial billing starts recording actuals immediately — visible behavior change, intended).
2. **P1 backend features (dark):** WS-B/C/D/E + feed/config/reset/export endpoints + rider sync + declaration endpoints. Config flags default-off where they change behavior (assignment hook on for mapped pincodes only — inherently scoped).
3. **P2 apps:** WS-F/G/H/I client work. Version soft floor can be set here.
4. **P3 web:** WS-J.
5. **Damage-charge go-live (replaces deposit flip):** deploy WS-A damage posting (config `damage_charge_per_jar_paise` default 65000) → version soft floor → feed announcement event → watch damage-charge postings + support tickets 48h. No backfill, no retro-charging historical damaged rows. **Rollback:** config rate to 0 stops new postings (already-posted dues remain, waivable via existing admin write-off).
6. Cap ₹3 posting (P0) ships independently with WS-A; customer copy in receipts explains cap + damage lines (both already promised in shipped UI copy).

## 13. Test plan (mapped to risks; existing suites must stay green)

Backend (pytest, new): rider partial billing actuals (R1) · deposit credit timing + unpaid-waiver leak (R2) · config-source single-read (R3) · cover no-rebind (R4) · admin daily-limit setter (R5) · scheduler net-after-refund no STALE loop (R6) · cap posting recon-neutral + invoice true (R7) · referral once-only across PoD/self-confirm + deleted-referrer skip (R8) · leave skip vs cover + assign leave-check (R9) · address-save assignment + guest pincode pricing continuity (R10) · empties bound `e≤held`, anon `e=0` (R11) · feed authz isolation · public-config allowlist leak test · reset expiry/force-change/vendor-scope · office caps matrix · export own-rows.
Flutter: guest shell no-401 bounce + wall resume · pin picker saves real coords · empties stepper visibility formula · 1-tap quote-then-confirm + price-change branch · rider PoD parity fields submit · rider outbox queue/replay/quarantine · declaration block-next-duty · Hindi toggle smoke (Latin digits invariant) · version gate fail-open · referral field submit (fresh + claim) · APK size gates ×3 with new deps.
Admin/vendor web: tsc + build; leaves approve+cover flow; unified POD actions parity check vs app payloads.

## 14. Decision record (traceability — 8 rounds, 2026-12-25)

Growth: all four bets priority, sequenced by dependency. Payments: COD + daily/alternate/monthly stays; UPI untouched/later; invoicing rejected. Channels: app-first + vendor-first; WhatsApp integration rejected (manual links only). SKU: 20L only. Push: WorkManager (no Firebase/FCM, free). Empties: custody-bounded extra stepper (`held − min(fulls,held)`), server-bound. Fail: direct fail, cancel needs vendor OTP; auto-retry tomorrow. Guest: browse real prices (pincode inline), home-only nav, login wall + resume. Assignment: pincode-zone auto-assign, least-loaded tiebreak, seed-from-addresses + admin confirm; unmapped → signup succeeds + admin queue. Office: same account + tag (vendor/admin only), slice collection, warn-only overdue, COD-cap exempt, monthly due = plan-start day. Referral: ₹30 to referrer only, platform-funded, phone-at-signup (app referees v1), first-completed-delivery trigger. Reset: assisted (vendor/admin setter), 24h temp + forced change. Cash: rider every-duty-off declaration (blocks next duty if missed), vendor day-close declaration, tally-only. Rider pay: configurable monthly/per-stop, estimate-if-configured labelled. Stock: no forced counts (derived view only). Deposit: SUPERSEDED 2026-12-25 by owner — damage-only model (₹650/jar on damage/loss, no upfront deposit, REQ-A7b); earlier ₹150-flip + backfill + vendor-cash-refund decisions withdrawn after owner spotted the conflict with shipped ₹650 damage-agreement terms. Caps: ₹3 posted, separate ledger ref. Leave: pause generation (skip lost-unbilled) + cover routing no-rebind; admin queue in Trust. Windows: synthetic deferred. Password reset scope: assisted. Offline: rider outbox mirrors vendor. Photos: banned. Support numbers + version floors: server config (per-role keys; soft+hard floors; fail-open). Data export: build. Metrics: from stored fields. Vendor web: phased parity (P1 list §2). Language: HI/EN local toggle customer+rider, Latin digits.

## 15. Out of scope (explicit)

Photos/object storage (banned) · UPI enablement or deletion (frozen) · WhatsApp Business API · GST invoicing/PDF/email · multi-SKU/tanker/accessories · prepaid wallet top-up (advance credit exists) · upfront security-deposit collection (damage-only model locked; deposit rate stays ₹0 dormant) · route optimisation / turn-by-turn · real delivery-window capacity (synthetic deferred) · per-jar QR asset tracking · chat/support ticketing beyond existing complaint flow · iOS.

## 16. Success metrics (extends project-overview)

Guest→signup conversion (wall-source capture) · assignment queue depth + time-to-assign · repeat-order time (1-tap path <30s goal) · empty-return rate per delivery + damage-charge recovery (₹ posted ÷ (damaged jars recorded × ₹650)) · variance rate on cash declarations · referral credits issued vs referee 30-day retention · rider outbox replay success rate · notification tap-through by type · version-floor coverage (% installs ≥ soft floor, from config fetch telemetry if added later — v1: none).

---
*End of spec. Implementation plan (tasks per WS-A…J) follows owner approval of this spec.*

---

## 17. Exploration addendum (2026-12-25, post-spec forensic round — pins spec details)

### 17.1 Vendor-web Phase-1 parity (WS-J pinned)
- Web stop actions today are 3 independent calls (`stop-actions.tsx`): triple (incl. `upi`, version fence, Idempotency-Key), cash (`{amount}`, server dedupe), POD (**`cash: 0` hardcoded**, separate empties stepper that can disagree with triple's, OTP gate non-empty-only, triple reload drops damaged/caps). Unification = adopt app `buildPodBody` shape verbatim on `POST /pod` (backend `PodIn` already accepts all fields; BFF already allows `/pod`): explicit `fulls_given` always (avoids backend synthesising `fulls_exp` from model_dump-always-present key, `vendor.py:162` vs `routes.py:643`), damaged/caps/condition, seal, lat/lng (browser geolocation optional), cash from server `amount_due` (never client-derived remaining math — web caster must read `amount_due` field like app `remainingPaise`).
- Retire web triple+cash buttons from stop page when unified POD lands (endpoints stay for app-offline/sync paths). Keep standalone `/cash` only as post-completion top-up affordance if product wants it — default: hide.
- **Collections collect = zero backend/BFF change:** `POST /v1/vendor/customers/{id}/collect-dues {"amount_paise": n|null}` (assigned-vendor authz, `DUES_EXCEEDED` guard, `in_hand` credit, vendor actor needs no verification code). `payment-days` is the wrong endpoint (overpay→advance).
- **Payouts request is new:** `POST /v1/vendor/payouts/request` (actor=vendor session, dedupe `(vendor, period)`), persistence via WS-I admin feed event (preferred, no new table) + BFF allowlist entry in `vendor-api.ts`. Generate/approve stay admin-only.
- **Deposits covered columns:** extend `today_customers` ledger SELECT (`fleet_and_profile.py:414`) with `deposit_paid, deposit_refunded` + net; coverage ratio uses REQ-A3 rate source, never `container_paise`.

### 17.2 Test mapping (WS test plan pinned)
74 backend test files; CI: backend pytest only via `deploy-workers.yml` (note py3.12 pin vs `pyproject >=3.13` — fix opportunistically in implementation branch, flag don't silently change); Flutter CI 3-app matrix; release size gates 25/25/22MB are the REQ-A17 budget; `shodasha_ui` tests run in **no** CI matrix today (add to ci matrix in implementation — one-line workflow change, call out in PR).
Per-REQ new test files (conventions: backend `tests/test_<area>.py`, in-memory SQLite + sorted migrations via conftest; Flutter flat `test/<surface>_test.dart`, per-file fakes): A1 `test_rider_partial_delivery_billing.py` · A2 `test_deposit_credit_timing.py` (**must update** `test_orders.py:test_container_first_deposit_then_waived` which asserts pre-fix insert-credit) · A3 `test_deposit_config_source.py` · A4 `test_leave_cover_no_rebind.py` · A5 `test_daily_jar_limits_admin.py` · A6 `test_scheduler_deposit_net.py` · A7 `test_cap_charge_posting.py` · A8 `test_referral_credit.py` · A9 `test_vendor_leave_scheduler_skip.py` · A10 `test_address_assignment_guest_catalog.py` · A11 `test_empties_held_bounds.py` · A13 `test_app_config_allowlist.py` · A14 `test_advance_deposit_itemization.py` · A15 `test_confirm_delivery_reconcile.py` · A16 `test_assisted_temp_password.py` · office `test_office_caps.py` · waterfall `test_pod_cash_waterfall_deposit_caps.py` · feed/export/rider-sync `test_notifications_feed_authz.py`, `test_account_export.py`, `test_rider_sync_outbox.py`. Flutter: `guest_shell_test.dart`, `pin_picker_test.dart`, `hindi_locale_test.dart` (donor+rider), `version_gate_test.dart` ×3, `rider_outbox_test.dart`, `pod_sheet_parity_test.dart`.

### 17.3 Scheduler/leave mechanics (WS-D pinned to functions)
- Skip precedent: `skips` table → `process_due` `_skipped()` check → `_advance_past` CAS to first date > today (`schedule.py:174-178, 266-276`), runs inside process_due's single commit; skipped rows consume the LIMIT-60 page but progress in-pass. Leave check joins `users.assigned_vendor_id` (descriptors/subscriptions have **no vendor field**) and tests the *occurrence* date `d`, both bounds inclusive, TEXT lexicographic compare (existing pattern, `dispatch_service.py:303-305`).
- **Cover injection (chosen shape):** descriptor carries `cover_vendor_id`; scheduler passes optional kwarg to `OrderService.create(..., vendor_id=None)`; inside create, after insert, assign under cover via `assign_order(..., rebind=False)` instead of `auto_assign_trusted_vendor`. Pricing/margin snapshot stays under original assigned vendor (already resolved pre-insert). Payload-key injection rejected (client trust boundary on HTTP path).
- Traps pinned: `route_for_vendor` cover-NULL currently routes to the on-leave vendor himself (generation must **skip** instead); overlapping approved leaves pick arbitrarily (no ORDER BY) — pin deterministic: latest `reviewed_at` first, tie-break `id`; cover gets no `least_loaded_vendor` preference (ordinary candidate, zone-attach required) — generation cover path does not use least-loaded at all (admin-designated cover wins when set). Leave check must live in generation/assign paths, **not only** `_check_capacity` (auto_assign swallows its failure → order stranded `placed` while `next_run` advances). `assign_order` zone check applies fully to cover (cover must serve order zone; admin review should surface this at approval time).
- Auto-resume collapse (paused subs) is *not* reused for leave (REQ-A9): leave skip advances per-tick on occurrence date; backlog collapses once via `_advance_past` loop.
- Missing tests enumerated (7): no-cover skip/no-backoff, cover no-rebind assertion, assign-path leave refusal, cover fallback matrix, unassigned-sub generation to pool, admin review endpoint HTTP tests, backlog-across-leave single advance.

### 17.4 Notification writers (WS-I pinned)
- **Prohibition:** never call `fcm.queue_or_log` inside an open txn — it `conn.commit()`s itself (`fcm.py:100`) and its probe (`{user_id,kind,message}`) doesn't match the feed schema anyway. Feed writer = direct INSERT in caller's txn (atomic) or post-commit best-effort emit helper (new code, never raises, logs only). Writers below mark **[txn]** (insert in same txn) vs **[post]** (after commit).
- Writer points: `order_placed`→`OrderService.create` post-insert **[post]** (gate: if auto-assign succeeded, assigned-vendor gets `order_assigned` INSTEAD of pool `order_placed`; subscription orders included via same path, dedupe by order id); `order_assigned`→`assign_order` pre-commit-456 **[txn]** (customer) — replay paths in `vendor_accept_order` must not refire; `dispatched`→ admin dispatch per-stop **[post-transition]** + rider quick-order insert **[txn]** (only 2 writers exist); `stop_assigned`→`assign_rider_to_stop` **[txn]** (rider; unassign = no row) + quick-order path; `delivered`→ `pod_complete` **[txn 626-847, after 620 transition commit — two-commit hazard documented, feed in main txn]** / self-confirm **[txn]** / daily-mark+sheet **[txn]** (triple-only = stop-done, order state unchanged — see Q in addendum decisions); `failed`→ hook order `transition()`/order_events, **never** stop-status (repool false-fire trap; vendor fail's swallowed transition can miss — emit from stop-fail commit with customer lookup); `dues_requested`→`request_cash_pickup` **[txn]** (create-new fires; update-open-request refire = implementation choice, default fire only on create); `dues_paid`→ `collect_dues_cash` **[txn]** canonical + `record_payment_days` gated `dues_pay>0` **[txn]** + PoD/cash_post slices **[txn]** (admin write-off/adjust excluded — internal); `extra_jar_requested`→`JarLimitRepo.create_extra_request` **[post-commit]** (vendor_id nullable-safe: resolve audience at read or skip row when NULL + assigned later); `plan_created/paused/resumed/cancelled`→ respective txns **[txn]** (cascade cancels via vendor-delete/account-deletion also emit — hook billing.cancel shared path); `subscription_generated`→ scheduler after `advance_due` CAS **[post]** deduped by order id (no "tomorrow" pre-generation exists — event is same-tick generation); `vendor_assigned`→ address-save hook **[post]** + existing assigners; `referral_credited`→ REQ-A8 hooks **[txn]**; `leave_approved` fan-out→ review handler **[post-commit chunked fan-out]** (gate `action=='approved'`); `deposit_refunded`→ new vendor refund writer **[txn]** (today admin-only `return_refund`; cancel-reversal increments `deposit_refunded` too — feed only from explicit refund writers, not column deltas); `payout_requested`→ new vendor endpoint **[txn]** → admin rows; weekly dues reminder→ rewritten `collect_reminders` pass: age from `ledger_events` netting (no `ledger` timestamps exist), 1/ISO-week dedupe via feed-table check within tick.
- **DO broadcast wiring (LOCKED 2026-12-25):** `POST /internal/order-event` exists with zero callers; customer client already consumes `order_state`. Post-commit best-effort broadcasts at placed/assigned/dispatched/delivered/failed give on-duty vendor/rider/admin near-real-time without polling (feed remains durable record). Broadcast failure never blocks the write path. **dues_paid scope LOCKED:** canonical `collect_dues_cash` + payment-days (`dues_pay>0`) + PoD/cash_post dues slices; admin write-off/adjust excluded. **Delivered-feed LOCKED:** order-state transitions only (pod_complete, self-confirm, daily-mark/sheet manual order updates); triple-only stop-done emits nothing customer-facing.
- **Derived screen:** switch `notifications_screen.dart` source to feed at WS-I ship (derived order/sub rows would double-render); historical derived rows disappear (feed starts at deploy) — accepted, documented in release notes copy if any.

### 17.5 Deposit dry-run (local evidence) — SUPERSEDED by damage-only amendment (§18); retained as formula evidence
Dry-run script logic verified against local QA DB: backfill formula `top-up = max(0, held×15000 − (deposit_paid−deposit_refunded))` per user; local result trivial (2 users, held 0 → ₹0) and local schema lags migrations (no `advance_paise`; `dues` column appeared mid-audit — live QA artifact). **P4 gate SUPERSEDED by damage-only amendment:** no prod dry-run/backfill needed (no flip). Implementation branch must still apply migrations 002→049 to any local DB it tests against (§18). One local order row carried `deposit_due=15000` (test-rate artifact) — confirms formula path executes when rate injected.

### 18. Current-codebase reconciliation (2026-12-25, owner re-read pause)
Verified against this tree (`059-server-truth-pricing-ha-cache`, ADR-314 `fae6c35` on top; migrations head 049):
- **Already done by recent updates that overlaps this spec:** ADR-314 synced `/quotes` with live `deposit_paid` and added edge-cache pricing leases + write fences. Deposit *read* sites still use env Settings (R3 stands); assignment/pricing cache invalidation in REQ-A10 must use ADR-314's write-fence mechanism (extend, don't duplicate). Damage-charge rate is read at posting time (not quote-cached), so no lease-TTL propagation issue; REQ-A3 deposit hygiene remains dormant-only.
- **Not implemented anywhere (grep-verified):** referral (zero hits), `is_office`, temp-password/forced-change columns, notifications feed/table/endpoints, public `app-config`, rider sync endpoint, guest shell/resume, version gate, support-config keys. Nothing in WS-A…J is already built; nothing conflicts destructively — conflicts are the documented R1–R13 traps inside *existing* logic, which the requirements already account for.
- **Deposit values in code today (hardcoded facts):** charge rate = **₹0** everywhere (`core/config.py:21 deposit_per_jar_paise=0`, `pricing.py:12 DEPOSIT_PAISE=0`); refund paths fall back to **₹150** (`scheduler.py` reminders + `ops_support.py:95` `or 15000`) — charge/refund rate divergence exists *today* and is exactly what REQ-A3 (single config source) eliminates. There is **no ₹50 deposit anywhere** in code or spec (₹50 was a rejected multiple-choice option during clarification; owner first chose ₹150, then superseded it 2026-12-25 with the damage-only ₹650 model — see REQ-A7b).

### 19. Reconciliation vs ADR-316 tree (2026-12-25, 4-thread audit — supersedes §18 where they disagree)
- **Nothing in WS-A…J is built.** Verdicts: backend money/leave/assignment NOT-DONE (substrates exist: `least_loaded_vendor` zero callers, `lookup_zone` stub, sim skip-table precedent); rider/vendor PARTIAL substrates (vendor PodIn fields + fail UI exist; rider equivalents absent; `list_riders` returns no duty/load so assign sheet always shows "Off duty" — WS-G prerequisite fix); customer NOT-DONE (guest/pin/empties-stepper/reset/referral/export/Hindi) with substrates noted; platform NOT-DONE (feed/broadcasts/version-gate/support-config), vendor-web forensics verbatim-accurate.
- **ADR-316 household collisions (amended above):** migration 050 consumed → **051/052**; entity-vs-actor scoping (§1.11); receiver catalog/quotes 403 + receiver can self-confirm cash (REQ-A15 scope grows — receiver confirm must not post money unattended, or gate confirm-cash to head/manager at implementation); pending-invite third auth state; referral third capture branch (invite-accept) explicitly **excluded** v1 unless owner says otherwise; vendor `collect_customer_dues` uses raw `customer_id` while customer APIs are entity-scoped — WS-G/I writers must resolve `_eid`.
- **ADR-313:** §10 success rule corrected to morph-xor-toast contract; every new CTA classified F1–F7.
- **Newly found pre-existing bugs folded into WS-A/G:** admin daily-limit setter TypeError (REQ-A5, still unfixed); vendor duty caps UI hardcodes 25/60 vs server 25/250 + `profile_get` exposes no caps (add expose+bind to WS-G); assign-rider sheet duty always "Off duty" (join `rider_profile.duty_status` + load in `list_riders`); F4 quick-reorder card already exists — remaining work is confirm sheet + active-order gate bypass fix; REQ-A11 scope shrinks (create-side `e>held` check exists at `order_service.py:216-222`; remaining = schema `e≤held`, quote held lookup, anon `e=0`, client stepper).
- **Finance liability card pre-exists** (`money-cards.tsx:36-42`) with stale ₹150 hint — fix copy under damage-only; damage card is the new build (WS-J amended).
- **Gateway:** `/v1/app-config` defaults to `WATER_USER` chain 300/min (`entry_gateway.py:49`) — REQ-A13 must state middleware 120/min throttle addition explicitly. `package_info_plus` already transitive in vendor/rider locks (donor net-new only) — REQ-A17 baselines adjusted.
- **Branch:** `061-growth-deposit-ops-expansion` off `main` (060 taken by household).
- **Owner pause:** spec frozen pending owner re-read; adjustments to be listed by owner, then applied as spec amendments before implementation planning.
