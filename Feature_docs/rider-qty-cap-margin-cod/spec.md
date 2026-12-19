# Rider Qty-Cap Security + Refill Disable + COD Advance + Platform Margin + Daily Sheet Stepper

Branch: `fix/rider-qty-cap-margin-cod` (from HEAD, carrying uncommitted ADR-299/300 tree, staged selectively).
Approved: 2026-12-18 (answers: hard backend cap + real extra orders · supports_refill=0 default ·
amount-based advance credit · admin-global flat margin · Daily Sheet first · new branch carrying dirty tree).

## 1. Qty cap (security)
Backend rejects fulls_given > expected with 422 QTY_EXCEEDS_ORDER in pod_complete,
triple_commit, sync flush, mark_daily_delivery, daily-sheet commit.
Expected: order items sum (order stops) / subscription qty (sub stops) / daily_jar_limit (offline).
Partial delivery (0..expected) stays legal. Extra jars only via real orders
(user extra order, rider quick-order, counter-sale offline). Empties unchanged.
Schema le=100 defense-in-depth on PodIn/TripleIn.

## 2. Refill disabled
Migration: vendor_profile supports_refill=0 for all existing; code fallbacks False
(customer_rate_repo, ensure_profile inserts, catalog anon container-only);
active refill subscriptions -> container SKU. Admin re-enable kept unused.
Remove hardcoded 2800/3000 fallbacks in rider_customers_screen.

## 3. COD derive + advance credit
Migration: ledger.advance_paise. Cash waterfall order -> past dues -> advance;
unpaid delivered remainder -> dues automatically. Advance consumed by future charges
before dues posting; legacy paid_through honoured, never double-waived.
record_payment_days converts cash to advance credit (endpoint compat kept).
UI: remove udhaar toggles + Mark Days Paid (rider pod, vendor handover/customers,
daily-sheet paid_today tag); cash-received only; backend-derived figures only.

## 4. Platform margin
Config key platform_margin_paise (admin-set, default 0, validated 0..2000).
Rate resolution: created_via='vendor' OR vendor_customer_rates row -> vendor rate, margin 0;
created_via='app' + no rates row + assigned vendor -> base + margin; unassigned -> base.
Orders snapshot platform_margin_paise; pending orders not repriced on margin change.
Admin recon shows margin earned total.

## 5. Daily Sheet stepper
daily_sheet_screen -> AppStepContainer + DewPipeline:
1 Review (date/custody/dues) -> 2 Entries (existing grid) -> 3 Review & commit.
Controller/payload/backend commit unchanged.

## Verification
pytest (qty caps all paths, advance waterfall/consumption, margin matrix, refill-off,
recon margin); flutter analyze/test x4 (pod tags removed, capped stepper, daily-sheet steps
with identical commit payload); donor release build; ADR-301 context sync.
Compat: old apps' unpaid_today/payment-days payloads still accepted (derived);
refill orders from old apps get 422 after flip.
