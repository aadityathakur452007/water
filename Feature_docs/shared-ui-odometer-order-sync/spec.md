# Shared UI / DewFlow Odometer / First-Order Sync — Spec

Branch: `refactor/shared-ui-odometer-order-sync` (from `c1f6cef`, carrying uncommitted ADR-299 tree, staged selectively).
Approved: 2026-12-18 (user answers: carry dirty tree · keep both button names/unify impl ·
minimal auth chrome · keep `AnimatedSize` length-only · client retries + authed catalog + `rate_version`).

Skills: dew-taste, flutter-ui-essentials, unslop, emil-design-eng, surgical-patch,
web-perf (substitute: `performance_engineering` referenced in SKILLS.md does not exist on disk).

## Goal 1 — Buttons + press primitive + auth chrome

Baseline verified: AppButton 57/40/7, AppGradientButton 4/19/13 (donor/vendor/rider);
BackdropFilter 0 in all `lib/`. Claimed lines exact (vendor_code_screen:299/453,
rider login:338/537, donor login:380/973).

1. Public `AppPressWrap` (promoted `_PressSinkWrap` app_button.dart:198):
   `enabled/onTap/scale=0.97/builder(pressed)`, Listener+AnimatedScale, zero under disableAnimations.
2. `AppGradientButton`: onto AppPressWrap; add `expand` (default false), `height` (≥48).
   Convention: Gradient = primary pill CTA; AppButton = money/secondary/danger/ghost.
3. Migrations: vendor submit -> Gradient(expand); donor `_PrimaryGradientButton` deleted;
   donor Create Account OutlinedButton -> AppButton(secondary); `_StepperIconButton`,
   `AppIconButton`, `BubbleIconButton` onto AppPressWrap; donor `PressScale` deleted
   (QtyStepper rebuilt on AppPressWrap); vendor `_PressableStopCard` -> AppPressWrap(0.985).
4. Raw standalone Outlined/Filled (~14 sites) -> AppButton where CTA-shaped; inline
   TextButtons stay (+48dp minSize where missing).
5. New `auth_chrome.dart`: AuthWelcomeView/AuthPromiseRow/AuthScaffold/AuthErrorPanel/
   AuthPhonePrefix+authFieldDecoration/RateLimitTicker/showAuthSupportSheet.
   Screens keep constructors, enums, fields, submit closures, copy, keys.
   Donor create-mode/strength/409/backdrops stay local. Donor support dialog->sheet.
6. Tests: vendor_auth_profile byType(AppButton) expectation updated where migrated.

## Goal 2 — DewFlow odometer (API: value/format/style unchanged)

Replace AnimatedSwitcher+Fade+Slide (_rev) with per-place digit columns:
fixed slot measured via TextPainter 0..9 (tabular), 0..9,0..9 strip,
ClipRect+OverflowBox+Transform.translate fractional offset, retarget from
current position, duration 220ms+place*20ms, AppMotion.easeOut.
Non-digit runs static Text. AnimatedSize kept (length/separator/sign only).
Semantics(final) + disableAnimations plain Text unchanged.
Tests: width stability 9->0, 9->10 growth, rapid reversal, ₹999->₹1,000,
reduced motion; quote_confirm find.text -> bySemanticsLabel for QtyStepper.

## Goal 3 — First order after sign-in

Ranking: (b) no-retry ≫ (a) anon catalog > (c) timing ≫ (d) lazy rows (refuted).
1. createQuote/subscriptionEstimate: retryPost:true (pure reads).
2. _cachedMapGet: maxAttempts cached==null?3:1; catalog authed:hasToken + token-fingerprint cache key.
   resetUserScoped drops rates.
3. Backend QuoteOut.rate_version populated from settings hashing source.
4. Dart tests: 503->200 quote/estimate/catalog, order idempotency-key stability, token cache isolation.
   Pytest: register->login->authed catalog->Bearer quote->order->GET list; no-refill variant; rate_version v2.

## Verification
flutter analyze/test x4 packages; uv run pytest -q workers/api; donor release analyze-size if time-boxed.
Context sync: ADR-300 in decision.md + flow.md + progress-tracker.md.
Visual changes intentional: vendor submit pill, donor secondary bead, donor support sheet, vendor explicit borders.
