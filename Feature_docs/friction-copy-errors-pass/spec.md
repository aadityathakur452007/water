# Friction / Copy / Errors Pass — Spec (2026-12-19, ADR-302)

Branch: `ux/friction-copy-errors-pass` (off `fix/rider-qty-cap-margin-cod` @ `17b5d75`, ADR-301 committed first so trees never mix).

## User request (approved direction, chat 2026-12-19)

Reduce user friction across donor / vendor / rider apps. Apply `unslop`.
Specifics the user named:

- Payment screens say things like "Cash only accepted" — remove copy the
  screen already shows (button/amount already says it).
- Success messages should be simple: e.g. order placed → "Order placed";
  plan → "Monthly plan · ₹X/month" style with the real server amount.
- Every server/transport error must show a plain-words message a user
  understands — never raw codes (`429`, `ApiException(...)`, HTTP status,
  `Request failed (500)`, exception dumps).
- Everything stays connected to the backend (no invented client amounts);
  make tasks easy, readable, fast; drop useless content.

## Skill + direction

- **unslop, polish mode** (screens already designed — fixing copy/errors/
  friction only, no layout redesign; bigger ideas reported, not built).
- Product: 20L doorstep water delivery. Character: calm, exact, warm.
  World: morning doorstep + paper ledger. Moments: rolling DewFlow totals,
  OTP verify. Signature: rolling numbers wherever a figure changes.
- Rule applied throughout: short labels, no trailing periods on short
  strings, no exclamation hype, delete copy that repeats the screen.

## Audit method

Three parallel read-only audits (one per app, every screen) produced
prioritized P0/P1/P2 lists with file:line evidence. Root cause was the
same in all three apps: API parsers defaulted error text to
`Request failed (<code>)` / `Server error (<code>)`, so `e.message` was
always non-empty and every controller passed raw server/exception text
(`e.message`, `e.toString()`) straight into toasts, banners and notices.

## What was implemented

### 1. Friendly errors (P0, all apps)

- `packages/shodasha_core` — new `defaultApiMessage(status)` +
  `friendlyErrorText(e, {fallback})` in `api_exception.dart`:
  - offline → "No network. Check your connection and try again."
  - 429 → "Too many tries. Wait N seconds and try again." (uses
    `retryAfterSeconds` when present)
  - 401 → "Session expired. Sign in again."
  - 400/403/404/409/422 → server sentence kept (backend writes these for
    people, e.g. "This rider belongs to another vendor."), else default.
  - 5xx → "Server problem. Try again in a minute." (server text never leaks)
  - anything else → caller's context fallback. Never codes, never dumps.
- All 3 app `api_client.dart` parsers: default message is now
  `defaultApiMessage(status)`; server text kept for client errors except
  401/5xx (plain-words default wins); exports extended
  (`defaultApiMessage`, `friendlyErrorText`) so every feature file gets
  the helper via its existing `api_client` import.
- Every UI-bound `e.message` / `e.toString().replaceFirst('Exception: ','')`
  / `'$e'` site replaced with `friendlyErrorText(e, fallback: <context>)`:
  donor (~11 files incl. rewritten `checkoutErrorFor` fallthrough),
  vendor (17 files incl. `'Request failed: $err'`, `'Report failed: $e'`,
  `'Sync failed: ${e.message}'`), rider (6 files incl. pod OTP/cancel,
  money POS sheet, shell route/duty, login).
- Rider parser no longer remaps every 404 containing "Stop not found" to
  an OTP message globally; the pod handover catch owns that mapping for
  delivery completion only, and the real server `code` is preserved.

### 2. Copy deletions + short successes (P1)

- Donor booking: deleted COD info cards ("Cash on delivery — Pay cash
  when your delivery partner arrives", "No advance charge today"),
  "Billed as usual" note, schedule helper paragraphs (only the
  cutoff-closed warning remains), damage-agreement second sentence,
  quote-confirm receipt paragraphs (OTP/deposit/UPI-status notes), COD
  pill "Monthly bill · Cash on delivery", subscription card
  billing/payment rows, pause/cancel sheet body paragraphs, invented
  ETA ("~20–30 mins") on tracking, polling-internals text
  ("Backup sync every Ns"), wrong FAQ answers (slot scheduling, UPI
  refunds, "server-verified receipts"), login promise rows, home hero
  headline/subline, incoming-order duplicate pill+body, wallet helper
  paragraphs, tracking auto-rate popup (rating sheet no longer
  auto-opens on the tracking screen; explicit Rate action unchanged).
- Donor money integrity: booking total is now **server quote only** —
  the optimistic client-multiplied total (`_optimisticTotalPaise` /
  `_optimisticWaterPaise`, computed from cached rates) was deleted so
  the displayed/payable figure can never disagree with the server.
  Plan monthly estimate likewise server-only (no `~` client ×30 math).
- Short success messages everywhere (amount/job kept where it helps):
  "Order placed", "Plan created · ₹X/month" (donor plan + builder),
  "Plan paused/resumed", "Today skipped" (skip confirm dialog removed —
  reversible action, one tap), "Address saved", "Profile updated",
  "Pickup requested", "Rider notified", "Request sent",
  "Delivery confirmed", "Rating submitted"/"Already rated",
  vendor "Rate updated", "Daily limit $limit", "Plan updated",
  "₹X collected · Customer deleted", "Leave requested",
  "Daily sheet saved", "On duty"/"Off duty", "Issue recorded",
  rider "Stop cancelled".
- Wrong/old copy fixed: privacy policy (password login, not OTP; address
  purpose; correction rights), water-quality sheet shortened to
  "RO + UV purified. Batch tested daily.", support FAQs rewritten to
  match real flows (COD-only payments, Wallet receipts, jar pickup via
  profile/Wallet).

### 3. Friction quick wins

- **Rider Quick Deliver COD-derive + guest-price bug fix** (was missed in
  ADR-301): Cash/Udhaar segmented tag removed; replaced with
  "Cash received (₹)" (empty = full amount). Client now omits
  `unit_paise` when payload has no rate (guest/unknown) instead of
  sending `0`, which the backend always rejected (422, ₹20–₹100 range) —
  server prices the sale. Sends `collected_paise` when entered; backend
  derives order → dues → advance (ADR-301 tx). Success toast built from
  server response totals (`total_paise`/`cash_paise`/`udhaar_paise`).
- **Off-duty dead-ends → one tap to Shift**: delivery tap, quick-deliver,
  and Money collect now navigate to the Shift tab (`onOpenShift`, wired
  in `RiderShell` for Customers/Money too) instead of showing a toast.
- **Pod OTP**: keyboard "done" submits handover/cancel OTP fields.
  (`autofocus` was tried and reverted — it makes `pumpAndSettle` never
  settle in tests via the sheet keyboard-inset animation; vendor
  handover already uses deferred focus, rider keeps tap-to-focus.)
- **Worker auth**: rider + vendor land directly on the sign-in form
  (welcome remains one Back tap away) — one less tap every login.
- **Vendor Daily Sheet opens on Entries** (step 1; Review = Back).
- **Vendor Record-cash sheet prefilled** with pending dues.

### Deferred (reported, deliberately not built here)

- Vendor daily-sheet guest sheet still tags Cash/Udhaar (`addDraftGuest`
  draft model + commit payload) — needs controller/draft-model change to
  derive from a collected-₹ field like rider quick-deliver.
- Dead UPI/prepaid code paths in donor (large deletion, separate task).
- Complaint ID resolve (8-char short ID), tracking retry plumbing.

## Verification (2026-12-19)

- `flutter analyze` 0 issues × 5 (shodasha_core, shodasha_ui, donor,
  vendor, rider).
- `flutter test`: ui 7/7, donor 140/140, vendor 105/105, rider 16/16
  (tests updated for new copy/defaults: login welcome→sign-in, daily
  sheet Entries-first, 403-message passthrough).
- No `workers/api` or admin changes in this pass (backend already
  supports every payload used; `collected_paise` derive verified in
  `sheet_and_analytics._record_counter_sale_tx`).
- Donor arm64 release APK builds (23.5MB).
