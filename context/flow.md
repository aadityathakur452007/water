# Flow — Function Call Map & User Flows

> **Purpose**: The "how it works" file. It maps which functions call what, the user
> journeys, request/response sequences, and routes. Reading this file gives you an
> instant mental model of the project structure.
>
> **Update rule (MANDATORY)**: Update this file whenever you add, rename, or remove any
> function, component, hook, route, API endpoint, or user flow. Never let it go stale —
> agents and humans navigate the codebase through this file.

---

## Overview

- Google-Maps-Style Resilient Tracking, Long-Lived Staff Sessions & Human Trust Labels (`069-delivery-ux-maps-whatsapp-compat`, `2027-01-02`, ADR-375):
  - **Staff Long-Lived Sessions (`auth_helpers.session_ttls_for_role` → `AuthService._issue_session` & `refresh`):** `rider` and `vendor` logins receive 180-day access / 365-day refresh & absolute session caps while `get_current_user` & `require_role` still enforce immediate `users.suspended` & `sessions.revoked_at` gates (`user`/`admin` keep `30m / 7d / 30d`).
  - **Google-Maps-Style Single-Isolate Cold Start & Heartbeat (`RiderTrackingController._seedInitialFix` → `Geolocator` `ForegroundNotificationConfig` → `RiderTrackingEngine.resilientPulse`):** Cold start emits `getLastKnownPosition()` then optional 4s `LocationAccuracy.medium` indoor lock before upgrading to `LocationAccuracy.high` stream with `WakeLock` + `WifiLock` foreground notification; every 20s `resilientPulse()` flushes `LocationPingBuffer` and re-emits stationary heartbeats (`>= 25s` idle) in the single main isolate.
  - **Human Trust Vocabulary:** Customer (`_RiderCard._freshnessText`), Vendor (`riderActivityLabel`), Rider (`RiderTrackingSnapshot.title`), and Admin (`riderActivityLabel`) render `On the way`, `Delivering nearby`, `Waiting`, `Low signal · Xm ago`, and `Off duty`.
- Live Maps Simplification, Google Maps Fallback & Apple-Jelly Map Dock (`069-delivery-ux-maps-whatsapp-compat`, `2027-01-02`, ADR-374):
  - **Unblocked On-Duty Rider Telemetry (`RiderService.ensure_rider_profile` → `TrackingService.evaluate_rider_eligibility` → `TrackingService.ingest_http_ping`):** Any `on_duty` rider inside shift hours streams GPS under `"While using the app"` without requiring `ACCESS_BACKGROUND_LOCATION` or pre-assigned stops; DO ping ingest errors fall back cleanly to D1 `rider_live_status`.
  - **OSM First + 2nd-Measure Google Maps & Doorstep Pinning (`ExternalMapLink`, `JellyMapPill`):** Customer `PinPickerSheet` (`Use Current GPS` + `Google Maps` on empty OSM results), Rider `RouteMapScreen` (`Google Maps`, `Pin Here`, `Call`), Vendor `VendorFleetMapScreen` (`LayeredGlassSurface` rider/next-stop Google fallback), and Admin `FleetMap` (OpenFreeMap → Carto/OSM raster fallback + orange `trail` `LineString` layer + `RiderDetailPanel` Google Maps link).
- Calm Vendor-Only WhatsApp Receipts Queue (`069-delivery-ux-maps-whatsapp-compat`, `2027-01-02`, ADR-373):
  - **Zero-Nag Queue Flow (`VendorRoutesMixin.today_route` → `RouteController.pendingWhatsappReceipts` → `RouteScreen` → `showVendorWhatsappReceiptsSheet`):** Delivered stops (`status='done'`, today, valid customer mobile, `receipt_state='pending'`) silently increment one calm strip on `RouteScreen`; tapping opens `VendorWhatsappReceiptsSheet`, where tapping `Send` optimistically fires `POST /v1/vendor/stops/receipts/mark` (`sent`) and launches Vendor's `WhatsApp` via `wa.me` with Vendor's contact phone, while swipe/`×`/`Clear all` persist `dismissed` state.
  - **Rider Flow Uninterrupted (`delivery_screen.dart`):** Removed automatic post-delivery WhatsApp confirmation modal on Rider completion so confirmations originate strictly from the Vendor's phone.
- Delivery UX, Customer OTP Preference, Live Map Trail, WhatsApp Receipts & Android Compat (`069-delivery-ux-maps-whatsapp-compat`, `2027-01-02`, ADR-372):
  - **Customer OTP Opt-In/Out (`user_app_donor` → `PATCH /v1/auth/me` & `POST /v1/orders` → `DispatchService` / `PodSheet` / `HandoverSheet`):** Profile (`DonorProfileScreen`) and Subscriptions (`SubscriptionScreen`) patch `users.require_delivery_otp`; per-order `BookingSheet` passes `orders.require_otp`. When disabled, `DispatchService` omits OTP minting, `routes_today`/`vendor/routes/today` emit `otp_required: false`, and Rider `PodSheet` / Vendor `HandoverSheet` skip the 4-digit OTP field.
  - **Location Pin & OSM Search (`shodasha_core:OsmGeocoder` → `PinPickerSheet` / `AddressFormSheet` / `AddCustomerSheet` / `POST /v1/{rider/stops,vendor/customers}/{id}/pin`):** Users pick/search pins on OSM Nominatim or auto-geocode on save; riders and vendors tap `"Set Pin"` at the customer doorstep to save exact `lat`/`lng` on the default address; backend `resolve_stop_coords()` & `NULLIF(..., 0.0)` prevent `0.0` Null-Island coordinates.
  - **Live GPS Breadcrumb Trail (`TrackingService` & `TrackingShardDO` → `TrackingScreen` / `RouteMapScreen` / `VendorFleetMapScreen`):** `validate_location_event` tracks up to 120 points (`>= 20m` apart per `session_id`) persisted in DO `trail_json` and broadcast over WS snapshots/deltas; maps draw route `PolylineLayer` overlays using Carto tiles with OSM fallback and `BuiltInMapCachingProvider`.
  - **Reference Route Timeline, History & Delivered Time (`DeliveryScreen` → `RouteTimelineStopRow` / `RouteScreen` → `VendorRouteTimelineRow`):** Vertical track cards show active ETA pill, status nodes (`done` with IST `synced_at` time, pending, failed/cancelled); tapping any row opens `showRiderCustomerHistorySheet` or `showVendorCustomerHistorySheet` (`GET /v1/{rider,vendor}/customers/{id}/history`).
  - **Direct Rider Cancel & WhatsApp Receipts:** `RiderService.cancel_stop()` settles order without `cancel_otp` and emits durable `emit_notification` + `emit_sync_signal` alerts to Vendor and Customer. Post-delivery `WhatsAppReceipt` opens `https://wa.me/91<customer_phone>?text=...` containing jars delivered, cash collected, IST time, and rider/vendor contact phone.
- Launch Readiness Commit 9 — Safe Rollback Pipeline, D1 PITR & Read-Replica Runbook (`068-launch-readiness-fixes`, `2027-01-01`, ADR-371):
  - **Progressive Main Push Deploy (`deploy-workers.yml` → `gradual_deploy.sh`):** Validates expand-only migrations, uploads 0%-traffic Worker versions, runs preview health probes, steps `5→25→50→100%`, and automatically rolls back to the prior `100%` version ID if any gate fails.
  - **Code vs DB Rollback Separation (`pitr-runbook.md`):** Code regressions roll back via `versions deploy <prev>@100`; D1 Time Travel restores apply strictly to data recovery (`read_replication.mode` currently `disabled`, session-ready in `db_d1.py`).
- Launch Readiness Commit 8 — Link Previews & Cookieless Cloudflare Analytics (`068-launch-readiness-fixes`, `2027-01-01`, ADR-370):
  - **SSR Metadata & Analytics Loader (`__root.tsx` → `publicAnalyticsConfigServer` → `analyticsToken`):** Root route renders `1200x630` `/og-image.png`, `/favicon.ico`, and conditionally injects `static.cloudflareinsights.com/beacon.min.js` when `CF_ANALYTICS_TOKEN` is configured via Worker secret/env.
  - **Core Conversion Event (`order_service.py:OrderService.create`):** Logs PII-free `order_created` telemetry alongside DO sync signals.
- Launch Readiness Commit 7 — Accurate Privacy Policies Across All 3 Apps (`068-launch-readiness-fixes`, `2027-01-01`, ADR-369):
  - **Matched Legal Disclosures (`privacy_policy_screen.dart` ×3):** Aligned customer, rider, and vendor privacy notices with actual backend/mobile telemetry, third-party processors (`Cloudflare` global edge/APAC D1, `FCM`, `Carto`/`OSM`, `OSRM`, `SMS`/`WhatsApp`), and DPDP Act 2023 statutory controls while preserving all deletion gates.
- Launch Readiness Commit 6 — COD ₹2,000 Limit & Dues Pickup Notification Flow (`068-launch-readiness-fixes`, `2027-01-01`, ADR-368):
  - **In-Checkout Cash Dues Request (`booking_sheet.dart` → `POST /v1/billing/dues/request`):** When `duesPaise > 200000` (`kCodCapPaise`) gates COD checkout, customers can submit an editable cash pickup amount directly inside `BookingSheet`, view their 4-digit settlement code, and tap `Refresh dues` (`GET /v1/ledger/me`).
  - **Dual Vendor + Rider Alerts & Clear-on-Submit (`dues_collection_service.py`, `vendor/fleet_and_profile.py`, `vendor_app/customers_screen.dart`):** `request_cash_pickup` writes `dues_pickup_requested` rows into `notifications` and fires DO `NOTIFY` signals to the assigned vendor and every active rider, surfaces `pending_dues_pickup` in `GET /v1/vendor/customers` and Vendor `CustomersScreen`, and decrements `ledger.dues` strictly when Rider (`collect_dues_cash`) or Vendor (`Confirm ₹X Cash Received & Clear Dues`) submits collection.
- Launch Readiness Commit 5 — Flutter App Size & Server/Web Load (`068-launch-readiness-fixes`, `2027-01-01`, ADR-367):
  - **Customer Checkout COD-Only Slimming (`apps/user_app_donor`):** Removed `razorpay_flutter` dependency and `_gateway` bindings in `booking_sheet.dart` while keeping server-issued UPI link fallback messaging harmlessly guarded.
  - **Admin Chart & Map Code-Splitting (`apps/admin_app`):** `LiveFleetView`, `OrdersChart`, `PaymentSplit`, `OnTimeTrend`, `PaymentMixTrend`, and `VendorCharts` lazy-load via `React.lazy` + `Suspense`, isolating `maplibre-gl` and `recharts` off initial page loads.
  - **Cached Public Config (`workers/api` → `notifications.py:get_public_app_config`):** HTTP callers receive `Cache-Control`, `CDN-Cache-Control`, and `ETag`/`304` via `cached(..., max_age_s=300)` while direct unit calls preserve dict returns.
- Launch Readiness Commit 4 — Mobile Web Touch Targets & 16px Inputs (`068-launch-readiness-fixes`, `2027-01-01`, ADR-366):
  - **`apps/admin_app` Responsive Mobile Rules (`styles.css`, login/dashboard components):** Below `768px`, form inputs/selects render at `16px` and buttons/triggers/toggles enforce `>= 44px` (`min-h-11` / `2.75rem`) while keeping `src/components/ui/*` intact.
- Launch Readiness Commit 3 — Production Error Alerts (`068-launch-readiness-fixes`, `2027-01-01`, ADR-365):
  - **Unhandled 500/503 & Cron Health Alerts (`core/alerts.py` → `core/errors.py`, `entry_gateway.py`):** `unhandled_handler` schedules `send_ops_alert()` and gateway `scheduled()` triggers `_send_gateway_alert()` on health-transition failures, posting PII-free summaries (env, event, route/worker, trace_id) via `ALERT_RESEND_API_KEY` / `ALERT_WEBHOOK_URL` to `ALERT_TO_EMAIL` (`admin@shodasha.kz.ci`) with a 5-min cooldown.
- Launch Readiness Commit 2 — Safe 404 & Error Pages (`068-launch-readiness-fixes`, `2027-01-01`, ADR-364):
  - **Admin/Vendor Error & 404 Boundaries (`root-error.tsx`, `not-found.tsx`, `vendor/(guard)/route.tsx`):** Errors render generic user-safe copy (no `error.message` or stack trace) with `Try again` and path-aware home navigation (`/vendor` vs `/`).
- Launch Readiness Commit 1 — WS Ticket Fail-Closed & Staff Auth Rate Limits (`068-launch-readiness-fixes`, `2027-01-01`, ADR-363):
  - **WS Ticket Signing (`tracking_service.py` → `_ws_secret`):** In `prod`/`production`/`staging`, missing `WS_TICKET_SECRET` & `API_SECRET` now returns `None` instead of falling back to public `FIREBASE_PROJECT_ID`; `mint_ws_ticket` fails closed (`503 WS_SECRET_UNCONFIGURED`) and `verify_ws_ticket` returns `None` (WS falls back to D1 Bearer session or closes `4401`).
  - **Staff/Demo Login Rate Limiting (`auth.py` → `auth_staff.py` / `auth_service.py`):** `vendor_login`, `admin_login`, `rider_login`, and `demo_login` pass `client_ip(request)` and enforce D1 `rate_counters` + L1 limits on `(phone, ip, device_id)`.
- Launch Resilience, Security, Performance & Admin UI Reflow (`067-resilience-security-perf-ui`, `2026-12-31`, ADR-362):
  - **Flutter Captive-Portal Guard, 404 Terminal State & Idle Scheduling (`shodasha_core`, `user_app_donor`, `vendor_app`, `rider_app`):** `ApiClient` 2xx parsers call `decodeJsonResponseBody` (`shodasha_core` `api_exception.dart`) converting captive-portal HTML/non-JSON into `ApiException(code: 'NETWORK')`. `OrdersController.refreshOrder` sets `detailNotFound` on `404` and stops tracking; `TrackingScreen` shows `"Order no longer available"` + `"Back to Orders"`. `DonorNotificationsScreen` uses lazy `ListView.builder` and `main.dart` defers `precacheImage` to `Priority.idle`.
  - **Backend Deadlines, Field Hardening, RYW & Optimistic Locking (`workers/api`):** `RequestDeadlineMiddleware` (pure ASGI, `factory.py`) enforces `Settings.request_deadline_ms` (`15_000` / `25_000` on writes) returning `504 REQUEST_DEADLINE_EXCEEDED`. Write DTOs enforce `ConfigDict(extra="forbid")`. `trace_middleware` (`deps.py`) fires KV `mark_write_fence` selectively on `/v1/admin/`, `/v1/vendor/customers`, and `/v1/addresses` writes alongside `X-D1-Bookmark`. `OrderRepo` (`update_window`, `cancel_settle`) and `SubScheduleMixin` (`pause`, `resume`, `skip`) support optional `expected_version` (`061_optimistic_version_columns.sql`) raising `409 STALE_CONFLICT`.
  - **Admin Web UI & Speed (`apps/admin_app`):** `styles.css` adds `@container card` queries, `content-visibility: auto` on table rows, and `320px` (400% zoom) reflow wrapping alongside `metric-cards.tsx`, `money-cards.tsx`, `orders.tsx`, `search-dialog.tsx`, and `dashboard/route.tsx` (`scheduleIdleTask` via `src/lib/idle.ts`).
- Bundle A Security & Reverse-Engineering Hardening (`main`, `2026-12-31`, ADR-359):
  - **Worker Docs Isolation (`factory.py`, `entry*.py`):** `create_app(..., expose_docs=False)` passed by all 6 Worker entrypoints (`entry`, `entry_admin`, `entry_ops`, `entry_track`, `entry_rider`, `entry_vendor`) and `APP_ENV=prod` default so `/docs`, `/redoc`, and `/openapi.json` return `404` in production.
  - **Edge Bare `/.git` Block (`entry_gateway.py`):** `_waf_target_blocked` rejects bare `/.git` and `/.env` paths (`403 WAF_BLOCKED`).
  - **Client Reverse-Engineering Friction (`admin_app/vite.config.ts`, `.github/workflows/release.yml`):** `admin_app` disables `devtools(injectSource: true)` in non-development builds with `sourcemap: false`, and release APKs build with `--obfuscate --split-debug-info=build/symbols/<app>`.
- Android 16 KB Page-Size Gate (`070-android-16kb-page-size`, `2027-01-02`, ADR-376):
  - **Release flow:** `release.yml` matrix build (`flutter build apk --release --split-per-abi …`) → APK size gate → **16 KB gate**: `python3 scripts/check_android_16kb.py <matrix.dir>/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk` (fail-closed; armeabi-v7a split is 32-bit/exempt and not passed). Checker (`scripts/check_android_16kb.py`, stdlib-only) reads each `arm64-v8a`/`x86_64` `.so` from the APK/AAB (`zipfile` + bounds-checked `struct` ELF parsing): PT_LOAD `p_align ≥ 0x4000`, GNU_RELRO absent/aligned/fills-LOAD-tail, stored-lib ZIP data offset %16384 == 0 → exit 1 listing violations. Local repro: `python scripts/check_android_16kb.py apps/vendor_app/build/app/outputs/flutter-apk/app-arm64-v8a-release.apk`. Dependency invariant behind it: all 3 apps pin `shared_preferences ^2.5.6` → `shared_preferences_android ≥2.5.1` (DataStore 1.2.1); pre-fix vendor (2.4.28 → DataStore 1.1.7) is the regression case the gate catches.
- Rider In-App Map Navigation — Research/Spec Only, No Code Yet (`066-rider-inapp-map-navigation`, `2026-12-31`, ADR-358):
  - **Current flow (verified):** Rider stop card `Navigate` (`apps/rider_app/lib/features/delivery/delivery_screen.dart:524-530`) → `_navigateToLocation` (`:86-105`) → external `google.com/maps/search` launch. Rider has no `flutter_map`; vendor fleet map (`fleet_map_sheet.dart:328`) and customer tracking (`tracking_cards.dart:1231`) are the in-app OSM references. Live GPS runs in the foreground-task isolate (`tracking_service.dart:29-31`) → WebSocket → `TrackingShardDO` → coalesced `alarm()` D1 flush ≥30s (`tracking_shard.py:641`).
  - **Proposed flow (pending owner approval, `Feature_docs/rider-inapp-map-navigation/03-solution-spec.md`):** `features/route_map/` screen (numbered beats, OSRM road line, next-stop card → existing PodSheet) + debounced reroute; vendor/admin draw the same sequenced geometry from the rider route response; tracking shed states per `05-live-tracking-load-and-circuit-breaker.md`. No function/route changes exist yet.
  - **Role visibility (ADR-359, `07-role-based-visibility-rbac.md`):** Rider→own route stops only; Vendor WS/HTTP derive `vendor_id` from ticket/session server-side (`ws_edge.py:132`, `tracking.py:253-266`) → own fleet only; Admin→all (role-gated, `tracking.py:310-334`); Customer→owner-scoped single JOIN (`tracking_repo.py:408`), own rider puck + own destination + anonymized `stops_ahead` count (`order_service.py:452-478`), never other stops or route beyond own stop. Hardening G1–G4 specified, not yet implemented.
  - **Implemented flow (ADR-360):** DeliveryScreen Navigate → `RouteMapScreen` (`apps/rider_app/lib/features/route_map/`) → `ApiClient.getRoutePlan` → `POST /v1/rider/tracking/route-plan` (`TrackingService.route_plan`: ownership JOIN → OSRM trip/route or straight-line fallback → optional seq persist) → polyline + numbered beads + off-route reroute (nearest-vertex >60m ×2, single-flight); Mark delivered reuses existing PodSheet. Vendor: `VendorFleetMapScreen(routeStops:)` → `VendorTrackingController.fetchRoutePlan` → `POST /v1/vendor/tracking/route-plan` (fleet-checked) → selected-rider line/stops/progress strip. RBAC G1–G4 enforced in ingest/fan-out/DO/customer serializer; permissions foreground-first in `rider_shell.dart` + primer copy.
  - **Audit-round-2 fixes (ADR-361):** `_openPodSheet` returns outcome string (Completer-wired to PodSheet callbacks) consumed by `RouteMapScreen._deliver`; rider puck bearing from successive GPS fixes; route-plan cache origin 4dp + snapshot-coalesced coords + persist-failure tolerance; vendor `_maybeFetchRoutePlan` keyed by rider+pending set with done-offset progress text.
- _Merge note (2026-12-31): ADR-358 was claimed independently on main (donor onboarding) and on 066 (rider route map); both entries kept verbatim per owner reference, renumbering deferred to a docs pass._
- First-Launch Onboarding, Full-Bleed Hero, Deep-Ocean Dark Mode & Jelly Motion (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-358):
  - **Cold-Start Routing & Predictive Back (`auth_gate.dart` → `onboarding_screen.dart` → `login_screen.dart` → `donor_shell.dart`):** `AuthGate._boot()` checks `SharedPreferences` (`shodasha_onboarding_seen_v1`). Unauthenticated first-time installs enter `OnboardingScreen` (3 swipeable steps with `Skip`, `Next`, Step 3 fork `Explore App First (Guest)` / `Sign In / Create Account`, and `PopScope` stepping `Step 3 → 2 → 1`). Returning guests boot directly into `DonorShell`; `DonorLoginScreen` `PopScope` steps `SignIn/Create/InviteOtp → Welcome → Guest Home` without any hero-overlaid back button.
  - **Full-Top Hero & Unboxed Logo (`login_screen.dart`, `top_bar.dart`):** `DonorLoginScreen._buildHeroBanner` and `OnboardingScreen` render `assets/delivery_hero.webp` edge-to-edge (`BoxFit.cover`, `45%` height, multi-stop bottom fade into `bgOf(context)`). `DonorTopBar` renders `assets/logo.png` natively (`34dp`, `inkOf(context)` tint, zero square box).
  - **Luminous Deep-Ocean Surfaces & Jelly Motion (`shodasha_theme.dart`, `ambient_water_hero.dart`, `liquid_glass.dart`, `button_motion_parts.dart`, `app_button.dart`, `app_gradient_button.dart`):** `AmbientWaterCanvas` renders `#0C4A7E → #081629` in Dark mode; `LayeredGlassSurface` & `LiquidGlassCard` enforce single-elevation surfaces (no outer shadow bleeding through translucent borders); `AppButton` & `AppGradientButton` share `JellyPressMotion` (`Listener` + `rubberBandDisplacement` + `SpringSimulation` + `28dp` drag-out cancel).
- Full Dark Mode Contrast Hardening Across All Screens & Modals (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-357):
  - **Semantic Theme Helpers (`packages/shodasha_ui` → `shodasha_theme.dart`, `dew_flow.dart`):** Added `skeletonOf`, `softBlueTintOf`, `successTintOf`, `successInkOf`, `warningTintOf`, `warningInkOf`, `dangerTintOf`, `dangerInkOf`, dark `ThemeData` defaults (`iconTheme`, `textTheme`, `bottomSheetTheme`, `dialogTheme`, `popupMenuTheme`, `listTileTheme`), and theme-adaptive `DewFlow`.
  - **Full App Surface Coverage (`user_app_donor`, `rider_app`, `vendor_app`):** Updated every root `ErrorWidget.builder`, auth/welcome screen (`vendor_code_screen`, `login_screen`, `auth_gate`), primary tab (`route_screen`, `delivery_screen`, `shift_screen`, `rider_customers_screen`, `rider_money_screen`, `subscription_screen`, `address_screen`, `donor_wallet_screen`, `earnings_screen`, `customers_screen`), modal sheet (`pod_sheet`, `handover_sheet`, `booking_sheet`, `plan_builder_sheet`, `address_form_sheet`, `add_customer_sheet`, `assign_rider_sheet`, `incoming_order_sheet`, `rating_sheet`), chart (`_BarPainter`, `wallet_spend_chart`), and map overlay (`fleet_map_sheet`, `tracking_cards`, `rider_live_card` via `freshnessColorOf`) to resolve colors dynamically via `*Of(context)` while keeping `Colors.white` text strictly on saturated CTAs.
- Restored Previous Gradient Backdrop (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-356):
  - **Gradient-Only `AmbientWaterCanvas` / `SkyWaterBackdrop` (`ambient_water_hero.dart`, `packages/shodasha_ui/pubspec.yaml`):** Restored `pubspec.yaml` via `git checkout 97621a5` and deleted `assets/water_hero_bg.jpg`; `AmbientWaterCanvas` now renders the original `kSkyWaterHeaderGradient` light ramp (`skyLight`, `skyWash`, `blueTint`, `bg`) and dark ocean gradient counterpart with zero background raster photo.
- Unified 4/8/12/16 Modular Spacing, 16dp Page Rails & Compact Form Density (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-355):
  - **Restored `4dp` / `12dp` Steps & Crisp Radii (`packages/shodasha_ui/lib/src/theme/shodasha_theme.dart`):** `AppSpacing` restored to `xs: 4, sm: 8, md: 12, lg: 16, xl: 24, xxl: 32`; `AppGrid` adds `mid: 12`, `page: 16`, `rInner: 12`, `rCard: 16`, `rSheet: 24`; `ShodashaTheme` radii aligned to `12 / 16 / 20 / 24`; `ShodashaType` calibrated to `hero: 32sp, title: 17sp, body/bodyBold: 14sp, micro: 12sp` (`1.0x` normal density, unclamped OS `textScaler >= 0.85`).
  - **Consistent `16dp` Page Rails (`liquid_glass.dart`, `section_header.dart`, `customer_home_screen.dart`, `top_bar.dart`, `home_delivery_cards.dart`, `my_orders_screen.dart`, `subscription_screen.dart`, `donor_wallet_screen.dart`, `donor_profile_screen.dart`, `delivery_screen.dart`, `route_screen.dart`):** Eliminated mixed `14/16/20/24dp` sibling margins so headers, banners, cards, and lists align to a single `16dp` vertical rail (`AppGrid.page`).
  - **Compact Form Hero (`login_screen.dart`):** Form-mode hero compacts cleanly to `92dp` (`204dp` Welcome) with `16dp` horizontal margins and `12dp` field spacing so Create Account / Sign In fit comfortably on `360×640dp` viewports at `1.0x` and scroll cleanly at `2.0x+`.
- Guest-First Real App Entry, Unslopped Cinematic Auth & Baseline Font Restoration (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-354):
  - **Guest-First `AuthGate` & `DonorShell` (`auth_gate.dart`, `donor_shell.dart`):** Deleted deprecated `guest_home_screen.dart`; cold-start unauthenticated boots enter `DonorShell` directly as Guest (`Guest Mode`) with `AuthGate.requestLogin(context, initialMode, promptContext)` and auth listener hydration on sign-in.
  - **Endowment-First Guest Capabilities Across All 5 Tabs (`customer_home_screen.dart`, `booking_sheet.dart`, `subscription_screen.dart`, `plan_builder_sheet.dart`, `my_orders_screen.dart`, `donor_wallet_screen.dart`, `donor_profile_screen.dart`):** Guests browse live catalog rates, preview/customize one-time jar quantities & recurring delivery plans (`PlanBuilderSheet` persisted under `customer.plan_preview` in `FormDraftStore`), inspect live order tracking & ₹0 deposit wallet explanations, toggle Dark Mode / Language, and see a dedicated **Guest user** Profile card; Sign In is deferred strictly to order confirmation, plan activation, or saving delivery addresses.
  - **Unslopped & Cinematic `DonorLoginScreen` (`login_screen.dart`):** Kept hero-image-top → value rows → bottom CTA flow while removing pastel gradient washes and colored button glow in favor of neutral dark-aware surfaces (`ShodashaTheme.*Of`), smooth hero collapse (`340ms`), and shared-axis slide-fade form transition (`Cubic(0.23, 1.0, 0.32, 1.0)`).
  - **1.0x Baseline Typography Restored (`shodasha_theme.dart` → `ShodashaType`):** Set baseline `hero` `36sp`, `title` `17.5sp`, `body`/`bodyBold` `14sp`, `micro` `12sp` while keeping `textScaler` unclamped (`minScaleFactor: 0.85`) for OS large-text accessibility.
- Offline Resilience, Max Accessibility Text Scaling, Form Draft Persistence, Double-Tap Locking & Animated Dark Mode (`feat/ui-crystal-glass-elevation`, `2026-12-31`, ADR-353):
  - **Shared Draft Storage (`packages/shodasha_core` → `FormDraftStore`, `DraftDebouncer`):** `FormDraftStore` persists in-progress form maps under `'shodasha_draft_v1:<formId>'` in `SharedPreferences`, strips credential keys (`password`, `passwd`, `otp`, `secret`, `token`, `code`, `_code`, `pin`), and clears on submit across `apps/user_app_donor` (`LoginScreen` `'customer.auth'`, `AddressFormSheet` `'customer.address.new'`, `SupportScreen` `'customer.support'`), `apps/rider_app` (`PodSheet` `'rider.pod.<id>'`, `ShiftScreen` `'rider.cash_decl'`), and `apps/vendor_app` (`AddCustomerSheet` `'vendor.add_customer'`, `SupportScreen` `'vendor.support'`).
  - **Double-Tap Locks, Adaptive Dark Theme & Large Text Primitives (`packages/shodasha_ui`):** `AppButton` (`onPressedAsync`) and `AppGradientButton` (`onTapAsync`) guard re-entrant double taps synchronously with an internal `_asyncBusy` lock and display a busy spinner until async completion, removing `maxLines: 1` clipping and using `ConstrainedBox(minHeight: ...)`. `ShodashaTheme` defines dark tokens (`bgDark`, `surfaceDark`, `inkDark`, `borderDark`, `blueAccentDark`, etc.), `*Of(context)` brightness helpers, `buildShodashaDarkTheme()`, and `ShodashaThemeController` (`ThemeMode.system` default + persisted `Auto / Light / Dark` override). `ShodashaThemeTransitionScope` animates switches with an interruptible radial luminance wave + `AnimatedTheme` (`Cubic(0.23, 1, 0.32, 1)`), while `AppSheet` (bounded scrollable footer) and `LiquidGlassNavBar` (`72dp` at large scale) preserve button visibility at max OS text scale.
  - **Per-App Unclamped TextScale, Offline Retain+Retry & Dark Settings (`main.dart` ×3, `DeliveryScreen`/`RiderShell`, `RouteScreen`/`RouteController`, Profile screens):** Removed `1.35x` upper text scale clamps in all 3 `main.dart` files (`clamp(minScaleFactor: 0.85)`); Rider (`RiderShell` + `DeliveryScreen` `_RiderOfflineBanner`) and Vendor (`RouteController.staleOffline` + `RouteScreen` `_OfflineStaleBanner`) retain already-loaded stops with inline `Retry` (`onPressedAsync`); `ShodashaThemeSelector` added to Customer Profile, Rider Shift, and Vendor Profile screens.
- Sleek Crystal-Glass UI Elevation (`feat/ui-crystal-glass-elevation`, `2026-12-30`, ADR-352):
  - **Shared UI Tokens & Hero Primitives (`packages/shodasha_ui`):** Screens layer edge-to-edge `AmbientWaterCanvas` (`DecorationImage` `assets/water_hero_bg.jpg` + radial refraction caustics) behind translucent `LayeredGlassSurface` (`BackdropFilter` frost + `ambientGlassShadow`), placing `HeroMetricBlock` (`ShodashaType.hero` 44sp tabular primary figure first) and `ShodashaType.{title,body,bodyBold,micro}` typography on strict 8-point `AppGrid` spacing (`LiquidGlassPageHeader`, `SectionHeader`, `LiquidGlassCard`).
  - **Customer, Rider & Vendor Screen Integration (`user_app_donor`, `rider_app`, `vendor_app`):** Customer Home (`₹30` container rate hero + `LayeredGlassSurface` quick reorder/active delivery + `224dp` Live Lens tracking card + Wallet dues glass card), Rider Delivery (`$pending stops left` hero + compact trailing glass progress bar above Stop #1 CTA + Shift status typography), and Vendor Route (`$remainingStops stops left` glass summary card + frosted fleet/new-orders/extra-requests strips).
- Security Pentest — ZAP + MobSF + SafeLine→Cloudflare WAF (`065-security-pentest-zap-mobsf-safeline`, `2026-12-30/31`, ADR-353/354 — implemented locally, **not deployed**; report `security-audit/zap-mobsf-safeline/REPORT.md`):
  - **Scan flows executed:** ZAP 2.17.1 native daemon (loopback `:18080`, per-run API key in scratch env) → contexts `prod-gateway`/`prod-admin` seeded with GET paths from **locally generated** OpenAPI (224 paths) → spider + passive (gateway 109 alerts/2 unique, admin 101/7 unique) → throttled unauthenticated active scan of gateway (100%, 0 Medium+, exclusions for payouts/refunds/config/access-codes/temp-password/reviews). MobSF server blocked (host Docker containerd corrupt; `mobsfscan` source-only) → aapt2/strings manual audit of 3 fresh arm64 APKs. SafeLine: docs-only catalogue → translated to gateway rules + ready CF zone ruleset (account has 0 zones, so zone WAF cannot attach to `workers.dev`).
  - **Fix flows (in branch):** `factory.py` security-headers middleware outermost (CORS preflight covered) + `_secure()` HSTS in `api/middleware.py` + `_SECURITY_HEADERS` on all gateway responses (`entry_gateway.py` `_with_gateway_headers` + generated 413/429/503/health); admin security headers via Nitro `routeRules` (`vite.config.ts`) + `public/_headers`; gateway WAF `_request_waf_blocked` (double-decode → pattern/UA/path checks → cloned-body scan 16 KB → `403 WAF_BLOCKED`) inserted after edge rate-limit, before routing; `release.yml` defines → gateway primaries for all 3 apps + `rzp_test` define dropped. Tests: `test_security_headers.py`, `test_gateway_waf.py` (31 targeted green); admin `tsc`+build green.
  - **Pending:** owner merge → gradual deploy → prod re-verification (headers present, WAF probe 403, ZAP baseline clean); authenticated-context ZAP scan + true MobSF server report = needs-validation (creds/Docker repair).
  - **Round 2 bypass hunt (ADR-355, main-thread after subagent free-limit failures):** `body_cap_middleware` now streams with early reject (never buffers >1 MB; sets Starlette `_body` cache for downstream) instead of `len(await request.body())` unbounded buffering; `/v1/quotes` added to `_THROTTLED_PATHS`; `OrderIn.items`/`QuoteIn.items` capped `max_length=20`; admin orders CSV escaper neutralizes leading `=+-@\t\r`. Verified clean by source trace: per-handler write-gate scan (0 ungated), `_same_origin` deny-on-absent-Origin cookie gate, `has_write_fence` on session-cache hits, D1 `rate_counters` auth buckets (incl. assisted-reset 5/hr/phone), disjoint `factory.py` surface mounts, rider `sync_batch` vendor/rider ownership SQL, `issue_temp_password` assigned-vendor check, admin `next=` same-site guard, parameterized SQL + `le=`-capped limits + bounded money schemas app-wide. Residuals: per-isolate limiter/ticket state (DO counter proposed), direct `workers.dev` surface reachability bypassing gateway-only layers, admin LIKE wildcards (Low).
- OSM & Live Rider Tracking Production Fixes (`fix/osm-rider-live-tracking-audit`, `2026-12-30`, ADR-351):
  - **Rider Background Isolate (`tracking_service.dart` → `tracking_engine.dart` → `location_buffer.dart`):** On Android, `RiderTrackingController` persists tracking config (`rider_tracking_cfg_v1`) and starts `FlutterForegroundTask` (`autoRunOnBoot: true`, `15s` repeat event). `_RiderForegroundTaskHandler` owns `Geolocator` (`moving_interval_s`/`distance_filter_m`), `Battery`, `Connectivity`, `ApiClient` (cross-isolate `FlutterSecureStorage` guard), `LocationPingBuffer`, and `RiderTrackingEngine` (`25s` WS ping / `10s` pong timeout + ACK-confirmed send + HTTPS `/v1/rider/tracking/ping` fallback), pushing status-only snapshots back to the UI isolate.
  - **Multi-Stop DO & D1 Persistence (`ws_edge.py` → `tracking_shard.py` → `tracking_service.py` → `tracking_repo.py`):** `get_rider_context` loads up to 50 pending stop `order_id`s (`active_order_ids`). `ws_edge.py` passes `active_order_ids` for rider sockets and `rider_id` + freshness bounds for customer `/orders/{id}/tracking/ws` sockets. `TrackingShardDO` computes real `order_snapshot` freshness, fans out `order_location`/`rider_stopped` across every `order:{oid}`, persists `session_id` (`059_tracking_session_id.sql`) so session resets overwrite stale `last_seq`, and `mark_live_status_state` / `RiderService._notify_tracking_ended` preserve last real `(lat, lng)` instead of wiping to `(0.0, 0.0)`.
  - **Vendor, Customer & Admin Maps (`fleet_map_sheet.dart`, `tracking_cards.dart`, `orders_controller.dart`, `fleet-map.tsx`, `use-live-fleet.ts`):** Flutter maps use cached Carto Voyager raster tiles (`BuiltInMapCachingProvider` + accurate `userAgentPackageName`). `VendorTrackingController._applyLocationDelta` checks `session_id` before comparing `seq`, runs 25s WS heartbeats, and `VendorFleetMapScreen` animates marker coords/headings + accuracy halos. Customer `OrdersController` fetches initial/fallback REST tracking (`destination_lat`, `destination_lng`, `map_raster_tile_url`), sends 25s WS pings, and renders persistent `_LiveRiderMapCard` (animated bike + heading + home pin + dashed polyline). Admin `FleetMap` auto-fits once on initial located riders, adds `rider-headings`, and `useLiveFleet` runs 25s/10s WS ping/pong watchdogs.
- User App Resume Offline Fix, Jar Hold/Settle Parity & Rider Standalone Empty Jar Collection (`fix/offline-resume-jar-hold-rider-empties`, `2026-12-30`, ADR-350):
  - **User App Lifecycle & Transport (`api_client.dart`, `donor_shell.dart`):** `DonorShell.didChangeAppLifecycleState` sets `api.setAppBackground(true)` on `paused`/`hidden`, clears it on `resumed`, debounces foreground refreshes by `350ms` (`_resumeTimer`), and auto-refreshes rates on `offline -> online` when `booking.ratesOffline` is set. `_sendWithRetry` marks transport offline only after retries exhaust while foregrounded, and `_cachedMapGet` retries `forceFresh` (`catalogFresh`) up to 3 times.
  - **Jar Return, Settle & COD Unlock (`booking_{controller,sheet}.dart`, `subscription_{controller,screen,sheets}.dart`, `donor_wallet_screen.dart`):** `isCodAllowed()` drops the stale `heldJars > 3` client block; `BookingSheet` renders `Empty jars to return` (`0..heldJars` via `setReturnedEmpties`) whenever `heldJars > 0`. `_CancelSheet` passes `settle_lost_jars` when `heldJars > 0` (`POST /v1/subscriptions/{id}/cancel`), and `DonorWalletScreen` exposes `Settle jar balance` (`POST /v1/account/settle-lost-jars`) whenever `heldJars > 0`.
  - **Rider Standalone Empty Jar Collection (`rider.py`, `rider_service.py`, `rider_app/api_client.dart`, `rider_customers_screen.dart`):** On-duty riders tap `Collect Empties ($held)` on `RiderCustomersScreen` → `POST /v1/rider/customers/{id}/collect-empties` (`RiderService.collect_empties`: vendor-ownership + active-account check, `1..cur_held` validation, idempotency key, `LedgerRepo.apply_event(d_held=-empties_collected)`, optional `apply_stop_cap_and_damage_charges`, `audit_log`, and `emit_sync_signal(scope="wallet")`).
- WS-I2a Fail-Open Version Gate & Mobile Feed/Config Clients (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-338 — Task 9b-a):
  - **Shared core (`packages/shodasha_core/lib/src/config/app_config_gate.dart`):** parses `X.Y.Z[+build]`, returns `VersionGateStatus.{ok, softUpdate, hardUpdate}` with strict fail-open semantics on missing/malformed strings, and maps `GET /v1/app-config` responses into `AppConfigSnapshot`.
  - **Mobile API clients (`user_app_donor`, `vendor_app`, `rider_app`):** added `fetchAppConfig()` (`authed: false`, `notifyUnauthorized: false`), `fetchNotifications()`, and `markNotificationsRead()`.
- WS-J2 Vendor Web Unified POD & Admin Riders/Subscriptions Views (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-337 — Task 10b):
  - **Vendor Web (`stop-actions.tsx`):** POD-first handover sends explicit `fulls_given`, `empties_count`, `damaged_empties`, `caps_missing` (`<= empties - damaged`), `cash` (`cashRs * 100`), `seal_ok`, and `idempotency_key`; removes hardcoded `cash: 0` and duplicate `podEmpties` stepper.
  - **Admin Finance (`finance/index.tsx`):** renders **Riders** (`GET /v1/admin/riders`) and **Subscriptions** (`GET /v1/admin/subscriptions?status=all`) tables above `<Dunning />` without `routeTree.gen.ts` churn.
- WS-J1 Admin Web Parity — Riders/Subscriptions/Damage Reads & Finance Copy (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-336 — Task 10a):
  - **Admin reads (`api/v1/admin/finance.py`):** single-JOIN `GET /v1/admin/riders` (with `duty_status`, pay config, vendor name, `active_stops`), `GET /v1/admin/subscriptions` (with status filter, customer/vendor names), and `GET /v1/admin/damage-charges` (sum + recent orders with `damage_charge_paise > 0`).
  - **Admin Finance UI (`money-cards.tsx`, `finance/index.tsx`):** updated Deposit liability hint to damage-only copy and added **Damage charges** summary card.
- WS-I1 Durable Notifications Feed & Public `/v1/app-config` Allowlist (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-335 — Task 9a):
  - **Notifications (`services/notifications.py`, `api/v1/notifications.py`, `057` local only):** `record_notification` inserts inside caller txns (zero nested commits); `emit_notification` runs best-effort post-commit. `GET /v1/notifications` and `POST /v1/notifications/read` filter strictly by `user_id = actor_id`. Wired `referral_credited` (`award_referral_credit_locked`) and `leave_approved` (`review_vendor_leave`).
  - **Public config (`GET /v1/app-config?app=`, `_THROTTLED_PATHS`):** strict allowlist returning support phone/WhatsApp/hours, soft/hard version floors, and display money rates (`deposit`/`cap`/`damage`). Raw `config` table never exposed.
- WS-H3b/c Hindi Toggle (`REQ-A18`) & Pin Picker (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-334):
  - **Locale (`DonorLocaleController`, `dtr`):** mirrors `VendorLocaleController` (`donor_language` pref), toggled from `DonorProfileScreen`, keeping Latin digits (0–9) mandatory.
  - **Pin picker (`showPinPickerSheet` → `AddressFormSheet` → `AddressController`):** `flutter_map` + `latlong2` + `geolocator` tap-to-pin / GPS; removed hardcoded Bhopal `23.2599 / 77.4126` defaults (`0, 0` when unset).
- WS-H3a Guest Browse Shell & Login Wall (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-333 — Task 8c1):
  - **Unauthenticated flow (`AuthGate` → `GuestHomeScreen`):** cold boot without session and manual logout render `GuestHomeScreen` without mounting `DonorShell` (zero 401 bounce). Inline pincode check calls public `GET /v1/catalog?pincode=` (`authed: false`, `notifyUnauthorized: false`). Tapping `Sign in` / `Order` / `Plans` opens `DonorLoginScreen`; forced session expiry opens `DonorLoginScreen` directly with its notice.
- WS-H2 Custody-Bounded Extra Empties (`REQ-A11`) & 1-Tap Reorder (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-332 — Task 8b):
  - **Quotes & Order bounds (`schemas/{catalog,orders}.py`, `quotes.py`, `order_service.py`):** dropped `e <= n` caps while keeping authoritative `e <= held_jars` server check; `POST /v1/quotes` returns `held_jars` + `extra_max = max(0, held_jars - min(n, held_jars))` for authed callers and forces `e=0, held_jars=0, extra_max=0` for anonymous callers.
  - **BookingSheet & Controller:** preserves existing `setEmpties`/`_clampEmpties` logic; maps `held_jars`/`extra_max` from quote response and renders `_extraEmptiesCard` only when `extraEmptiesMax > 0` (`declaredExtraEmpties` updates `emptiesQty` + re-quotes via existing debounce). `_QuickReorderCard` reuses `DonorShell._orderProduct` → `BookingSheet` (server-quote-then-confirm).
- WS-H1 Assisted Password Reset (`REQ-A16`) & Data Export (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-331 — Task 8a):
  - **Public forgot-password (`POST /v1/auth/assisted-reset-request` → `AuthService.request_assisted_reset`):** auth rate-limit bucket, inserts `assisted_reset_requests` (`056`, local only) and returns uniform generic `200` (zero enumeration).
  - **Vendor & Admin temp-password reset (`POST /v1/vendor/customers/{id}/temp-password`, `POST /v1/admin/users/{id}/temp-password`, `GET /v1/admin/assisted-reset-requests`):** allowed for ALL customers assigned to vendor (incl. app customers) and Admin; generates 8-char CSPRNG temp password, stores PBKDF2 hash + `must_change_password=1` + 24h expiry, marks pending requests completed, revokes all sessions, audits, returns password once.
  - **Login & forced change (`user_login`, `find_for_login_by_phone`, `session_repo`, `auth_deps`, `POST /v1/auth/change-password`):** expired temp passwords rejected `401`; active temp sessions carry `must_change_password=true`, block normal writes `403`, and clear via `change_own_password`. `DonorLoginScreen` adds `Forgot password?` sheet; `AuthGate` routes to `_ForcedPasswordChangeScreen`; `vendor_app` `_CustomerDetailSheet` & `admin_app` `user-detail.tsx` expose `Reset password`.
  - **Data export (`GET /v1/account/export`):** own-rows JSON export (`profile`, `addresses`, `orders`, `subscriptions`, `ledger`, `cash_declarations`) with no secrets or cross-user rows.
- WS-G Vendor Ops — Bulk Assign, Customer Edit, Duty Caps & Live Customer Sync (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-330 — Task 7):
  - **Bulk assign (`POST /v1/vendor/stops/bulk-assign-rider` → `VendorFleetMixin.bulk_assign_rider_to_stops`):** deduplicates `stop_ids` (`1..200`), checks rider ownership (`role='rider'`, `assigned_vendor_id`, not suspended) and batched stop ownership (`vendor_id`, `status='pending'`), updates `stops.rider_id` in one `WRITE_LOCK` txn, and fires `emit_sync_signal(scope="route")`. `RouteScreen` Pending tab surfaces **Assign N unassigned stops** → `AssignRiderSheet` (now displaying `active_stops` load count).
  - **Customer edit & live sync (`PATCH /v1/vendor/customers/{id}` → `VendorFleetMixin.edit_customer`, `addresses.py`, `auth_service.py:update_profile`):** resolves household head; edits `name` + latest `addresses` (`formatted`/`pincode`) for all assigned customers; allows `phone` edit only when `created_via == 'vendor'` (else `ConflictError` `CUSTOMER_MANAGED_BY_ADMIN`; phone uniqueness guarded across `users.phone` + `HouseholdRepo.has_live_slot_for_phone` `409`); writes `audit_log` (`vendor.customer_edit`). `today_customers()` batch-loads latest `customer_address`/`customer_pincode` (no N+1). Customer-side edits (`POST/PATCH /v1/addresses`, `auth_service.update_profile`) emit best-effort `emit_sync_signal(vendor_id=..., scope="customers")` (column-guarded via `user_columns()`).
  - **Duty caps (`profile_get` → `DutyController`):** `profile_get()` returns `max_stops_per_shift` and `max_jars_per_shift` (elevating legacy `60 → 250` matching `dispatch_service.py`); `DutyController` replaces hardcoded `25/60`. Deleted orphan `apps/vendor_app/lib/features/inventory/inventory_screen.dart`.
- Live GPS Production — P0+P1 implemented & verified locally (`Feature_docs/live-gps-production/spec.md`, `2026-12-26`, ADR-342–345, branch `064-live-gps-production`, worktree `Water-gps-064`; deploy + migration 055 apply pending owner): rider bg-isolate GPS (`_RiderForegroundTaskHandler` → `sendDataToMain` → main-isolate throttle/transmit, main-stream fallback) with per-session seq + canonical/null-safe payload → WS direct to `water-track` (`ws_edge` ticket, admin `burn=False`) → `TrackingShardDO` (SQLite hot state, snapshot-on-attach, slow-viewer close after 5 fails, config `flush_s` alarm ≤30s→D1 `rider_live_status`) → admin MapLibre / vendor flutter_map (both parse nested `rider_location`; vendor poll 20s always) / customer order tag (coords while dispatched) → donor mini-map pin. Lifecycle: event-primary (prompt on new stops, locked-on server 409 `GPS_LOCKED_ACTIVE_ROUTE` while on-duty+pending, auto-close route_complete, duty-off emergency exit), IST guardrail widened 05:00–22:00 (migration 055), freshness stale 120s/offline 300s, snapshot `tracking_reason` surfaced vendor/admin, `is_mock` badged. Standby: `water-track-2` config + gateway `WATER_TRACK_STANDBY` bindings.
- Live GPS Production — gap analysis only, no code yet (`Feature_docs/live-gps-production/spec.md`, `2026-12-26`, ADR-342, branch `064-live-gps-production`): current prod path rider `Geolocator` (main isolate) → WS direct to `water-track` via `ws_edge.py` ticket → `TrackingShardDO` (`rider_location` broadcast + DO SQLite + alarm D1 flush) → admin MapLibre (parses nested shape) / vendor flutter_map (expects flat `location` — mismatch, frozen) / customer order tag (freshness only, no coords). Proven breaks: backend `LocationPingIn` rejects null heading/speed and `http_fallback`/`reconnected` connectivity (stationary + HTTP-fallback pings all dropped; rider ignores WS error frames), `TRACK_WS_ORIGIN` absent in rider/vendor/track/ops/gateway configs, admin ticket burned on shard fan-out, foreground-task handler empty. Target: tolerant schema + golden Dart-payload contract tests (P0), background-isolate GPS + freshness 120s/300s (P1), sampled history/OSRM ETA/geofence-lite (P2, owner-gated). Senior-scale review (ADR-343, spec §8): keep DO Hibernation/snapshot+delta/seq-skew-jump validation/buffer-prune/capped-reconnect; root false assumption = per-isolate module state (`_used_tickets`, `_LOCAL_SHARD_HUB`, `_http_hits`) treated as shared truth — correct home for shared state is DO storage/D1/KV, isolate memory cache-only; 2 global shards → per-vendor DO atom at >20 msg/s/shard trigger; DO hot state is the GPS cache tier (D1 durable snapshot, KV config only). Fan-out/lifecycle design (ADR-344, spec §9): rider device sole writer → DO atom → tagged read-only subscribers (vendor/admin/order), shedding order ingest > coalesced deltas > snapshot polls; lifecycle IDLE→GPS_PROMPTED (new pending stops)→TRACKING_LOCKED (manual off refused client + server 409 while pending>0)→auto-close route_complete (server-verified pending==0, last-seen closed state)→re-prompt same day; failures F1 seq-reset (per-session seq), F3 track SPOF (no standby), F6 DO snapshot-on-attach missing.
- Admin Vendor Create — investigated 2026-12-26 (ADR-325): browser `AddVendorDialog.handleSubmit` → `adminPostServer({path:"/v1/admin/vendors", body:{name, phone(10-digit), zone_id, kyc_note, max_stops, max_jars, vendor_buy_paise, customer_sell_paise, auto_verify:true}})` (`apps/admin_app/.../add-vendor-dialog.tsx`) → BFF `fetchEnvelopeWithRefresh` → `WATER_API` binding → `water-admin` `vendor_create` (`workers/api/.../admin/vendors.py`): `default_vendor_pricing` + `validate_vendor_pricing` (2000–10000, buy≤sell) → phone-duplicate `409` / zone `404` checks → insert `users` (`role=vendor` iff `auto_verify`) + `vendor_profile` (buy/sell cols probed) + `vendor_zones` → `VendorAccessRepo.issue` + `AccessCodeRepo.issue` (each self-commits; `WRITE_LOCK` is a no-op on Workers) → audits → `201 {id, code, expires_at}`. Dialog pre-validates phone `^[6-9]\d{9}$`, zone selected, pricing `2000–10000` from `/v1/admin/config` defaults before submit. **2026-12-26 live repro: direct prod POST = `201`, direct GETs = `200`, SSR via binding = `200` — failure is browser-side of the handler (validation or serverFn POST delivery), exact toast pending.**
- Safe Deployment — Phase A + B3/B5 implemented & deployed (`Feature_docs/safe-deployment/{spec,plan}.md`, `2026-12-26`, ADR-328/329, branch `063-safe-deployment`): CI gradual rollout via `.github/workflows/deploy-gradual.yml` + `workers/api/scripts/gradual_deploy.sh` (versions upload 0% → preview smoke `/health` → gated 5/25/50/100 with prev-version remainder specs summing to 100% + auto-rollback to captured `(100%)` version; presets primaries→standbys→gateways, bake inputs default 15/30/30min), migration safety lint (`scripts/check_migration_safety.py`: no DROP/RENAME/ALTER COLUMN, NOT-NULL-without-DEFAULT, WHERE-less DELETE; CI lints changed files), traces enabled all configs, KV epoch poll 2s→30s. Drills green local + CI (`water-gateway-3`, secret alive). Pending: push-trigger flip to gradual, Phase B1/B2/B4, Phase C, §10 scaling roadmap stages + §11 flaw register F1–F12 fixes.
- Worker Auto-Healing — implemented & deployed (`Feature_docs/worker-auto-healing/{spec,plan}.md`, `2026-12-26`, ADR-327, branch `062-worker-auto-healing`): gateway breaker v2 in `entry_gateway.py` (backoff 20→120s, half-open single-probe, KV `health:{binding}` transition-only shared state + 10s L1 poll, cron `scheduled()` monitor on `water-gateway` probing `/health` sequentially, D1-overload shed: `X-Shed-Class` responses never trip/retry, ≥10 hits/10s ⇒ write requests get typed `503 D1_OVERLOADED` at gateway); D1 overload contract (`db_d1.is_overload_error` + `D1Conn.shed_class`, `core/errors` unhandled → `503` + `Retry-After: 5`, `deps.trace_middleware` emits `X-Shed-Class`); notify-dispatch Queue (`shodasha-notify-dispatch` + `-dlq`): `realtime_notify.emit_sync_signal` → `NOTIFY_QUEUE.send()` post-commit (direct-DO fallback when unbound) → `water` `queue()` consumer → `deliver_sync_payload` → TrackingShardDO `/internal/notify` (per-message ack/retry, drop after 5 attempts; queue retries 10 → DLQ). Deferred: `rollup-batch`/`scheduler-jobs` queues, DLQ admin page, Analytics Engine counters.
- F8 Cash Custody Declarations, Duty Gate & Rider Pay/Earnings (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-324 — Task 6b):
  - **Rider shift declaration & duty gate (`POST /v1/rider/cash-declaration`, `POST /v1/rider/duty`):** sums rider shift cash (`stops.triple` + `dues_cash_receipts` + rider `vendor_counter_sales` since `duty_on`) via `DuesCollectionService.rider_shift_cash_total`; going `off_duty` without declaring when shift cash `> 0` stores `rider_profile.pending_duty_ref` and blocks next `on_duty` with `409 DECLARATION_REQUIRED` until `/rider/cash-declaration` submits.
  - **Vendor confirm/dispute & day-close (`VendorDutyMixin`, `vendor.py`):** vendors confirm/dispute rider declarations (`POST /v1/vendor/cash-declarations/{id}/review`, scoped to `vendor_id` + `actor_role='rider'`) and submit day-close declarations (`POST /v1/vendor/cash-declarations` or before duty-off commit in `POST /v1/vendor/duty`). Admin reviews declarations on Finance close board (`GET/POST /v1/admin/cash-declarations{/{id}/review}`) without mutating `vendor_profile.in_hand`.
  - **Rider pay & earnings (`POST/PATCH /v1/vendor/riders`, `GET /v1/rider/earnings`):** `rider_profile.{monthly_pay_paise, per_stop_fee_paise}` configured in `vendor_app` `RidersScreen`, joined in `list_riders()` with `duty_status` + `active_stops`, and surfaced on `rider_app` `ShiftScreen` only when pay is configured (labeled `Estimate`).
- WS-F1 Rider Handover Parity, Fail Mode UI, Stop Search & Offline Outbox (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-323 — Task 6a):
  - **Offline batch sync (`POST /v1/rider/sync` → `RiderService.sync_batch`):** enforces rider `on_duty` + `assigned_vendor_id`, batch-checks stop ownership via `stops JOIN routes` (`vendor_id` + `rider_id is None or rider_id`), runs `pod=True` entries through `complete_stop` with canonical `RiderPodIn`-shaped keys (so timeout replays share idempotency hashes) and isolates per-stop `AppError`s into `rejected`.
  - **Rider PoD & Fail sheet (`PodSheet` + `ApiClient.{completeDelivery,failDelivery}`):** sends `damaged_empties`, `empty_condition` (`cracked` | `contaminated`), `caps_missing` (`<= empties - damaged`), `seal_ok`, and stable `idempotency_key`; queues PoD into `RiderSyncController` on `ApiException.isNetwork` and provides online-only `Mark failed` reason/note mode.
  - **Route search & outbox lifecycle (`DeliveryScreen` + `RiderShell` + `RiderSyncController`):** filters stops by customer name, phone, address, landmark, or `#seq`; renders live `_SyncOutboxBanner` (`Sync now` + rejected `cash_warning` / dismiss) and `Queued offline` badges; auto-flushes queued items when `on_duty` route refresh succeeds and clears outbox on logout.
- WS-E Referral Program — Signup Capture, ₹30 First-Delivery Advance & Wallet Surface (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-322 — Task 5):
  - **Registration capture (`POST /v1/auth/user/register` → `auth_service._resolve_referrer_id` → `user_repo.{create_register_user,claim_precreated_user}`):** accepts optional `referrer_phone`; silently ignores missing/invalid/staff/self/deletion-pending phones; resolves matching active customer to household entity head (`JarLimitRepo._entity_user_id`) and stores `users.referred_by_user_id` (`053_referrals.sql`) on fresh signup or pre-delivery claim (`COALESCE`).
  - **First-delivery reward (`VendorRoutesMixin.pod_complete` / `OrderService.confirm_delivery` → `LedgerRepo.award_referral_credit_locked`):** runs inside `WRITE_LOCK` before commit; checks active non-deleting referrer, inserts into `referral_credits(referee_id UNIQUE ...)` (`INSERT OR IGNORE`), and on insert awards `₹30` (`3000` paise `d_advance`) on the referrer's ledger atomically.
  - **Wallet & signup UI (`GET /v1/ledger/me` → `DonorWalletScreen`, `DonorLoginScreen`):** surfaces `referral_count` and `referral_credits_paise` alongside `advance_paise`, and provides the optional friend mobile field on Create Account.
- WS-D Vendor Leave Scheduling, Zone Auto-Cover, No-Rebind & Admin Trust Queue (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-321 — Task 4):
  - **Scheduler leave handling (`schedule.py:process_due` → `scheduler.py` → `OrderService.create`):** batch-resolves assigned vendors + `approved` leaves in `vendor_leaves`. For each due date `d` inside approved leave, calls `resolve_cover_vendor()` (admin-selected `cover_vendor_id` first, else same-zone peer via `least_loaded_vendor()`); if a cover vendor exists, generates the order with `cover_vendor_id` → `auto_assign_trusted_vendor(..., cover_vendor_id=...)` → `assign_order(..., rebind_customer=False)` so delivery continues uninterrupted and `users.assigned_vendor_id` stays untouched. If neither explicit cover nor a peer zone vendor is free, advances `next_run` past `d` via `_advance_past()` CAS with zero order/charge.
  - **Dispatch leave guards (`dispatch_service.py`):** `assign_order`, `vendor_accept_order`, and `reassign_order` block assigning an order on an approved leave date (`order_day`), and one-off placed orders for an on-leave assigned vendor stay in the `'placed'` zone pool.
  - **Customer & Admin visibility:** `SubscriptionService` attaches `vendor_leave.{start_date,end_date,resume_date}` when no cover is free, rendered on `user_app_donor` `_PlanCard`; `admin_app` Trust page exposes a `Leaves` tab over `/v1/admin/vendor-leaves` + `/review` (validating cover != requester and active vendor status).
- WS-C Office Accounts, Dynamic Jar Caps, COD Bypass & Monthly Bill Due Date (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-320 — Task 3):
  - **Office tagging (`PATCH /v1/vendor/customers/{id}/office`, `PATCH /v1/admin/users/{id}/office`):** resolves household head via `JarLimitRepo._entity_user_id()`, checks `role='user'` & vendor assignment/origin (never customer self-service), sets `users.is_office` (`052_office_flag.sql`), writes audit log.
  - **Dynamic limits & COD bypass:** DTO `qty`/`sub_qty` allow up to `100` while services enforce: one-time `/quotes` & `order_service.create` allow `max(10, min(100, daily_jar_limit))`; subscriptions (`SubscriptionService.create`/`estimate` & vendor/admin onboarding) cap at `daily_jar_limit` if `is_office` else `10` (or `20` on vendor upsert). `order_service` & `payment_service.switch_to_cod` skip `COD_MAX_PAISE` (`₹2,000`) order/dues caps when `is_office=True`.
  - **Monthly bill + warn-only due date (`GET /v1/ledger/me`, `/v1/auth/me`, `/v1/orders/daily-allowance`):** exposes `is_office`, `daily_jar_limit`, `monthly_bill_paise`, `monthly_due_date` (subscription `created_at` anchor day clamped to month-end, fallback `users.created_at`), and `is_overdue` (`dues > 0 and today > monthly_due_date`) without blocking deliveries.
  - **Clients (`user_app_donor`, `vendor_app`, `admin_app`):** donor `BookingController`/`PlanBuilderSheet` read `is_office` + `daily_limit` from `/orders/daily-allowance` (unlocking stepper + COD > ₹2,000 / > 3 held jars when office) and `DonorWalletScreen` shows monthly due date + warn-only overdue notice; vendor & admin expose `is_office` toggles and up-to-100 subscription caps.
- WS-B Address Pincode Auto-Assignment, Guest Catalog & Unassigned Queue (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-319 — Task 2):
  - **Address save → auto-assignment (`POST /v1/addresses`, `PATCH /v1/addresses/{addr_id}`):** validates/saves address (`AddressRepo`) → calls `dispatch_service.assign_customer_by_pincode(conn, customer_id, pincode)` (only when `users.assigned_vendor_id IS NULL`) → resolves `lookup_zone_by_pincode` (`address_service.lookup_zone` over active `zones`) → `least_loaded_vendor` (excludes `deleted_at` tombstones, approved leaves, inactive/review-hold vendors) → updates `users.assigned_vendor_id` under `WRITE_LOCK`, writes `audit_logs`, calls `invalidate_pricing_cache`, and emits `emit_sync_signal(..., "customer_assigned")`. Never rebinds already-assigned customers.
  - **Guest pincode pricing (`GET /v1/catalog?pincode=`):** normalizes `Query` string → skips cache when `raw_conn` is SQLite-scoped (`s{scope}:...`) and skips KV persistence (`write_kv=False`) for pincode queries → checks active `zones` existence → if zones exist, resolves `lookup_zone_by_pincode` → `least_loaded_vendor` → `vendor_pricing` (`sell_paise`); if unmatched or no available vendor, returns fallback `public_container` with `serviceable=false, zone_matched=false`.
  - **Zone mutations → cache bust (`POST/PATCH /v1/admin/zones*`):** `_invalidate_zone_pricing()` clears isolate `memo.invalidate("catalog")` and bumps `pricing:global` epoch via `invalidate_pricing_cache()`.
  - **Unassigned admin triage (`GET /v1/admin/users?unassigned=1`) & suggestion tool (`workers/api/scripts/suggest_zone_pincodes.py`):** filters `role='user'` with no `assigned_vendor_id` and at least one address, batch-attaching `latest_pincode` and `address_count`; script `collect_pincode_suggestions(conn)` inspects unmapped address pincodes against active zones read-only.
  - **Pool pincode matching fix (`VendorRoutesMixin.placed_pool`):** strips spaces from `z.pincodes` (`replace(COALESCE(z.pincodes, ''), ' ', '')`) before `instr()` matching so 2nd+ comma-space pincodes match.
- P0 Money, Custody, Rider PoD & Family Confirm-Delivery Integrity (`061-growth-deposit-ops-expansion`, `2026-12-26`, ADR-318 — Task 1):
  1. **Rider PoD Parity & Partial Delivery Repricing (`rider.py`, `vendor.py`, `rider_service.py`, `vendor/_common.py`, `vendor/routes.py`)**: `RiderPodIn` accepts `fulls_given`, `damaged_empties`, `caps_missing`, `empty_condition`, `seal_ok`, `lat`, `lng`, `idempotency_key` (`exclude_none=True`); `RiderService.complete_stop` enforces `idempotency_key` replay (`idempotency_keys`) and scales `max_allowed_cash` for partial `fulls_given` + cap/damage fees. Inside `VendorService.pod_complete` and `triple_commit`, `reprice_order_for_partial_delivery` scales `orders.n`, `items`, `water_bill`, `deposit_due`, `total`, `platform_margin_paise`, and `vendor_buy_paise` proportionally to `fulls_given` (crediting any prepaid excess to `ledger.advance_paise` once via `ref='partial:{order_id}'`) before `OrderRepo.transition('delivered')` and the cash waterfall.
  2. **Configurable Cap & Damage Charges + Exit Lost-Jar Settlement (`051_p0_damage_charge.sql`, `customer_rate_repo.py`, `vendor/_common.py`, `payment_service.py`, `account_deletion.py`, `subscription/billing.py`, `account.py`, `admin/users.py`)**: `db_money_rates(conn)` loads `cap` (`cap_charge_paise`) and `damage` (`damage_charge_per_jar_paise`, default `65000`); `apply_stop_cap_and_damage_charges` enforces `caps_missing <= usable_empties` (`empties - damaged`) and posts `cap:stop:{stop_id}` (`orders.cap_charge`) and `damage:stop:{stop_id}` (`orders.damage_charge_paise`, only when `damaged_empties > 0`) to `ledger.dues` **before** `pod_complete`'s cash waterfall, surfaced on `get_invoice()`, `_bill()`, and `OrderService.detail()`. `settle_lost_jars` converts unreturned `held > 0` to `dues` idempotently (`ref='lost:{user_id}:{exit_id}'`) via opt-in `POST /v1/subscriptions/{id}/cancel {settle_lost_jars: true}`, `POST /v1/account/settle-lost-jars` (`head` only), and `POST /v1/admin/users/{id}/settle-lost-jars`.
  3. **Admin Daily Limit, REQ-A3 Cleanup & Family Confirm-Delivery (`admin/users.py`, `jar_limit_repo.py`, `scheduler.py`, `orders.py`, `order_service.py`, `customer_home_screen.dart`, `home_delivery_cards.dart`)**: `admin_set_user_daily_limit` rejects `bool` and calls `JarLimitRepo.set_daily_limit(customer_id, limit)` which resolves `household_members.head_user_id` under `WRITE_LOCK`. `scheduler.collect_reminders` removes the `or 15000` fallback so `deposit=0` never emits false `low_balance` reminders. `OrderService.confirm_delivery` reconciles COD cash/unpaid/advance through `PaymentRepo` (`mark_paid_cash_locked` / `apply_advance_locked` / `_dues_posted`); family `receiver` accounts can confirm receipt cleanly (`cash_paid` forced `False`, cancel blocked) and `_StaleDeliveryReconciliationCard` (`canManageMoney: canOrder`) omits the cash modal and cancel action for receivers.

- Real-Time DO `NOTIFY`, Cross-Worker RYW (`15s`), KV Epoch Lease Cache & Money Integrity (`061-realtime-notify-ryw-cache-money`, `2026-12-25`, ADR-317):
  1. **DO `NOTIFY` Push Signal Bus (`tracking_shard.py`, `realtime_notify.py`, `ws_edge.py`, `tracking.py`)**: Post-commit DB mutations (`order_service.py`, `dispatch_service.py`, `household_service.py`, `vendor/routes.py`, `vendor/fleet_and_profile.py`, `dues_collection_service.py`, `complaints.py`) fire `emit_sync_signal(...)` -> `TrackingShardDO /internal/notify` (250ms per-`(tag, scope, id)` coalescing) + `_LocalShardHub.broadcast_sync(...)` over WebSocket Hibernation (`entity:{eid}`, `actor:{aid}`, `vendor:{vid}`, `order:{oid}`, `admin`, `pool`), pushing compact `{"type":"sync","scope":...,"id":...}` frames so `apps/user_app_donor` (`donor_shell.dart`), `apps/vendor_app` (`tracking_controller.dart`, `vendor_shell.dart`), `apps/rider_app` (`tracking_service.dart`, `rider_shell.dart`), and `apps/admin_app` (`use-live-fleet.ts` -> `"shodasha:sync"` -> `nav-main.tsx`) refresh on event and stretch fallback pollers to `180s` (`120s` admin sidebar).
  2. **Global Read-Your-Writes (`15s` Primary Pin -> Replica/Cache Return) (`db_d1.py`, `deps.py`, `edge_cache.py`, `worker-client.server.ts`)**: `D1Conn.wrote` & non-GET `<500` responses set `mark_local_write_fence("actor_fp:{fp}", ttl_s=15.0)` alongside `X-D1-Bookmark` response/cookie propagation (`worker-client.server.ts` preserves bookmarks across Next SSR/RSC hops). Reads during active fences use `DB.withSession("first-primary")`; after 15s, reads return to replica/edge-cache tiers automatically.
  3. **KV Monotonic Epoch Cache & Money Integrity (`edge_cache.py`, `customer_rate_repo.py`, `config_repo.py`, `catalog.py`, `quotes.py`, `orders.py`, `ops_support.py`, `subscription_service.py`, `scheduler.py`, `vendor/_common.py`)**: All 10 active/standby Worker configs bind `PRICING_CACHE` KV (`cfaa68427c774452a7729f71b84f3331`). `ConfigRepo.set()` and `invalidate_pricing_cache()` call `bump_epoch_kv("pricing:global")`, embedding `v{ep}` into pricing/catalog cache keys (`write_kv=False` on high-cardinality user keys). `db_money_rates(conn)` separates base `container` from `public_container`, `return_refund` computes net-deposit-per-jar when promo deposit is `0`, `scheduler`/`subscription_service` subtract `deposit_refunded`, and `resolved_stop_fulls()` stops turning explicit `0` delivered jars into `1`.

- Customer Household RBAC (`060-customer-household-rbac`, `2026-12-25`, ADR-316):
  1. **Identity Split & Write-Fenced Session Revocation (`session_repo.py`, `auth_deps.py`, `http_utils.py`, `household_service.py`)**: `SessionRepo.find_session_user_by_access_hash` LEFT JOINs active `household_members` (`member_role`, `member_head_user_id`), pending invites (`pending_invite_id`), `households`, and Head suspension/deletion state; `get_current_user` sets `actor_user_id` (real human) and `entity_user_id` (`head_user_id` if active member, else `actor_user_id`). Member removal, role change, leave, invite cancel, and Admin Head-suspend invoke `revoke_and_fence_users` (revoking `sessions`, evicting `_session_cache`, emitting `actor_fp:<hash[:16]>` + `household:<id>` write fences) so `_session_cache` misses/evicts immediately inside the 10s TTL window.
  2. **Edge Bloom + Invite Onboarding & Consent (`edge_bloom.py`, `household_service.py`, `auth_service.py`, `household.py`)**: `create_invite` checks D1/L1 `rate_counters` (`5/day` Head, `20/hr` IP), `count_monthly_churn` (`8/30d`), `active_rejoin_cooldown` (`7d`), and HMAC-SHA256 `edge_bloom.phone_exists_or_live_invite` (L1/L2/KV + indexed `users.created_at >= built_at` dirty-tail) before `atomic_insert_invite` enforces `<= 4` non-head slots under `WRITE_LOCK`, returning uniform role-blind `409 HOUSEHOLD_PHONE_CONFLICT` on any existing user or live household phone. Invitee uses anti-enumeration `POST /v1/auth/household-invite/otp/start` + `/verify` (mandatory 8+ char password, `created_via='household_invite'`) and explicitly taps Accept/Decline (`POST /v1/household/invites/{id}/accept|decline`).
  3. **Service-Layer RBAC & Attribution (`orders.py`, `quotes.py`, `subscriptions.py`, `addresses.py`, `payments.py`, `complaints.py`, `ratings.py`, `tracking.py`, `account_deletion.py`, `admin/users.py`)**: All customer endpoints gate on `require_household_scope(...)` and resolve entity data (`orders`, `vendor_customer_rates`, `daily_jar_limit`, `dues`, `subscriptions`) by `_eid(user)` while stamping `_aid(user)` on `orders.actor_user_id`, `order_events.actor_id`, and `audit_log.actor`. `receiver` sees only today/active orders & plans with financial fields `None`/redacted and gets `403 HOUSEHOLD_FORBIDDEN` on Head/Manager routes. Head deletion is blocked (`409 HOUSEHOLD_MEMBERS_ACTIVE`) while active members remain and auto-expires `pending_invite`s.
  4. **Customer Donor App & Admin UI (`features/household/`, `api_client.dart`, `donor_profile_screen.dart`, `customer_home_screen.dart`, `login_screen.dart`, `user-detail.tsx`)**: `ApiClient` routes `403 HOUSEHOLD_FORBIDDEN` to `onHouseholdForbidden` (refreshing `HouseholdController` without signing out). `DonorProfileScreen` hosts the `Household & Members` card; `HouseholdScreen` + `AppointMemberSheet` + `HouseholdInviteBanner` + `HouseholdMemberTile` + `CapabilityLockedBanner` handle Head management, Invitee consent, Member leave, and locked Wallet/Plans/Addresses views; `DonorLoginScreen` supports `AuthMode.inviteOtp`; Admin `user-detail.tsx` renders household roster & order `Placed by` attribution.

- Server-Truth Pricing, Cloudflare Lease Cache, D1 Sessions/RYW, Active-Passive HA & Admin Margin Override (`059-server-truth-pricing-ha-cache`, `2026-12-25`, ADR-314):
  1. **Gateway Active-Passive Routing (`entry_gateway.py`, `wrangler.*.jsonc`, `deploy-workers.yml`)**: `route_chain_for_path(path)` routes each surface through primary → standby → backup bindings (`WATER_USER/VENDOR/RIDER/ADMIN/TRACK` -> `*_STANDBY` -> `WATER_OPS`) with 20s per-binding circuit breakers and idempotency-safe failover across 3 edge gateways (`water-gateway`, `water-gateway-2`, `water-gateway-3`). Mobile `ApiClient`s (`user_app_donor`, `vendor_app`, `rider_app`) and Admin BFF (`worker-client.server.ts`) rotate across fallback URLs/bindings and propagate `X-D1-Bookmark`.
  2. **D1 Read Replication, Write Fences & Lease Cache (`db_d1.py`, `deps.py`, `edge_cache.py`)**: Mutations and requests under active actor/pricing write fences (`has_write_fence`) open `DB.withSession("first-primary")`; normal reads use client `X-D1-Bookmark` / `"first-unconstrained"` (replica) and return updated `X-D1-Bookmark` + `X-DB-Consistency` headers. Primary-read errors trip a 15s circuit and fail over reads to read replicas / optional `DB_DR` / LKG stale cache. `edge_cache.get_or_load` enforces jittered Soft/Hard TTL leases, single-flight stampede protection, and SWR background refresh across `customer_rate_repo.py` and `catalog.py`.
  3. **Authoritative Pricing & Margin Override (`customer_rate_repo.py`, `quotes.py`, `order_service.py`, `subscription_service.py`, `admin/{vendors,users,system}.py`, `admin_app`)**: Removed `3000`/`2300` overrides; `/quotes` reads live `LedgerRepo.deposit_paid` to match `OrderService.create()`. Added `vendor_profile.vendor_customer_margin_paise` (`PATCH /admin/vendors/{id}/pricing`) and `vendor_customer_rates.admin_margin_paise` (`PATCH /admin/users/{id}/margin`) defaulting vendor-added customers to ₹0 Admin margin unless overridden by Admin (`reprice_pending_orders` updates open COD orders cleanly).
  4. **Mobile Stepper Truth & Vendor-Customer Sync (`booking_sheet.dart`, `plan_builder_sheet.dart`, `subscription_service.py`, `vendor_app`)**: `BookingController.setContainer` clears `serverTotalPaise`/`frozenHash`, `BookingSheet` and `PlanBuilderSheet` display `'Updating price…'`, sequence-gate & debounce `POST /quotes` / `/subscriptions/estimate`, and lock `Place Order` / `Continue` until matching server responses return. `SubscriptionService.list()` attaches live `container_paise` and `today_order` (`delivery_otp`) for vendor-added customer stops regardless of `idempotency_key` prefix; Vendor `AddCustomerSheet` initializes from `/vendor/profile`'s DB `default_container_paise`.

- Button State Motion (`058-button-state-motion`, `2026-12-25`, ADR-313):
  1. **Shared Primitives (`packages/shodasha_ui/lib/src/widgets/{button_motion_parts,app_button,app_gradient_button}.dart`)**: `AppButton` and `AppGradientButton` support `success: false`, `busyLabel`, `successLabel`, and `successHaptic: true` using existing `AppMotion` tokens (`press` 140ms `spring` + `HapticFeedback.lightImpact` on pointer-down, `toastIn` 160ms `easeOut` busy/error crossfade, `normal` 220ms `easeOut` 4dp upward settle via `SuccessShiftLabel` + left-to-right `DrawnCheckMark` `CustomPaint` + `HapticFeedback.mediumImpact` on check completion unless `successHaptic == false`). Hue stays locked on busy/success; `AppGradientButton` preserves fixed height (`pill ? 36 : 24` inner box) during spinner transitions; `Semantics(liveRegion: busy || success, value: 'Busy' | 'Success')` announces transitions; `MediaQuery.disableAnimationsOf` degrades to `AppMotion.fast` opacity fade.
  2. **Customer App (`apps/user_app_donor`)**: F2 (`address_form_sheet.dart`, `edit_profile_sheet.dart`, `rating_sheet.dart`, `support_screen.dart` `_ComplaintFormSheet`) morph to white check + short confirmation label for `480ms` dwell (guarding `PopScope`) and remove duplicate caller toasts/snackbars (`address_screen.dart`, `donor_profile_screen.dart`); F3 (`booking_sheet.dart`, `plan_builder_sheet.dart`) morph with `0ms` dwell into `showOrderConfirm` / Plans reload while keeping `ConfirmSound` haptic de-duplicated (`successHaptic: false`); F4 (`donor_wallet_screen.dart` dues pickup); F5 (`donor_profile_screen.dart` `Log out` confirm sheet -> `300ms` `'Logged out'` dwell -> `auth.logout()`, `privacy_policy_screen.dart` `'Scheduling…'`); F7 (`my_orders_screen.dart` spinner-only `'Loading…'`).
  3. **Rider App (`apps/rider_app`)**: F2 (`rider_customers_screen.dart` Quick Deliver cash sale `480ms` `'Recorded'` without duplicate toast, `rider_money_screen.dart` `_CollectDuesSheet` `480ms` `'Cash recorded'` without duplicate toast); F3 (`pod_sheet.dart` `'Verifying…'` -> `'Verified'` `0ms` pop + `Send OTP & Verify` -> `'OTP sent'` into `PodSheet`, `login_screen.dart` `'Starting shift…'`); F4 (`shift_screen.dart` duty toggle labels); F5 (`shift_screen.dart` confirm -> `'Logging out…'` -> `'Logged out'` `300ms` dwell -> `onLogout`, `privacy_policy_screen.dart` `'Scheduling…'`).
  4. **Vendor App (`apps/vendor_app`)**: F2 (`guest_sale_sheet.dart`, `add_customer_sheet.dart`, `customers_screen.dart` rate/limit `480ms` + delivery/plan/cash sheets with duplicate caller toasts removed in `route_screen.dart` & `customers_screen.dart`, `placed_sheet.dart` `'Accepted'` `480ms`, `riders_screen.dart` `'Registered'` `480ms`, `profile_screen.dart` inline `Save` -> `'Saved'` without duplicate toast); F3 (`handover_sheet.dart` `'Completing…'` -> `'Verified'` `0ms` pop, `vendor_code_screen.dart`); F4 (`vendor_shell.dart`, `route_widgets.dart`, `support_screen.dart`); F5 (`profile_screen.dart` confirm -> `'Logged out'` `300ms` dwell -> `auth.logout()`, `privacy_policy_screen.dart`); F7 (`sync_screen.dart` `'Syncing…'`). F1/F6 controls across all 3 apps keep press-only scale.
- Growth/Deposit/Ops Expansion — **SPEC ONLY, no code yet** (`Feature_docs/growth-deposit-ops-expansion/spec.md`, `2026-12-25`, ADR-315; implementation gate pending owner spec approval; build on merged ADR-314/`059-*` tree, re-verify line refs):
  1. **Guest + assignment (planned):** guest shell in `user_app_donor` (AuthGate `pendingAction` resume — greenfield), anon `/catalog?pincode=` → zone → `least_loaded_vendor` pricing; address-save assignment hook replaces `lookup_zone` stub (`address_service.py`), unmapped → admin queue, placed-pool zone visibility unchanged.
  2. **Money integrity (planned, ships dark):** rider `fulls_given` schema fix (today dropped, partials billed full), deposit credit insert→payment-time, deposit rate single-source DB config across quotes/catalog/orders/scheduler/estimate, scheduler net-deposit, cap charge `cap:{stop}` ledger ref + `orders.cap_charge` bump, self-confirm via cod-confirm reconcile.
  3. **Leave/office/referral (planned):** scheduler skip via advance-past CAS + cover override without `assigned_vendor_id` rebind, `assign_order` leave check, `users.is_office` cap exemptions at all enumerated points, referral credit inside `pod_complete` lock + self-confirm with `referral_credits` UNIQUE guard.
  4. **Ops surfaces (planned):** rider PoD parity UI (backend already supports), fail-direct (existing endpoint), rider outbox + new `POST /v1/rider/sync`, cash declarations (rider duty gate + vendor day-close before duty commit), vendor bulk-assign/customer-edit, admin Riders/Subscriptions/Trust-leaves/liability, vendor-web Phase-1 unified POD actions.
  5. **Platform (planned):** notifications feed table + per-role endpoints, WorkManager pollers ×3 (no Firebase), public allowlist `/v1/app-config` (support keys + version floors, fail-open gate), assisted reset (temp+forced-change columns, vendor door), data export, Hindi toggles (Latin digits), damage-charge go-live (owner-corrected 2026-12-25: damage-only model, deposit stays ₹0; `damaged × ₹650` + lost-at-exit posting, no retro-charge; supersedes ₹150 flip/backfill).

- QA Fixes, Wallet Chart Upgrade, Returns Removal, Vendor Relocation & Fresh 3×3×3 D1 Seed (`main`, `2026-12-23`, ADR-312):
  1. **Plans Rebuild After Cancel (`subscription_service.py:create`, `sheet_and_analytics.py:upsert_customer_subscription`, `subscription_screen.dart`)**: `SubscriptionService.create()` filters active plans with `canceled_at IS NULL AND status != 'canceled' AND COALESCE(billing_status, 'active') != 'canceled'`, preventing `status='paused', canceled_at IS NOT NULL` rows from blocking new plans; `Build a plan` renders `AppGradientButton`.
  2. **Customer Spending Analytics & Chart (`order_repo.py:customer_analytics`, `orders_repositories.dart:buildSummaryFromOrders`, `wallet_spend_chart.dart:WalletSpendChart`, `donor_wallet_screen.dart`)**: Aggregates paid Cash, paid UPI, unpaid/udhaar (`dues_paise`), `partial_dues` (`payments` split), vendor counter sales, and orderless delivered stops priced via `resolve_customer_pricing()`, setting `total_paise = cash_p + upi_p + dues_p`. `DonorWalletScreen` shows the stacked Cash/UPI/Due interactive `WalletSpendChart` (`7D | 30D`), filtering inline `Recent receipts` without duplicating `Payments & deposits`.
  3. **Standalone Returns Retirement (`api/v1/returns.py`, `dispatch_service.py`, `apps/admin_app`, `apps/user_app_donor`, `apps/vendor_app`)**: `/v1/returns` and `/v1/returns/{id}/pickup` return `410 Gone` (`RETURNS_RETIRED`); Admin Returns tab, Customer `features/returns/*`, and Vendor `PickupCard`/`completePickup` are removed while doorstep PoD `empties_count` and subscription-cancel `jars_to_return` remain active.
  4. **Vendor Route Guest Sale, Customer Mark Today's Jar & Action Colors (`route_screen.dart`, `guest_sale_sheet.dart`, `customers_screen.dart`, `stop_detail_screen.dart`, `labeled_jar_stepper.dart`)**: Removed `DailySheetScreen`; `RouteScreen` opens `showGuestSaleSheet` -> `api.commitDailySheet(guestEntries: ...)`; `_CustomerDetailSheet` opens `_openMarkDailySheet` with `LabeledJarStepper` -> `api.markCustomerDailyDelivery()`; action controls are color-coded (`money` green for cash, `primary` blue for plans/jars/cancel OTP, `danger` red for RTO/delete).
  5. **3×3×3 Seed & Verification (`workers/api/scripts/reset_and_seed_qa_3x3x3.py`)**: `--verify-local` tests all 9 `AuthService` logins and checks admin preservation; `--apply-remote` executes FK-ordered `DELETE` statements while preserving `role = 'admin'` accounts and seeds 3 Users, 3 Vendors, 3 Riders in remote D1.

- Persistent Half-Screen Auth Hero Logo Across Vendor & Rider Login (`main`, `2026-12-23`, ADR-311):
  - **Shared Auth Hero (`vendor_code_screen.dart:_buildHeroBanner`, `rider_app/lib/features/auth/login_screen.dart:_buildHeroBanner`)**: Renders `heroHeight = (minHeight * 0.38).clamp(200.0, 320.0)` with `assets/logo.png` in both Welcome (`showBackButton: false`) and Sign-In form (`showBackButton: true`), eliminating the disappearing logo transition.

- Rider App Location Permissions, UI Declutter, Cash/Jar Bounds & Customer Extra-Jar OTP (`main`, `2026-12-23`, ADR-310):
  1. **Sign-In Location Flow (`rider_shell.dart:_promptStartupLocationPermissionIfNeeded`, `tracking_service.dart:requestAlwaysLocationPermission`, `MainActivity.kt`)**: Once the first route loads on hardware, prompts via `showLocationPrimerSheet`; Step 1 requests `While using the app` (`Geolocator`), and Step 2 invokes `MethodChannel('shodasha/rider_location_settings')` -> `ActivityCompat.requestPermissions([ACCESS_BACKGROUND_LOCATION])` so Android 11+ opens the direct **Location permission** page (`Allow all the time`) instead of App Info Settings.
  2. **Decluttered Rider Surfaces (`delivery_screen.dart`, `pod_sheet.dart`, `rider_customers_screen.dart`, `rider_money_screen.dart`)**: Drops `#seq`, raw phone text, and `Lift / No Lift` badges across Route & PoD; drops raw phone & `Empties returned` from Customers Quick Deliver; replaces Money POS KPI cards with compact 3-metric `_PosSummaryStrip` + clean 2-line `_CustomerMoneyRow` rows.
  3. **Bounds & Extra-Jar OTP Confirmation (`rider.py`, `rider_service.py`, `sheet_and_analytics.py`, `order_repo.py`, `home_delivery_cards.dart`, `tracking_cards.dart`)**: Caps Rider extra/guest jars at `1..5` and Rider cash collection at `min(₹9,999, due + ₹500 advance)`. `order_repo._row` flags rider `quick-order` orders (`is_extra_jar_order = True`) so Customer App `_ActiveDeliveryCard` & `_DeliveryCodeCard` ask *"Did you order extra water jars?"* before OTP handoff.

- Vendor Daily Jar Cards, Clickable Earnings Split, Customer Delete Fix & Route/Stop Redesign (`main`, `2026-12-23`, ADR-309):
  1. **Mobile Daily Jar Sheet (`daily_sheet_screen.dart:_MobileCustomerJarCard`, `_LabeledJarStepper`)**: Full-width customer cards with origin badges, inline Regular/Extra/Empties steppers, Cash/UPI pill, and `collectedCtrl`, saving via `DailySheetController.commit()`.
  2. **Earnings & Clickable Date Inspector (`fleet_and_profile.py:earnings`, `sheet_and_analytics.py:analytics_dashboard`, `earnings_screen.dart:_InteractiveCollectionCard`)**: Computes per-day and window Shodasha (`vendor_buy_paise` share vs `platform_margin_paise`) vs Vendor-own customer (`100%`) earnings and jars; `_InteractiveCollectionCard` (`ValueNotifier<int?>` tap/drag + `showDatePicker`) displays exact date Jars, Cash/UPI, Own vs App revenue, and Net earnings.
  3. **Vendor Delete Customer (`fleet_and_profile.py:delete_customer`, `customers_screen.dart`)**: Requires `created_via == 'vendor'` and zero dues, archives user (`is_archived = 1, assigned_vendor_id = NULL`), cancels plans via `status = 'paused', canceled_at = ?`, and retains all past orders & `vendor_day_rollup`.
  4. **Today Route & Stop Detail (`route_screen.dart:_RouteFilterTabs`, `stop_detail_screen.dart:_openMoreActionsSheet`)**: `RouteScreen` groups stops into `Pending | Delivered | Skipped` tabs below the broadened summary hero; `StopDetailScreen` unifies customer/jars/ledger stats on 1 card with `Delivery Handover` primary CTA + `Collect cash` & `More actions` sheet (`Cancel OTP`, `Report Issue RTO`).

- Customer Orders POS Summary, Interactive Wallet Chart & Dues/Delivery Consistency (`main`, `2026-12-23`, ADR-308):
  1. **Delivery Self-Confirm (`order_service.py:confirm_delivery`, `home_delivery_cards.dart:_StaleDeliveryReconciliationCard`)**: Sums all delivered item SKUs (including `container`) into `LedgerRepo.apply_event(d_held=delivered_qty)`; card displays quantity, ₹ total, and payment status upfront prior to confirmation.
  2. **Payable Dues Split (`payment_service.py:get_dues`, `subscription_controller.dart:_loadDues`, `subscription_cards.dart:_DuesStrip`)**: `GET /v1/billing/dues` exposes `payable_dues` (`ledger.dues`) alongside `upcoming_order_due` and compatible `dues`; `SubscriptionController` reads `payable_dues` (falling back to `ledgerMe()['dues']` if pre-deploy) so Plans only prompts dues settlement when `POST /billing/dues/request` can succeed, routing via a single `"Pay in Wallet"` action (`onOpenWallet`).
  3. **Orders POS Summary & Grouping (`order_repo.py:customer_analytics`, `GET /v1/orders/summary`, `my_orders_screen.dart`)**: `OrdersController.load()` fetches `fetchSummary()` (`buildSummaryFromOrders` fallback on 404/stubs); `DonorOrdersScreen` renders a `7D | 30D | All` consumption/spend summary card, pinned Active orders, and collapsible month accordions with expandable 1-line rows (`listOrders` default limit `25`).
  4. **Mobile Wallet Chart (`wallet_spend_chart.dart:WalletSpendChart`, `donor_wallet_screen.dart`)**: `CustomPainter` + `ValueNotifier<int?>` `7D | 30D` stacked Cash/UPI chart with horizontal scrub/tap, haptic tick, dynamic date/jars/₹ callout, and tap-to-filter recent receipts (`_selectedChartDate`).

- Restore `v1.0.117` UI + Port Post-`117` Features (`restore/ui-v1.0.117`, `2026-12-23`, ADR-307):
  1. **UI Baseline (`packages/shodasha_ui`, 3 Flutter apps)**: Restored `packages/shodasha_ui` and the screen/widget layers across `user_app_donor`, `vendor_app`, and `rider_app` to `v1.0.117` (`f09038a`, Sky-Water gradient, Material icons, original sheets/buttons/auth layouts, `v1.0.117` `LiquidGlassNavBar`, 1-page `DailySheetScreen` grid). Kept `workers/api`, `apps/admin_app`, `packages/shodasha_core`, and all `api_client` / controller / service classes at `origin/main` (`0dc33ee`).
  2. **Customer App (`apps/user_app_donor`)**: `FeaturedProductsShowcase` + `DonorShell._orderProduct` + `BookingSheet` + `PlanBuilderSheet` route single `20L Water Container` (`container`) orders and `Daily | Alternate` subscriptions using server-quote totals; `DonorWalletScreen` surfaces `ledger.advancePaise`; `DonorProfileScreen` wires `PrivacyPolicyScreen.open(..., onRequestDeletion: widget.controller.requestAccountDeletion)`.
  3. **Vendor App (`apps/vendor_app`)**: `AddCustomerSheet` and `CustomersScreen` enforce `containerPaise` + `Daily | Alternate` plans and lock rate edits when `!c.isVendorCreated` (`Shodasha price · ₹X/jar · Managed by Admin`); `CustomersScreen` replaces `Mark Days Paid` with `_openRecordCashSheet` (advance credit + dues derive) and `HandoverSheet` removes `_unpaidToday`/clamp; `DailySheetScreen` keeps `v1.0.117` 1-page grid with `Tender` (`Cash`/`UPI`) and `Collected (₹)` (`row.collectedCtrl`); `ProfileScreen` links to `PrivacyPolicyScreen`.
  4. **Rider App (`apps/rider_app`)**: `RiderShell` passes `onOpenShift` to `DeliveryScreen`, `RiderCustomersScreen`, and `RiderMoneyScreen`; `PodSheet` enforces capped `Jars delivered` (`0.._expectedQty`, `fullsGiven`), cash-received derive without udhaar/payment-days toggles, `onSubmitted` OTP, and `onSuccessDetail`; `RiderCustomersScreen` uses `container_20l`, `requiresOtp` (`createQuickOrder` → `PodSheet`), and `collectedPaise`; `RiderMoneyScreen` displays `customer.advancePaise`; `ShiftScreen` links to `PrivacyPolicyScreen`.

- Liquid Glass Buttons, Sky-Water App Gradient, Lucide Blue Gradient & Message Elevation (`2026-12-22`, ADR-306):
  1. **App Gradient (`packages/shodasha_ui/lib/src/widgets/liquid_glass.dart:SkyWaterBackdrop`, `SkyWaterScaffoldBody`)**: `kSkyWaterHeaderGradient` (`#93C5FD -> #BAE6FD -> #E0F2FE -> #F8FAFC`) paints the upper `240dp + topPad` band across all 3 apps (`user_app_donor` tabs & pushed screens via `SkyWaterScaffoldBody` with `DonorShell` `SafeArea` scoped to offline/restored strips; `vendor_app` `EarningsScreen` + existing `EmeraldGlassBackdrop` screens; `rider_app` `RiderMoneyScreen` + existing `SkyWaterBackdrop` screens).
  2. **Buttons & Repel (`app_press_wrap.dart`, `dew_bead.dart`, `app_gradient_button.dart`, `app_button.dart`, `glass_host.dart`)**: `AppPressWrap` tracks pointer hover (`MouseRegion` `hoverScale`) and press (`scale`) and passes `(pressed, hovered)` to `DewBeadSurface`. Active `AppGradientButton` and `AppButton` (`primary`/`money`/`danger`) layer `GlassSurface(finish: kPureClearLiquidFinish, ripple: kShodashaButtonRipple)` over their Dew hue gradient; `AppButtonKind.secondary` renders clear frosted `kSecondaryGlassFinish` + blue rim + blue-gradient Lucide icon. `LiquidGlassNavBar` remains untouched.
  3. **Lucide Icon Controls (`shodasha_theme.dart`, `app_icon.dart`, `app_icon_button.dart`, `liquid_glass.dart`)**: `AppIcon` applies `ShaderMask` (`BlendMode.srcIn`) when `gradient` is set; `LiquidGlassIcon`, `BubbleIconButton`, `AppIconButton`, and `BubbleIconGroup` automatically apply `ShodashaTheme.blueIconGradient` for brand-blue icons (`isShodashaBrandBlue`), layered inside `DewBeadSurface` + `GlassSurface` + `kShodashaButtonRipple` with `0.94`/`1.06` touch/hover scaling.
  4. **Message UI (`app_toast.dart`, `app_banner.dart`)**: `showAppToast` pairs `DewBeadSurface` + `GlassSurface(materialize, kShodashaWaterRipple)` with `_AnimatedToastIcon` (success spring pop / error horizontal nudge) and a `ValueNotifier`-driven 2px auto-dismiss progress hairline that pauses on pointer-down/drag. `AppBanner` renders a subtle tinted surface wash, liquid-glass icon bead, and `48dp` liquid-glass pill action button.

- Single Container SKU, Admin Vendor Buy/Sell Pricing & Daily/Alternate Plans (`056-single-container-pricing`, 2026-12-21, ADR-305):
  1. **Pricing Resolution (`customer_rate_repo.py:resolve_customer_pricing`, `vendor_pricing`, `default_vendor_pricing`)**: Reads `config` defaults (`default_vendor_buy_paise=2300`, `default_customer_sell_paise=3000`). If `users.created_via == 'vendor'`, customer rate comes from `vendor_customer_rates.container_paise` (`buy=0, margin=0, is_rate_editable=True`). If Shodasha-acquired (`created_via != 'vendor'`), `sell = vendor_profile.customer_sell_paise`, `buy = vendor_profile.vendor_buy_paise`, `margin = max(0, sell - buy)`, `is_rate_editable=False`. `get_catalog_context`/`get_effective_rates` return container-only rates (`supports_refill=False`).
  2. **Order, Quote & Reconciliation Flow (`order_service.py`, `admin/finance.py`, `admin/vendors.py`)**: `/quotes`, `/orders`, `/subscriptions`, `/vendor/customers/{id}/daily-delivery`, and counter-sales reject `refill`/`refill_20l` SKUs. Orders snapshot both `vendor_buy_paise` and `platform_margin_paise`. `POST /v1/admin/vendors` and `PATCH /v1/admin/vendors/{id}/pricing` validate `2000 <= buy <= sell <= 10000`, reprice unpaid pending Shodasha COD orders via `reprice_vendor_pending_orders()`, and invalidate `catalog`. `GET /v1/admin/reconciliation` reports `platform_margin_today_paise`, `vendor_buy_today_paise`, `margin_owed_today_paise`; `POST /v1/admin/payouts/generate` sets `gross_fee = stops*per_stop_fee + upi_vendor_buy`, `deductions = cod_margin_paise`, `net = gross - deductions`.
  3. **Vendor Guardrails (`vendor/fleet_and_profile.py`)**: `add_customer()` blocks claiming any existing `users` phone (`409 ConflictError`). `set_customer_rates()` blocks updating Shodasha-acquired customer rates (`403 RATE_MANAGED_BY_ADMIN`). Subscriptions accept `daily` | `alternate` only (`30` vs `15` deliveries/mo in `_monthly_estimate`).
  4. **Client UIs (`admin_app`, `user_app_donor`, `vendor_app`, `rider_app`)**: Admin adds Buy/Sell/Margin inputs (`AddVendorDialog`, `VendorDetail` Edit Pricing dialog, `Config` defaults, `FinancePage` split card); Customer Home displays a single `20L Water Container` card (`FeaturedProductsShowcase`) and `PlanBuilderSheet`/`BookingSheet` pick `Daily` vs `Alternate days`; Vendor `CustomersScreen`/`AddCustomerSheet`/`DailySheetController` drop `refillPaise`, lock Shodasha customer rates (`Managed by Admin`), and offer `Daily` | `Alternate`.

- Account Deletion + Delayed Purge (`055-account-deletion-purge`, 2026-12-19, ADR-303):
  1. **Request (`POST /v1/account/deletion-request`, `GET /v1/account/deletion-status`; `api/v1/account.py` on customer/vendor/rider surfaces)**: service (`services/account_deletion.py:request_deletion`) acts on the session user only — 409 blockers (ledger dues/held/advance, open orders/stops; vendor `in_hand` + active riders; rider on-duty), else sets `deletion_requested_at`/`deletion_purge_after` (config `deletion_grace_days`, default 20, frozen at request), cancels subscriptions (paused + `canceled_at`), revokes all sessions, audits `account.deletion_requested`. Repeat requests return the existing schedule (idempotent).
  2. **Cancel**: `AuthService._issue_session` → `cancel_pending_on_login` clears both columns + audits on every fresh credential login (customer password, vendor/rider access code). While pending, `require_active_user`/`require_role` 403 writes (session select carries `deletion_purge_after` probe-tolerantly).
  3. **Purge (`scheduler.run_all` → `purge_due_account_deletions`, 20/tick)**: due rows re-check blockers (defer if reappeared), delete sessions/addresses/device_tokens/access_codes/profiles/ledger, unassign vendor's customers/riders, tombstone the user (phone NULL, "Deleted user", `deleted_at`, earnings snapshot from delivered orders per role) + audit `account.purged`. History/`vendor_day_rollup` retained.
  4. **Admin**: `users_page` excludes `deleted_at` rows unless `source=deleted` (fields `deleted_at/deleted_earnings_paise/deleted_orders`; counts exclude tombstones); admin web Origin filter "Deleted" shows earnings/orders, status Deactivated, block/assign hidden.
  5. **Apps**: donor privacy sheet = real request via `ProfileController.requestAccountDeletion()` (sign-out on close; signed-out entry keeps email fallback); new `features/legal/privacy_policy_screen.dart` in vendor (ProfileScreen button) and rider (ShiftScreen button), same sheet pattern.

- Friction / Copy / Errors Pass (`ux/friction-copy-errors-pass`, 2026-12-19, ADR-302):
  1. **Friendly errors (`packages/shodasha_core/lib/src/network/api_exception.dart`, all 3 `api_client.dart`)**: `defaultApiMessage(status)` + `friendlyErrorText(e, {fallback})` — offline/429(retryAfter)/401/5xx plain-words; 400/403/404/409/422 keep server sentence. Parsers default to `defaultApiMessage`, keep server text only `<500 && !=401`, preserve server `code` (rider), and export both helpers via `api_client` so features need no new imports. Controllers/screens route every caught error through `friendlyErrorText(e, fallback: <context>)`; donor `checkoutErrorFor` is a thin switch over codes + this mapper.
  2. **Donor booking money (`booking_sheet.dart`, `plan_builder_sheet.dart`)**: displayed/payable totals read `serverTotalPaise`/`monthlyEstimatePaise` only; optimistic `_optimisticTotalPaise`/`_optimisticWaterPaise` and client `qty×unit×30` estimate deleted. Quote-confirm/subscription success copy uses server `monthly_estimate_paise`.
  3. **Rider quick deliver (`rider_customers_screen.dart`)**: no payment-mode tag — `recordCounterSale(paymentMode:'cash', unitPaise: rate>0 ? rate : null (omitted → server prices), collectedPaise: enteredCashRs*100?)` → backend `_record_counter_sale_tx` derives dues/advance; toast from response `total_paise`/`cash_paise`/`udhaar_paise`. OTP path (`createQuickOrder` → PodSheet) unchanged.
  4. **Rider off-duty (`delivery_screen.dart`, `rider_customers_screen.dart`, `rider_money_screen.dart`, `rider_shell.dart`)**: `onOpenShift` callback (shell passes tab-3 switch to all three) replaces dead-end off-duty toasts on Mark Delivered / Quick Deliver / Collect dues.
  5. **Auth defaults (`rider login_screen.dart`, `vendor vendor_code_screen.dart`)**: `_mode` defaults to `signIn` when `initialMode == null`; welcome still reachable via Back. Vendor Daily Sheet `_step` initialises to `1` (Entries). No API/backend changes.

- Rider Qty-Cap Security, Refill-Off, COD Advance Derive, Platform Margin & Daily-Sheet Stepper (`fix/rider-qty-cap-margin-cod`, 2026-12-18, ADR-301):
  1. **Qty cap (`services/vendor/_common.py`, `routes.py`, `fleet_and_profile.py`, `sheet_and_analytics.py`)**: `expected_fulls_for_stop` (order items sum → stop `fulls_exp` → customer `daily_jar_limit` default 10) + `assert_fulls_within_expected` raising 422 `QTY_EXCEEDS_ORDER`. Enforcement points: `pod_complete` pre-transition when `fulls_given` supplied, `triple_commit` after replay + version fence, sync via pod/triple delegation, `mark_daily_delivery`, daily-sheet commit rows. Schemas `PodIn`/`TripleIn` gain `le=100`. Extra jars: donor-app extra order (new stop in rider/vendor route, its own OTP), `create_quick_order`, counter-sale tx.
  2. **Refill-off (046 + `customer_rate_repo.py`, `catalog.py`, `dispatch_service.ensure_profile`, `order_service.py`, `subscription_service.py`, `scheduler.py`)**: `vendor_supports_refill` = assigned vendor's profile flag (missing profile/column → False; unassigned → True legacy, with zone-vendor check in order create). Anon catalog container-only; authed catalog omits refill unless flag=1. SKU defaults container-first everywhere.
  3. **Advance derive (`ledger_repo.py`, `payment/dues_and_refunds.py:apply_advance_locked`, pod/cash_post/mark_daily/daily-sheet/record_payment_days)**: `ledger.advance_paise` balance + `ledger_events.d_advance` (probe-tolerant SQL: legacy statement shapes unchanged when `d_advance=0` or columns absent). Waterfall at every cash-posting point: order → past dues → advance credit; PoD completion posts any unpaid remainder to dues once (`order:{id}` ref fence) then auto-applies advance (payment row `method='cod'`, `provider_ref='advance:{order_id}:…'`). Legacy `paid_through_date` honoured in daily-sheet charge waiver + postpaid dues skip; never double-waived with advance consumption at the same charge.
  4. **Margin (`customer_rate_repo.platform_margin_paise`/`margin_per_jar_for_user`, `order_service.create`, `order_repo.insert`, admin recon/config)**: config key `platform_margin_paise` (0–2000, admin PATCH validated + Config-page card). Applies iff no `vendor_customer_rates` row AND `created_via != 'vendor'` AND assigned vendor present. Snapshot `orders.platform_margin_paise = per_jar × n`; recon `platform_margin_today_paise` (delivered today) shown on admin Finance.
  5. **Daily Sheet stepper (`daily_sheet_screen.dart`)**: `_step` 0 Review (saved totals + how-to) → 1 Entries (existing grid; per-row Tender Cash/UPI toggle + Collected ₹field via row `collectedCtrl`) → 2 Commit (totals, dirty count, guest section, Save). `DewPipeline(at: _step+1)` under the app bar; controller payload keys unchanged except `payment_mode ∈ cash|upi`, `collected_paise` = entered cash, `dues_collected_paise=0`.

- Shared UI Unification, DewFlow Odometer & First-Order Sync (`refactor/shared-ui-odometer-order-sync`, 2026-12-18, ADR-300):
  1. **Buttons/press (`packages/shodasha_ui`, 3 apps)**: `AppPressWrap` (promoted `_PressSinkWrap`) is the single Listener+`AnimatedScale` press primitive reused by `AppButton`, `AppGradientButton` (now `expand`/`height`, canonical primary pill), `_StepperIconButton`, `AppIconButton`, `BubbleIconButton`/`_GroupActionButton`; donor `PressScale` deleted (`QtyStepper` rebuilt on `AppPressWrap`), vendor `_PressableStopCard` rebuilt on it at `0.985`. Standalone raw `Outlined/FilledButton` sites (~13) -> `AppButton`; inline row `TextButton`s and the subscription date-picker trigger remain raw by design.
  2. **Auth chrome (`packages/shodasha_ui/lib/src/widgets/auth_chrome.dart`)**: `AuthScaffold` (safe-area/keyboard scroll/min-height/content-cap/`AnimatedSwitcher`, builder receives minHeight) + `AuthWelcomeView`/`authLogoHero`/`AuthWelcomeHeader`/`AuthPromiseRow`/`AuthFieldLabel`/`authFieldDecoration`/`AuthPhonePrefix`/`AuthErrorPanel` (tabular mm:ss wait)/`RateLimitTicker` mixin (1s `startRateTimer(isLocked)`, cancels in mixin `dispose`)/`showAuthSupportSheet` (tel/wa.me via `url_launcher`, footer Gradient+secondary). All 3 auth screens keep constructors/mode enums/submit closures/validators/keys; donor support now opens the shared sheet instead of `showAppDialog`.
  3. **DewFlow odometer (`dew_flow.dart`)**: `_tokenize` assigns digit places from units (fractional negative), non-digit runs render as single static `Text`; `_measureSlot` caches TextPainter `0..9` max width + strip line height per `(style, scaler)`; `_DigitColumn` holds one `AnimationController` (`220ms + |place|*20ms`, `AppMotion.easeOut`), strip = one multiline `Text` (`0..9,0..9`) in `ClipRect`+`OverflowBox`, `Transform.translate(-(pos%10)*slotH)`; `didUpdateWidget` retargets from current fractional `_pos` along global direction (euclidean mod-10), so rapid taps/reversals never restart from a boundary. Outer `AnimatedSize` (220ms `centerRight`) now fires only on length/separator/sign change. Callers unchanged (`AppStepper`, badges, money/count sites).
  4. **First order (`user_app_donor` `api_client.dart`, `workers/api`)**: `createQuote`/`subscriptionEstimate` -> `send(..., retryPost: true)`; `_cachedMapGet(path, {authed})` scopes authed keys by `_tokenFingerprint()` and uses `maxAttempts: cached == null ? 3 : 1`; `catalog()` passes `authed: hasToken` (anon when logged out, windows unchanged); `BookingController.resetUserScoped()` nulls `rates`/`ratesError`/`ratesOffline`. Backend: `QuoteOut.rate_version` (+ `q["rate_version"]` in `quotes.py`, hashed with `pricing.RATE_VERSION` directly — `Settings` has no `rate_version` field); `order_service` comparison against the same constant unchanged.
  5. **Request/response note**: authed `GET /v1/catalog` now reachable from the donor app (custom rates + refill SKU omission + `Cache-Control: private, no-store`); anonymous catalog behavior unchanged.

- Stepper Motion Fix, Vendor-Customer Verification/App-Join Sync & QA Trio (`2026-12-18`, ADR-299):
  1. **Shared Stepper & Step Choreography (`packages/shodasha_ui`, `apps/user_app_donor`)**: `_FlowColumn` (`DewFlow` inside `AppStepper`/`QtyStepper`) tracks a monotonic `_rev` counter on `ValueKey('${char}:$_rev')` with symmetric `220ms` (`AppMotion.normal`) and full `±1.0` vertical line-height travel inside `ClipRect`, preventing digit overlap and rapid-tap key collisions; `AppStepContainer` (`app_sheet.dart`) positions exiting steps out of layout flow (`Positioned(top:0, left:0, right:0)`) with non-overlapping fade intervals (`0.65..1.0` exit, `0.30..1.0` enter) so `AnimatedSize` tracks `currentChild` smoothly without collapsing; `BookingSheet` (`at: _step + 1`) and `PlanBuilderSheet` (`at: 1 : 2`) align with 1-based `DewPipeline`.
  2. **Vendor-Customer Verification & App-Join Sync (`workers/api`, `apps/rider_app`, `apps/vendor_app`)**: `UserRepo.claim_precreated_user()` backfills 4-digit `delivery_otp`/`pod_otp` onto any open `orders` and `pending` `stops` when an offline vendor customer registers in `user_app_donor`. Offline customers (`is_offline_customer=1`) remain OTP-free (`mark_daily_delivery` and `commit_daily_sheet` settle existing `pending` stops instead of duplicating `seq=99`); once app-joined (`is_offline_customer=0`), `mark_daily_delivery`/`commit_daily_sheet` block bypassing pending order stops (`APP_CUSTOMER_PENDING_STOP`), `record_counter_sale` blocks OTP-less rider counter sales (`APP_CUSTOMER_OTP_REQUIRED`), and `RiderCustomersScreen` uses `POST /v1/rider/customers/{id}/quick-order` (`RiderService.create_quick_order`) → `PodSheet` OTP handover. `OrderRepo.list_by_user`/`delivered_stats`/`OrderService.detail` merge `vcs:`/`vstop:` vendor-recorded deliveries (and fix `delivered_stats` on `items, n`).
  3. **QA Trio Seed (`workers/api/scripts/seed_qa_trio.py`, `workers/api/qa_trio_seed.sql`)**: Idempotent seed for dummy Vendor (`+919000000102` / `222222`), assigned User (`+919000000101` / `Water@123`, `assigned_vendor_id='qa-vendor-1'`), and assigned Rider (`+919000000103` / `333333`, `assigned_vendor_id='qa-vendor-1'`).

- Dew + Ink UI/Motion Upgrade (`feat/ui-motion-ink-dew-upgrade`, 2026-12-17, ADR-298):
  1. **Shared primitives (`packages/shodasha_ui`)**: `AppIcon`/`AppIcons` (Lucide) -> every app icon; `DewBeadSurface` (5-layer bead) inside `AppGradientButton`/`AppButton`/`AppSwitch`/`AppStepper`/`AppToast`; `InkSurface`/`InkSegmentedBar`/`InkMenuButton`/`showInkPopover` for filter rails & menus; `AppStepContainer` (top-aligned step morph) + `AppReveal` (conditional fields) + `AppSheetDisposeScope` (post-exit-animation controller disposal) compose inside `AppSheet` (sticky `footer`, `sheetAnimationStyle` 220ms/180ms); `DewFlow` rolls every changing number, `DewPipeline` pours multi-step progress.
  2. **Vendor (`apps/vendor_app`)**: sheet controllers wrapped in `AppSheetDisposeScope` (daily guest, RTO fail, duty stockout, profile, riders add, customers MarkDaily/PaymentDays/Subscription); toasts fire before pops (`placed_sheet` stays open while orders remain, customers delete); `StopsController` offline-PoD notice is info-toned and `StopDetailScreen._onChange` defers `clearNotice` post-frame; `HandoverSheet` steps via `AppStepContainer`+`DewPipeline` with post-transition OTP focus; segment choices via `InkSegmentedBar`.
  3. **Rider (`apps/rider_app`)**: `PodSheet` gains in-sheet `_PodSheetMode.paymentDays` (no nested sheet; `_recalcCash` shared by days field + settle switch; save toasts then pops whole sheet); `_CollectDuesSheet` rebuilt on `AppSheet.footer`; `RiderCustomersScreen._load({silent})` keeps list mounted on background refresh; `DeliveryScreen` progress `Wrap` is full-width with `TweenAnimationBuilder` bar and `InkSegmentedBar` Pending/Completed filter; `TrackingStatusPill` renders only for actionable/degraded states; PoD success toast built from `onSuccessDetail(cashPaise, empties)`.

- COD-Only Across Apps & Rider Money POS (`2026-12-17`, ADR-297):
  1. **Customer Cash Dues Request (`apps/user_app_donor`, `workers/api`)**: Customer taps `Pay dues` in `DonorWalletScreen` (`WalletController.requestDuesPickup()`) or `SubscriptionScreen` (`SubscriptionController.payDues()`) -> `POST /v1/billing/dues/request` (`DuesCollectionService.request_cash_pickup()`) creates a `dues_collection_requests` row (`045_dues_collection_requests.sql`) for live `ledger.dues` and returns a 4-digit settlement code shown only to the customer via `GET /v1/ledger/me` and `GET /v1/billing/dues`. `BookingSheet` (`_payStep`), `login_screen.dart`, and `ReturnSheet` operate strictly Cash on Delivery / Cash on Pickup.
  2. **Rider Money POS & Ecosystem Sync (`apps/rider_app`, `apps/vendor_app`, `apps/admin_app`, `workers/api`)**: `RiderShell` adds a 4th tab `Money` (`RiderMoneyScreen` + `RiderMoneyController`) fed by `GET /v1/rider/money` (`pickup_requested` / `unpaid` / `paid_today` customer rows, summary KPIs, receipts; code masked from rider reads). Submitting `_CollectDuesSheet` calls `POST /v1/rider/money/collect` -> `DuesCollectionService.collect_dues_cash()`, validating `on_duty`, vendor ownership, `0 < amount_paise <= live ledger.dues`, and 4-digit `verification_code` before atomically decrementing `ledger.dues`, crediting `vendor_profile.in_hand`, recording `dues_cash_receipts` + `audit_log`, closing open requests, and invalidating `vendor-analytics`. Vendor `DailySheetScreen` & Rider `RiderCustomersScreen` expose only Cash / Udhaar, `VendorFleetMixin.collect_customer_dues` shares `DuesCollectionService`, and Admin `FinancePage` renders live `dues_collections` from `GET /v1/admin/reconciliation`.

- Cross-Platform UI, State Machines, Tap Targets & Auth Hardening (`2026-12-16`, ADR-296):
  1. **Web Auth, RPC & State Contracts (`apps/admin_app`, `workers/api`)**: `[SH:status:code]` wire encoding (`worker-errors.ts` + `parseWorkerApiError`) preserves Worker status/codes across TanStack Start RPCs; `session-core.server.ts` deduplicates refresh via module-level `inflightRefreshes` Map; `worker-client.server.ts` retries post-refresh with `tokenOverride`; Vendor & Admin cookie stores are strictly isolated; `adminMeStatusServer` distinguishes `"unauth"` vs `"network"`; `use-cursor-pages.ts` refreshes pages in place via `pagesRef` + `dataUpdatedAt`; `GET /v1/admin/vendors` returns `u.suspended, u.created_at`; `useLiveFleet()` issues one WS ticket per connect with bounded backoff; Zone/Config edits use `adminPatchServer` (`PATCH`).
  2. **Mobile State Machines & Accounting (`packages/shodasha_core`, `apps/{user_app_donor,vendor_app,rider_app}`)**: `HttpTransport` restricts refresh to `401` and enforces HTTPS in release; `RiderShell`/`TrackingService` use `_dutyEpoch` stale-poll guards, single-flight permission primer, full `LocationPingBuffer` drain, and unauth WS abort; `Vendor` `DailySheetController` commits `collected_paise=0` on `udhaar`/`advance`, `StopsController` exposes `lastWasNetwork` + `noticeIsError`, `DutyController` reads `earnings()['in_hand']` + `_updating`; `Customer` `AuthController` rotates expired tokens pre-`authenticated` and clears `shodasha.damage_agreement_v1`, `DonorOrdersScreen` wires `setQuery`/`filteredOrders`, `BookingSheet` + `TrackingScreen` + `SubscriptionScreen` align COD/UPI toggle, real slot rescheduling, and `Pay dues` CTA.
  3. **Shared UI, Tap Targets, Overflows & Confirmations (`packages/shodasha_ui`, apps)**: `LiquidGlassNavBar` pairs `kPureClearLiquidFinish` with a non-blocking bottom `#F8FAFC` gradient scrim; shared icon/stepper controls enforce `48dp` (Flutter) and `44px` mobile / `32px` desktop (`Button` in `admin_app`); `AppSheet` adds `Scrollbar` + `onDrag` + keyboard-safe `maxHeight` and `PodSheet` pins primary CTAs in `AppSheet.footer`; `ConfirmDialog` (`admin_app`) + `showConfirmSheet` (Flutter) guard all destructive/financial actions.

- Production Deploy ADR-291..294 (`main` @ `23381ec`, 2026-12-16, ADR-295): gateway `869e98fc`, vendor `998038c0`, rider `8f090cbc`, admin `d392b64d`, user `d52a3c89`, ops `23a3ac5e`, admin app `1dfbdc9f`; live: health 200, unauth admin/vendor/analytics/rider via gateway `401`, catalog public `200`, admin app `307`→login. Flutter app rebuilds still required for POS tabs/gateway defaults.

- Commit/Merge & Gateway Authz Verification (`main`, 2026-12-16, ADR-294):
  1. **Repo**: `054-customer-source-separation` (`f26a73e`) merged `--no-ff` to `main` (`3d694bc`), pushed. Worker deploys pending owner `wrangler login` (ambient token lacks Workers Scripts write).
  2. **Gateway routing (`entry_gateway.route_binding_for_path`)**: segment-aware `_seg()` prefixes — `/v1/admin|auth/admin|refunds` → `WATER_ADMIN`, `/v1/vendor|auth/vendor` → `WATER_VENDOR`, `/v1/rider|auth/rider` → `WATER_RIDER`, `*/tracking/*` + order tracking → `WATER_TRACK`, else `WATER_USER`; lookalikes (`/v1/administrator`) fall through to user worker. Gateway performs no authentication: per-worker session/role/suspended checks + HMAC WS tickets are the authz boundary (live: unauthenticated admin/vendor/rider through gateway → `401 UNAUTH`).
  3. **TLS/topology**: client→`*.workers.dev` TLS terminates at Cloudflare edge (verified); gateway→role workers via internal service bindings (no public plaintext hop). Residual risk: origin workers still directly reachable at their `workers.dev` URLs until custom-domain ingress lands — authz applies there too.

- Phase 2 Backend: Day-Rollup Read Model, Jittered Cache & Gateway Hardening (`054-customer-source-separation`, 2026-12-16, ADR-293):
  1. **Rollup writes**: `pod_complete()` (`services/vendor/routes.py`, inside `WRITE_LOCK` before commit), `_record_counter_sale_tx()` + `commit_daily_sheet()` customer stops (`sheet_and_analytics.py`) -> `bump_vendor_rollup()` (`services/vendor/rollup.py`) delta-upserts `vendor_day_rollup` (044) and `memo.invalidate_prefix("vendor-analytics:{vendor}:")`. Replay/idempotent-counter paths return before the bump (no double-count).
  2. **Rollup reads**: `analytics_dashboard()` probes `vendor_day_rollup_columns()` — present: one indexed `day BETWEEN` scan feeds the same totals/buckets + the customer/subscription/dues batch stmts; absent: legacy stops+counter aggregation. Result cached under `vendor-analytics:{vendor}:{days}` as `(version, payload)` with `memo.set_jittered(30s)`; fill discarded if `memo.version` moved mid-compute.
  3. **Gateway (`entry_gateway.py`)**: `_limit_for_path()` buckets per IP — `/v1/auth/*` 60/min, tracking 900/min, default 300/min; `Content-Length > 2MB` -> `413` before routing to role bindings.

- POS UI Redesign Phase 1, Gateway-Only Apps & Rider Abort Fix (`054-customer-source-separation`, 2026-12-16, ADR-292):
  1. **Vendor Shell (`apps/vendor_app/lib/features/shell/vendor_shell.dart`)**: 5 tabs `Today(0) · Money(1) · Customers(2) · Riders(3) · More(4)`; `CustomersScreen`/`RidersScreen` are tab bodies (was: pushed from More), `RouteScreen.onOpenCustomers` → `_selectTab(2)`, Support pushed from `MoreHubScreen` (`onOpenSupport` tile); off-duty lock only gates Today, Money CTA still `_selectTab(1)`.
  2. **Gateway/Ws routing (all Flutter apps)**: default `SHODASHA_API_BASE` = `https://water-gateway.adityathakur452007.workers.dev` (`/v1` suffix conventions unchanged); vendor/rider `issueTrackingWsTicket()` caches `ws_origin` and `trackingWsUri()`/`wsTrackingUri()` prefer it (track worker) because service bindings can't forward WS upgrades; user app already honored `ws_origin`.
  3. **Tracking abort guards**: rider `tracking_service.dart` + vendor `tracking_controller.dart` `_connectWs()` capture `_wsGen` (incremented in `_closeWs()`); stale-generation `onDone`/`onError`/late connects are ignored/closed; `WebSocket.connect().timeout()` failure closes the eventually-connected socket; rider `RiderShell._loadRoute()` is single-flight via `_routeInFlight`.
  4. **Admin vendor charts**: `GET /v1/admin/vendors/{id}/detail` (`AdminReadRepo.vendor_detail()`) now includes `daily_series` (30d, route stops/jars + counter jars/cash/upi merged by date in the same batch) → `VendorCharts` (`vendor-charts.tsx`, recharts stacked bars + origin ranked bars) atop `VendorDetailPanels`.

- Vendor Ops Excel Ledger, Subscriptions, Rider Sync & Unslop Analytics (`054-customer-source-separation`, 2026-12-16, ADR-291):
  1. **Backend (`workers/api`, `services/vendor/sheet_and_analytics.py`)**: `PUT /v1/vendor/customers/{customer_id}/subscription` (create/edit/pause/cancel plan on existing vendor-owned customers) -> `upsert_customer_subscription()`; `GET /v1/vendor/daily-sheet?date=` -> `get_daily_sheet()` (directory rows + today's done stops + `vendor_counter_sales` + custody totals in one `conn.batch`); `POST /v1/vendor/daily-sheet/commit` -> `commit_daily_sheet()` (≤200 rows, today−7d window, one `WRITE_LOCK` tx writing `stops`, `ledger` events via `ledger.build_event_stmts()`, `_record_counter_sale_tx()` rows, and `vendor_profile.in_hand` increments, idempotent via `vendor_counter_sales.idempotency_key`); `GET /v1/vendor/analytics?days=7|14|30` -> `analytics_dashboard()` (one batched roundtrip; daily cash/UPI bars, guest/extra/subscription/app jar split, vendor vs Shodasha customers, new-in-window vs prev window, outstanding dues, `in_hand`).
  2. **Vendor App (`apps/vendor_app`)**: `DailySheetScreen` (`features/daily_sheet/`, Excel grid with steppers + guest/extra rows + sticky totals -> `DailySheetController.commit()`) and rebuilt `EarningsScreen` (`EarningsController` holds `VendorAnalytics` + 7D/30D toggle; one cobalt cash-vs-UPI `_CollectionBarChart`, `_CustomerSplitBar`, collection-mix rows) per `unslop` (quiet chrome, tabular figures). Customer detail sheet -> `_openSubscriptionSheet()` -> `CustomersController.upsertSubscription()`; toasts are shown before sheet pops and sheet-owned controllers are not disposed on future completion (exit animation still rebuilds fields).
  3. **Rider App (`apps/rider_app`)**: `GET /v1/rider/customers` -> `RiderCustomersScreen` (`Vendor customer · No OTP` vs `Shodasha customer` badges on stop cards in `DeliveryScreen`); `POST /v1/rider/counter-sale` records OTP-free extra/guest jars into `vendor_counter_sales` (`recorded_by_role='rider'`), which flows into vendor `in_hand`/analytics.
  4. **Admin (`apps/admin_app`)**: `POST /v1/admin/users` (`admin_create_customer()`) with explicit `created_via` (`app|vendor`) + `vendor_id` + optional subscription -> `AddCustomerDialog` on `/dashboard/users` (origin dropdown, vendor select, rates).
  5. **D1 (`043_vendor_counter_sales.sql`)**: `vendor_counter_sales` ledger + `idx_vcs_vendor_date`, `idx_vcs_customer_date`, `idx_users_vendor_role_created` (applied on remote `shodasha`).

- Vendor-Entered vs App-Signup Customer Origin Separation (`054-customer-source-separation`, 2026-12-16, ADR-290):
  - **Immutable Provenance (`042_customer_origin.sql`)**: `users.created_via` (`'app' | 'vendor'`) + `users.created_by_vendor_id` permanently record who created a customer row; `VendorFleetMixin.add_customer()` sets `'vendor'` + `vendor_id` for new offline customers, while `UserRepo.claim_precreated_user()` flips only `is_offline_customer = 0` on app signup.
  - **Vendor App (`apps/vendor_app`)**: `More Tools -> Customers` (`CustomersScreen`, backed by `GET /v1/vendor/customers` -> `today_customers()`) filters by `All` / `Vendor-added` / `App users` and renders `_CustomerOriginBadge` (`Offline · Added by you`, `Vendor-added · App`, `App user`).
  - **Admin Dashboard (`apps/admin_app`)**: `/dashboard/users` (`GET /v1/admin/users?source=vendor|app`) and `/dashboard/users/$userId` show `Vendor · Offline` / `Vendor · App` / `App signup`; `/dashboard/vendors/$vendorId` (`AdminReadRepo.vendor_detail()`) renders a `Customers` panel separating vendor-entered (`offline` vs `claimed`) from app-assigned customers.

- Opaque White Sheets/Toasts/Steppers & Admin Access Update (`053-white-sheets-opacity-fix`, 2026-12-16, ADR-289):
  - **Opaque Sheet Root (`packages/shodasha_ui/lib/src/widgets/app_sheet.dart`)**: `showAppSheet()` now configures `showModalBottomSheet(..., backgroundColor: ShodashaTheme.surface, clipBehavior: Clip.antiAlias, shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(ShodashaTheme.radiusSheet))))` so every caller (`PlanBuilderSheet`, `_CheckoutSheet`, `ReturnSheet`, `_AddressFormSheet`, `RatingSheet`, `_ComplaintFormSheet`, `_PauseSheet`, `_CancelSheet`, `donor_shell.dart`, `home_delivery_cards.dart`, `privacy_policy_screen.dart`, and `AppSheet` callers) renders on an opaque `#FFFFFF` surface.
  - **Nav-Only 0-Opacity Glass (`glass_host.dart`, `liquid_glass_nav_bar.dart`, `app_toast.dart`, `app_controls.dart`)**: `ShodashaGlassHost` defaults to `GlassFinish.regularLight` (`minLabelContrast: kTextContrastAA`), isolating `kPureClearLiquidFinish` (`0x00FFFFFF`) to `LiquidGlassNavBar`; `showAppToast`, `AppStepper`, `DonorOrderCard`, and `_DoubleBezelCard` render solid opaque fills.
  - **Admin D1 Access**: `+917828442476` and promoted `+919302190067` authenticate via `POST /v1/auth/admin/login` -> `AuthService.code_login(..., expected_role="admin")` against `access_codes`.

- Platform SQL, UUIDv7, Single-Use WS Tickets & Cross-App Real-Time UI (`feature/perf-ssdlc-nav`, 2026-12-16, ADR-288):
  - **UUIDv7 + SQL Indexes (`041_perf_uuid7_and_indexes.sql`, `app/core/ids.py`)**: Monotonic RFC 9562 `new_uuid7()` 32-char lowercase hex PKs across `order_repo`, `ledger_repo`, `payment_repo`, `dues_and_refunds`, `session_repo`, `user_repo`, `dispatch_service`, `auth_service`, `tracking_service`, `db_utils`; composite D1 indexes (`idx_order_events_to_state_created`, `idx_users_role_active`, `idx_routes_date`, `idx_stops_route_rider_status`, `idx_stops_rider_route_seq`, `idx_payments_status_created`); removed unindexable `substr()` predicate in `tracking_repo.list_admin_fleet_snapshot` (`EXPLAIN QUERY PLAN` verified zero `SCAN e`/`SCAN u`/`SCAN s`).
  - **N+1 Batching & Warm Isolate Memo**: Grouped dispatch/repool/dues/payment/subscription queries (`admin_dispatch_route`, `suspend/reactivate` user batch `UPDATE`, `paid_sums_for_orders`, `dues_posted_for_orders`, `least_loaded_vendor`), parallel `asyncio.gather` shard hydration in `tracking_service.py`, and 30s TTL isolate `memo.py` caching on `get_tracking_policy()`.
  - **SSDLC WS Tickets + Customer Order Stream**: Single-use 60s HMAC tickets (`POST /v1/rider/tracking/ws-ticket`, `POST /v1/vendor/tracking/ws-ticket`, `POST /v1/orders/{order_id}/tracking/ws-ticket`) binding `order_id`; raw `?token=` WS auth rejected (`401`/`403`); `TrackingShardDO` supports `order:<id>` WebSocket tag fan-out + `POST /internal/order-event`.
  - **Cross-App Navigation & UI Perf**: `apps/admin_app` (`RiderDetailPanel` `<Link>` deep links to `/dashboard/vendors/$vendorId` and `/dashboard/orders/$orderId`, live fleet count badge in `nav-main.tsx`), `apps/vendor_app` (`RidersScreen` header live map + freshness badges, `RepaintBoundary` on `FlutterMap`/tiles), `apps/rider_app` (coordinate-first navigation + signed WS ticket), `apps/user_app_donor` (`GET /v1/orders/{id}/tracking`, `order:<id>` WS stream + 60s fallback poll, `RepaintBoundary` tracking cards).

- Live Rider Tracking Ecosystem (`feature/live-rider-tracking`, 2026-12-16, ADR-287):
  1. **Rider App (`apps/rider_app`)**: `RiderShell._loadRoute()` -> `ApiClient.getTodayRoute()` (`tracking_policy` embedded in `routes_today()`) + `ShiftScreen` duty actions (`setDuty` / `setTrackingSession`) -> `RiderTrackingController.syncFromRoutePayload()` checks Rule 1A (`07:45–12:30` IST + grace, `on_duty`, `tracking_armed`, `>=1` pending stop). When eligible, starts `flutter_foreground_task` persistent notification + `Geolocator` adaptive stream (`10s`/`25m` moving, `45s` stationary) -> WebSocket `/v1/rider/tracking/ws` (primary) or `POST /v1/rider/tracking/ping` (HTTP fallback), queuing up to 100 points offline in `LocationPingBuffer` (`takeLatestAndPrune()` restores latest fix first on reconnect).
  2. **Backend & Multi-Worker Gateway (`workers/api`)**: `entry_gateway.py` (`water-gateway`) routes `/v1/rider/*`, `/v1/vendor/*`, `/v1/admin/*`, `/v1/*/tracking/*`, `/v1/*` via Cloudflare Service Bindings (`WATER_TRACK`, `WATER_VENDOR`, `WATER_RIDER`, `WATER_ADMIN`, `WATER_OPS`, `WATER_USER`) + isolate token-bucket rate limits. `app/api/ws_edge.py` authenticates D1 Bearer / HMAC WS tickets and forwards WS upgrades to `TrackingShardDO` (`shard-{hash(vendor_id) % N}`) in `water-track` (`entry_track.py`). `TrackingShardDO` (`durable_objects/tracking_shard.py`) validates sequence/rate/jumps, stores latest coordinates in DO SQLite `rider_live_state`, fans out tagged WebSocket Hibernation deltas (`"admin"`, `"vendor:<id>"`, ready for `"order:<id>"`), and schedules `alarm()` every `tracking_d1_flush_s` (30s) to batch-flush dirty state into D1 `rider_live_status` (`040_live_tracking.sql`).
  3. **Admin Dashboard (`apps/admin_app`)**: `LiveFleetView` (`/dashboard/live`) uses `useLiveFleet()` (`GET /v1/admin/tracking/live` + multi-shard WS `wss://.../v1/admin/tracking/ws?ticket=...&shard=i` with 20s poll fallback) -> `FleetMap` (`maplibre-gl` GeoJSON cluster source mutated via `src.setData()` without rebuilding map/page, falling back to `FleetTable`), `FleetFilters`, `RiderDetailPanel`, and `/dashboard/config` `TrackingPolicyCard` (`GET/PATCH /v1/admin/config/tracking`).
  4. **Vendor App (`apps/vendor_app`)**: `VendorShell` owns `VendorTrackingController` (started only when `onDuty` + foreground) connecting to `/v1/vendor/tracking/ws` + `GET /v1/vendor/tracking/live` (20s poll fallback) -> `RouteScreen` live fleet strip -> `VendorFleetMapScreen` (`flutter_map` + List fallback). `StopDetailScreen` -> `StopsController.assignRider()` -> `POST /v1/vendor/stops/{stopId}/assign-rider` via `showAssignRiderSheet()` + live freshness & Track link.

- CI/CD Flutter SDK Pin Alignment (`052-ci-flutter-sdk-pin`, 2026-12-14, ADR-286):
  1. `.github/workflows/ci.yml` (non-`main` pushes & PRs) and `.github/workflows/release.yml` (`main` pushes): `subosito/flutter-action@v2` now pins `flutter-version: "3.50.2"` (Dart `3.14.2`) with `cache-key: ${{ matrix.app }}-3.50.2-...` so `flutter pub get`, `flutter analyze`, `flutter test`, and APK builds match the workspace's `sdk: ^3.13.0` / `flutter >= 3.47.0` constraint across `user_app_donor`, `vendor_app`, and `rider_app`.

- Pure 0-Opacity Liquid Glass & Motion — Navigation Bar Only (`050-pure-liquid-navbar`, 2026-12-14, ADR-284):
  1. `packages/shodasha_ui`: `glass_host.dart` (`ShodashaGlassHost`, `kPureClearLiquidFinish`, `kShodashaWaterRipple`) -> `liquid_glass_nav_bar.dart` (`LiquidGlassNavBar`) renders a full-width docked `GlassSurface(borderRadius: BorderRadius.zero, labelled: false, finish: kPureClearLiquidFinish, ripple: kShodashaWaterRipple)` with horizontal pointer-scrubbing and pure spring-eased `_AnimatedWaterFillIcon` / `AnimatedScale` / `AnimatedSlide` motion (no pill, no `GlassTravel`).
  2. `packages/shodasha_ui`: `app_gradient_button.dart`, `app_controls.dart` (`AppSwitch` -> `Switch.adaptive`, `AppStepper` -> `-`/`+` `InkWell` + `DewFlow`), `app_toast.dart`, `app_sheet.dart` (`showAppSheet` -> `showModalBottomSheet`, `showAppDialog` -> `showDialog` `AlertDialog`), and `liquid_glass.dart` (`BubbleIconButton`, `BubbleIconGroup`, passthrough `DewScrollEdge`) render zero `g1455` glass.
  3. `apps/{user_app_donor,vendor_app,rider_app}`: `DonorShell`, `VendorShell`, and `RiderShell` mount `bottomNavigationBar: LiquidGlassNavBar(...)` directly without outer `DewScrollEdge` / `SafeArea(top: false)` so the 0-opacity liquid glass bar spans the full bottom edge across all 3 apps.

- DB-Driven Payment Accuracy, Dynamic Rates & Collection Caps (`047-payment-module-accuracy`, 2026-12-11, ADR-283):
  1. `workers/api/src/app/api/v1/catalog.py`: authenticated `GET /v1/catalog` always returns `private=True` -> `apps/user_app_donor` (`customer_home_screen.dart`, `donor_shell.dart`, `plan_builder_sheet.dart`, `booking_sheet.dart`) refreshes live `CatalogRates` on Home init/resume and pricing sheets without hardcoded `2800`/`3000`.
  2. `workers/api/src/app/repositories/customer_rate_repo.py:set_customer_rates()` -> `reprice_pending_orders()` dynamically updates pending unpaid COD `orders` when vendor custom rates change; `order_repo.py:_post_postpaid_dues()` skips `d_dues` while `paid_through_date >= win_day`.
  3. `workers/api/src/app/services/vendor/routes.py` (`today_route()`, `_owned_stop()`, `pod_complete()`), `fleet_and_profile.py` (`today_customers()`, `add_customer()`, `mark_daily_delivery()`, `record_payment_days()`), and `rider_service.py:routes_today()`: batch-load `vendor_customer_rates`, `payments`, and `ledger_events` (`dues_posted`), emit `order_amount_due`, `past_dues`, `amount_due`, `daily_rate_paise`, and reject `cash > max_cap` with `422 ValidationError`.
  4. `apps/vendor_app` (`route_controller.dart`, `route_screen.dart`, `stop_detail_screen.dart`, `handover_sheet.dart`, `customers_controller.dart`, `customers_screen.dart`) & `apps/rider_app` (`handover_mode.dart`, `delivery_screen.dart`, `pod_sheet.dart`): render `remainingPaise` / `order + dues` split, `Advance Paid` / `Unpaid (Udhaar)`, and bounded cash inputs (`0..cap`).
  5. `apps/admin_app` (`leaderboards.tsx`, `vendors.tsx`, `vendor-detail.tsx`): format `vendor_profile.in_hand` with `rupees(...)` / `"Cash in hand"`.

- Liquid Glass (`g1455` + `kshv-dew`) Cohesive UI Rebuild (`feat/ui-elevation`, 2026-12-08, ADR-282):
  1. `apps/{user_app_donor,vendor_app,rider_app}/lib/main.dart`: calls `await precacheShodashaGlass()` (`GlassHost.precache()`) before `runApp(...)` and mounts one root `ShodashaGlassHost` inside `MaterialApp.builder` above `Navigator`.
  2. `packages/shodasha_ui/lib/src/widgets/`: `glass_host.dart` (`ShodashaGlassHost`, `AppLiveGlassRegion`), `dew_flow.dart` (`DewFlow`, `DewPipeline`, `DewStage`), `liquid_glass.dart` (`SkyWaterBackdropRegion`/`SkyWaterProxyPainter`, `DewScrollEdge`, circular `LiquidGlassIcon`, `BubbleIconButton`, `BubbleIconGroup`, calm `#FFFFFF` `LiquidGlassCard`), `liquid_glass_nav_bar.dart` (`GlassBar` + circular clear `GlassSurface` + `GlassTravel` + `GlassDropStretchDriver`), `app_gradient_button.dart`, `app_button.dart`, `app_toast.dart` (Overlay `GlassSurface` pill), `app_sheet.dart` (`showAppSheet` -> `showGlassSheet`, `showAppDialog` -> `showGlassDialog`, `showConfirmSheet`), `app_controls.dart` (`AppSwitch`, `AppStepper`).
  3. `apps/{user_app_donor,vendor_app,rider_app}`: shells wrap `LiquidGlassNavBar` in `DewScrollEdge(side: DewEdgeSide.bottom)` without `AnimatedOpacity` over glass tabs; `user_app_donor` (`address_screen`, `login_screen`, `support_screen`, `subscription_screen`, `subscription_sheets`, `booking_sheet`, `quote_confirm`, `tracking_screen`, `donor_profile_screen`, `plan_builder_sheet`, `donor_wallet_screen`, `home_delivery_cards`, `rating_sheet`, `privacy_policy_screen`, `incoming_order_sheet`, `my_orders_screen`, `donor_shell`) uses shared `showAppSheet`/`showAppDialog`/`showAppToast`/`DewFlow`/`DewPipeline`; `vendor_app` uses `BubbleIconGroup` (`RouteScreen`) and `AppSwitch` (`DutyScreen`); `rider_app` uses `DewFlow` (`DeliveryScreen`, `ShiftScreen`).

- Worker & D1 Performance Optimization (`main`, 2026-12-08, ADR-281):
  1. `039_perf_indexes_and_schema.sql` + `db_schema.py`: hot-path D1 indexes (`idx_orders_window_day`, `idx_orders_created_at`, `idx_users_vendor_active`, `idx_subscriptions_user_status`, `idx_stops_route_rider`) + per-isolate schema caching (`D1Conn` singleton; per-`id(conn._conn)` in SQLite tests).
  2. `services/vendor/{fleet_and_profile,routes}.py`: `today_customers()` (`32 -> 2` roundtrips), `earnings()` (`3 -> 1`), `today_route()` (`5 -> 2`).
  3. `services/rider_service.py:routes_today()` (`8 -> 3`), `repositories/customer_rate_repo.py:get_catalog_context()` -> `api/v1/catalog.py` (`5 -> 1`), `services/subscription_service.py:list()` (`4 -> 1`).
  4. `repositories/admin_read_repo.py` (`money_totals` `3 -> 1`, `created_at >= utc_floor` range bounds on `daily_series`/`on_time_series`), `api/v1/admin/{orders,vendors}.py`, `api/middleware.py` (`GET`/`HEAD`/`OPTIONS` skip `request.body()`), and `entry{,_ops,_admin}.py` (throttled `gc.collect(1)` to 1-in-16 requests).

- SSDLC Hardening, State Machine Alignment & Calculation Fixes (`feat/ui-elevation`, 2026-12-08, ADR-280):
  1. `038_ssdlc_custody_and_fixes.sql` + `user_repo.py:claim_precreated_user()` + `fleet_and_profile.py`: explicit `users.is_offline_customer` flag controls OTP bypass across `routes.py` & `rider_service.py`.
  2. `api/v1/vendor.py:SyncItemIn` + `state_machines.py:validate_delivery_resolution()` + `admin/vendors.py:vendor_capabilities()` + `admin/finance.py:reconciliation_close()` (IST + `pod.cash`).
  3. `rider_service.py:complete_stop()` checks `result.get("cash_posted")` before `cash_post` (no double `in_hand`); `subscription/billing.py:cancel()` skips `paid_through_date` & `unpaid_stop` entries.
  4. `vendor_app`: `route_controller.dart:RouteStop.remainingPaise` (`0` on `isSubscription || isAdvancePaid`), `route_screen.dart` (`Cancelled / Failed` section), `stop_detail_screen.dart` (`Cash collected` vs `Rider (Name) collected` vs `Udhaar`).
  5. `rider_app`: `shift_screen.dart` (`Cash collected today`), `pod_sheet.dart` (dynamic rate in `_openRiderPaymentDaysSheet`).
  6. `user_app_donor`: `plan_builder_sheet.dart` (`_loadCatalogSupport()` hides `20L Refill` when `supportsRefill == false`).

- Vendor & Rider Ops Overhaul (`feat/ui-elevation`, 2026-12-08, ADR-279):
  1. `workers/api/src/app/db/migrations/037_vendor_ops_and_cycles.sql` + `db_schema.py`: adds `users.is_archived`, `vendor_profile.supports_refill`, `subscriptions.{billing_cycle,paid_through_date,paid_days_count}`.
  2. `workers/api/src/app/services/vendor/fleet_and_profile.py` + `api/v1/vendor.py`: `delete_customer()` (dues-gated `409 DUES_PENDING`), `collect_customer_dues()`, `mark_daily_delivery()`, `record_payment_days()`, and unified IST `earnings()` (`rider_cash_today`, `vendor_cash_today`, `in_hand`).
  3. `workers/api/src/app/services/vendor/routes.py` + `rider_service.py` + `api/v1/rider.py`: `is_offline_customer` OTP bypass, `max_empties = max(jars_held, qty)`, `unpaid_today` -> `ledger.dues` (Udhaar), `is_advance_paid` zero-due gating, and `POST /rider/customers/{id}/payment-days`.
  4. `workers/api/src/app/repositories/customer_rate_repo.py:vendor_supports_refill()` -> `catalog.py`, `order_service.py`, `subscription_service.py` (`422 VENDOR_NO_REFILL`).
  5. `apps/vendor_app`: `customers_screen.dart` (Mark Today's Jar, Mark Days Paid, Delete Customer), `add_customer_sheet.dart` (`billingCycle`, `initialPaidDays`), `handover_sheet.dart` (offline OTP bypass, Udhaar toggle, unlocked `maxEmpties`), `earnings_screen.dart` (Rider/Vendor cash split).
  6. `apps/rider_app`: `pod_sheet.dart` (offline OTP bypass, Udhaar toggle, unlocked `maxEmpties`, `Mark Days Paid` sheet).
  7. `apps/user_app_donor`: `booking_controller.dart:CatalogRates.fromCatalog` + `featured_products.dart` (hides `20L Refill` when `supportsRefill == false`).

- Codebase Untangling, Shared Packages & Boundary Cleanup (`feat/ui-elevation`, 2026-12-06, ADR-278):
  1. `packages/shodasha_core` -> imported by `apps/{user_app_donor,vendor_app,rider_app}` and `packages/shodasha_ui`: owns `SessionStore`, `SecureSessionStore`, `loadOrCreateDeviceId`, `newIdempotencyKey`, `ApiException`, `HttpTransport`, `formatInr`, `rupees`, `depositDueRs`, `capChargeRs`, `formatDayOrDate`, `formatDateTimeWithDay`, `validateIndianMobile`, and `ShodashaSupport`.
  2. `packages/shodasha_ui` -> imported by `apps/{user_app_donor,vendor_app,rider_app}`: owns `ShodashaTheme`, `AppSpacing`, `AppMotion`, `AppleBouncingScrollBehavior`, `buildFriendlyErrorWidget`, `AppButton`, `AppGradientButton`, `AppIconButton`, `AppSheet`/`showAppSheet`/`showConfirmSheet`, `showAppToast`/`AppToastTone`, `SkyWaterBackdrop`, `LiquidGlassPageHeader`, `BubbleIconButton`, `LiquidGlassIcon`, `LiquidGlassCard`, `ShimmerSkeleton`, `BottomPadding`, `SectionHeader`, and `LiquidGlassNavBar`.
  3. `apps/{user_app_donor,vendor_app}/lib/features/auth/auth_api_impl.dart`: moved `ApiBackedAuthApi` out of `core/` into `features/auth/` (`core/` no longer imports `features/`); `vendor_app` `sync_controller.dart` no longer imports `stops_controller.dart`.
  4. Split `customer_home_screen.dart` -> `widgets/{home_allowance_widgets,home_delivery_cards}.dart`, `plan_builder_sheet.dart` -> `widgets/plan_builder_cards.dart`, and `route_screen.dart` -> `widgets/route_widgets.dart`.
  5. `workers/api`: `admin_read_repo.py` (`ist_today`) and `rider_service.py` (`_today`) delegate to `app.core.time_utils.ist_today_iso`.

- Rider App UI Elevation — Sky-Water Liquid Glass, `RiderShell`, `ShiftScreen` & State Machines (`feat/ui-elevation`, 2026-12-06, ADR-277):
  1. `apps/rider_app/lib/core/theme.dart` & `main.dart`: Sky-Water Blue palette (`#0EA5E9` / `#0284C7`), `AppMotion.easeOut` (`Cubic(0.23, 1.0, 0.32, 1.0)`), `CupertinoPageTransitionsBuilder`, `_AppleBouncingScrollBehavior`, `ErrorWidget.builder`, clamped `textScaler` (`0.85..1.35`), and `RiderShell` home.
  2. `apps/rider_app/lib/shared/ui/`: `rider_liquid_glass.dart`, `section_header.dart`, `app_gradient_button.dart`, `app_toast.dart` (`AppToastTone`), `app_sheet.dart`, `liquid_glass_nav_bar.dart` (`74dp` Apple liquid-circle bar), and `app_button.dart`.
  3. `apps/rider_app/lib/features/auth/login_screen.dart`: `_AuthViewState { welcome, form, submitting, rateLocked }`, full-viewport hero + 3 promise rows + `AppGradientButton` + `showAppSheet` help.
  4. `apps/rider_app/lib/features/shell/rider_shell.dart` -> `DeliveryScreen` (`RouteLoadState`) & `ShiftScreen` (`DutyToggleState`, `showConfirmSheet` for off-duty/logout) -> `PodSheet` (`_PodSheetMode { handover, cancel }`, `_PodSubmitState`, `AppSheet`, `showAppToast`).

- Vendor Welcome Hero Proportion & Balanced Layout (`feat/ui-elevation`, 2026-12-06, ADR-276):
  1. `apps/vendor_app/lib/features/auth/vendor_code_screen.dart:_buildWelcomeView()`: renders an enlarged, shadowless, borderless `Image.asset('assets/logo.png')` (`36%` viewport height, `200–290dp`) at the top (matching `user_app_donor`), headline + 3 promise rows in the middle, and `Login` + `Need help? Contact Admin` anchored at the bottom.

- Vendor Handover Cash Gating, Silent GPS & Clear PoD Errors (`feat/ui-elevation`, 2026-12-05, ADR-275):
  1. `workers/api/src/app/services/vendor/routes.py`: `today_route()` and `_owned_stop()` select `o.idempotency_key` -> `_stop_out()` emits `is_subscription`.
  2. `apps/vendor_app/lib/features/stops/{stop_detail_screen,handover_sheet}.dart`: gates `Cash Collected (₹)` and `Collect cash` behind `!isSubscription && paymentMode == 'cod'`; `_position()` never prompts or blocks (`getLastKnownPosition()` only if already granted); local `_submitting` + `try/catch/finally` ensures `Complete Delivery` shows loading/error state.
  3. `apps/vendor_app/lib/features/stops/stops_controller.dart:completePod()`: maps `404` on `/pod` to `'Wrong delivery OTP. Please check with customer and try again.'`.

- Vendor Daily-Only Subscription & Customer Account Sync (`feat/ui-elevation`, 2026-12-05, ADR-274):
  1. `apps/vendor_app/lib/features/customers/add_customer_sheet.dart`: removed `Alternate days` chip so vendor-started monthly plans use `Daily delivery` (`_schedule = 'daily'`) only.
  2. `workers/api/src/app/services/auth_service.py:AuthService.user_register()` -> `UserRepo.claim_precreated_user()` (`user_repo.py`): claims unpassworded vendor-precreated `users` rows on customer signup while preserving `assigned_vendor_id`, `addresses`, `vendor_customer_rates`, `subscriptions`, and `ledger_events`.

- Vendor Home Add Customer, Opaque `/unslop` Sheets & Bubble Liquid-Glass Homebar (`feat/ui-elevation`, 2026-12-05, ADR-273):
  1. `features/customers/{customers_screen,add_customer_sheet}.dart`: exported `showAddCustomerSheet()`, wrapped `_AddCustomerSheet` in `AppSheet` (fixing transparent sheet), and unslopped `_CustomerDetailSheet` spacing/proportions.
  2. `features/route/route_screen.dart`: wired `Add customer` bubble button in `VendorPageHeader` -> `showAddCustomerSheet()`.
  3. `shared/ui/liquid_glass_nav_bar.dart`: enlarged `74dp` bubble capsule + top specular glint arc + `Color.lerp` water-fill icon.

- Vendor Sky-Water Blue Palette Alignment (`feat/ui-elevation`, 2026-12-05, ADR-272):
  1. `apps/vendor_app/lib/core/theme.dart`: aligned `ShodashaTheme` brand tokens (`#0284C7`, `#0EA5E9`, `#93C5FD`, `#BAE6FD`, `#E0F2FE`) to the Sky-Water Blue gradient across all backdrops, buttons, toasts, and `LiquidGlassNavBar`.

- Vendor Motion & Craft Polish (`feat/ui-elevation`, 2026-12-05, ADR-271):
  1. `core/cascade.dart:CascadeScope`: `360ms` + `AppMotion.easeOut` (`Cubic(0.23, 1.0, 0.32, 1.0)`) + `0.08` stagger step.
  2. `features/route/route_screen.dart`, `features/stops/handover_sheet.dart`, `features/earnings/earnings_screen.dart`: `AnimatedSize` on `_extraRequestsBanner`, `Damage reason`, and `_errorMessage`; `_PressableStopCard` (`0.985` scale + haptic); `160ms` `AnimatedSwitcher` on hero figures (`MediaQuery.disableAnimationsOf` guarded).

- Vendor UI Elevation Milestone 3 (Complete) — `Earnings`, `Support`, `More`, `Duty` (+ SOS), `Sync`, `Customers`, `Riders` & `Profile` (`feat/ui-elevation`, 2026-12-05, ADR-270):
  1. `features/{earnings/earnings_screen,support/support_screen}.dart`: `EmeraldGlassBackdrop`, `VendorPageHeader`, `ShimmerSkeleton`, `LiquidGlassCard`, `SectionHeader`, `Scrollbar`, `116dp` bottom clearance, `tabularFigures`, `_SupportMode` enum, and `showAppToast`.
  2. `features/{shell/more_hub_screen,duty/duty_screen}.dart`: pruned `Stock` from `MoreHubScreen`, moved `Report Stockout (SOS)` into `DutyScreen` (`showAppSheet`), and replaced `AlertDialog`s with `showConfirmSheet`.
  3. `features/{sync/sync_screen,customers/customers_screen,riders/riders_screen,profile/profile_screen}.dart`: unified emerald glass headers, `ShimmerSkeleton`, `Scrollbar`, `showAppSheet`/`showConfirmSheet`, `showAppToast`, and explicit `_RidersLoadState` / `_ProfileLoadState` enums.

- Vendor UI Elevation Milestone 2 — `RouteScreen`, `PlacedSheet`, `StopDetailScreen` & `HandoverSheet` (`feat/ui-elevation`, 2026-12-05, ADR-269):
  1. `features/route/{route_screen,placed_sheet}.dart`: pruned AppBar `Search`/`Sync`/`SOS` and inline `Loading sheet`/`_moneyRow`/`_ledgerRows`; added `EmeraldGlassBackdrop`, `VendorPageHeader`, `ShimmerSkeleton`, `LiquidGlassCard` `Today's summary` (delivered jars + `AppGradientButton`), `_ExtraRequestsSheet` (`showAppSheet`), 3-line `_stopCard` (`tabularFigures`), `Scrollbar`, and `116dp` bottom clearance.
  2. `features/stops/{stop_detail_screen,handover_sheet}.dart`: `EmeraldGlassBackdrop`, `VendorPageHeader(showBack: true)`, `showAppSheet` RTO & Rider Cancel OTP sheets, `showAppToast`, and `HandoverSheet` (`_HandoverStep` state machine + `AnimatedSwitcher` + `AppGradientButton`).

- Vendor UI Elevation Milestone 1 — Emerald Liquid-Glass Design System, `VendorShell` & `VendorCodeScreen` (`feat/ui-elevation`, 2026-12-05, ADR-268):
  1. `apps/vendor_app/lib/core/theme.dart` & `main.dart`: emerald/mint palette (`#059669`, `#10B981`, `#ECFDF5`), `AppMotion.easeOut`, `CupertinoPageTransitionsBuilder`, `_AppleBouncingScrollBehavior`, `ErrorWidget.builder`, clamped `textScaler`.
  2. `apps/vendor_app/lib/shared/ui/`: `vendor_liquid_glass.dart` (`EmeraldGlassBackdrop`, `VendorPageHeader`, `EmeraldBubbleIconButton`, `LiquidGlassIcon`, `LiquidGlassCard`, `ShimmerSkeleton`, `BottomPadding`), `section_header.dart`, `liquid_glass_nav_bar.dart`, `app_gradient_button.dart`, `app_toast.dart` (`AppToastTone`), `app_sheet.dart` (`showAppSheet`/`showConfirmSheet`), and `app_button.dart`.
  3. `apps/vendor_app/lib/features/shell/vendor_shell.dart` & `features/auth/vendor_code_screen.dart`: `LiquidGlassNavBar` shell (`extendBody: true`) with `AnimatedOpacity` tab transitions, emerald `_OffDutyRouteLock`, and full-viewport `VendorCodeScreen` (`_AuthViewState` state machine + `AppGradientButton`).

- UI Elevation Step 25 — Explicit State Machines, `AppToastTone` & Shared `AppGradientButton` (`feat/ui-elevation`, 2026-12-05, ADR-267):
  1. `shared/ui/app_gradient_button.dart:AppGradientButton`: shared liquid-glass blue-gradient button (`_ButtonVisualState { idle, pressed, busy, disabled }`) used by `donor_wallet_screen.dart` and `plan_builder_sheet.dart`.
  2. `shared/ui/app_toast.dart:AppToastTone`: `{ info, success, error }` enum replacing overlapping booleans across `subscription_screen.dart` and `address_screen.dart`.
  3. `plan_builder_sheet.dart`: explicit `_PlanBuilderPhase`, `_AsyncListState` (with shimmer skeleton), `_EstimateState`, and `_PlanSku` enums.

- UI Elevation Step 24 — App-Wide Blue-Gradient Toasts & Banners (`feat/ui-elevation`, 2026-12-05, ADR-266):
  1. `shared/ui/app_toast.dart:showAppToast()`: shared floating `#0EA5E9` → `ShodashaTheme.blue` gradient toast (crimson on error), wired into `subscription_screen.dart` and `address_screen.dart`.
  2. `core/theme.dart` (`snackBarTheme`), `shared/ui/app_banner.dart` (`AppBannerTone.success`), `donor_shell.dart` (`_RestoredStrip`): converted all remaining black/green success banners and default snackbars to sky-water blue.

- UI Elevation Step 23 — Max 1 Plan Cap, Green Success Toast & Simplified Profile (`feat/ui-elevation`, 2026-12-05, ADR-265):
  1. `workers/api/src/app/services/subscription_service.py:SubscriptionService.create()` + `subscription_screen.dart`: enforces max 1 non-canceled plan per user (`422` backend guard + hides `Build a delivery plan` CTA when an active/paused plan exists).
  2. `subscription_screen.dart:_showMessage()`: renders floating `ShodashaTheme.greenDark` success and `ShodashaTheme.danger` error toasts with icons.
  3. `donor_profile_screen.dart`: simplified to `Account` (`Saved addresses`, `Notifications`) + `Help & legal` (`Help & support`, `Water quality`, `Privacy Policy & Terms`) with read-only initials `CircleAvatar`.

- UI Elevation Step 22 — 2-Step `shadcn_ui` Plan Builder Stepper (`feat/ui-elevation`, 2026-12-05, ADR-264):
  1. `features/subscriptions/plan_builder_sheet.dart`: 2-step `PlanBuilderSheet` (`Step 1`: `_SkuOptionCard` + `_DoubleBezelCard` quantity stepper + `ShadBadge.secondary` + `_IslandGradientButton`; `Step 2`: address picker + `_DoubleBezelCard` monthly estimate + damage agreement + classic `ShadAlert` error/success cards); removed `DELIVERY RHYTHM` (`_schedule = 'daily'`) and repeated COD paragraphs; gated `--ease-out` `AnimatedSwitcher` / `AnimatedSize` transitions.

- UI Elevation Step 21 — Wallet Dues Liquid-Glass Card & `agent-desktop` Setup (`feat/ui-elevation`, 2026-12-05, ADR-263):
  1. `features/wallet/donor_wallet_screen.dart`: `_duesCard(int duesPaise)` renders a `#E0F2FE` → `#FFFFFF` liquid-glass card with `LiquidGlassIcon` and `_BlueGlassGradientButton` (`#0EA5E9` → `ShodashaTheme.blue`, `48dp` min target, `HitTestBehavior.opaque`, press-scale + haptic) for `"Review dues in Plans"`.
  2. `package.json`, `.agents/skills/{agent-desktop,agent-desktop-windows}/SKILL.md`, `C:\Users\Hp\.agents\skills/{agent-desktop,agent-desktop-windows}/SKILL.md`: `agent-desktop@1.4.0` configured locally and globally.

- UI Elevation Step 20 — Welcome Screen Household Promise Rhythm & City-Agnostic Branding (`feat/ui-elevation`, 2026-12-05, ADR-262):
  1. `features/auth/login_screen.dart`: `ConstrainedBox(minHeight)` + `Column(mainAxisAlignment: MainAxisAlignment.spaceBetween)`, `Shodasha` eyebrow (removed `"Bhopal"`), and 3-line `_WelcomePromiseRow` rhythm (`Morning doorstep delivery`, `RO + UV purified`, `Zero jar deposit`) directly under the headline with no repeated paragraph.

- UI Elevation Step 19 — `/unslop` Full-Viewport Welcome Screen & Editorial Hierarchy (`feat/ui-elevation`, 2026-12-05, ADR-261):
  1. `features/auth/login_screen.dart`: `LayoutBuilder` + `ConstrainedBox(minHeight)` + `IntrinsicHeight` around `SingleChildScrollView`; `_buildWelcomeView()` uses `Expanded` + `Spacer()` to anchor `Login` / `Create an Account` / `Terms & Privacy Policy` in the bottom thumb zone below left-aligned `Shodasha · Bhopal` + `28sp w700` headline + `15sp` copy.

- UI Elevation Step 18 — `/unslop` Heading Breathing Room & 24dp Page Edges (`feat/ui-elevation`, 2026-12-05, ADR-260):
  1. `liquid_glass_header.dart:SkyWaterPageHeader` & `top_bar.dart:DonorTopBar`: `26sp w700` titles with `fromLTRB(24, 20, 24, 24)` / `fromLTRB(24, 20, 24, 20)` breathing room; `section_header.dart` `28dp`/`12dp` rhythm.
  2. Aligned `24dp` horizontal page edges across all 10 non-home screens/states.

- UI Elevation Step 17 — Liquid-Glass `WaterBubbleIconButton` & `DonorTopBar` Scale Parity (`feat/ui-elevation`, 2026-12-05, ADR-259):
  1. `shared/ui/liquid_glass_header.dart:WaterBubbleIconButton`: shared frosted water-droplet glass button used for `SkyWaterPageHeader` back/refresh buttons across Orders, Subscriptions, Wallet, Profile, Notifications, Support, Addresses, Tracking, Payment History, and Bill.
  2. `features/home/widgets/top_bar.dart:DonorTopBar`: aligned `"Shodasha"` (`24sp w700`) and `20dp` horizontal padding with `SkyWaterPageHeader` and uses `WaterBubbleIconButton` for Notifications.

- UI Elevation Step 16 — Unified Page Headers, Section Headers & Loading-to-Loaded Stability (`feat/ui-elevation`, 2026-12-05, ADR-258):
  1. `shared/ui/liquid_glass_header.dart:SkyWaterPageHeader` (`24sp w700`, `20dp` horizontal padding, pinned above `Expanded` body) & `section_header.dart:SectionHeader` (`17sp w700` sentence case, `24dp`/`10dp` rhythm).
  2. Rolled out across `my_orders_screen.dart`, `subscription_screen.dart`, `donor_wallet_screen.dart`, `donor_profile_screen.dart`, `notifications_screen.dart`, `support_screen.dart`, `address_screen.dart`, `tracking_screen.dart`, `payment_history_screen.dart`, and `bill_screen.dart`.

- UI Elevation Step 15 (Phase 3) — Sheet Consistency & Targeted Motion (`feat/ui-elevation`, 2026-12-04, ADR-257):
  1. `shared/ui/app_sheet.dart:showConfirmSheet`: reusable bottom-sheet confirmation replacing `AlertDialog`s in `donor_profile_screen.dart`, `edit_profile_sheet.dart`, `booking_sheet.dart`, and `subscription_screen.dart` (`_skipToday` + `cancelDone` `showAppSheet`).
  2. `return_sheet.dart`, `customer_home_screen.dart`, `rating_sheet.dart`, `address_form_sheet.dart`: `140ms` `AnimatedSwitcher` on steppers, `180ms` `AnimatedScale` + haptic on rating stars, and `AnimatedSize` (`220ms`/`180ms`) on `_DailyAllowanceStrip` & pincode check with `MediaQuery.disableAnimationsOf` guards.

- UI Elevation Step 14 (Phase 2) — Forms, Keyboards, Autofill & Formatting (`feat/ui-elevation`, 2026-12-04, ADR-256):
  1. `core/money.dart` & `core/utils/date_utils.dart`: Indian comma grouping in `formatInr()` + `formatDayOrDate()` / `formatDateTimeWithDay()`, wired into `notifications_screen.dart` & `payment_history_screen.dart`; `tabularFigures` on `quote_confirm.dart` & `return_sheet.dart`.
  2. `login_screen.dart`, `address_form_sheet.dart`, `edit_profile_sheet.dart`, `support_screen.dart`, `return_sheet.dart`: `autocorrect: false`, `digitsOnly`/name formatters, `TextInputAction.done` submit on landmark, `AutofillGroup(onDisposeAction: AutofillContextAction.cancel)`, and `TextInput.finishAutofillContext()`.

- UI Elevation Step 13 (Phase 1) — Foundation, Token Hygiene, Scrollbars & Hit Targets (`feat/ui-elevation`, 2026-12-04, ADR-255):
  1. `main.dart`: `ErrorWidget.builder` friendly fallback + clamped `MediaQuery.textScaler` (`0.85..1.35`).
  2. `app_banner.dart`, `status_pill.dart`, `app_constants.dart`: migrated remaining `teal*` tokens to `ShodashaTheme.blue` / `blueTint` / `link`.
  3. `top_bar.dart`, `featured_products.dart`, `address_form_sheet.dart`: added `HitTestBehavior.opaque` on clickable `GestureDetector`s; added `Scrollbar` to Home, Subscriptions, Wallet, Profile, and Notifications (`+ viewPaddingOf` bottom clearance).

- UI Elevation Step 12 — App-Wide Sky-Water Blue, Liquid Glass, Apple Motion & Bouncing Scroll (`feat/ui-elevation`, 2026-12-04, ADR-254):
  1. `core/theme.dart` & `main.dart`: `ShodashaTheme.blue` `ThemeData` defaults, `CupertinoPageTransitionsBuilder`, and global `_AppleBouncingScrollBehavior` (`BouncingScrollPhysics`).
  2. `shared/ui/liquid_glass_header.dart`, `app_button.dart`, `app_icon_button.dart`, `app_card.dart`, `app_state_view.dart`: `SkyWaterBackdrop`, `LiquidGlassIcon`, pointer-down `AnimatedScale` press physics, frosted `AppIconButton`, and `Ticker`-driven shimmer/fade-scale `AppStateView`.
  3. `donor_shell.dart` (`AnimatedOpacity` tab transitions), `donor_wallet_screen.dart`, `subscription_screen.dart`, `donor_profile_screen.dart`, `support_screen.dart`, `notifications_screen.dart` + 13 screen token migrations.

- UI Elevation Step 11 — Delivery Addresses, Instant Order Stepper & Order Confirm Redesign (`feat/ui-elevation`, 2026-12-04, ADR-253):
  1. `address_screen.dart` & `address_form_sheet.dart`: sky-water blue theme (`AppButton.skyBlue`), removed optional phone field, street-first card hierarchy, bottom-sheet delete confirmation, floating icon toasts.
  2. `booking_sheet.dart`: instant optimistic quantity stepper with rolling `AnimatedSwitcher` numbers + `350ms` debounced `POST /quotes` sync, removed redundant `Cash on delivery (COD)` chip, sky-blue CTAs.
  3. `quote_confirm.dart`: sky-water wash, `Pop in` check badge, `#EFF6FF` OTP card, sky-blue `Track order` + `Done` buttons.

- UI Elevation Step 10 — Order Tracking Sky-Water Blue, Compact Cancel/Reschedule Sheets & Smart Home Allowance (`feat/ui-elevation`, 2026-12-04, ADR-252):
  1. `tracking_screen.dart` & `widgets/tracking_cards.dart`: `Track order` + `#XXXXXXXX` header, sky-water top gradient, `ShodashaTheme.blue` stepper/cards/CTAs, shimmer `_TrackingSkeleton`, compact `_CancelOrderSheet` (1-tap reason rows), and blue reschedule sheet.
  2. `customer_home_screen.dart`: `_onOrdersChanged()` auto-refreshes `_loadAllowance()`, and `_shouldShowAllowance` surfaces `_DailyAllowanceStrip` only when `remaining <= 2 || pending_request != null`.

- UI Elevation Step 9 — Incoming Order Sheet, Direct Tracking, 3-Field Signup Stepper & Orders Redesign (`feat/ui-elevation`, 2026-12-04, ADR-251):
  1. `incoming_order_sheet.dart`: `showIncomingOrderSheet` replaces `showIncomingOrderToast` with a timerless modal bottom sheet.
  2. `donor_shell.dart` & `customer_home_screen.dart`: `_openOrderTracking(orderId)` routes Home `_ActiveDeliveryCard` and `showIncomingOrderSheet` directly to `TrackingScreen`.
  3. `login_screen.dart`, `auth_controller.dart`, `auth_helpers.py`: 3-field signup (`Name`, `Mobile`, `Password` with `1 symbol` rule) + live animated requirement pills.
  4. `orders.py` (`GET /orders/stats`), `order_repo.py` (`delivered_stats`), `orders_controller.dart` (`limit=8`, `deliveryStats`), `my_orders_screen.dart`, `order_card.dart`: lifetime delivered jars hero card + compact progressive-disclosure glassmorphic order cards.

- UI Elevation Step 7 (Part 1) — Blue OTP Card, Arrival Clarity & `shadcn_ui` Incoming-Order Toast (`feat/ui-elevation`, 2026-12-03, ADR-249):
  1. `apps/user_app_donor/lib/shared/ui/incoming_order_toast.dart`: `showIncomingOrderToast` renders a `shadcn_ui`-powered double-bezel gradient toast with `Track order`, `Call vendor`, `×` dismiss, and 5s animated progress bar.
  2. `apps/user_app_donor/lib/features/home/customer_home_screen.dart`: `_handleOrderTap()` intercepts `Order` when an active order is in flight (`_findActiveOrder()`), `_ActiveDeliveryCard` renders in `#E0F2FE`→`#FFFFFF` + `ShodashaTheme.blue` with `_arrivalSummary(order)`, and Home backdrop uses a deeper 4-stop sky-water gradient.

- UI Elevation Step 6 — Waterproof Home Redesign (`feat/ui-elevation`, 2026-12-03, ADR-248):
  1. `customer_home_screen.dart` & `top_bar.dart`: continuous `#BAE6FD` → `#E0F2FE` → `#F8FAFC` sky-water upper zone spanning `DonorTopBar`, active delivery / Daily OTP card, and hero; removed redundant `ModeSelectionCards` and Home `_SupportCard`, adding quiet `_SubscriptionLink` (`Set a plan ›`).
  2. `featured_products.dart`: 2-column `FeaturedProductsShowcase` (`20L Refill` | `20L + New Jar`) with `60ms` staggered `scale(0.95)+fade+slide` entrance and asymmetric `100ms`/`220ms` press physics.

- UI Elevation Step 5 — All-Tab Clearance, Crystal-Clear Droplet Glass & Motion Audit (`feat/ui-elevation`, 2026-12-03, ADR-247):
  1. `my_orders_screen.dart`, `donor_wallet_screen.dart`, `donor_profile_screen.dart`, `subscription_screen.dart`: `116dp` bottom `ListView` clearance across all 5 tabs.
  2. `liquid_glass_nav_bar.dart`: crystal-clear `BackdropFilter(sigmaX/Y: 12)` glass capsule + colorless crystal droplet (water-blue color only on icon/label) + `140ms` press scale.
  3. `mode_selection_cards.dart` & `customer_home_screen.dart`: directional `AnimatedSlide` on arrows, `AnimatedSize` (`220ms`) on active delivery/OTP slot, and `MediaQuery.disableAnimationsOf` guards.

- UI Elevation Step 4C — Homebar Clearance & Crystal-Clear Glass (`feat/ui-elevation`, 2026-12-03, ADR-246):
  1. `customer_home_screen.dart`: `ListView` bottom padding `116dp` clears `LiquidGlassNavBar` on scroll-to-bottom.
  2. `liquid_glass_nav_bar.dart`: `BackdropFilter(sigmaX/Y: 18)` + lower fill opacities for crystal-clear glass transparency.

- UI Elevation Step 4B — Restore ADR-243 Water-Glass Home & Nav Bar (`feat/ui-elevation`, 2026-12-03, ADR-245):
  1. Restored `top_bar.dart`, `mode_selection_cards.dart`, `customer_home_screen.dart`, `liquid_glass_nav_bar.dart`, and `home_tab_test.dart` back to the ADR-243 Option A + Direction A water-glass design.

- UI Elevation Step 4 — Complete Home Screen Redesign (`feat/ui-elevation`, 2026-12-03, ADR-244):
  1. `apps/user_app_donor/lib/features/home/widgets/top_bar.dart`: `DonorTopBar` composes `HomeHeader` + `DeliveryLocationSelector` on `#F5FAFD` without `HOME` badge clutter.
  2. `apps/user_app_donor/lib/features/home/widgets/mode_selection_cards.dart`: exports `ModeSelectionCards` composing `HomeHeroSection`, `InstantOrderCard`, `SubscriptionCard`, and `QualityInformationSection` (`RO + UV`, `Food-grade 20L jars`, `Zero deposit`), respecting `MediaQuery.disableAnimationsOf`.
  3. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart`: clean `#FFFFFF` capsule with `#EAF7FF` active pill and `#078DD0` bottom-up `_AnimatedFillIcon`.

- UI Elevation Step 3 — Direction A Water-Glass Home Stack & Deep Frosted Glass (`feat/ui-elevation`, 2026-12-03, ADR-243):
  1. `apps/user_app_donor/lib/features/home/customer_home_screen.dart`: places active delivery / Daily OTP card first below `DonorTopBar` (collapsing cleanly when idle), followed by compact `Pure water, delivered.` and `ModeSelectionCards`.
  2. `apps/user_app_donor/lib/features/home/widgets/mode_selection_cards.dart`: Direction A asymmetric stack (`_PrimaryWaterGlassCard` + `_SecondaryGlassStrip` + quiet `RO + UV` trust strip) with entrance transition and press-down water-fill feedback.
  3. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart` & `top_bar.dart`: deepened translucent `BackdropFilter` water-droplet glass with specular/caustic rims and clear `Icons.notifications_outlined` droplet button.

- UI Elevation Step 2B — Outlined Bell & Progressive Water-Fill Nav Icons (`feat/ui-elevation`, 2026-12-03, ADR-242):
  1. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart:_AnimatedWaterFillIcon`: overlays `filledIcon` over `outlineIcon` via bottom-up `ClipRect` + `Align(heightFactor)` + `Opacity` (`240ms`, `--ease-out`) on matching icon pairs.
  2. `apps/user_app_donor/lib/features/home/widgets/top_bar.dart`: `_WaterBubbleIconButton` uses `Icons.notifications_outlined` by default; `DonorTopBar` currently previews Option A seamless sky-to-white fade.

- UI Elevation Step 2 — Sky-Water Frosted Glass Header (`feat/ui-elevation`, 2026-12-03, ADR-241):
  1. `apps/user_app_donor/lib/features/home/widgets/top_bar.dart`: `DonorTopBar` renders a rounded-bottom (`24dp`) `BackdropFilter` sky-blue-to-white glass header with `_WaterBubbleIconButton` (filled water-glass notification bell) and `_AddressGlassCapsule` (tag badge + `Delivering to` + 1-line address detail).

- UI Elevation Step 1D — Stationary iOS Water-Bubble Glass Homebar (`feat/ui-elevation`, 2026-12-03, ADR-240):
  1. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart`: `LiquidGlassNavBar` renders a `BackdropFilter(sigmaX/Y: 28)` frosted capsule where each `_NavSlot` blooms a stationary iOS water-bubble glass lens in place (`AnimatedScale` `0.88 → 1.0` + `AnimatedOpacity`, `260ms` `Cubic(0.65, 0, 0.35, 1)`), with `24dp` solid-filled active icons configured in `DonorShell`.

- UI Elevation Step 1C — Smooth `easeInOut` Glassmorphic Homebar (`feat/ui-elevation`, 2026-12-03, ADR-239):
  1. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart`: `LiquidGlassNavBar` renders a translucent `BackdropFilter(sigmaX/Y: 24)` frosted-blue capsule with white specular rim and a calm `Cubic(0.65, 0, 0.35, 1)` (`320ms`) flowing `ShodashaTheme.blue` pill (zero `elasticOut` bounce) + horizontal drag-to-switch across all 5 `DonorShell` tabs.

- UI Elevation Step 1B — Real Liquid Glass Homebar (`feat/ui-elevation`, 2026-12-03, ADR-238):
  1. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart`: `LiquidGlassNavBar` wraps `package:liquid_glass_bottom_nav` (`pkg.LiquidGlassNavBar`) inside a `Stack`, providing Impeller optical glass refraction, specular rim glint, draggable lens (`liquidActiveBubble: true`), and `ShodashaTheme.blue` active tint across all 5 `DonorShell` tabs.

- UI Elevation Step 1 — Blue Glassmorphic Gooey Homebar (`feat/ui-elevation`, 2026-12-02, ADR-237):
  1. `apps/user_app_donor/lib/shared/ui/liquid_glass_nav_bar.dart`: `LiquidGlassNavBar` renders a `BackdropFilter` frosted-blue floating bar with a dual-spring (`_leadCtrl`, `_trailCtrl`) `_GooeyBlobPainter` metaball bridge and pointer-down scale/haptic feedback.
  2. `apps/user_app_donor/lib/features/shell/donor_shell.dart`: uses `extendBody: true` and `LiquidGlassNavBar` across all 5 tabs (`Home`, `Orders`, `Plans`, `Wallet`, `Profile`).

- Vendor Paper-Register Customer Onboarding & Per-Customer Custom Rates (2026-12-02, ADR-236):
  1. `POST /v1/vendor/customers` → `VendorService.add_customer()` (`workers/api`): validates Indian mobile (`phone_utils.py`), blocks cross-vendor `409`, creates/links `users` + `addresses` + `vendor_customer_rates` (`₹20–₹100`) + one-time `opening_register` `ledger_events` + optional `monthly_postpaid` COD subscription.
  2. `PATCH /v1/vendor/customers/{id}/rate` → `customer_rate_repo.set_customer_rates()`: updates `vendor_customer_rates` with `assigned_vendor_id` ownership check and audit trail.
  3. `get_effective_rates()` resolves custom rates across `GET /v1/catalog`, `POST /v1/quotes`, `OrderService.create()`, `SubscriptionService`, and `scheduler.py`.
  4. `apps/vendor_app/lib/features/customers/{customers_screen,add_customer_sheet,customers_controller}.dart` + `apps/admin_app` Users table surface customer directory, onboarding, rate editing, and custom rates.

- Subscription Orders Visibility on Vendor & Rider — IST Route Date Unification (2026-12-01, ADR-235):
  1. `dispatch_service.py` + `services/vendor/_common.py` + `subscription/schedule.py`: unified `_today()` and `_default_next_run()` to `ist_today_iso()`.
  2. `VendorService.today_route()` + `RiderService.routes_today()`: query `r.vendor_id = ? AND (r.date = ? OR substr(o.window_start, 1, 10) = ?)` so subscription stops always appear on Vendor and Rider today routes.

- Confirm Sound Fix, Schedule/SKU-Aware Monthly Estimates & Checkout Stepper (2026-12-01, ADR-234):
  1. `apps/user_app_donor/lib/shared/audio/confirm_sound.dart`: `PlayerMode.mediaPlayer` + `AudioContext` (`notificationEvent` / `gainTransientMayDuck`) at `1.0` volume; triggered on all confirmation paths in `booking_sheet.dart` and `subscription_screen.dart`.
  2. `workers/api/src/app/services/subscription/{_common.py,subscription_service.py}` + `api/v1/subscriptions.py`: `SCHEDULE_TYPES = ("daily", "alternate")`; `_monthly_estimate()` computes `30×` (`daily`) vs `15×` (`alternate`) × SKU rate (`₹28` refill vs `₹30` container); `plan_builder_sheet.dart` surfaces SKU chips + live monthly estimate.
  3. `apps/user_app_donor/lib/features/booking/booking_sheet.dart:_quoteCard()`: inline `- / qty / +` stepper updates `BookingController` and triggers `_loadQuote()`.

- Monthly COD-Only Subscriptions, State Simplification, Cancellation Dues & Confirmation Chime (2026-11-30, ADR-233):
  1. `workers/api/src/app/services/subscription/{_common,billing,schedule}.py` + `subscription_service.py` + `api/v1/subscriptions.py` + `scheduler.py`: enforces `monthly_postpaid` + `cod` only; `process_due()` uses `ist_today_iso()` to create daily `cod` orders with `delivery_otp` matching `list()`/`get_owned()`.
  2. `workers/api/src/app/services/subscription/billing.py:cancel()` → `apps/user_app_donor/lib/features/subscriptions/subscription_screen.dart`: computes unpaid delivered `sub:<id>:` orders into `d_dues`, returns `total_dues_paise`, and displays `Amount to be collected: ₹X` in the cancel dialog.
  3. `workers/api/src/app/api/v1/admin/orders.py:orders_queue()` → `apps/admin_app/src/routes/(main)/dashboard/orders/-components/orders.tsx`: joins `stops.triple` (`cash_collected_paise`), `rider_name`, and `ledger.dues` (`customer_dues_paise`) so Rider cash collections and customer dues surface across Rider, Vendor, and Admin.
  4. `apps/user_app_donor/lib/shared/audio/confirm_sound.dart:ConfirmSound.play()` → `booking_sheet.dart` & `subscription_screen.dart`: plays `assets/sounds/confirm_chime.wav` + `HapticFeedback.mediumImpact()` on order/subscription confirmation.

- Customer Session Persistence, Pre-Assignment Vendor Routing & Subscription OTP/COD UI Overhaul (2026-11-29, ADR-232):
  1. `apps/user_app_donor/lib/features/auth/auth_controller.dart`: `restoreSession()` / `_restoreSession()` hydrate `AuthStatus.authenticated` immediately when a refresh token is stored and call `recoverSession()` without wiping the session on timeout or transient network failures.
  2. `workers/api/src/app/api/v1/admin/users.py:admin_assign_user_vendor()` + `VendorService.placed_pool()` + `apps/vendor_app/lib/features/route/route_screen.dart`: assigning a vendor routes all unfulfilled/orphan orders via `assign_order()` and returns `routed_orders`/`routing_warnings`; `placed_pool()` surfaces `assigned_vendor_id` orders; `RouteScreen` empty state exposes `Check new orders`.
  3. `workers/api/src/app/services/subscription_service.py:list()/get_owned()` + `schedule.py` + `scheduler.py`: matches `idempotency_key LIKE '%sub:%'` in IST (`ist_today_iso()`), joins `stops`/`users` for `rider_name`, enables Sunday delivery, and sets `payment_mode = 'cod'` for `monthly_postpaid`.
  4. `apps/user_app_donor/lib/features/subscriptions/{subscription_controller,widgets/subscription_cards}.dart`: surfaces `todayRiderName`, all 4 COD billing labels, clean `Today's delivery OTP` card, and COD-honest `_DuesStrip`.

- COD-Only Checkout, Hold-Block Removal, Rider Cash/Empty-Jar Fixes & D1 Cleanup (2026-11-28, ADR-231):
  1. `order_service.py:create()` & `booking_controller.dart`: removed `HOLD_BLOCK_LIMIT` hard block (`holdBlocked => false`); `donor_wallet_screen.dart` surfaces `Request empty jar pickup` → `ReturnSheet(requireUpi: false)` when `heldJars > 0`.
  2. `booking_sheet.dart` & `plan_builder_sheet.dart`: hid `UPI (Upcoming in future)` chip, updated CTA to `Place Order · ₹X`, and hid `_damageAgreementCard` (`SizedBox.shrink()`) once `shodasha.damage_agreement_v1` is saved.
  3. `RiderService.routes_today()` & `complete_stop()`: exposes `payment_status`, `cash_collected`, and `max_empties = jars_held`; `handover_mode.dart` adds `HandoverMode.paidCash` so `delivery_screen.dart` renders `Paid in Cash (₹X)` on completed COD stops.
  4. `VendorService.today_route()` / `stop_detail()`, `route_screen.dart`, `stop_detail_screen.dart`: cleared `hold_blocked` and removed `Hold limit — pehle deposit, phir delivery` warnings.

- Vendor & Rider Login Modernization & App Icon Update (2026-11-27, ADR-230):
  1. `apps/vendor_app/lib/features/auth/vendor_code_screen.dart`: `VendorCodeScreen` boots into `VendorAuthMode.welcome` (teal hero banner with `assets/logo.png` Partner emblem, `Login` pill CTA, `Need help? Contact Admin` support dialog) and transitions to `VendorAuthMode.signIn` (`+91` phone + Admin access code form with `AuthController.codeLogin()`).
  2. `apps/rider_app/lib/features/auth/login_screen.dart`: `LoginScreen` boots into `RiderAuthMode.welcome` (teal hero banner with `assets/logo.png` Rider emblem, `Login` pill CTA, `Need your sign-in code?` support dialog) and transitions to `RiderAuthMode.signIn` (Name + `+91` phone + 6-digit vendor sign-in code form with `ApiClient.loginRider()`).

- Full-Stack Audit, Dead-Code Cleanup, Sync & Input Hardening (2026-11-27, ADR-229):
  1. `vendor.py:PodIn` now passes `fulls_given`, `damaged_empties`, `caps_missing`, and `empty_condition` through to `VendorService.pod_complete()`.
  2. `RiderService.routes_today()` checks `payment_status in ("paid", "paid_upi", "paid_cash")`; `rider_app` `ApiClient` stores tokens in `FlutterSecureStorage` (one-time migration from `SharedPreferences`), sends `X-Device-Id`, enforces 12s timeouts, and invokes `onUnauthorized` on 401/403.
  3. `vendor_app` `SyncController.syncNow()` merges `_rejected` entries by `stop_id` so prior cash warnings are never overwritten.

- Atomic Vendor PoD, Cross-App Dues Sync, Worker Polling Reduction & Rider Device ID (2026-11-27, ADR-228):
  1. `HandoverSheet._submitHandover()` → `StopsController.completePod()` → `VendorService.pod_complete()` verifies OTP first and atomically commits `fulls_given`, `empties_count`, `damaged_empties`, `caps_missing`, `ledger.held`, and `ledger.dues` clearing in one request.
  2. Background polling: `vendor_app` (45s), `rider_app` (45s), `user_app_donor` (60s, active orders only).
  3. `rider_app` `ApiClient.init()` persists a per-install `rider_device_id_v1` for `loginRider` and `refreshSession`.

- Ecosystem Flows, Session Persistence, Handover Bounds & Mobile Unslop (2026-11-27, ADR-227):
  1. `vendor_app` `AuthController.refreshSession()` & `rider_app` `ApiClient.refreshSession()` share a single in-flight `Future<bool>?` lock; `VendorShell._onAppResumed()` awaits expired-token refresh before loading duty/route.
  2. `RouteController.load(silent: true)` skips `RouteState.loading` during background discovery polls; `RouteScreen` groups stops into `Pending` and `Delivered` sections.
  3. `VendorService.today_route()` returns `jars_held` and `max_empties`; `triple_commit()` validates `damaged_empties <= empties_back` and `caps_missing <= empties_back`; `HandoverSheet` bounds all steppers and renders errors inline.
  4. `RiderService.routes_today()` checks `idempotency_key` (`sub:` / `:sub:`) before tagging `is_subscription = True`, so extra one-time COD orders collect cash.
  5. `user_app_donor`: `_CancelSheet` drops UPI input; `booking_sheet.dart` & `plan_builder_sheet.dart` persist `shodasha.damage_agreement_v1`; `donor_wallet_screen.dart` drops the standalone `Return empty jars` tile.

- Wallet Empty-Jar Ledger Sync & Vendor Inventory Implicit States (2026-11-26, ADR-226):
  1. `VendorService.pod_complete()` applies `d_held = fulls_exp - empties_count` to `ledger.held` (unless `triple_commit` already applied it).
  2. `VendorService.today_route()` excludes `cancelled`/`failed` stops from `loading`; `InventoryScreen` excludes them from `Stop baki`.
  3. `DonorWalletScreen` leads with `Empty jars with you` when `depositPaidPaise == 0 && depositHeldPaise == 0`.

- Flutter UI State & Today-Only Delivery Cleanup (2026-11-26, ADR-225):
  1. `RiderService.routes_today()` filters `o.window_start IS NULL OR substr(o.window_start, 1, 10) >= day`.
  2. `delivery_screen.dart`: `Pending` tab = `status == 'pending'`, `Completed` tab = `status != 'pending'`, tappable duty pill calls `setDuty()`.
  3. `route_controller.dart:summarizeToday()` skips `isCancelled || isFailed`; `route_screen.dart` shows `Monthly Plan • ₹0 Cash` when zero due.
  4. `order_models.dart:isStaleDelivery` requires `assigned`/`dispatched` and `windowDay.isBefore(todayMidnight)`.

- Rider/Vendor Operations, APK Release Rules & Rate-Limit Lockout (2026-11-26, ADR-224):
  1. `RiderService.routes_today()` (`workers/api/src/app/services/rider_service.py`):
     - Batch-loads `subscriptions` and `ledger` (`held`, `dues`) in 2 queries (zero N+1).
     - Returns unmasked `customer_phone`, `jars_held`, and `max_empties = min(quantity, jars_held)`.
     - 3-case payment resolution: active subscription (`amount_due = 0`), cancelled subscription dues (once per customer via `seen_dues_customers`), regular COD (`order_amt`).
  2. `RiderService.complete_stop()`:
     - Links `rider_id` before `pod_complete()`, clamps `empties_count` to `max_empties`, clears `ledger.dues` when dues cash is collected, and credits `vendor_profile.in_hand`.
  3. `VendorService.today_route()` + `apps/vendor_app`:
     - Returns `cash_collected` and `rider_name`; `route_screen.dart` & `stop_detail_screen.dart` display `Rider collected ₹X`.
  4. Rate-Limit Lockout (`user_app_donor`, `vendor_app`, `rider_app`):
     - Gradual countdown (`60s -> 120s -> 240s ...`) disables all text inputs and submit CTA until timer finishes.

- Vendor & Rider Flutter Apps Untangling — Phases 4 & 5 `apps/vendor_app` & `apps/rider_app` (2026-11-26, ADR-220):
  1. `apps/vendor_app`:
     - `route_screen.dart` → `placed_sheet.dart` (`_PlacedSheet`).
     - `stop_detail_screen.dart` → `pickup_card.dart` (`_PickupCard`).
  2. `apps/rider_app`:
     - `delivery_screen.dart` → `widgets/delivery_badges.dart` (`_FilterTab`, `_Badge`).
     - `widgets/pod_sheet.dart` → `widgets/handover_mode.dart` (`HandoverMode`, `resolveHandoverMode`).

- Customer Flutter App Untangling — Phase 3 `apps/user_app_donor` (2026-11-26, ADR-219):
  1. Feature-Local Part Decomposition (100% class, route, and widget-key parity):
     - `subscription_screen.dart` → `widgets/{subscription_cards,subscription_sheets}.dart`
     - `tracking_screen.dart` → `widgets/tracking_cards.dart`
     - `address_screen.dart` → `address_controller.dart` + `address_form_sheet.dart`
     - `orders_controller.dart` → `order_models.dart` + `orders_repositories.dart`
     - `booking_sheet.dart` → `booking_sheet_widgets.dart`

- Admin Dashboard & Vendor Portal Untangling — Phase 2 `apps/admin_app` (2026-11-26, ADR-218):
  1. Shared BFF Worker Proxy (`apps/admin_app/src/server/worker-client.ts` & `session-core.ts`):
     - `admin-api.ts` (`WATER_API` / `API_URL`) and `vendor-api.ts` (`OPS_API` / `OPS_API_URL`) route all authenticated requests through `fetchEnvelopeWithRefresh` (cookie bearer → 401 → deduplicated silent refresh → single retry → `AdminApiError`/`VendorApiError`).
     - `admin-session.ts` (`sh_admin_*`, `admin-web`) and `vendor-session.ts` (`sh_vendor_*`, `vendor-web`) share `loginWithAccessCode` and `createDeduplicatedRefresher`.
  2. Fixed Worker Coupling:
     - `support-queue.tsx` → `/v1/complaints/{id}/verify` and `quality-check.tsx` → `/v1/quality/{id}/vendor-check` now include the `/v1` prefix expected by `water-ops` (`vendor.py`).

- Backend Untangling — Phase 1 `workers/api` Structural Refactor (2026-11-26, ADR-217):
  1. Strict Downward Dependency Flow (`api → services → repositories → core/db`):
     - `app/core/{time_utils,db_utils,http_utils,config}.py` own shared time, audit, table-introspection, actor, and idempotency primitives.
     - `repositories/order_repo.py` owns `build_restore_order_credit_stmts()` (no repo→service imports).
     - `repositories/payment/_common.py` reads `AGENCY_UPI_VPA` via `core/worker_env.py` + `core/config.Settings` (no repo→api imports).
  2. Modular Domain Packages (100% `/v1/*` route & symbol parity):
     - `app/api/v1/admin/` package (`orders`, `vendors`, `zones`, `finance`, `ops_support`, `users`, `system`, `_common`) re-exported via `__init__.py:router`.
     - `app/services/vendor/` (`duty`, `routes`, `fleet_and_profile`, `_common`) composed in `VendorService`.
     - `app/services/auth_helpers.py` + `auth_staff.py` composed in `AuthService`.
     - `app/services/subscription/` (`billing`, `schedule`, `_common`) composed in `SubscriptionService`.
     - `app/repositories/payment/` (`dues_and_refunds`, `_common`) composed in `PaymentRepo`.

- Vendor Suspension Cascade, 1-Click Customer Reassignment & Mid-Cycle Subscription Dues Recovery (2026-11-24, ADR-216):
  1. Vendor Suspension Cascade Flow:
     - Admin invokes `POST /v1/admin/users/{user_id}/suspend` with `is_suspended = true` on a vendor (`admin.py:admin_suspend_user`).
     - Atomically sets `vendor_profile.active = 0` and `vendor_profile.review_hold = 1`.
     - Calls `dispatch_service.auto_repool(db, vendor_id)`: moves pending stops (`placed`, `accepted`, `picked`) back to the zone unassigned pool.
     - Disassociates all attached fleet riders: `UPDATE users SET assigned_vendor_id = NULL WHERE assigned_vendor_id = ? AND role = 'rider'`.
     - Immediately revokes all active auth sessions for both the suspended vendor and all its detached riders (`DELETE FROM sessions WHERE user_id IN (...)`).
     - Enforces suspension guards in `dispatch_service.py` across `_check_capacity()`, `_best_vendor()`, `assign_order()`, and `auto_assign_trusted_vendor()`, preventing suspended vendors from receiving new orders.
  2. 1-Click Admin Customer Reassignment Flow:
     - Admin queries `GET /v1/admin/vendors/{vendor_id}/orphan-customers`: returns total count and user list (`id`, `name`, `phone`, `email`, `created_at`) of customers mapped to that vendor.
     - Admin issues `POST /v1/admin/vendors/{vendor_id}/reassign-customers` with `new_vendor_id`.
     - Atomically updates customer assignments: `UPDATE users SET assigned_vendor_id = ? WHERE assigned_vendor_id = ?`.
     - Auto-routes unfulfilled orders (`placed`, `accepted`, `picked`, `packed`) of those customers to the new vendor's route pool via `dispatch_service.assign_order()`.
  3. Mid-Cycle Subscription Cancellation Dues Recovery Flow:
     - Customer cancels subscription via `POST /v1/subscriptions/{sub_id}/cancel` -> `SubscriptionService.cancel()`.
     - Queries all delivered orders under the subscription and calculates unpaid jar deliveries in paise (`d_dues`).
     - Applies dues to customer ledger via `LedgerRepo.build_event_stmts`, ensuring no unpaid jars are lost.
     - In `rider_service.py:routes_today()`, queries `SELECT dues FROM ledger WHERE customer_id = ?`; joins return pickup stops with addresses.
     - When `dues_paise > 0`, flags `is_monthly_dues = True` and sets `amount_due = max(order_amt, dues_paise)` so rider collects outstanding cash at doorstep.
     - In `vendor_service.py:today_route()`, queries `LedgerRepo.held_and_dues_for_customers()`, strictly preserving the 4-query limit budget while surfacing outstanding dues.

- Cloudflare Multi-Worker Ecosystem Load Testing via k6 (2026-11-24, ADR-215):
  1. Test Harness Architecture (`k6/`):
     - `k6/config.js`: Centralized endpoint addresses and bearer tokens across the 3 Workers (`water`, `water-ops`, `water-admin`).
     - `k6/scenarios/test_read_all_workers.js`: Ramped from 10 to 100 VUs evaluating read endpoints (`GET /v1/catalog`, `/v1/orders`, `/v1/vendor/placed`, `/v1/rider/routes/today`, `/v1/admin/users`, `/v1/admin/vendors`, `/v1/admin/zones`).
     - `k6/scenarios/test_write_workers.js`: Ramped from 5 to 50 VUs evaluating real transactional writes (`POST /v1/quotes` -> `POST /v1/orders`, `POST /v1/vendor/duty`, `POST /v1/admin/users/{id}/access-codes`).
     - `k6/scenarios/test_mixed_ecosystem.js`: Multi-scenario simultaneous execution with 50 customer VUs, 30 vendor/rider VUs, and 20 admin VUs (100 concurrent VUs total).
  2. Load Capacity & Latency Findings:
     - Read Throughput: Sustains 92.3 req/s with 99.14% success rate under 100 concurrent VUs. Median latency is 242ms (customer), 260ms (ops), 302ms (admin).
     - Write Throughput: Sustains 20.5 writes/s with 98.41% success rate under 50 concurrent VUs. Placed 621 real orders (p95 894ms), 624 duty updates (p95 583ms), 620 access codes (p95 1.21s).
     - Mixed Real-World Traffic: Sustains 103.53 req/s with 99.23% success rate under 100 concurrent VUs. Global median latency is 228ms (p90 356ms, p95 722ms).
  3. D1 Data Cleanup Flow:
     - Ingested `workers/api/scripts/reset_d1_keep_admin_only.sql` to remote D1 `shodasha` via Wrangler.
     - Preserved exclusively the single admin record (`+917828442476` / `1a276f3033644bc496e31f115c5950f2`) and service zones.

- Option B Customer Cancellation Override & Next-Morning Stale Delivery Reconciliation (2026-11-22, ADR-214):
  1. Option B Customer Order Cancellation Override Flow:
     - User initiates cancel on an order in `assigned` or `dispatched` state from `apps/user_app_donor/lib/features/orders/tracking_screen.dart`.
     - Dialog displays assignment notice: "A delivery partner is assigned. Cancelling will alert the rider and vendor not to deliver."
     - `POST /v1/orders/{order_id}/cancel` -> `OrderService.cancel()`:
       - Evaluates role `"user"` against `OVERRIDE_ROLES` in `state_machines.py`. Allowed without `NeedDispatchOverrideError`.
       - Sets `orders.state = 'cancelled'`.
       - `_stop_code_stmts` sets `stops.status = 'failed'`, `stops.failure_reason = 'CANCELLED_BY_CUSTOMER'`, and clears `pod_otp`.
     - In Rider App (`apps/rider_app/lib/features/delivery/delivery_screen.dart`):
       - `rider_service.py:routes_today()` returns `order_state: 'cancelled'` and `failure_reason: 'CANCELLED_BY_CUSTOMER'`.
       - Stop card switches to high-contrast red alert box: `🛑 DO NOT DELIVER — ORDER CANCELLED BY CUSTOMER. Customer cancelled this order. Return jar to vehicle stock.`
       - `Mark Delivered` / `PodSheet` buttons are completely suppressed.
     - In Vendor App (`apps/vendor_app/lib/features/route/route_screen.dart` & `stop_detail_screen.dart`):
       - `RouteStop.isCancelled` flags true.
       - Route screen displays red avatar with close icon and `Order Cancelled by Customer` badge; hides `डिलीवरी OTP जरूरी`.
       - Stop detail screen renders `Order Cancelled` container and hides all handover/OTP/cash buttons.
  2. Next-Morning Stale Delivery Reconciliation Flow:
     - Customer home screen (`apps/user_app_donor/lib/features/home/customer_home_screen.dart`):
       - Scans orders for `o.isStaleDelivery` (>12h past window or yesterday's date, not in terminal state).
       - Renders `_StaleDeliveryReconciliationCard`: "Did you receive your 20L water jar? Order #XXXXXXXX".
     - Scenario A: Customer received jars without OTP (`received = true`):
       - Opens cash payment bottom sheet: "Did you pay cash to the delivery partner?"
         - Option 1: "Yes, I paid cash to delivery partner" (`cash_paid = true`).
         - Option 2: "No, add to my next water bill" (`cash_paid = false`).
       - `POST /v1/orders/{order_id}/confirm-delivery` -> `OrderService.confirm_delivery()`:
         - If COD and `cash_paid`: creates payment record (`status = 'paid'`, `type = 'cod'`).
         - If COD and not paid: calls `LedgerRepo.apply_event(..., d_dues=order.total, reason='unpaid_cod_stale_reconciliation')`.
         - Calls `LedgerRepo.apply_event(..., d_held=qty, reason='stale_delivery_reconciliation')` to credit customer jar custody.
         - Marks stop `status = 'done'`, completes route, transitions order to `delivered`.
         - Writes audit log `STALE_ORDER_CUSTOMER_CONFIRMED_DELIVERY` alerting admin, vendor, and rider.
     - Scenario B: Customer did not receive jars (`received = false`):
       - Option 1: "Deliver Today Morning" (`reschedule_today = true`):
         - `POST /v1/orders/{order_id}/confirm-delivery` with `reschedule_today = true`:
           - Updates window start/end to today's morning slot (07:00–12:00).
           - Resets stop to `pending`.
       - Option 2: "Cancel Order":
         - Calls `OrderService.cancel()`. Sets state to `cancelled`, marks stop `failed` (`CANCELLED_AFTER_STALE_DELIVERY`).
  3. Verification:
     - 564 passed pytest tests in `workers/api` (100%).
     - 137 passed flutter tests in `apps/user_app_donor`.
     - 96 passed flutter tests in `apps/vendor_app`.
     - 9 passed flutter tests in `apps/rider_app`.
     - 0 flutter analyze warnings across all repos.

- Ecosystem Hardening: 14 Core Operational Fixes Across Customer, Vendor & Rider Apps (2026-11-21, ADR-213):
  1. Vendor Fleet & Rider Management:
     - `DELETE /v1/vendor/riders/{rider_id}` -> `VendorService.delete_rider()`: Dissociates rider by nullifying `assigned_vendor_id`, revokes active login access codes via `AccessCodeRepo.revoke_all()`, invalidates sessions via `SessionRepo.revoke_user()`, and unassigns pending delivery stops back to vendor custody.
     - `apps/vendor_app/lib/features/riders/riders_screen.dart`: Added `_deleteRider()` method with confirmation dialog and delete icon button on each rider card.
  2. Vendor App Session Persistence:
     - `apps/vendor_app/lib/features/auth/auth_controller.dart`: `isAuthenticated` evaluates `(!_session!.isExpired || _session!.refreshToken.isNotEmpty)`, enabling valid 30-day refresh tokens to renew transparently via `tryRefresh` without mid-shift logouts.
  3. Order Cancellation State Machine & UI:
     - `workers/api/src/app/core/state_machines.py`: Added `"vendor"` and `"rider"` to `OVERRIDE_ROLES` so cancellation transitions from `assigned` and `dispatched` succeed.
     - `apps/vendor_app/lib/features/stops/stop_detail_screen.dart`: Renders high-contrast `Order Cancelled` container and hides delivery action buttons when order is cancelled.
     - `apps/rider_app/lib/features/delivery/delivery_screen.dart`: Renders `Order Cancelled` banner on cancelled stops, suppressing `Mark Delivered`.
     - `apps/user_app_donor/lib/features/orders/order_card.dart`: Renders `Cancelled` status pill and groups into past orders.
  4. Doorstep COD Subscriptions & Billing Modes:
     - `apps/user_app_donor/lib/features/subscriptions/subscription_screen.dart`: Subscriptions activate directly with Doorstep Cash on Delivery (COD), bypassing payment gateway redirect.
     - `apps/user_app_donor/lib/features/subscriptions/plan_builder_sheet.dart`: Offers 4 options: `billPerDelivery` ("Each jar bill"), `billDaily` ("Daily bill"), `billWeekly` ("Weekly bill"), `billPostpaid` ("Monthly bill").
     - `workers/api/src/app/services/subscription_service.py`: Added `daily_bill` and `weekly_postpaid` to `BILLING_MODES`.
  5. Post-Subscription Cancellation Cash Collection:
     - `workers/api/src/app/services/rider_service.py:routes_today()`: Checks `sub["status"] == "active"`. If cancelled or inactive, sets `is_sub = False` and computes order dues so rider app prompts for doorstep cash rather than displaying ₹0.
  6. Assigned Rider Visibility for Customer:
     - `workers/api/src/app/services/order_service.py`: `LEFT JOIN users ru ON ru.id = s.rider_id` in order detail/tracking queries to return the assigned delivery partner's name and masked phone rather than vendor agency name.
  7. Customer Profile Name Editing:
     - `workers/api/src/app/services/auth_service.py:update_me()`: Permitted customer name update; strictly enforced mobile number immutability.
     - `apps/user_app_donor/lib/features/profile/edit_profile_sheet.dart`: Enabled name editing text field while keeping mobile number locked.
  8. Rider Session Auto-Renewal:
     - `apps/rider_app/lib/core/api_client.dart`: Stored `_refreshToken` in `SharedPreferences`, implemented `refreshSession()`, and added automated 401 retry in `_sendAuthed()`.
  9. Rider Order Cancellation via Vendor OTP:
     - Migration `034_stop_cancellation_otp.sql`: Added `cancel_otp` and `cancel_otp_created_at` columns to `stops`.
     - `POST /v1/vendor/stops/{stop_id}/cancel-otp` -> `VendorService.issue_stop_cancel_otp()`: Generates random 4-digit OTP stored as HMAC-SHA256 digest with 10-minute validity.
     - `apps/vendor_app/lib/features/stops/stop_detail_screen.dart`: Added "Issue Rider Cancellation OTP" action displaying 4-digit OTP dialog for vendor to share with rider.
     - `POST /v1/rider/stops/{stop_id}/cancel` -> `RiderService.cancel_stop()`: Verifies OTP digest, transitions order to `cancelled`, and marks stop `failed` with failure reason.
     - `apps/rider_app/lib/features/delivery/delivery_screen.dart`: Added `_openCancelDialog()` prompting rider for the 4-digit OTP from vendor and reason.
  10. Zero Manual Reloads & Real-Time In-App Sync:
     - Added `WidgetsBindingObserver` lifecycle resumed listeners and periodic background polling across Customer (`donor_shell.dart`, 20s), Vendor (`vendor_shell.dart` + `route_controller.dart`, 15s), and Rider (`delivery_screen.dart`, 15s) mobile apps.
  11. Verification:
     - 560 passed pytest tests in `workers/api`.
     - 137 passed flutter tests in `apps/user_app_donor`.
     - 96 passed flutter tests in `apps/vendor_app`.
     - 9 passed flutter tests in `apps/rider_app`.
     - 0 flutter analyze warnings across all repos.

- Persistent Vendor Session Auto-Renewal & Delivery Failure State Synchronization (2026-11-19, ADR-209):
  1. Vendor App Session Persistence (`apps/vendor_app/lib/features/auth/auth_controller.dart`):
     - `restoreSession()`: On cold boot, checks if `expiresAt` has passed. Instead of clearing the persistent store, it now automatically invokes `await refreshSession()`. If the refresh token is valid, the session is silently extended without dumping the vendor on the login screen.
     - `refreshSession()`: On `ApiException.isNetwork` (low connectivity/offline), credentials remain stored; credentials are wiped only on explicit 401/403 server rejection.
  2. Backend Order State Machine & Failure Propagation (`workers/api`):
     - `src/app/core/state_machines.py`: Added `"failed"` to `LEGAL_ORDER_TRANSITIONS["assigned"]`, enabling autonomous stop failures via `/vendor/stops/{stop_id}/fail` without throwing `InvalidStateTransitionError`.
     - `src/app/schemas/orders.py`: Added `failure_reason: str | None = None` to `OrderOut` and `OrderDetailOut`.
     - `src/app/repositories/order_repo.py`: Included `stops.failure_reason` in `stop_delivery_state()`.
     - `src/app/services/order_service.py`: Propagated `failure_reason` in `detail()` and `tracking()`.
  3. Customer App Delivery Failure Sync & Clear Customer Feedback (`apps/user_app_donor`):
     - `lib/features/orders/orders_controller.dart`: Added `failureReason` to `Order` model, parsed from JSON, and added `formatFailureReason()` to convert technical failure reasons (`DOOR_LOCKED`, `CUSTOMER_UNREACHABLE`, `CUSTOMER_REFUSED`, `INCORRECT_ADDRESS`, `RESCHEDULE_REQUESTED`) into human-readable Hindi/English copy.
     - `lib/features/home/customer_home_screen.dart`: Replaced misleading "Arriving soon" active delivery card with `_FailedDeliveryNoticeCard` when an order failed within 24 hours, showing reason, support CTA, and detail navigation.
     - `lib/features/orders/tracking_screen.dart`: Displays failure reason in error banner and suppresses active rider/stop tracking.
     - `lib/features/orders/order_card.dart`: Hides OTP on failed/closed orders and displays a high-contrast danger failure banner with the failure reason.
  4. Verification:
     - 535/535 pytest tests pass in `workers/api`.
     - 94/94 flutter tests pass in `apps/vendor_app`.
     - 136/136 flutter tests pass in `apps/user_app_donor`.
     - 0 flutter analyze warnings across all repos.

- Customer Welcome & Login Screen Modernization (2026-11-19, ADR-208):
  1. Welcome Mode & Branded Hero Onboarding (`apps/user_app_donor/lib/features/auth/login_screen.dart`):
     - Added `AuthMode.welcome` as the initial landing mode for users on cold boot without an active session (`AuthGate`).
     - Renders pre-rendered 3D delivery hero asset (`assets/delivery_hero.png`) featuring the emerald delivery tempo carrying 20L jars with a smiling delivery driver.
     - Branded copy: "Doorstep Water Delivery", "Pure 20L RO + UV water jars delivered fresh to your doorstep every morning across Bhopal", with water droplet accents.
     - Primary 52dp green CTA button "Login" (`_switchMode(AuthMode.signIn)`), outlined button "Create an Account" (`_switchMode(AuthMode.create)`), and interactive "Terms & Privacy Policy" link.
  2. Form Mode Transitions & Navigation:
     - Header displays a circular floating back button allowing immediate return to Welcome view (`_switchMode(AuthMode.welcome)`).
     - Sign In Mode: 10-digit mobile number, password, support reset dialog, and submit button.
     - Create Mode: Name, optional email, 10-digit mobile number, password, confirm password, DPDP terms link, and create button.
     - Duplicate registration (`409 ACCOUNT_EXISTS`) automatically pivots to Sign In mode with inline notice and password field focus.
  3. Verification:
     - 7 dedicated widget tests in `apps/user_app_donor/test/login_screen_test.dart`.
     - 135/135 Flutter tests pass in `apps/user_app_donor` (100%).
     - `flutter analyze` clean (0 warnings, 0 errors).

- ₹650 Jar Damage Rule Agreement & DPDP-Compliant Android Privacy Policy & Terms Page (2026-11-19, ADR-207):
  1. ₹650 Jar Damage Agreement Checkbox (`apps/user_app_donor`):
     - `lib/features/booking/booking_sheet.dart`: Gated `_canPay(busy)` requiring `_agreedToDamage == true`. Rendered `_damageAgreementCard(busy)` on Step 2 (Schedule & Payment Review) directly above the payment options. Checkbox text: `"I agree to pay ₹650 if the jar is damaged or lost."` with microcopy on zero-advance-deposit reusable asset rules.
     - `lib/features/subscriptions/plan_builder_sheet.dart`: Gated `canSubmit` requiring `_agreedToDamage == true`. Rendered `_damageAgreementCard()` directly above the Start Plan button.
  2. DPDP Act 2023 Compliant Privacy Policy & Legal Page (`apps/user_app_donor`):
     - Created `lib/features/legal/privacy_policy_screen.dart`: Complete statutory disclosure adhering to Digital Personal Data Protection Act 2023, IT SPDI Rules 2011, CERT-In Cyber Directions 2022, and Google Play Store policies.
     - Includes: DPDP 2023 Compliance Badge, Privacy at a Glance, Data Collection & Purpose Limitation (Phone, Name, Delivery Address & GPS, Jar Ledger), Data Storage & AES-256 / TLS 1.3 Encryption, 6-Hour CERT-In Incident Reporting & Direct Affected User Notification Protocol (zero cover-up guarantee), ₹650 Reusable Jar Terms, Data Principal Rights (Access, Correction, Erasure), and Statutory Grievance Redressal Officer in Bhopal, MP (`support@shodashawater.com`).
     - Added interactive Account & Data Deletion request sheet in compliance with Play Store user data policy.
  3. App Entry Points & Navigation:
     - `lib/features/profile/donor_profile_screen.dart`: Added "Legal & Privacy" section with "Privacy Policy & Terms" navigation tile.
     - `lib/features/auth/login_screen.dart`: Transformed registration disclaimer into an interactive `InkWell` navigating to `PrivacyPolicyScreen`.
  4. Verification:
     - 134/134 Flutter tests pass in `apps/user_app_donor` (including 6 new tests across `privacy_policy_screen_test.dart` and `damage_agreement_test.dart`).
     - `flutter analyze` clean (0 warnings, 0 errors).

- Phase 4 Operational Delivery Calmness, 10 AM Cutoff Expectation & Rider Doorstep Cash Clarity (2026-11-18, ADR-206):
  1. Rider Stop Card Doorstep Cash Clarity:
     - `apps/rider_app/lib/features/delivery/delivery_screen.dart`: Replaced legacy boolean fallback with `switch (resolveHandoverMode(stop))`, rendering:
       - `HandoverMode.dailySubscription` -> `Monthly Plan (₹0 Cash)` (eliminates false "Paid Online" labels on subscription refills)
       - `HandoverMode.monthEndDues` -> `Collect Month Dues: ₹X`
       - `HandoverMode.standardCod` -> `Collect ₹X Cash`
       - `HandoverMode.prepaid` -> `Paid Online (₹0 Cash)`
     - Driver doorstep UX now aligns 1:1 with `pod_sheet.dart` handover invariants.
  2. Customer Delivery Window & Cutoff Calmness:
     - `apps/user_app_donor/lib/features/booking/booking_controller.dart`: Added `kSameDayCutoffHour = 10` and `isAfterTodayCutoff()`. `nextServiceableDay()` resolves today if placed before 10 AM, and tomorrow if at/after 10 AM.
     - `apps/user_app_donor/lib/features/booking/booking_sheet.dart`: Retired 24 artificial 30-minute chips and "Change time" button. Standardized schedule card on `Morning (7 AM – 12 PM)` with humane helper text:
       - Today: `"Delivered during today's morning route (7 AM – 12 PM)"`
       - Tomorrow (after cutoff): `"Today's delivery cutoff is closed. Your order will arrive tomorrow morning."`
       - Formatted `_slotDateLabel` as `"Today (Day, Date)"` or `"Tomorrow (Day, Date)"`.
     - `apps/user_app_donor/lib/features/home/widgets/mode_selection_cards.dart`: Updated instant order subtitle to `'Morning 7 AM – 12 PM'`.
     - `apps/user_app_donor/lib/features/orders/tracking_screen.dart`: Modernized customer order reschedule bottom sheet to select day and assign the morning route window card (`Morning Delivery (7:00 AM – 12:00 PM)`).
  3. Verification:
     - 534/534 pytest tests pass in `workers/api` (100%).
     - 229/229 Flutter tests pass across `apps/rider_app` (9), `apps/user_app_donor` (128), and `apps/vendor_app` (92).
     - `flutter analyze` clean (0 warnings) across all three Flutter apps.

- Phase 3 Operational State Machines & Mindful Vendor Capacity Hardening (2026-11-18, ADR-205):
  1. Mindful Vendor Capacity Modernization:
     - `workers/api/src/app/core/state_machines.py`: `DEFAULT_MAX_JARS_PER_SHIFT = 250` (elevated from legacy default of 60) and `DEFAULT_MAX_STOPS_PER_SHIFT = 25`. Added `calculate_vendor_capacity_headroom()` calculating remaining stops, jars, utilization %, and full status across both standard and commercial multi-trip vehicles (up to 5,000 jars).
     - `workers/api/src/app/services/dispatch_service.py`: `vendor_profile` DDL and `_PROFILE_COLS` defaults elevated to 250 jars; `_check_capacity` dynamically elevates legacy uncustomized 60-jar limits to 250 baseline and correctly handles 0-stop caps.
     - `workers/api/src/app/api/v1/admin.py`: `VendorCreateIn` accepts `max_jars` (1..5000 range, default 250); `create_vendor` persists `max_jars_per_shift` on creation.
     - `apps/admin_app/src/routes/(main)/dashboard/vendors/-components/add-vendor-dialog.tsx`: Added `maxJars` state (default "250"), wired into `max_jars` payload, with dedicated input field in dialog.
  2. Rider Duty State Machine:
     - `workers/api/src/app/core/state_machines.py`: Formalized `LEGAL_RIDER_DUTY_TRANSITIONS` (`off_duty` $\leftrightarrow$ `on_duty` $\rightarrow$ `shift_ended` $\rightarrow$ `off_duty`/`on_duty`) and `validate_rider_duty_transition()`.
     - `workers/api/src/app/services/rider_service.py`: Added `ensure_rider_profile()`, `get_duty()`, `set_duty()`, and gated `complete_stop` and `fail_stop` against off-duty execution.
     - `workers/api/src/app/api/v1/rider.py`: Added `GET /rider/duty` and `POST /rider/duty` endpoints.
     - `apps/rider_app/lib/core/api_client.dart`: Added `getDuty()` and `setDuty()`.
     - `apps/rider_app/lib/features/delivery/delivery_screen.dart`: Wired duty status from `routes_today`, added off-duty delivery block in `_openPodSheet`, and added ON/OFF duty status badge in shift progress header.
  3. Return & Deposit Refund State Machine:
     - `workers/api/src/app/core/state_machines.py`: Formalized `LEGAL_RETURN_TRANSITIONS` (`requested` $\rightarrow$ `assigned` $\rightarrow$ `picked` $\rightarrow$ `refunded` / `rejected`).
     - `workers/api/src/app/api/v1/admin.py`: Wired `validate_return_transition()` into `return_assign` and `return_refund`, guaranteeing deposit refunds only execute against `picked` returns with double-refund protection.
  4. Verification:
     - 534/534 pytest tests pass in `workers/api` (100%, 12 new tests in `test_operational_state_machines.py`).
     - 229/229 Flutter tests pass across `apps/rider_app` (9), `apps/vendor_app` (92), and `apps/user_app_donor` (128).
     - `flutter analyze` clean (0 warnings) across all apps.
     - `apps/admin_app`: `biome lint` clean (0 errors).

- Phase 2 Mobile Client State Hardening — Subscription Lifecycle, Vendor Outbox Conflict Quarantine & Checkout Recovery Funnel (2026-11-18, ADR-204):
  1. Customer Subscription Lifecycle State Machine:
     - `apps/user_app_donor/lib/features/subscriptions/subscription_controller.dart`: `SubscriptionLifecycle { canceled, paused, awaitingPayment, lowBalance, active }` with strict prioritized getter.
     - `apps/user_app_donor/lib/features/subscriptions/subscription_screen.dart`: Exhaustive pattern-matching switches on `sub.lifecycle`.
  2. Vendor Offline Outbox & Conflict Quarantine:
     - `apps/vendor_app/lib/features/sync/sync_controller.dart`: Terminal conflict stops quarantined to `_rejected` with SharedPreferences persistence (`vendor.outbox.rejected.v1`). Preserved cash custody warnings.
     - `apps/vendor_app/lib/features/sync/sync_screen.dart`: Rendered cash warnings with manual dismissal action (`Hatayein`).
  3. Customer Checkout Idempotency & Post-Order Guard:
     - `apps/user_app_donor/lib/features/booking/booking_sheet.dart`: Audited post-order idempotency invariants (`_placed != null` routes retries to `_recoverPayment()` or `_switchToCod()`).

- Phase 1 State Machine Hardening — Core Fulfillment, Money Flow & Doorstep Handover (2026-11-18, ADR-203):
  1. Central State Machine & Invariant Engine:
     - `workers/api/src/app/core/state_machines.py`: Created central transition engine defining `LEGAL_ORDER_TRANSITIONS`, `OVERRIDE_FROM`, `OVERRIDE_ROLES`, `TERMINAL_ORDER_STATES`, `DEAD_ORDER_STATES`, `PAID_STATUSES`, and `DELIVERY_CODE_STATES`.
     - `validate_order_transition(from_state, to_state, actor_role)`: Enforces valid state transitions and dispatcher cancellation override guards across all order flows.
     - `validate_late_capture_action(order_state)`: Inspects terminal order status; returns `"refund"` for dead orders (`cancelled`, `rejected`) and `"credit"` for live ones, preventing unearned revenue capture on dead orders.
     - `validate_delivery_resolution()`: Cross-checks financial settlement before marking orders delivered (validates payment confirmation, ₹0 daily subscription, or physical doorstep cash verification).
     - `validate_switch_to_cod()`: Protects against illegal payment mode conversions on paid or cancelled orders.
  2. Repository & Service Wiring:
     - `workers/api/src/app/repositories/order_repo.py`: Imported canonical transitions from `state_machines.py`, eliminating duplicate dict definitions and wiring `validate_order_transition()` directly into `transition()`.
     - `workers/api/src/app/services/payment_service.py`: Enforced `validate_switch_to_cod()` in `switch_to_cod()`.
     - `workers/api/src/app/services/delivery_code.py`: Standardized state definitions around `DELIVERY_CODE_STATES`.
  3. Rider Doorstep Handover State Machine (`apps/rider_app`):
     - `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart`: Introduced typed `enum HandoverMode { dailySubscription, monthEndDues, standardCod, prepaid }` and pure `resolveHandoverMode()`.
     - In `_submit()` and `build()`: Handover mode directly drives UI presentation and validation — subscription refills render the monthly banner with ₹0 due and no cash checkbox, while month-end dues and COD orders strictly require cash verification before delivery completion.
  4. Verification:
     - 522/522 pytest tests pass in `workers/api` (100%, 7 new unit tests in `test_state_machines.py`).
     - 9/9 Flutter tests pass in `apps/rider_app` (6 new unit/widget tests in `pod_sheet_test.dart`).
     - `flutter analyze` clean (0 warnings) across `user_app_donor`, `vendor_app`, and `rider_app`.

- Customer Branding, Android OS Security Permissions & CI/CD Pipeline Renaming (2026-11-17, ADR-202):
  1. CI/CD Workflow & Release Asset Transformation:
     - `.github/workflows/ci.yml`: Matrix runner label updated to `Shodasha Customer App (User)`.
     - `.github/workflows/release.yml`: Matrix runner updated to `Shodasha Customer App (User)`; release artifact renamed to `shodasha-customer-${{ tag }}.apk`; release table updated to accurately reflect customer app role.
  2. Customer Brand Identity & Adaptive Icon Recovery:
     - `apps/user_app_donor/lib/features/auth/login_screen.dart`: Mounted authentic brand logo (`Image.asset('assets/logo.png')`) in an 72×72dp card with subtle border and elevation, replacing generic `Icons.water_drop_rounded`.
     - `apps/user_app_donor/android/app/src/main/res/mipmap-anydpi-v26/ic_launcher.xml` and `ic_launcher_round.xml`: Fixed foreground drawable to reference `@drawable/ic_launcher_foreground` (high-res brand density PNGs), permanently eliminating the generic water drop vector on Android 8.0+ home screens.
  3. Android OS Security Hardening & Permissions (Least Privilege):
     - Added `ACCESS_NETWORK_STATE` and `POST_NOTIFICATIONS` across all three mobile manifests (`user_app_donor`, `vendor_app`, `rider_app`).
     - Hardened network security on all three applications with `android:usesCleartextTraffic="false"`.
     - Added location permissions and hardware feature fallback (`android.hardware.location` optional) to `rider_app`.
     - Created `backup_rules.xml` and `data_extraction_rules.xml` in `apps/rider_app/android/app/src/main/res/xml/` preventing session token leakage.
     - Enriched `<queries>` visibility declarations for dialer (`tel`), navigation (`geo`), and web support (`https`).
  4. Verification: 122/122 user app tests, 90/90 vendor app tests, 3/3 rider app tests, and 515/515 backend pytest tests pass; 0 flutter analyze warnings across all codebases.

- Autonomous Assigned-to-Delivered Transition, Locked Customer Identity & Subscription Cash Hisaab (2026-11-17, ADR-201):
  1. Autonomous Handover & Order State Transition:
     - `workers/api/src/app/repositories/order_repo.py`: Added `"delivered"` to `LEGAL["assigned"]`, enabling direct `assigned -> delivered` state progression.
     - `workers/api/src/app/services/vendor_service.py`: `pod_complete()` accepts orders in either `"assigned"` or `"dispatched"` states, eliminating the 409 Conflict error (`PoD needs a dispatched order (now assigned)`) and eliminating the need for manual admin route dispatch.
     - `apps/vendor_app/lib/features/stops/handover_sheet.dart`: Added prominent inline error banner above action buttons in Step 2; dismisses cleanly upon OTP verification.
  2. Immutable Customer Identity (Name & Phone Protection):
     - `apps/user_app_donor/lib/features/profile/edit_profile_sheet.dart`: Locked `Name` and `Mobile number` fields (`enabled: false`) with 🔒 lock icons and explanation text ("Verified name cannot be changed", "Account phone number is locked"). Only Email remains editable.
     - `workers/api/src/app/services/auth_service.py`: In `update_me()`, enforced validation rejecting any mutation of `phone` or `name` for users once set.
  3. Subscription Hisaab & Cash Collection Logic:
     - `workers/api/src/app/services/rider_service.py`: `routes_today()` queries subscription status and customer ledger dues. For daily subscription refills, sets `amount_due = 0`, `is_subscription = True`. If customer has unpaid monthly dues (`dues > 0`), exposes `is_monthly_dues = True` and `amount_due = dues_paise`.
     - `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart`:
       - Daily subscription delivery (`is_subscription && !is_monthly_dues`): Displays high-contrast `MONTHLY PLAN (मंथली ग्राहक) — Do NOT collect daily cash` banner with ₹0 cash due; hides cash checkbox.
       - Month-end bill collection (`is_monthly_dues && amountDue > 0`): Highlights `Collect ₹X Monthly Bill (महीने का बिल)`, requiring confirmation of consolidated cash collection.
       - One-off COD orders (`!is_subscription && isCod`): Retains standard doorstep cash confirmation.
  4. Verification: 515/515 backend pytest tests pass, 0 flutter analyze warnings across `user_app_donor`, `vendor_app`, and `rider_app`. Remote D1 production order `e825288ae86c44939037061cd3eb7130` transitioned to `delivered`.

- Cloudflare Dashboard Monorepo Build Hardening (2026-11-17, ADR-200):
  1. Root cause: Cloudflare dashboard Git integration executed `pnpm install --frozen-lockfile` in `workers/api`, failing due to missing `pnpm-lock.yaml`.
  2. Resolution: Created and committed `workers/api/pnpm-lock.yaml` (format 9.0) and clean `"build"` script in `package.json` ensuring Cloudflare's runner succeeds cleanly with 0 errors.
  3. CI/CD source of truth: GitHub Actions `deploy-workers.yml` manages all 3 workers (`water`, `water-ops`, `water-admin`).

- In-App Mobile Logo Embedding & Cloudflare Workers Automated CI/CD (2026-11-17, ADR-199):
  1. Mobile UI Logo Integration:
     - `apps/vendor_app`: `vendor_code_screen.dart` renders 88×88dp `assets/logo.png` in a rounded white card (`ShodashaTheme.border`), replacing `Icons.local_drink`.
     - `apps/rider_app`: `login_screen.dart` renders 88×88dp `assets/logo.png` in a rounded white card (`ShodashaTheme.border`), replacing `Icons.water_drop_rounded`.
  2. Workers CI/CD Pipeline (`.github/workflows/deploy-workers.yml`):
     - Triggered on push to `main` with changes under `workers/api/**` or manual dispatch.
     - Environment: Python 3.12, astral-sh/setup-uv, Node.js 22 (Wrangler >= 22.12.0 requirement).
     - Quality Gate: `uv run pytest -q` (515 tests must pass).
     - Deployments:
       - `water`: `uv run pywrangler deploy` (Customer / Donor core API).
       - `water-ops`: `uv run pywrangler deploy --config wrangler.ops.jsonc` (Shared operations API for Vendor & Rider apps).
       - `water-admin`: `uv run pywrangler deploy --config wrangler.admin.jsonc` (Admin portal API).
  3. Verification: 90/90 vendor tests, 3/3 rider tests, 515/515 pytest tests pass; 0 flutter analyze warnings.

- Minimalist Android App Icons & Brand System for Vendor & Rider Apps (2026-11-17, ADR-198):
  1. Brand Architecture & Role Differentiation:
     - Pure white canvas (`#FFFFFF`) with solid charcoal/black artwork (`#111111`), matching Shodasha master branding.
     - Vendor App (V1): Two commercial 20L cans side-by-side with water swoosh and bold `VENDOR` typography (agency/hub volume).
     - Rider App (R1): Delivery scooter carrying 20L cane on rear rack with velocity lines and bold `RIDER` typography (on-the-road transit).
  2. Android Launcher Assets:
     - Mipmap densities (`mdpi`, `hdpi`, `xhdpi`, `xxhdpi`, `xxxhdpi`) generated for both standard and round icons.
     - Adaptive icons (`mipmap-anydpi-v26/ic_launcher.xml` & `ic_launcher_round.xml`, `drawable/ic_launcher_foreground.png`).
     - In-app master `assets/logo.png` (512×512) wired into `pubspec.yaml` and `AndroidManifest.xml`.
  3. Verification: 90/90 vendor tests pass, 3/3 rider tests pass, 0 flutter analyze warnings across both apps.

- Vendor Assignment Auto-Pack Hardening & End-to-End Real-Signal Production Verification (2026-11-17, ADR-197):
  1. Auto-Pack Single-Touch Assignment Flow:
     - `workers/api/src/app/services/dispatch_service.py`: `assign_order` and `auto_assign_trusted_vendor` auto-progress orders from `placed` / `accepted` / `picked` to `packed` before assigning stops, allowing admins and auto-dispatch to immediately assign placed orders without manual warehouse steps.
  2. Production D1 Database Unblock:
     - Remote Cloudflare D1 `shodasha`: Cleared `review_hold = 0` on vendor Yash Gupta (`be27df56e5784b77acb9e1c0af09124b`); linked Rider Aditya (`ed081008-0333-4ca3-9b3a-7d5cb44e5217`) to Yash Gupta in `users.assigned_vendor_id`.
  3. Live Production Signals Lifecycle Verified:
     - Admin Flow (`water-admin.adityathakur452007.workers.dev`): Login (`+917828442476`), user/vendor/zone listing, live zone creation (`POST /v1/admin/zones`), vendor creation (`POST /v1/admin/vendors`), and vendor access code issuance (`POST /v1/admin/users/{user_id}/access-codes`).
     - Customer Flow (`water.adityathakur452007.workers.dev`): Login/register (`+919876543210`), address creation, quote generation (`POST /v1/quotes`), and order placement (`POST /v1/orders`) with Idempotency-Key and 4-digit doorstep delivery OTP.
     - Vendor Flow (`water-ops.adityathakur452007.workers.dev`): Login with access code (`+919755076303`), real-time placed order pool feed (`GET /v1/vendor/placed`), order acceptance (`POST /v1/vendor/placed/{order_id}/accept`), today's route manifest, and rider stop assignment (`POST /v1/vendor/stops/{stop_id}/assign-rider`).
     - Rider & Delivery Flow: Route dispatch (`POST /v1/admin/routes/{route_id}/dispatch`), Rider login (`+919713710316`), route view with drop address, phone, and jar count (`GET /v1/rider/routes/today`), and delivery completion with customer OTP (`POST /v1/rider/stops/{stop_id}/complete`).
     - Reconciliation: Customer order status verified as `delivered` in remote D1!
  4. Verification: 515 pytest tests pass in `workers/api` (1 skipped), 0 issues across all 3 mobile apps in `flutter analyze`.

- Subscription Builder COD Enforcement, Extra Jar Double Verification, Scenario Pause & Cloudflare Pages CI Fix (2026-11-16, ADR-196):
  1. Cloudflare Pages CI Build Stabilization:
     - `apps/admin_app`: Removed `pnpm-workspace.yaml` (which caused `ERROR packages field missing or empty` in `pnpm@9.10.0`) and pinned `"packageManager": "pnpm@9.10.0"` in `package.json`.
  2. Subscription Plan Builder COD & Hide Prepaid:
     - `apps/user_app_donor/lib/features/subscriptions/plan_builder_sheet.dart`: Hid `monthly_prepaid` mode (leaving `per_delivery` and `monthly_postpaid` "Monthly bill"), removed the UPI chip, and defaulted to Cash on Delivery.
     - `workers/api/src/app/services/subscription_service.py`: Updated validation to permit `monthly_postpaid` with `payment_method == "cod"`.
  3. Extra Jar Double Verification:
     - `apps/user_app_donor/lib/features/shell/donor_shell.dart`: Added `_confirmExtraJarOrder()` to intercept checkout when the customer already has an active subscription, preventing unintentional duplicate water jar orders.
  4. Scenario-Based Subscription Pause:
     - `apps/user_app_donor/lib/features/subscriptions/subscription_screen.dart`: Enhanced `_PauseSheet` with quick 1-tap scenario chips (`1 Day`, `2 Days`, `1 Week`, `Until I Resume`, and `Custom Dates`).
  5. Doorstep Delivery OTP Instant Visibility:
     - Added `delivery_otp_state` and `delivery_otp_expires_at` to `OrderOut` schema so list orders responses serialize OTP state.
     - Deployed Cloudflare Worker version `e49db65a-c238-4e01-9654-a4044b9daf1d` to `https://water.adityathakur452007.workers.dev`.
  6. Verification: 514 pytest tests green, 122 user tests green, 90 vendor tests green, 0 flutter analyze warnings.

- Subscription Daily Delivery OTP Lifecycle, D1 Schema & OTP Fallback Hardening, and Vendor Handover English Localization (2026-11-16, ADR-195):
  1. Subscription Daily Delivery OTP Flow:
     - `subscription_service.py`: `list(user_id)` and `get_owned(user_id, sub_id)` search for active subscription orders generated for today (`idempotency_key = sub:{sub_id}:{today_date}`) and attach `today_order: {order_id, state, delivery_otp, window_start}` to the API payload.
     - `apps/user_app_donor`: `subscription_controller.dart` parses `todayOrderId`, `todayOrderState`, and `todayDeliveryOtp` into `SubscriptionEntry`. `subscription_screen.dart` renders a dedicated high-contrast `TODAY'S DELIVERY OTP` card inside `_PlanCard` displaying the 4-digit OTP, delivery status badge, and clear doorstep instructions.
  2. D1 Schema & OTP Retention:
     - `order_repo.py`: Fixed `_table_cols()` and `insert()` to ensure `delivery_otp` column is always preserved and safe against PRAGMA query differences between local SQLite test fixtures and remote Cloudflare D1.
     - `order_service.py`: Fixed `_delivery_view(order_state, stop, order)` to guarantee `delivery_otp` fallback from `order["delivery_otp"]` even before a stop's POD code is populated.
     - `dispatch_service.py`: Synchronized `pod_code` directly with `orders.delivery_otp`.
  3. Vendor App Doorstep Handover Localization:
     - `apps/vendor_app/lib/features/stops/handover_sheet.dart`: Standardized all UI strings to clean English by default using `vtr()` (`Next: Customer OTP`, `Cash Collected (₹)`, `Back`, `Complete Delivery`, `Delivered Jars (Full)`, `Empty Jars Returned`, `Missing cap`).
     - `apps/vendor_app/lib/features/route/route_screen.dart`: Added `Customer OTP Required at Doorstep` badge.
     - `apps/vendor_app/lib/features/stops/stop_detail_screen.dart`: Updated action buttons to `Delivery Handover (Bottles + OTP)` and `Enter Customer OTP`.
  4. Verification: 513 pytest tests in `workers/api` passed (1 skipped), 122 tests in `apps/user_app_donor` passed, 90 tests in `apps/vendor_app` passed, 3 tests in `apps/rider_app` passed, all flutter analyzers 0 issues.

- Cloudflare Pages Admin Build Hardening & CI Stabilization (2026-11-16, ADR-194):
  1. Cloudflare Pages CI Lockfile Fix: Generated valid `apps/admin_app/pnpm-lock.yaml` (format 9.0) resolving `ERR_PNPM_NO_LOCKFILE` during `pnpm install --frozen-lockfile`.
  2. Dependency Pinning & Allow-Builds: Pinned `@biomejs/biome: "2.5.15"` in `apps/admin_app/package.json` to prevent supply-chain release-age violations, and configured `pnpm-workspace.yaml` approving `esbuild` and `workerd` build scripts.
  3. Verification: Validated full automated suites across all surfaces (Admin Vite build, Vendor App 90 tests & analyze 0, User App 122 tests & analyze 0, Rider App 3 tests & analyze 0, Backend API 513 pytest tests).

- E2E Order Flow Hardening, Zero Security Deposit, Direct Vendor Routing & Doorstep Delivery OTP (2026-11-15, ADR-193):
  1. Doorstep Delivery OTP: Minted directly upon order placement (`delivery_code.mint()`) and stored in `orders.delivery_otp` (migration `032_order_delivery_otp.sql`). The 4-digit OTP is returned in `create_order`, `OrderOut`, and `_delivery_view`, and rendered prominently on `quote_confirm.dart`, Customer Home active delivery card, and My Orders card, so the user never has to search for or wait for vendor assignment to see their OTP.
  2. Zero Security Deposit (Instant Orders): Waived ₹150 deposit across backend pricing (`pricing.py`, `config_repo.py`, `config.py`), subscription service, and user app checkout sheets (`deposit_due = 0`).
  3. UPI Payment Disabled / Cash On Delivery Enforced: User app booking sheet enforces COD by default and disables UPI chip with label "UPI (Upcoming in future)". Vendor app handover sheet disables UPI field (set to 0), collecting only Cash on Delivery at the doorstep.
  4. Vendor Fleet Rider Creation & Migration 031: Applied remote D1 migration `031_users_role_rider.sql` updating `users` role CHECK constraint to include `'rider'`, resolving the 500 error when vendors add fleet riders.
  5. Admin Direct User Vendor Assignment: Replaced confusing order-level "Assign" button in dispatch unassigned pool table (`dispatch.tsx`) with "Assign via User" directing admin to `/dashboard/users/$userId`. When admin assigns a vendor to a user, `POST /v1/admin/users/{user_id}/assign-vendor` immediately dispatches any existing `placed` orders to that vendor and binds all future orders to that assigned vendor.
  6. Vendor App Polish: Default language switched to English (`'en'`), Hindi optional. Auto on-duty on login; empty route state displays clean "Waiting for orders".

- Anti-Fraud Hardening, 4-Digit Delivery OTP, Rider Navigation, Vendor Riders Screen, Direct User-Vendor Assignment & D1 Database Reset (2026-11-15, ADR-192):
  1. Delivery OTP: 4 digits (`f"{secrets.randbelow(10_000):04d}"`) minted at dispatch (`workers/api/src/app/services/delivery_code.py`). `PodSheet` in `apps/rider_app` accepts 4 digits (`maxLength: 4`) with hint `• • • •`.
  2. Customer Phone Masking: Customer phone numbers serialized as masked strings (e.g. `+91 99*** **759`) in `GET /v1/rider/routes/today` via `rider_service.py:mask_phone`. Rider app displays masked string and routes phone tap through virtual dispatch bridge (`07554300000`).
  3. Rider Navigation: Stop cards in `apps/rider_app/lib/features/delivery/delivery_screen.dart` provide a 1-tap `Navigate` button launching Google Maps directly with customer drop address.
  4. Direct User-Vendor Assignment: `POST /v1/admin/users/{user_id}/assign-vendor` (`workers/api/src/app/api/v1/admin.py`) allows admin to directly set `users.assigned_vendor_id`. Admin dashboard (`apps/admin_app`) features "Assigned Vendor" column and row action dialog in Users list and direct assignment button in User Detail view. `auto_assign_trusted_vendor` in dispatch routing honors this assignment for all future customer orders.
  5. Vendor Fleet Management: `RidersScreen` in `apps/vendor_app` under "More Tools" hub allows vendors to list fleet riders, register new riders (`POST /v1/vendor/riders`), and view mobile-only credentials.
  6. D1 Database Wipe: Cleaned remote D1 `shodasha` database using `reset_d1_keep_admin_only.sql`, leaving exclusively the verified admin record (`+917828442476`, `id: 1a276f3033644bc496e31f115c5950f2`).

- Worker Split — `water` / `water-ops` / `water-admin` (2026-11-14, ADR-191): The single Python Worker `water` is split into three Workers that share one D1 database (`shodasha`). `app/factory.py::create_app(surface)` mounts only the routers a surface owns: `water` = customer app routes + Razorpay webhook + the `*/15` cron, `water-ops` = vendor + rider routes and return pickup, `water-admin` = all `/v1/admin/*` routes plus the three admin refund writes. `/health` and shared auth (`refresh`/`logout`/`me`) are mounted on all three. Route paths and D1 schema are unchanged; wrong-surface requests now 404. Per-isolate memos cut D1 traffic: 10 s session lookup cache for user/vendor/rider (admin never cached, logout evicts) and 300 s catalog/windows/serviceability cache. Admin BFF uses `WATER_API` → `water-admin` and new `OPS_API` → `water-ops`; vendor/rider APK defaults and CI point at `water-ops`. 512 tests pass; both new Workers are deployed, `water` stays all-routes until APKs/admin are moved.

- Mobile App Binary & Asset Footprint Optimization (2026-11-06, ADR-190): Dramatically reduced APK download and on-disk install footprints across all three Flutter mobile applications (`apps/rider_app`, `apps/vendor_app`, `apps/user_app_donor`) to strictly under 20MB. Configured `--target-platform android-arm64` across all 3 release definitions in `.github/workflows/release.yml`, eliminating ~30MB+ of unused x86 desktop emulator binaries while serving >99.5% of modern Indian physical devices. Configured R8 minification and resource shrinking in `apps/rider_app`, removed dead `cupertino_icons` font asset, purged unreferenced `flutter_map` / `latlong2` dependencies and 7 transient math packages from `apps/user_app_donor`, and deleted dead `login_hero.jpg` asset. Tightened release size budgets in `release.yml` (Donor <= 25MB, Vendor <= 25MB, Rider <= 22MB). Verification: 100% tests green across all 3 apps, 0 analyze issues.

- Prune Legacy / Flagship APKs & CI/CD 3-App Matrix Update (2026-11-02, ADR-189): Deprecated and purged `apps/user_app` and `apps/user_app_legacy_flutter`. Repository now maintains exactly 3 mobile applications: Customer (`apps/user_app_donor`), Vendor (`apps/vendor_app`), and Rider (`apps/rider_app`), plus web admin dashboard (`apps/admin_app`). GitHub Actions CI (`ci.yml`) and Release (`release.yml`) build matrices updated to compile, test, and release all three mobile apps under unified multi-asset releases (`shodasha-donor`, `shodasha-vendor`, `shodasha-rider`) with SHA256 checksums.

- Delivery OTP UI Parity & SSDLC Dispatch Hardening (2026-11-02, ADR-188): Surfaced 6-digit delivery OTP across all customer touchpoints in `user_app_donor` (Home tab active card, My Orders card, and Tracking screen). Enhanced Rider App `PodSheet` to present complete customer name, phone with 1-tap call, address with lift indicator, bottle count, and OTP entry. Hardened backend `workers/api` with phone brute-force rate limiting, strict Pydantic numeric validation, IDOR isolation preventing cross-rider stop completion, and atomic rider audit linking.

- Rider App & OTP Delivery Dispatch Engine (2026-11-02, ADR-187): Dedicated mobile client for delivery riders (`apps/rider_app`) and backend dispatch service (`workers/api`). Riders authenticate with Name + Phone (`POST /v1/auth/rider/login`), fetch today's assigned delivery stops (`GET /v1/rider/routes/today`), and verify 6-digit customer OTP at the doorstep (`POST /v1/rider/stops/{stop_id}/complete`) which executes hardened atomic proof-of-delivery, empty jar returns tracking, and cash reconciliation via `VendorService.pod_complete`. Vendors manage and assign fleet riders (`POST /v1/vendor/riders`, `POST /v1/vendor/stops/{stop_id}/assign-rider`).

- Atomic Vendor Onboarding & Staff Auth Collision Hardening (2026-11-01, ADR-185): Unified vendor creation, verification, shift capacity, and 90-day access code generation into a single atomic backend transaction on `POST /admin/vendors` (`auto_verify: true`). Added role-aware fallback in `AuthService.code_login` so vendor logins query `role = 'vendor'` rather than catching customer users with identical raw numbers. In `add-vendor-dialog.tsx`, streamlined form submission into 1 server call and immediately renders the plaintext access code card and WhatsApp credential link (`/vendor/login`).

- Donor App UI/UX Redesign & Declutter (2026-11-01, ADR-184): Removed useless cart and redundant profile button from `DonorTopBar`, showcasing `assets/logo.png` and keeping quiet notification bell. Integrated real `assets/20l.jpg` into `FeaturedProductsShowcase`. Unsloped `quote_confirm.dart` into a clean receipt card prioritizing delivery window, address, and amount with canonical `AppButton` while hiding raw 36-char UUID in favor of quiet 8-char ref.

- UI/UX Unslop Complete & Merged into main (2026-11-01, ADR-183): Branch `037-uiux-unslop-audit` merged into `main` and pushed. All 16 screen audit documents verified with code parity reports; donor app tokenized on `ShodashaTheme` & `AppSpacing` with zero fractional fonts; vendor app modernized with `AppButton`, coordinate-first navigation, `vtr()` single-locale toggle, and duty gate unslop.


- Screen Unslop V4 Vendor Customers, Inventory, Earnings & Support (2026-11-01, ADR-181): Migrated error state retries in `CustomersScreen`, `InventoryScreen`, `EarningsScreen`, and `SupportScreen` to canonical `AppButton`; migrated Support verification Agree/Disagree actions to `AppButton` (primary, secondary); tokenized Custody badge in `EarningsScreen` (`ShodashaTheme.amberTint`, `ShodashaTheme.warning`); standardized `_CustomerDetailSheet` corner radius to `ShodashaTheme.radiusSheet` (24dp) and list separation to `AppSpacing.md` (12dp); aligned list/card paddings and spacers across all 4 screens to `AppSpacing` tokens; standardized meta typography to 12px `ShodashaTheme.bodySmall`.

- Screen Unslop V3 Vendor Duty & Sync Log (2026-11-01, ADR-180): Migrated `DutyScreen` error retry (`'Dobara try karein'`, primary) and off-duty confirmation CTA (`'Haan, off karein'`, danger) to canonical `AppButton`; migrated `SyncScreen` manual sync CTA to `AppButton` (`kind: AppButtonKind.primary`, with `Icons.sync`, dynamic queue count, and busy spinner); standardized list/card paddings and spacers across duty and sync to `AppSpacing` tokens.

- Screen Unslop V2 Vendor Route & Stops Execution (2026-11-01, ADR-179): Added coordinate-first Google Maps navigation in `RouteScreen` and `StopDetailScreen` with fallback to text search; added `lat` and `lng` to `RouteStop`; migrated stockout prompt, handover CTA, cash collection, pickup complete, and RTO actions to canonical `AppButton`; standardized colors to `ShodashaTheme`; deleted obsolete `triple_sheet.dart` and `pod_sheet.dart`.

- Screen Unslop V1 Vendor Auth & Profile (2026-11-01, ADR-178): Standardized VendorCodeScreen login and WhatsApp buttons on canonical AppButton (primary, secondary); replaced hardcoded WhatsApp URI in ProfileScreen with dynamic digits from kSupportPhone; migrated ProfileScreen error retry, profile save, leave application, WhatsApp support, and logout actions to AppButton with AppSpacing tokens.

- Screen Unslop 09 Donor Wallet & Payment History (2026-10-31, ADR-174): Deduplicated jar custody count from Deposit details card; preserved card grid rhythm on zero-jar custody balances with a quiet disabled return tile; clarified cross-tab dues routing with "Review dues in Plans" and explanatory copy; migrated payment history error view to AppButton and standardized 14px typography.

- Screen Unslop 08 Donor Subscriptions & Plan Builder (2026-10-31, ADR-173): Standardized empty state and pause sheet on canonical AppButton (primary teal with add icon); relocated destructive plan cancellation from a flat red TextButton to a kebab PopupMenuButton ('More options'); replaced solid tealTint skeleton with ShodashaTheme.surface and ShodashaTheme.skeleton placeholder bars; normalized plan builder title to 18px w700 and payment summary text to 12px.

- Screen Unslop 07 Donor Bill Screen & Rating Sheet (2026-10-31, ADR-172): Replaced Icons.share_outlined with Icons.chat_outlined on Help on WhatsApp button; truncated bill header order reference to 8-character uppercase ref; enriched water line item with itemSummary ("2 × 20L Refill"); restricted complaint shortcut in RatingSheet to <= 3 stars; migrated RatingSheet submit to AppButton and tokenized padding.

- Screen Unslop 06 Donor Tracking Screen & Delivery Code (2026-10-31, ADR-171): Standardized card gaps to AppSpacing tokens (10px -> 8dp, 3px -> 4dp) and eliminated fractional 12.5px/11.5px fonts; unsloped tracking banner copy ("Next stop is yours", "Arriving now · Please keep your empty jar ready", "Estimated arrival in ~X–Y mins") and delivery code status badges ("Delivery complete · Code verified", "Code locked after wrong attempts · Request a new code"); standardized window time to 16px w700.

- Screen Unslop 05 Donor Orders List & Order Card (2026-10-31, ADR-170): Demoted "View bill" on closed orders to AppButtonKind.secondary (eliminating illegal solid green button); truncated 32-char UUID to 8-character uppercase ref; added whole-card onTap to AppCard (Track on active, Bill on closed); omitted Active section when empty to reveal past orders above fold; standardized price to 18px and meta text to 12px; sanitized stale banner copy ("Connection issue · Showing saved orders").

- Screen Unslop 04 Donor Booking Flow & Confirmation (2026-10-31, ADR-169): Standardized QtyStepper directly on ShodashaTheme (pruned dead ShodashaColors); restricted recurring schedules to supported Daily/Alternate/Weekly; migrated payment recovery actions to AppButton hierarchy (COD primary, retry/check secondary); normalized quote_confirm and product_detail padding to AppSpacing.lg/md and cleaned attention status to 'Order placed · Awaiting payment'.

- Screen Unslop 03 Donor Home & Mode Cards (2026-10-31, ADR-168): Unified ModeSelectionCards on neutral ShodashaTheme.surface with border and circular tinted icon badges; standardized RO+UV trust badge to StatusPill with StatusPillTone.brand; standardized copy on 20L refill exchange, refundable jar deposit, support contact, and lab reports.

- Screen Unslop 02 Donor Shell, Navigation & Notifications (2026-10-31, ADR-167): Double-tap back protection on Home tab via PopScope (2s threshold with snackbar prompt); non-home back navigates to Home. Neutral surface AppBar on NotificationsScreen. Truncated 8-character uppercase order IDs in notifications; capitalized Plan status badges (Active, Paused, Cancelled). Calm offline strip ("You're offline · Showing saved data") with 8dp vertical padding and 12px token; restored banner trailing period removed.

- Screen Unslop 01 Donor Auth, Shell Entry & Onboarding (2026-10-31, ADR-166): Replaced stock model and bulbous header in `DonorLoginScreen` with a tactile 20L canister badge, quiet trust pill, and canonical tagline. Standardized form inputs on `AppTextField` and `AppSpacing` tokens; auto-focuses password on 409 account pivot. `AuthGate` eliminates false cold-boot restore failures; `first_run_sheet.dart` protects against accidental scrim dismissal by only persisting flag on explicit user choices.

- Slice 9 subtle elevation shadows & telemetry shimmer (2026-10-31, ADR-165): Unified 2dp drop shadow token `ShodashaTheme.subtleCardShadow` (`BoxShadow(color: Color(0x0A000000), blurRadius: 8, offset: Offset(0, 2))`) normalized across donor `AppCard` and vendor route stop cards. Converted `LivePurityCard` to `StatefulWidget` with a gentle, finite telemetry entrance pulse on the lab-tested verification badge respecting OS reduced-motion settings.
- Slice 8 vendor single-locale toggle & string unslop (2026-10-31, ADR-164): Implemented `VendorLocaleController` singleton in `apps/vendor_app/lib/core/vendor_locale.dart` (Hindi default, SharedPreferences persistence) and added live `SegmentedButton` language toggle in `ProfileScreen`. Replaced all slash-concatenated bilingual strings (`"Duty / ड्यूटी"`, `"Customers / ग्राहक"`, `"Earnings / कमाई"`, `"Stock / स्टॉक"`, `"More / अधिक सेवाएं"`, `"Delivery Issue / RTO"`, `"Damage Reason / खराबी की वजह"`, etc.) across `vendor_app` with clean, single-language expressions driven by `vtr(hi, en)`.
- Slice 7 error resilience & tracking navigation (2026-10-31, ADR-163): Clean navigation pop and stopTracking() on order cancellation in `tracking_screen.dart` eliminating background polling and back-stack pollution; `MyOrdersScreen` displays cancellation confirmation banner and refreshes list. Replaced fragile substring matching (`.contains('internet')`, `.contains('Network')`) with typed domain state (`BookingController.ratesOffline`, `SyncController.tone` / `SyncResultTone`).
- Slice 6 donor craft polish & touch targets (2026-10-31, ADR-162): Standardized StatusPill border radius to 8dp (`ShodashaTheme.radiusSm`) in `status_pill.dart` and normalized typography hierarchy in `order_card.dart`, `tracking_screen.dart`, and `subscription_screen.dart`. Single-sourced support phone constant to `AppConstants.kSupportPhone` across dialer, WhatsApp launcher, and clipboard fallbacks. Constrained plan builder stepper buttons and choice chips to 48dp minimum bounding touch targets. Added subtle `HapticFeedback.lightImpact()` to quantity steppers and primary action buttons.
- Slice 5 hygiene & cross-cutting foundation (2026-10-31, ADR-161): Centralized month/weekday names into `apps/user_app_donor/lib/core/utils/date_utils.dart` (`kShortMonths`, `kShortWeekdays`), deduplicating across 6 donor files. Fallback map pin centered on central Bhopal (`23.2599, 77.4126`). PlanBuilderSheet submission guarded by `_qty > 0 && _schedule.isNotEmpty`. Wallet screen guards against ₹0 flash on failed/initial fetches. Notification order IDs shortened to `#...${id.substring(id.length - 6)}`. Semantics labels added for avatar, purity metrics, and order tracking dots. Canonical dictionaries `authStrings` / `ordersStrings` aliased to legacy keys for compatibility.
Shodasha vendor app (007, built 2026-10-02; ADR-055 added Customers + Stock → 7 tabs; ADR-056 consolidated to 4 tabs + More drawer): vendor OTP login → duty (off-guard confirmed) → today route (search→customers, stock header, sync chip) → stop triple (version-fenced) → PoD OTP + GPS soft-flag → offline sync batch (loading branch) → earnings → support queue + verify → drawer (stock log, profile, WhatsApp, logout). See `Feature_docs/vendor-app/spec.md`.
- 016 dashboard (branch 016-vendor-dashboard, ADR-064): Route tab top composes one screen — TodayStrip (`summarizeToday` pure fold over `RouteStop`s: distinct users, jars, UPI/COD collect paid-excluded) + one CTA per state (Sync backlog → Triple first-pending → all-done text) + inline money (`EarningsController` reuse: jama cash/upi + flagged-hold, display-only) + can-ledger rows (`CustomersController`: held/dues nonzero-only). Backend: `placed_pool(vendor_id)` zone-scoped (zones/vendor_zones instr match; unzoned admin-only) + `today_customers` gains `held`/`dues` via `ledger.get`. No new tabs/endpoints/tables/packages.
- Production customer auth/deploy (2026-10-24, ADR-132): Cloudflare Worker `water` at `https://water.adityathakur452007.workers.dev` (version `07e98028-2434-4487-aad1-be52938f97cb`); D1 `shodasha` at schema 027 after backfilling 002-023 bookkeeping and applying 024-027. `POST /v1/auth/user/register` validates name/phone/password/device, hashes with PBKDF2-HMAC-SHA256 at the Cloudflare WebCrypto maximum 100,000 iterations, inserts `users`, then `_issue_session`; `POST /v1/auth/user/login` finds the phone, verifies the stored cost/salt, uses `DUMMY_HASH` for unknown/empty-password timing, and issues the same session pair. Existing users with empty `password_hash` fail closed until admin reset. Live checks: catalog 200, empty login 400 VALIDATION, register/login 200, wrong password 401 UNAUTH; the temporary user was removed and 9 production users remain.
- Audit verification (2026-10-24, read-only, ADR-133): live auth flows and webhook fail-closed behavior match the above. Money/subscription tracing found five P0s that change no routes but invalidate release promises: dues UPI 500s on the `payments.order_id` FK after creating the provider order; canceled `link_sent` orders stay payable, countable as dues, and settleable by webhook; cancellation writes off dues/claims refunds with zero payments; the production cron handler creates no subscription orders; same-key intent retries return a provider ref absent from `payments`. Full call/evidence map: `Feature_docs/platform-audit/2026-10-24-auth-upi-subscriptions-vendor-audit.md`. No code or user flow changed in this audit; destructive live testing stopped after the dues 500 and local SQLite carried the rest.
- Phase 0 measurement layer (2026-10-25, ADR-140, staging/local only): `GET /health` now lives in `app/api/health.py` and runs `SELECT 1` through the normal DB dependency with a 2 s timeout and a 5 s per-isolate cache; success stays exactly `{"status":"ok"}`, failure is 503 + `{"status":"degraded","checks":{"db":"error"}}`, both `Cache-Control: no-store`. `app/core/observability.py` emits one redacted JSON line per sampled request (`route` template, method, status, duration, trace id, `db_queries`/`db_roundtrips`/`db_rows_read`/`db_rows_written`); 4xx/5xx and slow requests always log, healthy fast paths sample deterministically. `app/db_d1.py` counts D1 `meta.rows_read`/`meta.rows_written` (batch = N statements, one roundtrip); `AsyncSqliteConn` counts local rows. Trace ids are sanitized to `^[A-Za-z0-9._-]{1,64}$` before echo/log. Staging is `water-staging` + `shodasha-staging` with cron disabled; `scripts/seed_phase0.py` builds the deterministic dataset and `scripts/bench_phase0.py` runs the guarded GET-only A/B/C profiles. Free-plan 10 ms CPU returns intermittent `1102`/`1101` before the app; see ADR-140. Results and safe commands: `Feature_docs/performance/2026-10-25-phase0-results.md`, `Feature_docs/performance/phase0-runbook.md`.
- Capacity audit (2026-10-25, ADR-139, read-only): the 1,000-user model and evidence table live in `Feature_docs/performance/2026-10-25-1000-user-capacity-audit.md`. Hot paths confirmed: `GET /orders/{id}` = 7 sequential queries + `PRAGMA table_info('stops')` (`order_service.py:329-391`, `order_repo.py:164,439`); `GET /billing/dues` = N+1 paid-sum/dues-posted per open order (`payment_service.py:211-231`); vendor `GET /vendor/routes/today` ≈ 82 queries per 40 stops (`vendor_service.py:302-366`); admin metrics/overview = full-table aggregates on a 60s poll (`admin.py:1229-1243,1259+`, `admin_read_repo.py:50-115`); cron `*/15` processes every due subscription sequentially and advances `next_run` before order creation (`scheduler.py:119-143`, `subscription_service.py:885-894`), so ~70–100 due subs approach/exceed the 1,000 D1 queries/invocation Paid cap. Cancel/webhook/transition paths are multi-statement and non-atomic on D1 (`order_repo.py:456-547`, `payment_repo.py:375-442`, `db_d1.py:111-115`). No route or user flow changed; this note records the audited call chain.
- Agent tooling (2026-10-25, ADR-137): the global OpenCode config registers the remote Cloudflare MCP server (`https://mcp.cloudflare.com/mcp`, OAuth), and 19 official Cloudflare skills are installed under `C:\Users\Hp\.agents\skills`; no app route or runtime flow changed. New OpenCode sessions can call Cloudflare account tools through MCP, while `wrangler` remains the deploy/D1 path used by this project. The OAuth grant is Full access and its token lives at `C:\Users\Hp\.local\share\opencode\mcp-auth.json`, outside the repo. The optional `cf` CLI is not installed.
- Free-tier launch readiness (2026-10-26, ADR-146, docs only): no route, function, schema, or UI change. The operating flow is **deploy gate (G1) → read-only smoke (G2: `/health` + `/v1/catalog` + `/v1/windows`) → alerts/external `/health` monitor (G5) → daily owner checklist → GO/NO-GO**. The approved pilot envelope is 50 registered / 10 DAU / 5 concurrent, COD only, no UPI, no new auto-delivery subscriptions, vendor route ≤20 stops. Production traces stay off; `/health` remains the one-D1-probe endpoint with a 5 s per-isolate cache and `no-store`. Default is **NO-GO for a transactional pilot** until separately approved staging auth (G3) and cron (G4) probes pass; G0/G6 are approved, G1/G2/G5/G7 are not started. Docs: `Feature_docs/performance/2026-10-26-free-tier-launch-readiness-spec.md`, `free-tier-launch-runbook.md`.

```
VendorApp (main.dart: liveApi w/ accessTokenGetter → Bearer tracks session)
 └─ AuthGate (restore → login / shell)
 └─ VendorShell (duty gate → 5 tabs: Route·Sync·Earnings·Support·Profile)
     ├─ DutyController.setDuty → POST /vendor/duty (duty-off repools pending stops to failed + audit, same flow)
     ├─ RouteController.load → GET /vendor/routes/today (stops sorted by seq) + Pull → POST /vendor/placed/{id}/accept
     ├─ StopsController.commitTriple → POST triple + Idempotency-Key + version
     │    └─ 409 STALE_STOP → pull-fresh; NETWORK → SyncController.enqueue
     ├─ StopsController.completePod → POST pod (OTP + GPS soft-flag)
     │    └─ Phase 1: OTP = stop's stored random code (015, minted at dispatch;
     │         NULL rows accept the legacy deterministic code); wrong code reads
     │         as not-found (no oracle), 5 fails lock 429; user tracking shows
     │         the same stored code (order detail delivery_otp).
     ├─ SyncController.syncNow → POST /vendor/sync batch (applied/replayed/rejected per-stop)
     │    └─ Phase 2 (ADR-204): Terminal conflicts (`STALE_STOP`, `ALREADY_COMPLETED`, etc.)
     │         are quarantined from `_queue` (preventing infinite replay loops). Stops with
     │         `cashAmountPaise > 0` preserve cash custody notes in `_rejected` and local storage
     │         (`vendor.outbox.rejected.v1`) until manual review (`discardRejected`).
     ├─ EarningsController.load → GET /vendor/earnings (flagged_hold display-only)
     └─ SupportController.verifyComplaint/vendorCheckQuality
          └─ Phase 1: vendor agree → vendor_confirmed (+≥10-char note), never
               resolved — only the admin release writes resolved.
Outbox persists in SharedPreferences (vendor.outbox.v1 & vendor.outbox.rejected.v1); money display-only via rupees() paise→Rs.
- 017 sync (branch 017-flow-sync, ADR-065): `GET /orders/{id}` gains `delivery_otp` (owner + assigned/dispatched; user tracking code row) → PoD closable; `POST /vendor/stops/{id}/cash` (owned-stop, deterministic stop+amount dedupe, 409=already-jama) → `mark_paid_cash` + `in_hand` bump + sync `cash_amount` ride → user badge flips on poll; one-tap cash button (COD unpaid) + outbox now actually wired to TripleSheet; `hold_blocked` computed on route+stop (ledger>3, lights dead UI); duty persisted on vendor_profile (ensure convergence); quality on table; admin payouts gen/approve, custody confirm, reco close, zones list + UI (capacity PATCH via BFF, zone attach/detach, refunds actions, payouts, day-close, custody); user dues pay-link + reschedule key; returns assign (vendor+date→route)/pickup (owned-stop, held−/caps→dues)/refund (picked-only, settings deposit rate) + vendor pickup card + admin buttons.
- Resilience: GET single-flight + replay-safe retry (3, backoff+jitter, Retry-After) + 60s sync flush; 401/403 → forceLogout → login; logout clears outbox.
- Phase 5 (029-remediation): vendor 401 → tryRefresh once → retry (silent renew; 403 never; refresh opts out — no loop) → else expireSession (honest copy, outbox kept). Duty from GET /vendor/profile.on_duty (+repooled on setDuty-off). RouteController 60s discovery Timer on-duty/foreground only; acceptPlaced → POST /vendor/placed/{id}/accept → route reload. Stops carry paid_sum; predicates isPaid/isPartial/isLinkSent + remaining shared per surface (app + web copies).
- Phase 4 (029-remediation): BOTH apps now share the resilience shape (user ApiClient copied from vendor — no shared abstraction; user ctor also carries the https-or-loopback assert). User `_boot` mirrors vendor (loadOrCreateDeviceId → stable X-Device-Id; onUnauthorized → forceLogout local-only wipe incl. selected-address pref). Catalog: `HttpCatalogApi(ApiClient.catalog)` inside the existing `CachingCatalogApi` (live GET /catalog on home init, hardcoded fallback kept — zero backend change). Help (ADR-177 unslop): SupportScreen with compact helpline hero, elevated complaints tracking & entry before FAQs; launchUrl wa.me primary + unawaited clipboard fallback + snackbar; tanker sheet → tel: Call on the single kSupportPhone constant.
- Release: push main → version (shared vX.Y.Z) → matrix(donor + vendor + rider APKs) → one Release (shodasha-donor / shodasha-vendor / shodasha-rider + SHA256SUMS + file table); CI matrix verifies all three mobile apps per PR.
- Addresses (ADR-175 unslop, ADR-186 redesign): list (counter "X of 3 saved", sticky bottom AppButton CTA with locked state at 3 addresses) + tag-first bottom sheet (Home, Work, Other tag chips; House/Flat/Floor no., Apartment/Street/Locality, 6-digit Pincode with live serviceability check, Landmark, and 20L Jar Lift-Logistics toggle; completely removed map picker and confusing GPS coordinates; silent Bhopal lat/lng 23.2599, 77.4126 default for API schema compliance) → toApi maps line→`formatted` → POST/PATCH /addresses; 409 when an undispatched order uses it.
- Demo: Demo sheet → POST /v1/auth/demo (config flag + code hash → normal session) → demo customer sees Rs-206 dues order; demo vendor sees today route stop → triple → PoD → earnings. D1 prerequisite (ADR-054): config/audit_log come from 010_config_audit.sql (never existed on D1 — init_schema is local-only); pre-010 DB fails closed (401, not 500).
- Port gaps (ADR-055): address form (house/street/area + Use-current-location via LocationService → POST/PATCH /addresses full format) → SelectedAddressStore id → Home bar + checkout resolve() agree; vendor Customers tab → GET /vendor/customers (stops grouped by customer, search) → detail sheet; Stock tab reads RouteController loading sheet (no new endpoint); Profile tab → GET/PATCH /vendor/profile (synced label); Support tab → GET /vendor/complaints queue (tap fills verify-by-id) → existing verify. D1 prerequisite: 011_port.sql applied once (ALTERs are apply-once; CREATEs idempotent).
- 014 simplify (ADR-059): Home `_ScheduleCards(Ek Baar 8-12 once / Roz ka Plan daily)` → controller.deliveryType → `_WalletStrip(safe message)` → grid (no search) → buy-box (qty only) → `placeCheckout(api.createQuote → api.createOrder[quote_total/rate_version/expires_at] → upiIntent/cod)` → `showOrderConfirm(wallet-safe message)` → track. Backend `compute_quote(deposit_already_paid)` container-only once-only; `OrderService.create` waives + accepts pre-waiver quote. Fixed `Subah 8-12` label, slots only mint window_start ISO. All-days `nextServiceableDay` (no Sunday skip).
- 015 sync (ADR-060): User `Order(+paymentMode/Status)` → tracking badge + bill mode; subs Due/Paid via dues; `UserShell._refreshLedger(api.ledgerMe→applyLedger)`. Vendor `today_route/_owned_stop JOIN orders+addresses` → `RouteStop(+payment/total/status)` → stop badge; `GET /vendor/placed` pool for Pull button (Phase 2: Pull → POST /vendor/placed/{id}/accept); `GET /ledger/me` wallet truth. Android `POST_NOTIFICATIONS` + `backup_rules/data_extraction` (no backup of tokens).
- Phase 2 Split B money rules: cash overpay → 422 OVERPAY (client posts invoice remainder); cancel refunds paid_sum; refunds maker-checker (claimer≠completer) + claim/complete audits; reschedule + sub-create honor Idempotency-Key; COD checkout best-effort cod-confirm (dues visible now, doorstep carry covers).
- Phase 9 (029-remediation, ADR-091): motion inventory — user skeletons (orders list + tracking detail + subs list + support section, blueTint boxes) + tracker `_Dot` 200ms scale-pop/check-fade (transform+opacity, `disableAnimationsOf` static) + vendor hand-rolled `cascade.dart` (once-only, gated; no flutter_animate dep) + admin `reduce` guard in styles.css + dashboard `CountUp` (change-only rAF, instant under reduce/mount/SSR); Toaster + SnackBars carry the confirmation/aria-live leg on all surfaces.
- ADR-101 edge cases (2026-10-06):
  1. Subscription cancellation (`POST /v1/subscriptions/{id}/cancel`): computes prorated unused days refund ($R = \lfloor P \times \frac{D_{\text{remaining}}}{D_{\text{total}}} \rfloor$), updates DB status to paused with canceled_at timestamp (safely respecting SQLite CHECK constraint), and auto-schedules bottle return pickup row in `returns` with customer's `upi_id`.
  2. Incremental empty deficit bottle deposit: `pricing.py` calculates `net_uncovered = max(0, n_container - e_vs_containers - covered_jars)` so existing subscribers ordering ad-hoc extra jars without extra empties are correctly charged ₹150 collateral deposit per extra unbacked bottle.
  3. Vendor planned leaves & route cover: vendor requests leave (`POST /v1/vendor/leaves`), admin reviews (`POST /v1/admin/vendor-leaves/{id}/review`) and assigns `cover_vendor_id`. `dispatch_service.py` (`route_for_vendor`, `least_loaded_vendor`) routes stops to `cover_vendor_id` and excludes on-leave vendors.
  4. Mid-route stockout emergency SOS: vendor reports stockout (`POST /v1/vendor/stockout`), vendor marked off-duty, pending route stops automatically repooled to unassigned pool for other vendors.
  5. Live stops-ahead transparency: `GET /v1/orders/{id}` returns `stops_ahead` + populated rider; user tracking screen displays `_LiveStopsAheadBanner`.
- ADR-102 resilience & snapshots (2026-10-06):
  1. Address Freeze Snapshotting: `OrderService.create` captures immutable JSON address snapshot (`address_snapshot_json`) stored in `orders`. `today_route` and `_owned_stop` overlay snapshot values onto route stops, isolating in-flight deliveries from subsequent profile address mutations.
  2. Doorstep Jar Quality Inspection & Damaged Bottle Accounting: `triple_commit` accepts `damaged_empties` and `empty_condition`. Calculates usable empties (`empties_back - damaged_empties`) so damaged bottles are not credited against customer `held` liabilities (`d_held = fulls_given - usable_empties`), and logs incident into `damaged_containers` table. `TripleSheet` in `vendor_app` provides stepper and reason dropdown.
  3. Delivery Failure / RTO Flow: `POST /v1/vendor/stops/{stop_id}/fail` transitions stop and underlying order to `failed` state with reason codes (`DOOR_LOCKED`, `CUSTOMER_UNREACHABLE`, `CUSTOMER_REFUSED`, `INCORRECT_ADDRESS`, `RESCHEDULE_REQUESTED`) and writes audit log. `stop_detail_screen` adds RTO dialog; `tracking_screen` in `user_app` displays RTO banner and WhatsApp support re-attempt action.
- ADR-106 Pyodide Worker hardening & D1 batching (2026-10-07):
  1. Non-Deadlocking Lock: `_SafeWriteLock` in `app/db.py` replaces blocking `threading.Lock`, preventing concurrent HTTP requests from deadlocking single-threaded Pyodide event loop across `await` points.
  2. Single-Trip Auth JOIN: `SessionRepo.find_session_user_by_access_hash` combines session and user verification into 1 SQL round trip across all Bearer token endpoints.
  3. D1 Batching on Order Creation: `OrderRepo.insert` issues order, event, and deposit ledger records in 1 atomic `batch()` round trip with inline `address_snapshot_json`, slashing D1 calls from 11 to 3.
  4. Async def Routes: `quotes.py:create_quote`, `catalog.py:get_catalog`, and `catalog.py:get_windows` converted from sync `def` to `async def` to bypass `anyio` threadpools.
  5. Post-Response GC: `entry.py` triggers `gc.collect(1)` after each fetch to purge Pyodide `JsProxy` allocations and protect the 128 MB isolate heap limit.
- ADR-107 Frontend Redesign, COD Idempotency & Vendor Onboarding (2026-10-07):
  1. Customer Checkout Idempotency Lifecycle: `showCheckoutSheet` calls `controller.refreshIdempotencyKey()` to mint a fresh key per checkout session. On checkout success (`onDone`), `resetBookingSession()` clears `idempotencyKey = null` and resets booking counters so subsequent orders or mode changes never trigger HTTP 422 `PAYLOAD_MISMATCH`.
  2. Admin Web Vendor Onboarding & Access Code Wizard: Admin navigates to `/dashboard/vendors` -> clicks "+ Add New Vendor" -> enters Name, Phone, Zone, KYC note -> frontend chains `POST /v1/admin/vendors` -> `POST /v1/admin/vendors/{id}/verify` -> `POST /v1/admin/vendors/{id}/access-codes` -> renders Plaintext Access Code with copy & direct WhatsApp onboarding message.
- ADR-108 Operating Zones Management & Inline Vendor Provisioning (2026-10-07):
  1. Operating Zones Endpoints: `POST /v1/admin/zones` creates a new zone with `name` and comma-separated `pincodes`. `PATCH /v1/admin/zones/{zone_id}` updates zone status/name/pincodes. `GET /v1/admin/zones` aggregates `COUNT(vz.vendor_id) AS vendor_count`.
  2. Admin Web Zones Route: `/dashboard/zones` (`ZonesTable`) allows searching by name/pincode, filtering active/inactive status, and inspecting assigned vendor agencies per zone.
  3. Inline Zone Provisioning on Vendor Onboarding: `AddVendorDialog` includes an inline `+ New Zone` trigger that opens `AddZoneDialog`. When created, the newly minted zone is immediately selected in the dropdown without discarding in-progress vendor input.
- ADR-109 Access Code Expiry Flexibility & Vendor Detail D1 Batching (2026-10-07):
  1. Vendor Detail Single Round Trip: `GET /v1/admin/vendors/{vendor_id}/detail` executes 6 queries concurrently via `conn.batch(stmts)` across the Pyodide bridge to Cloudflare D1 with indexed subquery for stops, preventing isolate hangs.
  2. Access Code Issue Dialog UX: `IssueCodeDialog` presents duration presets (30d, 60d, 90d, 180d, Custom Date) and serializes to ISO format automatically; backend `_parse_iso_or_days` accepts numeric days, simple dates, and ISO timestamps.
- ADR-110 Core Flow Fixes: UPI Verification & Polling, COD Idempotency Auto-Refresh, Customer Profile Editing, Trusted Vendor Auto-Routing & Subscription Activation (2026-10-11):
  1. UPI Deep-Link & Polling Verification: In `apps/user_app`, `placeCheckout` captures real UPI intent link (`intent['link']`). In `booking_sheet.dart`, hardcoded dummy string `shodasha@upi` is removed. `_collectUpi` and `_onGatewaySuccess` transition to `_Phase.paying` and invoke `_verifyOrPollPayment` which polls `GET /orders/{id}` up to 5 times (every 2s). Order is ONLY marked completed if server confirms `payment_status == 'paid_upi'`. Unconfirmed payments show honest status with Retry and "COD chunein" fallback buttons.
  2. Automatic Idempotency Key Refresh on Payment Mode Switch: In `BookingController`, `set paymentMode` automatically calls `refreshIdempotencyKey()`. Switching between UPI and COD or clicking Retry immediately mints a fresh key, preventing HTTP 422 `PAYLOAD_MISMATCH`.
  3. Trusted Partner Customer-Vendor Auto-Routing: In `workers/api`, migration `024_user_assigned_vendor.sql` adds `users.assigned_vendor_id`. When admin assigns an order (`dispatch_service.py:assign_order`), customer is permanently bound to that vendor. Subsequent repeat or recurring orders for that customer automatically route to this trusted vendor via `auto_assign_trusted_vendor` in `order_service.py` with capacity, zone, and leave validation.
  4. Customer Profile Editing & Security Deposit Accounting: `ProfileController.updateProfile` calls `PATCH /v1/auth/me` with strict 10-digit phone and `@gmail.com` validation. `ProfileScreen` renders User Identity Card with "Badlein" bottom sheet and displays explicit ₹150 refundable collateral deposit information.
  5. Subscription Plan Activation: `_MonthlyPlanCalculatorState` in `subscription_screen.dart` equips users with a "Ye Subscription Shuru Karein" action button to activate selected plans.
- ADR-111 Doorstep COD Auto-Reconciliation on PoD, Multi-Jar Cart Settlement & Vendor Custody Handover (2026-10-11):
  1. Doorstep COD Auto-Reconciliation on PoD: `completePod` (`POST /vendor/stops/{stop_id}/pod` with `cash`) -> in `vendor_service.py:pod_complete`, under `WRITE_LOCK`, if an order is unpaid and cash is submitted (`cash_paise > 0`), automatically invokes `PaymentRepo.mark_paid_cash_locked(stop["order_id"], cash_paise, vendor_id)` (marks order `paid_cash` or `partial_dues`, inserts payment row, reconciles customer dues in ledger) and increments `vendor_profile.in_hand += cash_paise` in the same atomic transaction.
  2. Vendor App PoD Sheet Cash Prefill: In `apps/vendor_app/lib/features/stops/pod_sheet.dart`, `initState` prefills `_cash.text` with `(widget.collectPaise ~/ 100).toString()` when `collectPaise > 0` and mode is `cod`, reducing doorstep friction for delivery drivers while allowing adjustment for partial amounts.
  3. Multi-Jar Mixed Cart & Subscription Deposit Waiving: Confirmed multi-item SKU quote generation handles arbitrary mixed line items (`n_refill * 28 + n_container * 30`) and computes net uncovered container deposits (`max(0, n_container - empties - covered_jars) * 150`). In `scheduler.py`, fetches `deposit_paid` from `LedgerRepo` and passes `deposit_already_paid_paise=dep_paid` to `pricing.compute_quote`, ensuring active subscriptions never double-bill security deposits on recurring replenishment runs.
  4. Admin Payout & Custody Handover: In `admin.py:payout_generate` and `payout_approve`, attaches `in_hand_custody` to the payout payload and audit log, giving operators immediate visibility into unreturned agency cash before approving payouts.
- ADR-112 Background Query Optimization, Lazy Tab Mounting & Payment History Auth Injection (2026-10-11):
  1. Payment History Authenticated Injection: `ProfileScreen` and `OrdersScreen` pass the authenticated `ApiClient` instance (`api: widget.api ?? _c.api`) to `PaymentHistoryScreen`. `ApiClient` adds `hasToken` public getter. `PaymentHistoryScreen._fetchPayments()` verifies `_api.hasToken` before calling `GET /v1/payments/me?limit=50`, presenting a login prompt if unauthenticated, and shows session-expired copy on 401/403, preventing rapid 401 retry loops.
  2. Lazy Tab Mounting in User Shell: `UserShell` tracks `_visitedTabs` in state. Unvisited tabs inside `IndexedStack` render `const SizedBox.shrink()`, lazily mounting tab trees only when the user explicitly taps their bottom navigation destination. Prevents the 5-6 concurrent query storm on app launch (`/catalog`, `/addresses`, `/ledger/me`, `/orders`, `/auth/me`).
  3. Guest-Safe Orders Loading: In `OrdersScreen.initState`, `controller.load()` is guarded by `isAuthenticated` so guest browsing never triggers an unauthenticated `/orders` request.
  4. Cloudflare D1 Composite Index: Migration `025_payments_user_index.sql` adds `CREATE INDEX IF NOT EXISTS idx_payments_user_created ON payments (user_id, created_at DESC)`, converting payment history lookups from full-table scans to O(log N) index seeks.
- ADR-115 026 Monthly Billing Modes Merge (2026-10-17, ADR-114 workstream):
  1. Monthly billing modes restored from branch 026: `POST /v1/subscriptions` accepts `billing_mode` (`per_delivery` default, `monthly_prepaid`, `monthly_postpaid`) and validates strict `payment_method` (`upi`|`cod`); `subscription_service.py` grafted into main's evolved service (idempotent create, proration cancel, deposit waiving kept); `notifications` of `list`/`get_owned` expose `billing_mode` + `monthly_estimate_paise` (qty x rate x 30); `process_due` descriptors carry `billing_mode` (scheduler run_due log shows it).
  2. PRAGMA Self-Heal Convergence: `_ensure_billing_mode` ALTERs `subscriptions.billing_mode` on legacy DBs (ADR-065 precedent), so 012_monthly.sql is belt-and-suspenders; `payment_service.get_dues` gains provider-honesty fields (`provider`, `razorpay_ready`) per the Razorpay-only truth (ADR-096).
  3. Dormant UI treatment: 026's superseded Flutter booking/checkout/subscription UI injections were dropped in the merge (main's green UI kept); the user-app wiring for monthly modes lands with the 031 UI revamp.
  4. Pre-existing main defect (not from this merge): `tests/test_resilience_snapshots.py::test_address_snapshot_preservation_on_edit` fails with `StaleQuoteError` (`order_service.py:153`) on pre-merge main `a90f814` — owner-owed fix.
- ADR-123 032 Phase A — Session Boundary, Guest Orders Gate & Duplicate-Order Recovery (2026-10-21, supersedes the retry/COD recovery behavior in ADR-110):
  1. Session boundary: `main.dart` listens to `AuthController`; on an authenticated→guest/expiry transition it calls `BookingController.resetUserScoped()` (ledger values, jars/lines, schedule, idempotency key), `AddressController.reset()`, `OrdersController.reset()` and `ProfileController.reset()`. Each controller carries a `_generation` counter bumped by reset; every async completion (list/detail load, save, delete, rating, cancel, reschedule, profile load/update) checks its captured generation and discards a response from the previous account. Guest Home no longer calls `GET /v1/addresses` (no cached 401); the shell reloads addresses after an in-session guest→login. The old shell-level `_refreshLedger` also re-checks auth after the await.
  2. Checkout recovery: `placeCheckout` never throws once the server has minted an order/subscription. A failed `POST /payments/upi-intent` (or missing ref/link) is returned as `CheckoutResult.attention` + `attentionMessage`; the controller keeps the same idempotency key, and `_CheckoutSheet` shows `Retry payment` (re-requests the intent / re-opens the issued payment only) + `Check Orders`. Poll timeout shows `Check payment again` + `Check Orders`. No-UPI-app and missing-Razorpay-key failures keep the created order. An unusable create response (missing id/amount) throws `UnconfirmedCreateException` → close-only message pointing at Orders/Subscriptions, never a re-post. `CheckoutResult.withIntent()` swaps in a refreshed intent without losing the created order.
  3. Key rotation policy: `BookingController` mints/rotates the idempotency key on sheet open and on any payload change (quantity steppers, payment mode, delivery type, custom dates); it never rotates on retry (`Retry`/`Retry payment`/`Check payment again`), so a retried create replays the same row. Orders tab entry triggers `OrdersController.load()` so the recovery/`Track order` path shows the just-placed order.
  4. Guest Orders gate: `UserShell` renders `_GuestBody` for the Orders tab when unauthenticated (copy “Sign in to see your orders.”), matching Subscriptions; `OrdersScreen` is never mounted for guests, so cached rows/empty state cannot leak.
  5. Confirmation: `quote_confirm.dart` renders an attention variant for `attention` results — blue info block, amount only when the server confirmed it, no “UPI pending”/deposit blocks, title “Order placed — payment pending” (or “Plan created”).
  6. Regression tests: `test/session_reset_test.dart` and `test/checkout_recovery_test.dart` lock the reset/discard, single-POST, same-key replay and recovery-UI contracts. Suite 197/197.
- ADR-125 032 Phase B — P1 State Completeness (2026-10-22):
  1. Auth boundary: `MaterialApp` owns a `navigatorKey`; on an authenticated→guest transition (401/expiry/logout) the root listener resets user controllers, then post-frame `popUntil(isFirst)` closes every pushed route/sheet above `AuthGate`. Payment History renders a “Sign in” CTA on 401/403; Wallet and the shell wire the callback.
  2. Orders: a list failure with cached rows keeps `status=loaded` and sets `isOffline` only for network/5xx (`ApiException.isNetwork`), showing the stale banner (4xx keeps the error state). `loadMore()` is single-flight (`_loadingMore`), dedupes by order id across overlapping cursor pages, and sets `loadMoreFailed` on failure; `OrdersScreen` renders an inline footer error + retry, or a spinner while loading. The shell reloads Orders on checkout completion (`_openCheckout.onDone`) as well as on tab entry.
  3. Tracking: detail retry calls `refreshOrder(id)` under a local `_detailLoading` (no whole-list reload); reschedule and cancel surface success/failure-specific snackbars (`rescheduled`/`rescheduleFailed`/`cancelFailed`).
  4. Rating: `OrdersController.rate()` returns `RateResult.success|alreadyRated|failed`; 409/`ALREADY_RATED` and the local “already rated” guard map to `alreadyRated`; any other failure maps to `failed`. The sheet closes only for success/alreadyRated; a failure keeps it open with `rateFailed` copy.
  5. Money display: `core/money.dart` `formatInr(paise)` is the single formatter (₹, 2dp only when paise ≠ 0). Orders `formatRupees` and both `rupeesLabel` helpers (booking, subscriptions) delegate; wallet ledger + payment history call it directly, ending `~/ 100` truncation. Design delta: ₹ everywhere (was mixed `Rs 56` / `₹56`).
  6. Wallet/Subscriptions: Wallet adds pull-to-refresh, reload after a return request, and a shell `refreshTick` on each Wallet tab entry (dues paid in Subscriptions appear). Skip-today confirms first; plan-builder Start requires a loaded, non-erroring estimate.
  7. Inputs: address form tracks a dirty baseline and `PopScope` asks before discarding on close/system back/drag (save + confirmed discard pop on the next frame, because `canPop` is a build-time value); null serviceability shows a “couldn’t verify” warning. Return sheet validates the refund VPA (`name@bank`) before enabling Send.
  8. Regression tests: `test/phase_b_states_test.dart` (11) + 2 subscription widget tests; suite 210/210. Release APK 55.8MB, prod-define verified (prod URL present, localhost absent, Razorpay key present, 3 ABIs).
- ADR-126 032 Phase C — P2 State Completeness (2026-10-22):
  1. Cold start: `AuthController.restoreSession()` returns `Future<bool>` and is bounded by an injectable `restoreTimeout` (default 5s) with a restore generation; `AuthGate` always leaves the splash and shows a login note when restore failed/timed out.
  2. First run: `HomeScreen` triggers `maybeOfferFirstRun` only for authenticated + `AddrStatus.loaded` + zero addresses + unset `firstrun_done_v1`. The sheet's primary action opens the existing Addresses form/map; “Not now” and completion persist the flag, so guests and non-empty accounts never see it.
  3. Checkout: `showCheckoutSheet` uses `enableDrag:false` and drops the decorative handle; while `_Phase.paying`, barrier/back are intercepted by `PopScope` and show “Payment still processing” with Stay/Leave. Leaving pops immediately without awaiting the pending POST; an idle sheet closes normally.
  4. Conflict/bill truth: address delete 409 renders the active-orders/subscriptions copy; `BillScreen` always renders Cap / Previous dues / Payment rows and uses `—` for absent values.
  5. Shell back: `PopScope` selects Home from any sub-tab; on Home the system exit is unchanged.
  6. Transport: `ApiClient.offline` is a `ValueNotifier<bool>` set false on every HTTP response and true only on timeout/socket failure. The shell shows an offline strip with a `/catalog` Retry probe and a 3s “Back online.” confirmation. The map picker surfaces tile failures with Retry (tile-reset stream) while the pin remains usable.
  7. Wide screens: shell body and bottom navigation are centered and capped at 560 logical px; phone-first is the documented target.
  8. List limits: when `/payments/me` returns the full 50-row page, Payment History appends “Showing the latest 50 payments…” with the support number instead of inventing a cursor. Server audit: `/complaints` returns all rows with no cap (Support’s `ListView` builds them all — a future pagination candidate); `/payments/me` defaults to 50 (max 100) with no offset/cursor.
  9. Regression tests: `test/phase_c_states_test.dart` (5) + restore/dismiss/back/width/offline tests (7); suite 222/222. Release APK 55.8MB, SHA256 `5C372AAA754BE895E5FD3B61F756CC881B116BACB6295CDF0A0D7D490643C4A0`, prod-define verified across 3 ABIs.
- ADR-114 P2/P3 UI Revamp Batch (2026-10-17, 031 branch): PRESENTATION-ONLY transplants — no route, controller, service, or endpoint changes; call maps unchanged. (1) ProfileScreen wallet region renders the existing `LedgerSnapshot` (`ProfileController.load()` → `ApiClient.ledgerMe()` → `GET /v1/ledger/me`) as the donor wallet-card grammar; payments entries still open `PaymentHistoryScreen` (same `GET /v1/payments/me` wiring). AddressScreen renders the donor DELIVERY-TO treatment over the same controller data (selection/save/default/pickMapPin logic untouched). (2) BookingSheet reskinned (`_pay/_collectUpi/_verifyOrPollPayment` byte-identical; sticky CTA). (3) Orders/Tracking/Subscription/Support reskinned: status pills map OUR states (placed..dispatched→teal, delivered→slate, failed/rejected→danger), delivery-OTP reveal predicate + strings untouched, subscription actions on the same controller calls, 3 banner strings de-emoji'd (no test asserts). (4) Android packaging: adaptive icon (vector drawable drop on teal bg) + `android:roundIcon`, legacy PNGs kept for API<26. ADR-118 hygiene adds: `SupportScreen(api:)` DI via UserShell's authenticated ApiClient (complaints now carry the real Bearer + persisted X-Device-Id; no `unknown-device` fallback), and wa.me share links derive digits from `kSupportPhone` (orders_controller.openWhatsApp, bill_screen._share).
```


[2–3 sentences: what the app does, the main loop, the key actors.]

> **Research note (2026-09-29, Group D)**: no app code exists yet — flows below are
> still template placeholders. The proposed order lifecycle from dev-guide research
> (placed→accepted→picked→packed→assigned→dispatched→delivered, PoD = OTP+photo+
> empties+cash) is documented in `Feature_docs/research/D-dev-guides/_group-D-summary.md`
> and will populate this file's User Flows / Request-Response sections at Series-3
> synthesis. Payment is a separate field, not an order state.

---

## Architecture Diagram

```mermaid
graph TD
    subgraph Client
        U[User Browser]
    end
    subgraph Next.js App
        P[app/ pages] --> F[features/]
        F --> S[shared/]
        F --> E[entities/]
        E --> S
    end
    subgraph Data Layer
        API[Backend API / Server Actions]
        DB[(Database)]
    end
    U --> P
    E --> API
    API --> DB
```

### Worker surfaces (ADR-191)

```mermaid
graph LR
    Donor[Flutter donor app] --> W[water<br/>customer + cron]
    Vendor[Flutter vendor app] --> O[water-ops<br/>vendor + rider]
    Rider[Flutter rider app] --> O
    AdminWeb[Admin web BFF] -->|WATER_API binding| A[water-admin<br/>admin]
    AdminWeb -->|OPS_API binding| O
    W --> D1[(D1 shodasha)]
    O --> D1
    A --> D1
```

- `create_app("all")` still mounts the union for local uvicorn / pytest; Worker entrypoints call `create_app("customer" | "ops" | "admin")` from `app.factory` (never `app.main`).
- Only `water` (`src/entry.py`) defines `scheduled()` and has `triggers.crons`; `wrangler.ops.jsonc` / `wrangler.admin.jsonc` have no cron, so subscription/reminder jobs cannot double-run.
- Router split is inside existing files: `auth.py` exposes `shared_router` / `customer_router` / `ops_router` / `admin_router` plus the aggregate `router`; `payments.py` exposes `router` + `admin_router`; `returns.py` exposes `router` + `ops_router`.
- Deploy: `npm run deploy` (water), `npm run deploy:ops`, `npm run deploy:admin`; migrations only through `wrangler.jsonc` / `water`.

---

## User Flows

> Each flow = one user journey. Format: goal → steps → outcome.

### Flow: Vendor doorstep triple → ledger → evening reconcile (SYN-2 synthesis, proposed)
**Goal**: driver executes per-stop triple offline-tolerant; ledger + dues + reconciliation close the day (see Feature_docs/synthesis/vendor-requirements.md VR-01/02/03/09)
**Steps**: admin auto route+loading sheet → stop: fulls/empties/cash-UPI (queued offline, synced) → ledger mutates (held/deposit/dues, never-negative) → WhatsApp bill + own-bank UPI QR → dues carry forward → evening per-route collection vs pending vs jars-out

```mermaid
flowchart LR
    A([Morning: auto route + loading sheet]) --> B[Stop: given + empties + cash/UPI]
    B --> C[Ledger: held/deposit/dues update]
    C --> D[WhatsApp bill + UPI QR, dues carry forward]
    D --> E([Evening: route-wise reconcile])]
```

### Flow: Bisleri reference — booking → deposit → hold → return → refund (Group E research)
**Goal**: industry-standard jar loop documented for Shodasha adoption (see Feature_docs/research/E-bisleri/_group-E-summary.md)
**Steps**: booking → empty-with-cap declaration → (N−E)×150 deposit → delivery (8-8, no Sun, gate/2F if no lift, Rs3 cap-missing) → hold range / resume ≥24h → Return Jar request → pickup ≤10 working days → wallet refund; disputes ≤3 days

```mermaid
flowchart TD
    A([Booking]) --> B[Declare empties E of N]
    B --> C[Deposit N-E x 150]
    C --> D[Deliver + handover cap check]
    D --> E[Hold/Resume]
    E --> F[Return request + 10-day pickup + refund]
```

### Flow: Customer Payment Visibility & Receipts (ADR-100)
**Goal**: User views verified transaction history, split between water bills and jar deposits.
**Steps**: User opens Profile -> taps "Mere Payments / Hisaab" (or taps receipt icon in Orders) -> `GET /v1/payments/me` -> displays card list with status badges (Paid / Refunded), date, order ID, amount, and deposit breakdown -> Pull-to-refresh for real-time verification.

```mermaid
flowchart LR
    A([User in Profile / Orders]) --> B[Tap Mere Payments]
    B --> C[ApiClient.listUserPayments]
    C --> D[GET /v1/payments/me]
    D --> E[PaymentHistoryScreen: Receipts, Deposits, Status]
```

### Flow: Service Exit & Direct UPI Deposit Repay (ADR-100)
**Goal**: Customer terminating service requests jar return and direct deposit return to UPI ID without manual bank IFSC hurdles.
**Steps**: User opens Profile -> taps "Request bhejein" on Jar Return card -> inputs jar return count, pickup address, and UPI ID -> calls `POST /v1/returns` with `upi_id` -> vendor picks up jars -> Admin dashboard views picked return with user's `upi_id` -> Admin triggers `POST /admin/returns/{id}/refund` (method: upi) -> security deposit returned to user's UPI.

```mermaid
flowchart TD
    A([Customer leaving service]) --> B[Open Jar Return Sheet]
    B --> C[Enter Empties Qty + Address + UPI ID]
    C --> D[POST /v1/returns with upi_id]
    D --> E[Vendor routes pickup stop & collects jars]
    E --> F[Return status: picked]
    F --> G[Admin triggers UPI refund to saved upi_id]
    G --> H([Status: refunded + deposit reversed])
```

### Flow: Robust GPS & Map Pinpoint Resolution (ADR-100)
**Goal**: User adding address acquires instant, meter-accurate location without stuck New Delhi defaults or dropped coordinates.
**Steps**: User clicks "Current Location" or "Map par pin" -> checks GPS enabled (prompts settings if off) -> fetches instant `getLastKnownPosition` (0ms response) to center map on local city -> high-accuracy GPS fix updates pin -> coordinates badge displays live -> even if reverse-geocoding times out, exact `(lat, lng)` is preserved and user text is auto-filled.

```mermaid
flowchart LR
    A([Tap Location / Map]) --> B{GPS Enabled?}
    B -- No --> C[Prompt GPS Settings]
    B -- Yes --> D[Get Last Known Position: instant jump]
    D --> E[High-accuracy GPS Fix]
    E --> F[Preserve Lat/Lng + Autofill Address Line & Pin]
```

### Flow: Vendor Cash Custody vs Commission Split (ADR-100)
**Goal**: Delivery vendor and agency have crystal-clear separation between agency cash custody and vendor earned delivery wages.
**Steps**: Vendor finishes stops (`POST /vendor/stops/{id}/cash` or UPI) -> `GET /vendor/earnings` returns `cash_total`, `in_hand` (agency cash custody), and `earned_payout` (`stops_done × per_stop_fee`) -> Vendor Earnings screen renders Card 1 (Aapki Kamai) and Card 2 (Agency Cash In-Hand Custody to handover to admin).

```mermaid
flowchart LR
    A([Vendor completes deliveries]) --> B[GET /vendor/earnings]
    B --> C[Card 1: Aapki Kamai - Earned Commission]
    B --> D[Card 2: Agency Cash Custody - In-Hand to Handover]
```
flowchart LR
    A([User lands on /]) --> B[Browses X]
    B --> C{Has account?}
    C -- no --> D[Sign up]
    C -- yes --> E[Login]
    D --> F[Reaches dashboard]
    E --> F
```

---

## Request / Response Flows

> One sequence diagram per key request. Use the Client → Route → Service → Repository →
> Database chain that matches the actual code.

### [Flow name]
```mermaid
sequenceDiagram
    participant U as User
    participant C as Client (browser)
    participant A as API Route
    participant S as Service
    participant R as Repository
    participant D as Database

    U->>C: submits form
    C->>A: POST /api/x
    A->>S: validate + call service
    S->>R: query
    R->>D: SQL
    D-->>R: rows
    R-->>S: data
    S-->>A: result
    A-->>C: JSON response
    C-->>U: render result
```

---

## Function Call Map

> Which function calls what, per feature. Keep this accurate — agents use it to navigate
> the code and find where changes are needed.

### Feature: [feature name]
```
app/page.tsx (route composition)
  └─ <FeatureComponent />        (features/<feature>/components/)
       └─ use<Feature>Hook()     (features/<feature>/hooks/)
            └─ <feature>Service() (features/<feature>/service/)
                 └─ apiClient.get("/api/...")
```

### Feature: user-app auth (F2, 2026-09-29, branch 004-user-app-build)
```
AuthGate (auth_gate.dart: splash → restoreSession → home / login)
  ├─ PhoneScreen (phone field +91, focus-loss errors, disabled-until-valid)
  │    └─ AuthController.sendOtp (normalize 91/0 → AuthApi.startOtp 202 → PhoneVerifier.requestCode)
  └─ OtpScreen (6-box + paste, masked +91 •••••, 60s resend, 5-attempt force-resend)
       └─ AuthController.confirm (PhoneVerifier.confirmCode → AuthApi.verifyOtp → SessionStore.save)
            └─ AuthGate re-routes to home (guest-browse safe; OTP enforced at booking commit/profile by F3)
```
- `normalizeIndianPhone` / `isValidIndianPhone` / `maskPhone` (auth_controller.dart) ← covered by `test/auth_validation_test.dart` (14 tests)
- Backend endpoints touched (already live): `POST /v1/auth/otp/start|verify`, `POST /v1/auth/logout` (refresh rotation + FCM-device scoping land with F1 wiring)

### Feature: premium admin dashboard v2 (013, 2026-10-03, ADR-061)
```
Browser (TanStack Start SSR + client components)                    apps/admin_app (:3200) — renamed from admin_app_v2 in round 2; legacy Next.js admin removed, branch 005-super-admin-panel deleted (Cloudflare deploy path unchanged)
  └─ useAdminQuery(path) (hooks/use-admin-api.ts, TanStack Query)
       └─ adminGetServer/adminPostServer (server/server/admin-api.ts)  GET|POST /v1/admin/*
            ├─ API_MODE=mock → data/admin/mock-resolver.ts (fixtures, same shapes)
            └─ API_MODE=live → fetch(API_URL) Bearer sh_session (cookie read server-side)
                 ├─ 401 → refreshSessionServer (/v1/auth/refresh) → retry once → else redirect /auth/v1/login?next=
                 └─ 5xx/transient → workerFetch auto-retries up to 3x with backoff (ADR-104)
                 └─ Workers /v1/admin/* (require_role('admin')) → D1 (user_detail optimized with consolidated scalar subquery)
Login: /auth/v1/login → admin-login-form.tsx → loginCodeServer (028 ADR-076: phone+code → POST /v1/auth/admin/login; OTP/dev/demo doors deleted; ADR-103 verified live with phone +917828442476)
  └─ Workers /v1/auth/admin/login (role=admin gate) → HttpOnly sh_session(30m)+sh_refresh(7d) set in server fn
Guard: dashboard/route.tsx loader → hasSessionServer → redirect /auth/v1/login?next=…
Surfaces (sidebar-items.ts = nav source of truth; 4 nav groups Monitor/Money/People/Operate):
  Monitor: overview /dashboard, analytics (FR-33 KPI matrix, payment-mix, on-time, leaderboards), orders(+/$orderId, CSV export);
  Money: finance (FR-30/31 cards + day-close leak watch + dunning wa.me reminders + audited write-off), payments(+refunds), ledger (per-row POST …/ledger/{id}/adjust, deltas + mandatory reason);
  People: users(+$userId, block/unblock), vendors(+$vendorId, review-hold), trust(quality/strikes/complaints/returns);
  Operate: dispatch (FR-26 funnel/pool/custody/route-board + routes-generate), audit (+CSV export), config.
  Phase 3 Split B: operations/ merged away (fully redundant with finance + dispatch); recon/custody screens
  read the live per-route + identity-joined shapes; trust badges use server counts; orders/users/ledger/audit
  cursor-follow with loaded-row honesty; vendor quality picker replaces the manual-id crutch.
Dunning enrichment: GET /v1/admin/dunning returns bare {customer_id, dues}; names/phones joined client-side from GET /v1/admin/ledger (users LEFT JOIN) for WhatsApp addressing.
Money: integer paise on wire → lib/money.ts rupees() for display; server computes all money.
```

### Feature: 027 vendor RBAC admin-app frontend (2026-10-04, ADR-073, branch 027-vendor-rbac)
```
Browser (same TanStack Start app, separate /vendor/* subtree)        apps/admin_app
  └─ useVendorQuery(path) (hooks/use-vendor-api.ts, key ["vendor", path], 15s stale, retry 1)
       └─ vendorGetServer (GET, path must start /v1/vendor/ else 400) /
           vendorPostServer (method POST|PATCH|PUT, closed write allowlist:
             /v1/vendor/stops/*/triple|pod|cash, /v1/vendor/sync, /v1/vendor/duty,
             /complaints/*/verify, /quality/*/vendor-check, /v1/vendor/profile, /v1/vendor/slots)
           (server/vendor-api.ts) — cookie Bearer server-side, mock via mock-resolver,
           401 → refreshSessionServer once → retry → else VendorApiError (401/403 → /vendor/login link)
           Idempotency-Key forwarded on triple (crypto.randomUUID in client effect, fresh key per submit)
Login: /vendor/login (public, outside guard) → vendor-login-form.tsx → loginVendorVerifyServer
  └─ POST /v1/auth/vendor/login {phone, code, device:{id:"vendor-web"}} → role==="vendor" assert
     → HttpOnly sh_session(30m)+sh_refresh(7d), same flags as admin (server/vendor-session.ts)
Guard: vendor/(guard)/route.tsx loader → hasVendorSessionServer → refresh once via
  refreshVendorSessionServer (device vendor-web, §1.8 — admin-web id 401s here) → redirect /vendor/login
  (pathless group so login never guards itself; vendor header nav, NOT the admin sidebar)
Vendor proxy refresh (server/vendor-api.ts): 401 → refreshVendorSessionServer once → retry
  → else VendorApiError (401/403 → /vendor/login link)
Admin guard: dashboard/route.tsx loader → hasSessionServer → refresh once → adminRoleServer
  (GET /v1/auth/me role probe, server/admin-api.ts) → role!=="admin" bounces to
  /auth/v1/login?reason=denied with access-denied notice, zero admin chrome (§1.4)
Admin logout: account-switcher Log out item → logoutServer (worker revoke + clear cookies)
  → /auth/v1/login. Cookies: COOKIE_FLAGS now httpOnly (§1.3; browser document.cookie
  holders are theme/sidebar prefs only — never sh_session).
Screens (each: index.tsx thin + -components/, skeleton + honest empty + error+retry, no delete affordance):
  /vendor/ overview (today-strip fold + money jama/baaki/hold + ledger held/dues),
  /vendor/route (stop list + SKIP + one CTA per state + placed-pool read-only refresh),
  /vendor/stops/$stopId (triple steppers paise=Rs×100 + COD-unpaid cash + PoD OTP dialog),
  /vendor/collections (dues>0 + wa.me Hindi reminders, no write-off),
  /vendor/payouts (read-only table + in_hand, no approve), /vendor/deposits (held/dues rows only),
  /vendor/support (complaint verify agree/disagree + quality vendor-check), /vendor/profile (PATCH+PUT slots+logout)
Admin: /dashboard/vendors/$vendorId → Outlet layout (index holds VendorDetail + View-as-vendor/Access-codes links);
  /preview (vendor-preview.tsx: preview endpoint + audit?actor_id=, adminGetServer ONLY, read-only);
  /access (access-codes-table masked+revoke two-step + issue-code-dialog plaintext-once + never-again warning).
Config screen unchanged (generic flag list) — vendor_access_enabled rides free; mock fixture row added.
```

### 028 admin access-code auth (2026-10-04, ADR-076, branch 028-access-code-auth)
```
AdminLoginForm (phone + access-code, copyError bundle with `auth: access-code`)
  └─ loginCodeServer (server/admin-session.ts)
       └─ POST /v1/auth/admin/login {phone:+91d, code, device:{id:"admin-web"}}
            ├─ 200 role==admin → HttpOnly sh_session(30m)+sh_refresh(7d) → /dashboard
            ├─ 401 → "Invalid phone or code." (generic, no oracle)
            ├─ 429 → rate-limit line · 409 → device-limit line · fetch-fail → NETWORK line
            └─ role!=admin → 403 FORBIDDEN (second gate; worker enforces per request)
Guard unchanged: dashboard/route.tsx loader → hasSessionServer → refresh once → redirect /auth/v1/login?next=…
Deleted: loginStartServer/loginVerifyServer/loginDemoServer, OTP/Firebase branches, orphan auth/-components/login-form.tsx.
Docs: .env.example + wrangler.jsonc describe the access-code door (`access_code_login_enabled=1`, backend 014 owns final name).
```
- `normalizePhone` (admin-login-form.tsx) — same +91 last-10 [6-9] rule as vendor form.

### 028 user name+number register (2026-10-04, ADR-077, branch 028-access-code-auth)
```
NameNumberScreen (naam + number, demo sheet + guest browse kept)
  └─ AuthController.registerNameNumber → AuthApi.register
       └─ POST /v1/auth/user/register {name, phone:+91d, device:{id}}
            ├─ 200 role==user → SessionStore.save → shell (role!=user → wipe + notUser)
            ├─ 422 → staff-number line (ROLE_RESERVED) · 429 → rate-limit line
            ├─ 400 → server message passthrough · NETWORK/other → network/server lines
            └─ verified:false carried in-memory (flips on first PoD, later slice)
AuthGate: splash → restoreSession → shell / NameNumberScreen (no OTP branch)
First-run: locate → address (notify step deleted); shell FCM register deleted (ApiClient.registerDevice kept unused)
```
- `normalizeIndianPhone` / `isValidIndianPhone` / `isValidUserName` / `maskPhone` (auth_controller.dart) ← `test/auth_validation_test.dart`; register/demo matrix ← `test/auth_validation_test.dart` + `test/demo_login_test.dart`; hero ← `test/wave1_ux_test.dart` (NameNumberScreen)

### 028 vendor access-code auth (2026-10-04, ADR-074, branch 028-access-code-auth)
```
VendorCodeScreen (phone + access-code, demo sheet QA fallback)
  └─ AuthController.codeLogin → AuthApi.vendorCodeLogin
       └─ POST /v1/auth/vendor/login {phone:+91d, code, device:{id}}
            ├─ 200 role==vendor → SessionStore.save → shell (role!=vendor → wipe + notVendor)
            ├─ 401 → "Galat phone ya code" (generic, no oracle)
            ├─ 429 → rate-limit line (10/device/hr) · 409 → device-limit line
            └─ NETWORK/other → network/server lines
AuthGate: splash → restoreSession → shell / VendorCodeScreen (no codeSent branch)
```
- `normalizeIndianPhone` / `isValidIndianPhone` / `isValidAccessCode` / `maskPhone` (auth_controller.dart) ← `test/auth_validation_test.dart`; code+demo matrix ← `test/demo_login_test.dart`

### 032 user-app replacement — boot skeleton (S1, 2026-10-19, ADR-121, branch 032-user-app-replacement)
```
main.dart _boot() (composition root — donor-based app)
  ├─ loadOrCreateDeviceId()               (core/session_store.dart — persisted UUID → X-Device-Id)
  ├─ ApiClient(deviceId, accessTokenGetter: () => _auth.session?.accessToken,
  │            onUnauthorized: () => _auth.forceLogout())
  │    └─ https/loopback ArgumentError guard · single-flight GET · keyed-POST retry (ported verbatim)
  ├─ AuthController(api: ApiBackedAuthApi(_api), store: SecureSessionStore())
  │    └─ restoreSession() — best-effort (valid session → authenticated, else guest)
  └─ UserShell (5 tabs: Home / Orders / Subscriptions / Wallet / Profile)
       └─ lazy mount (ADR-112): a tab mounts on first visit, IndexedStack keeps its state
            └─ tab bodies land per slice: S3 home · S5 orders · S6 subscriptions · S7 wallet · S8 profile
AuthGate + register screen land in S2 (S1 boots straight to the shell; guest browsing everywhere)
```
- `kApiBaseUrl` (SHODASHA_API_BASE, default loopback) + `kSupportPhone` — core/api_client.dart · `kRazorpayKeyId` (RAZORPAY_KEY_ID) — main.dart
- S1 gate: `test/{api_client,api_parity,auth_validation,demo_login,location_service,shell,widget}_test.dart` — 41/41 green, analyze clean; legacy suite lives on at `apps/user_app_legacy_flutter/test/` (reference, never built)

### Feature: [feature name]
- `[Function A]` calls `[Function B]` to [why]
- `[Function B]` calls `[Repository X]` to [why]

---

## Route Map

| Route | Page / Handler | Purpose | Auth Required |
|-------|----------------|---------|---------------|
| `/` | `apps/admin_app/src/app/page.tsx` | Redirect → /admin | Session |
| `/login` | `apps/admin_app/src/app/login/page.tsx` | Admin OTP sign-in (BFF sets HttpOnly cookies) | No |
| `/admin` | `apps/admin_app/src/app/admin/page.tsx` | Overview: KPIs, GMV/orders/on-time/payment-split/state charts, alerts | Admin session (proxy.ts) |
| `/admin/orders` + `/[orderId]` | `apps/admin_app/src/app/admin/orders/**` | All users' orders + detail: tracker, bill, assign/reassign/cancel-override, activity | Admin session |
| `/admin/users` + `/[userId]` | `apps/admin_app/src/app/admin/users/**` | User directory + detail, block/unblock (typed reason) | Admin session |
| `/admin/vendors` + `/[vendorId]` | `apps/admin_app/src/app/admin/vendors/**` | Vendor directory + custody/capacity/strikes/payouts/block/review-hold | Admin session |
| `/admin/payments` | `apps/admin_app/src/app/admin/payments/page.tsx` | Payments + refunds tabs (status/method filters) | Admin session |
| `/admin/ledger` | `apps/admin_app/src/app/admin/ledger/page.tsx` | Jar-ledger page with hold-limit flags | Admin session |
| `/admin/trust` | `apps/admin_app/src/app/admin/trust/page.tsx` | Quality incidents + strikes + complaints with resolve actions | Admin session |
| `/admin/audit` | `apps/admin_app/src/app/admin/audit/page.tsx` | Audit/server-log viewer (actor_id/action filters) | Admin session |
| `/admin/config` | `apps/admin_app/src/app/admin/config/page.tsx` | Runtime config viewer/editor | Admin session |
| `/vendor/login` | `apps/admin_app/src/routes/(main)/vendor/login/**` | Vendor phone + access-code sign-in (public) | No |
| `/vendor/` + `/route` + `/stops/$stopId` + `/collections` + `/payouts` + `/deposits` + `/support` + `/profile` | `apps/admin_app/src/routes/(main)/vendor/(guard)/**` | Vendor subtree (guard loader + header nav): overview, route, stop actions, dues, payouts, deposits, support, profile | Vendor session |
| `/dashboard/vendors/$vendorId/preview` | `.../vendors/$vendorId/preview/**` | Read-only view-as-vendor + audit trail | Admin session |
| `/dashboard/vendors/$vendorId/access` | `.../vendors/$vendorId/access/**` | Masked codes + issue-once + revoke | Admin session |
| `GET /api/proxy` | `apps/admin_app/src/app/api/proxy/route.ts` | BFF read proxy → Workers `/v1/admin/*` (cookie forwarded, admin paths only) | Admin cookie |
| `POST /api/admin-actions` | `apps/admin_app/src/app/api/admin-actions/route.ts` | BFF write proxy → Workers `/v1/admin/*` | Admin cookie |
| `POST /api/auth/otp` | `apps/admin_app/src/app/api/auth/otp/route.ts` | OTP start\|verify (role=admin gate) → sets `sh_session` 30m + `sh_refresh` 7d | No |
| `POST /api/auth/logout` | `apps/admin_app/src/app/api/auth/logout/route.ts` | Clears cookies + revokes worker session | No |

---

## API Endpoints

| Method | Path | Handler | Purpose |
|--------|------|---------|---------|
| POST | `/v1/auth/refresh` | `auth.py:refresh` → `auth_service.refresh` → `session_repo.rotate` | Rotated pair (30m/7d, cap preserved); revoked/capped/device-mismatch → plain 401 (family intact) |
| POST | `/v1/auth/vendor/login` | `auth.py:vendor_login` → `auth_service.code_login(expected_role='vendor')` → `AccessCodeRepo.find_valid` (+legacy 027 fallback) + `_issue_session` | Generalized vendor access-code login (028): flag + valid/unexpired/unrevoked code + role=vendor → 200 session; else generic 401; 10/device/hr; absolute 30d cap |
| POST | `/v1/auth/admin/login` | `auth.py:admin_login` → `auth_service.code_login(expected_role='admin')` | Admin access-code login (028, NEW): same shape, role=admin assert, generic 401 |
| POST | `/v1/auth/user/register` | `auth.py:user_register` → `auth_service.user_register` | Name+email+phone onboarding, no OTP (028 + ADR-097): upsert role=user unverified + capped session + verified:false; email required contact-only (regex ≤254, lowercased, fill-if-blank-once, 020 `users.email`); staff → 422; 5/phone/hr + 20/IP/hr |
| GET/POST | `/v1/admin/users/{id}/access-codes`, `.../{code_id}/revoke` | `admin.py` (Admin + `_audit`) → `AccessCodeRepo` | Generalized codes (028, NEW): masked list / issue plaintext-once (1h–180d, default 90d) / timestamp-revoke; user role → 422, ghost → 404 |
| POST | `/v1/auth/vendor/login` | `auth.py:vendor_login` → `auth_service.vendor_login` → `VendorAccessRepo.find_valid` + `_issue_session` | Vendor access-code login (027): flag + valid/unexpired/unrevoked code + role=vendor → 200 session; else generic 401; 10/device/hr |
| GET | `/v1/vendor/payouts` | `vendor.py` → `VendorService.payouts_for_vendor` | Own payouts + in_hand (read-only; approve stays admin); Phase 8: 200-cap + created_at\|id cursor → `next_cursor` |
| GET/POST | `/v1/admin/vendors/{id}/access-codes`, `.../{code_id}/revoke` | `admin.py` (Admin + `_audit`) → `VendorAccessRepo` | Masked list / issue (plaintext once, 201) / timestamp-revoke; non-vendor → 422, ghost → 404 |
| GET | `/v1/admin/vendors/{id}/preview` | `admin.py` (Admin) → `AdminReadRepo.vendor_detail` + `VendorService.today_route/earnings/today_customers/vendor_complaints` | Read-only view-as-vendor, no writes |
| POST | `/api/auth/login` | `authService.login` | Sign in and issue session |
| GET | `/health` | `app/api/health.py:health` → `get_db_conn` → `D1Conn`/`AsyncSqliteConn` | Real probe: `SELECT 1`, 2 s timeout, 5 s per-isolate cache; 200 exact `{"status":"ok"}` or 503 additive degraded body; `Cache-Control: no-store`; failure logs trace id + duration only |
| GET | `/v1/catalog` | `app/api/v1/catalog.py:get_catalog` → `api/caching.py:cached` | SKUs (2800/3000) + deposit 15000 + cap 300 + hours/holidays from settings; Phase 8: `Cache-Control: public, max-age=300` + ETag + 304 |
| GET | `/v1/windows?date=&pincode=` | `app/api/v1/catalog.py:get_windows` → `cached` | 30-min slots 08:00–20:00 on next serviceable day (ex-Sun); unserviceable pin → lead_capture; Phase 8: cached 300s + ETag + 304 |
| GET | `/v1/serviceability?pincode=` | `app/api/v1/catalog.py:check_serviceability` → `cached` | Pincode regex + prefix allowlist (empty=open); Phase 8: cached 300s + ETag + 304 |
| POST | `/v1/quotes` | `app/api/v1/quotes.py:create_quote` → `services/pricing.py:compute_quote` | Server-computed quote (paise) + sha256 quote_hash + 15-min TTL; N>10 → 422 OVER_LIMIT |
| POST | `/v1/auth/otp/start|verify` | `app/api/v1/auth.py` → `services/auth_service.py` → `adapters/firebase.py` + `user_repo`/`session_repo` | Firebase OTP → D1 session (30m + rotating 7d, family kill on reuse); suspend → restricted session |
| POST | `/v1/orders` | `app/api/v1/orders.py` → `services/order_service.py` → `order_repo`/`ledger_repo` | Idempotent create (scoped key), quote re-check, OVER_LIMIT/HOLD_BLOCKED, placed + deposit event, one txn |
| POST | `/v1/payments/upi-intent` + `/webhooks/upi` | `payments.py` → `payment_service` → `payment_repo` + `adapters/upi.py` | Razorpay-only (ADR-096, no fake): Orders API intent; webhook verifies HMAC + created_at, accepts X-Razorpay-Signature, maps payment.captured→paid / payment.failed→declined / else→ignored-200; payee=agency-by-construction; paid-replay → duplicate 200 no-op; dues reconcile |
| POST | `/v1/vendor/stops/{id}/triple|pod` | `vendor.py` → `vendor_service.py` | Atomic triple (version fence), PoD OTP + GPS soft-flag, offline sync (pod items ride sync with done-check-first replay) |
| GET | `/v1/vendor/placed` | `vendor.py` → `VendorService.placed_pool(vendor_id, limit)` | Zone-scoped placed pool (016: vendor's zones only via zones/vendor_zones pincode match; unzoned admin-only); Phase 8: router `limit` validated 1–50 |
| POST | `/v1/vendor/placed/{order_id}/accept` | `vendor.py` → `dispatch_service.vendor_accept_order` | Pull made real: placed→accepted→picked→packed→assigned + route/stop + OTP mint; zone/capacity pre-checked (fail-cheap); replay returns existing stop |
| POST | `/v1/admin/orders/{id}/accept|reject|pack` | `admin.py` → `OrderRepo.transition` + `_audit` | Dispatcher pipeline: accept (placed→accepted), reject (→rejected terminal), pack (accepted→picked→packed one action) |
| POST | `/v1/admin/routes/{id}/dispatch` | `admin.py` → per-stop `transition` to dispatched + per-stop audit | All pending assigned stops dispatched; non-assigned honestly skipped |
| POST | `/v1/payments/dues-intent` | `payments.py` → `PaymentService.dues_intent` → `PaymentRepo.create_dues_intent` | Full-dues UPI intent (no order row; scoped idem key); signed webhook settles via dues branch (ledger dues cleared, no order flip) |
| GET | `/orders/{id}/tracking` | `orders.py` → `OrderService.tracking` (subset of detail: no bill/ledger) | Owner-scoped status resource: state + tracker + rider + window + code + events |
| PATCH | `/orders/{id}/instructions` | `orders.py` → `OrderService.set_instructions` → `OrderRepo.update_instructions` | Owner delivery note ≤500, pre-dispatch states only, event logged |
| GET | `/v1/vendor/quality` | `vendor.py` → `VendorService.vendor_quality` | Incidents on vendor's route orders (replaces manual-id crutch); Phase 8: 200-cap + cursor → `next_cursor` |
| POST | `/leads` | `catalog.py` (public: phone + pincode validated) | Unserved-pincode lead capture into `leads` (human-triaged) |
| GET | `/v1/admin/audit/export` | `admin.py` (same filters as viewer) | Filtered audit as CSV (header follows live table shape) |
| GET | `/v1/admin/reconciliation?date=` | `admin.py` → per-route rows + footer | Route/vendor/stops/delivered/cash/upi/jars/empties per route; ledger footer kept |
| GET | `/v1/admin/custody` | `admin.py` → users ⋈ profile | All vendors with name/phone/on_duty/in_hand + zero flag (no more invisibility) |
| POST | `/v1/admin/reconciliation/close` | `admin.py` → payments aggregates + triple cross-check | Day-close reads `payments` (paid/partial by method); triple sums kept as non-blocking mismatch flags |
| POST | `/v1/vendor/stops/{id}/cash` | `vendor.py` → `VendorService.cash_post` → `PaymentRepo.mark_paid_cash_locked` | Doorstep cash → payment row + paid_cash/partial_dues + dues reconcile + in_hand (017; deterministic stop+amount dedupe, 409=already-jama); Phase 8: ONE lock+commit for payment writes + in_hand (was two txns) |
| POST | `/v1/returns/{id}/pickup` | `returns.py` (role=vendor, owned-stop join) | Empty-jar pickup: held−, caps×Rs3→dues, stop done, return picked (017) |
| POST | `/v1/subscriptions/estimate` | `subscriptions.py` → `SubscriptionService.estimate_first_cycle` | First-cycle server amount (water + once-only deposit, wallet-aware); pure read for the sheet Pay label (Phase 7) |
| POST | `/v1/admin/returns/{id}/assign` | `admin.py` → `route_for_vendor` | Pickup stop queued on vendor's route (017; dup → 409) |
| POST | `/v1/admin/returns/{id}/refund` | `admin.py` → `LedgerRepo` (settings deposit rate) | picked-only deposit refund + audit (017) |
| GET/POST | `/v1/admin/payouts`, `/generate`, `/{id}/approve` | `admin.py` (per_stop_fee accrual) | Payout lifecycle: pending → approved (017) |
| POST | `/v1/admin/custody/confirm` | `admin.py` (in_hand decrement + audit) | Cash handover receipt (017) |
| POST | `/v1/admin/reconciliation/close` | `admin.py` (snapshot + audit row) | Day-close marker, no new table (017) |
| GET | `/v1/admin/zones` | `admin.py` → `cached` | Zone list for attach UI (017); Phase 8: cached 300s + ETag + 304 (auth still required) |
| PATCH | `/v1/admin/vendors/{id}/capacity` | `admin.py` (BFF PATCH helper) | Capacity + per-stop-fee edit (017 UI wired) |
| GET/PATCH | `/v1/vendor/profile` | `vendor.py` → `VendorService.profile_get/save` → `vendor_profile` (011) | Server vendor profile (partial merge, ≤500/field); blank until first save — NEW (ADR-055) |
| GET/PUT | `/v1/vendor/slots` | `vendor.py` → `VendorService.slots_get/set` → `vendor_slots` (011) | Slot toggles, 50-key cap — NEW (ADR-055) |
| GET | `/v1/vendor/customers` | `vendor.py` → `VendorService.today_customers` (stops ⋈ users) | Today route grouped by customer + totals + held/dues ledger fields (016 additive) — NEW (ADR-055) |
| GET | `/v1/vendor/complaints` | `vendor.py` → `VendorService.vendor_complaints` (complaints ⋈ stops) | Vendor ticket queue (reads; verify writes) — NEW (ADR-055); Phase 8: 200-cap + cursor → `next_cursor` |
| POST | `/v1/vendor/sync` | `vendor.py` → `VendorService.sync_batch` | Offline queue flush (applied/replayed/rejected per-stop); Phase 8: `items` hard-capped at 200 (clients page at 100) |
| POST | `/v1/admin/orders/{id}/assign` | `admin.py` → `dispatch_service.py` | Transactional zone assign, reassign with version fence, routes-generate |
| POST | `/v1/auth/otp/start` | `app/api/v1/auth.py:otp_start` → `services/auth_service.py:otp_start` | +91 validate + phone/IP rate-limit → 202 {sent_to_masked, resend_after_s} (Firebase SMS client-side); Phase 8: L1 + D1 rate_counters truth, 429s carry Retry-After |
| POST | `/v1/auth/otp/verify` | `auth.py:otp_verify` → `auth_service.otp_verify` → `adapters/firebase.py:RealVerifier.verify_id_token` → `repositories/user_repo.py:upsert_firebase_user` + `session_repo.py:create` | 200 {access_token (30m), refresh_token (7d rotating), role, restrictions?, new_device_alert?, details.integrity}; device-cap → 409 DEVICE_CAP |
| POST | `/v1/auth/otp/verify` (DEV_AUTH=1 only) | `auth_service.otp_verify` dev branch → `find_by_phone` → `_issue_session` (shared with Firebase path) | Raw code `dev\|<phone>\|<any>` logs in the EXISTING account for that phone — no Firebase round-trip; never enable in prod; admin panel dev login uses it when `NEXT_PUBLIC_FIREBASE_API_KEY` is unset |
| POST | `/v1/auth/refresh` | `auth.py:refresh` → `auth_service.refresh` → `session_repo.rotate` | 200 new pair; burned-token reuse → revoke family + 401 |
| POST | `/v1/auth/logout` | `auth.py:logout` → `auth_service.logout` | 200 {ok}; revoke_all → family revoke; own-device FCM token delete only |
| GET | `/v1/auth/me` | `auth.py:get_me` → `auth_service.me` (via `api/auth_deps.py:get_current_user`) | 200 {user, addresses_count, ledger_summary}; suspended → + restrictions |
| PATCH | `/v1/auth/me` | `auth.py:patch_me` (via `require_active_user`) → `user_repo.update_profile` | 200 {user}; suspended → 403 FORBIDDEN |
| GET | `/v1/admin/metrics/overview?days=` | `admin.py` → `admin_read_repo.daily_series/on_time_series/money_totals` | Panel KPIs: today + per-day orders/gmv/delivered/on_time_pct + money totals (deposits, dues, jars held) — NEW, additive |
| GET | `/v1/admin/users?query=&role=&suspended=&limit=&cursor=` | `admin.py` → `admin_read_repo.users_page` + role GROUP BY | Directory: search (phone/name/id), role/suspended filters, rowid-cursor paging + full-book `counts{total,user,vendor,admin}` (Phase 6, trust pattern) — NEW |
| GET | `/v1/admin/users/{id}/detail` | `admin.py` → `admin_read_repo.user_detail` | User + recent orders + ledger summary; ghost → 404 — NEW |
| GET | `/v1/admin/vendors/{id}/detail` | `admin.py` → `admin_read_repo.vendor_detail` | Vendor + profile + stops_done/jars_delivered — NEW |
| POST | `/v1/admin/users/{id}/suspend` | `admin.py` (`SuspendIn{reason≥3, level}`) | restrict\|suspend; suspend revokes the user's sessions; admin accounts → 400; audit `user.suspend` — NEW (vendors block via this too) |
| POST | `/v1/admin/users/{id}/unsuspend` | `admin.py` | Clears flag + audit `user.unsuspend`; ghost → 404 — NEW |
| GET | `/v1/admin/payments?status=&method=` | `admin.py` → `admin_read_repo.payments_page` | Payments page + user_phone join + cursor — NEW |
| GET | `/v1/admin/refunds?status=` | `admin.py` → `admin_read_repo.refunds_page` | Refunds page + cursor — NEW |
| GET | `/v1/admin/ledger` | `admin.py` → `admin_read_repo.ledger_page` | Jar ledger page (held/deposit_paid/dues) + cursor — NEW |
| GET | `/v1/admin/orders` | `admin.py` | +additive optional params `payment_status`, `query`, `cursor` — response shape unchanged |
| GET | `/v1/admin/audit` | `admin.py` | +additive optional filters `actor_id`, `action` — shape unchanged |
| auth | `app/api/auth_deps.py:_bearer` | — | Now accepts `sh_session` cookie as Bearer fallback (Bearer still first) for the admin web; mobile Bearer path unchanged |

### 028 access-code auth backend (2026-10-04, ADR-075, branch 028-access-code-auth)
```
POST /v1/auth/vendor/login {phone, code, device} → code_login(expected_role='vendor')
POST /v1/auth/admin/login {phone, code, device} → code_login(expected_role='admin')
  └─ AuthService.code_login: flag access_code_login_enabled==1? (vendor also honors
     legacy vendor_access_enabled + vendor_access_codes read-fallback) → rate-limit
     10/device/hr → normalize → find_by_phone → role==expected? → AccessCodeRepo
     .find_valid + hmac.compare_digest (generic 401, no oracle) → _issue_session
     (30m/7d + absolute session_expires_at=now+30d) → touch_last_used
     → best-effort write_audit access.use (never breaks login)
POST /v1/auth/user/register {name, phone, device} (+IP from request.client.host)
  └─ AuthService.user_register: rate-limit 5/phone/hr + 20/IP/hr → normalize →
     find_by_phone? exists+user → set_name_if_blank (never overwrite) |
     exists+staff → 422 ROLE_RESERVED | new → create role=user kyc=unverified
     → _issue_session + verified:false
POST /v1/auth/refresh → refresh(): burned?→burn family 401; revoked/refresh-exp/device
  mismatch→401; absolute cap expired?→401 SESSION_EXPIRED (family intact, no burn);
  NULL cap→backfill min(refresh_expires_at, created+30d) + persist; else rotate
  (burn old, mint pair, keep original absolute cap — UPDATE never touches it)
Admin codes (all require_role('admin') + _audit access.issue/revoke on access_codes):
  ├─ GET /v1/admin/users/{id}/access-codes → AccessCodeRepo.list_masked (no hashes)
  ├─ POST /v1/admin/users/{id}/access-codes {expires_at?} → secrets.token_urlsafe(12)
  │    → sha256 store, expected_role:=target role (vendor|admin; user→422, ghost→404),
  │    expiry now+1h..now+180d else 400, blank→90d → plaintext ONCE
  └─ POST .../{code_id}/revoke → timestamp (never DELETE); ghost→404
Legacy 027 doors kept read-only for transition: POST /v1/auth/vendor/login legacy
  vendor_login + GET/POST /v1/admin/vendors/{id}/access-codes (VendorAccessRepo).
```
New table: access_codes(id, user_id→users, code_hash, masked_hint, expected_role
default 'vendor', expires_at, revoked_at, last_used_at, created_by, created_at)
+ idx_access_codes_user + config access_code_login_enabled='0' (014) + sessions
.session_expires_at absolute cap (014 ALTER apply-once; repo tolerates absence).

### 027 vendor RBAC backend (2026-10-04, ADR-072, branch 027-vendor-rbac)
```
POST /v1/auth/vendor/login {phone, code, device}
  └─ AuthService.vendor_login: flag==1? → rate-limit → normalize → find_by_phone
       → role=='vendor'? → find_valid + hmac.compare_digest (generic 401, no oracle)
       → _issue_session (30m/7d, family, device-cap 409) → touch_last_used
       → best-effort write_audit vendor.access.use (never breaks login)
GET /v1/vendor/payouts → VendorService.payouts_for_vendor (WHERE vendor_id=? + in_hand)
Admin codes (all require_role('admin') + _audit vendor.access.issue/revoke)
  ├─ GET .../access-codes → VendorAccessRepo.list_for_vendor (masked, no hashes)
  ├─ POST .../access-codes → secrets.token_urlsafe(12) → sha256 store → plaintext ONCE
  └─ POST .../access-codes/{id}/revoke → timestamp (never DELETE)
GET /v1/admin/vendors/{id}/preview → vendor_detail + today_route/earnings/customers/complaints
Vendor writes now audit inside their txns (caller holds WRITE_LOCK, dispatch pattern):
  triple→vendor.triple, pod→vendor.pod, cash→vendor.cash (+in_hand txn),
  verify→vendor.complaint_verify, quality→vendor.quality_check
```

### Phase-B repo conversion (T2, 2026-10-01, ADR-044; completed ADR-047, 163 green)
```
Services/routers (converted — same async shape, ADR-045/046)
   └─ repositories/*.py: every conn-touching method is now `async def` over
      Conn = D1Conn | AsyncSqliteConn (await execute; commit/rollback sync)
        ├─ address_repo: _table_exists async ← _blocked_by_order/_sub ← update/delete_owned
        ├─ order_repo ──await──▶ ledger_repo.apply_event(commit=False) (insert/cancel_settle)
        └─ payment_repo ──await──▶ ledger_repo.get/apply_event + self._order/_dues_posted
      config.all_rates seeds via awaited execute loop (facade has no executemany)
      seed_admin.py: raw sqlite3 only, untouched
```

### Slice-2 auth call map (C1, 2026-09-29)```
POST /v1/auth/otp/start
  └─ get_db_conn (app/api/deps.py: sync selector — _TEST_CONNECTION, else D1Conn over env.DB via request.scope["env"] or worker_env.current_env() (ADR-043 hotfix: accessor was missing at HEAD 027c34b), else AsyncSqliteConn over sqlite)
       └─ services/auth_service.py:otp_start (+91 validate + phone/IP rate-limit → 202)
```
```
Bearer <access_token>
  └─ api/auth_deps.py:get_current_user (sha256 lookup → revoked/expiry → users re-read per request, C2)
       ├─ require_active_user (suspended user writes → 403)
       └─ require_role(*roles) (wrong role or suspended → 403)
POST /v1/auth/otp/verify
   └─ adapters/firebase.py:RealVerifier.verify_id_token (aud+exp+sig; no project → 502 UPSTREAM_FAIL)
        └─ services/auth_service.py:otp_verify (device-cap ≤3/30d, LOG-ONLY integrity, suspend restrictions)
             └─ repositories/user_repo.py:upsert_firebase_user + session_repo.py:create (family_id)
```

### Phase-B services async (2026-10-01, ADR-045)
```
order_service.OrderService: create/detail/list/cancel/reschedule (+_idem_get/_idem_put/_cancelled_outcome) — all async
  └─ order_repo.* + ledger_repo.get (awaited; repos land async via parallel worker)
payment_service.PaymentService: intent/webhook_ingest/cod_confirm/mark_cash/claim_refund/complete_refund/get_dues/get_invoice/_bill — all async
  └─ payment_repo.* + order_repo.find_owned + ledger_repo.* (awaited); provider create_intent/verify_webhook stay sync (adapter, like auth verifier)
dispatch_service: _cols/write_audit/ensure_profile/order_zone/_load/_check_capacity/_check_zone/_route_for/_event/least_loaded_vendor/assign_order/reassign_order/check_stop_fresh/generate_routes/_addr_in_zone/auto_repool — all async (_now/_today/_role/_actor_id sync)
subscription_service.SubscriptionService: create/list/get_owned/pause/resume/skip/process_due (+_advance_past/_skipped/_owned_address) — all async (_parse_* /_advance/_row/_default_next_run sync)
vendor_service.VendorService: today_route/get_stop/triple_commit/pod_complete/sync_batch/earnings/verify_complaint (+_owned_stop/_stop_pin/_idem_get/_idem_put) — async; duty/is_on_duty/vendor_check_quality/_stop_out/seed_quality stay sync (in-memory/pure)
jobs/scheduler.py: run_due_subscriptions/collect_reminders/purge_expired/run_all async; main() sync CLI via asyncio.run over AsyncSqliteConn
address_service.py: unchanged — pure helpers only (serviceability/needs_pin_confirm/lookup_zone/verify_place_id_stub), no repo/conn use
```

### Phase-B routers async (2026-10-01, ADR-046)
```
All 10 routers: conn=Depends(get_db_conn) (orders.py keeps get_settings); every
conn-touching handler async def + await (commit/rollback/WRITE_LOCK sync)
  ├─ addresses (4): await AddressRepo.* (serviceability/lookup/verify/pin-confirm sync pure)
  ├─ admin (42): await assign/reassign/generate/repool + ensure_profile + Order/Ledger/AdminRead repos + _audit(await write_audit) + (await conn.execute).fetchone()/fetchall()
  ├─ complaints (2): await _delivered_at + conn.execute (photos/window logic sync)
  ├─ devices (2): await conn.execute upsert/delete
  ├─ orders (5): await OrderService.create/list/detail/cancel/reschedule (_service/_uid/_require_idem sync)
  ├─ payments (8): await PaymentService.intent/webhook_ingest/cod_confirm/get_dues/get_invoice/claim/complete (+refund_done extra-paren fix)
  ├─ ratings (1): await conn.execute select/insert
  ├─ returns (2): await _owned_address + conn.execute (SLA math sync)
  ├─ subscriptions (5): await SubscriptionService.create/list/pause/resume/skip
  └─ vendor (9): await VendorService.today_route/get_stop/triple/pod/sync/earnings/verify (duty/vendor_check_quality stay sync in-memory — ADR-047 correction)
get_current_user try/except fallbacks untouched; routes/models/codes/params/noqa identical
```

### Phase-B completion (2026-10-01, ADR-047 — 163 green, pushed)
```
All routers/services/repos/scheduler-jobs async over Conn = D1Conn | AsyncSqliteConn.
Prod: every route uses get_db_conn → D1Conn(env.DB); local/pytest: AsyncSqliteConn(sqlite).
Tests: 7 files await-ified (vendor/aftermath/payments/dispatch_admin/admin_panel/scheduler/e2e);
TestClient HTTP tests unchanged; direct calls wrapped + awaited (asyncio_mode=auto).
Cron entry (src/entry.py scheduled): still logged no-op; jobs are async-ready, D1 wiring deferred.
```

### OTP channels (2026-10-01, ADR-048 — firebase default, sms behind OTP_PROVIDER)
```
POST /v1/auth/otp/start → 202 {sent_to_masked, resend_after_s, channel}
  ├─ channel=firebase: app runs Firebase requestCode (SMS client-side; needs Blaze for real SMS)
  └─ channel=sms: AuthService mints 6-digit secrets code → OtpRepo.issue(hash, 5-min TTL)
       → sms provider (Fake log-only | Fast2Sms DLT route | TextBee phone-gateway, ADR-049)
       → app posts typed code
POST /v1/auth/otp/verify {firebase_id_token?, phone?, otp_code?, device:{id}}
  ├─ otp_code: OtpRepo.consume (ok→session via upsert_phone_user; expired→400; 5 strikes→429 locked)
  └─ firebase_id_token: RealVerifier path unchanged (+ DEV_AUTH dev| branch)
App: AuthApi.startOtp returns channel; sms skips Firebase; smsError/serverError/networkError distinct
```

### Slice-1 quote call map (B2, 2026-09-29)
```
POST /v1/quotes
  └─ QuoteIn (schemas/catalog.py: Pydantic boundary — e≤N, N≥1, qty 0..10)
       └─ pricing.compute_quote(items, e, rates, address_id, window, rate_version)
            └─ {water_bill, deposit_due, cap_note, total, quote_hash, n_total}
                 └─ route: n_total>10 → OverLimitError(AppError) → B1 envelope; else QuoteOut + expires_at
```

### Feature: super-admin panel (F-SA, 2026-10-01, branch 005-super-admin-panel, ADR-030/031)
```
Browser (RSC pages + TanStack Query hooks)                       apps/admin_app
  └─ features/*/api.ts hooks → lib/api.ts apiGet(cookie)   GET  /api/proxy?url=/v1/admin/...    (reads only)
  └─ shared/ui/actions.tsx ConfirmAction → lib/api.ts      POST /api/admin-actions {url, body}   (all writes)
       └─ route.ts: session cookie → workerFetch(API_URL + path, {cookie})  (API_URL server-only)
            └─ Workers /v1/admin/*: auth_deps.get_current_user → _bearer() = Bearer header OR sh_session cookie
                 ├─ reads  → repositories/admin_read_repo.py (read-only SQL aggregates, rowid cursor _page())
                 └─ writes → suspend/unsuspend: users.suspended + sessions.revoked_at + audit_log rows
Login: /login → POST /api/auth/otp {action: start|verify, phone, code}
  └─ Workers /v1/auth/otp/* (role=admin gate) → route sets HttpOnly sh_session (30m) + sh_refresh (7d)
proxy.ts (Next 16 gate): matcher /admin/* + /login; missing/expired session → redirect /login
```
- Page → endpoint map: Overview→`/admin/metrics/overview?days=` + orders/audit pages + `/admin/metrics` (sidebar trust badge); Orders list→`/admin/orders`(+filters), Order detail→list `?limit=200` pick + activity from `/admin/audit?entity=orders` + `/admin/vendors` for assign options, actions→`/admin/orders/{id}/assign|reassign|cancel-override`; Users→`/admin/users`(+`/{id}/detail`)+suspend/unsuspend; Vendors→`/admin/vendors`+`/{id}/detail`+`review-hold`/`release`+user-suspend/unsuspend; Payments→`/admin/payments`+`/admin/refunds`; Ledger→`/admin/ledger`; Operations→`/admin/reconciliation`+`/admin/custody`+`/admin/dunning`+`POST /admin/routes/generate`; Trust→`/admin/quality`(+confirm/reject)+`/admin/strikes`(+clear)+`/admin/complaints`(+resolve); Audit→`/admin/audit`(+filters); Config→`GET/POST /admin/config`.
- Money on the wire is integer paise; `lib/format.ts` paise()/num()/pct()/dateTime()/phoneMasked() only format — the server computes all money.
- Dev run: worker first `cd workers/api && SHODASHA_DB_PATH=./data/shodasha.db python -m uvicorn app.main:app --port 8000` (db.py reads SHODASHA_DB_PATH, NOT .env's DATABASE_PATH), then `cd apps/admin_app && npm run dev` (:3100); `NEXT_PUBLIC_API_MODE=mock` renders fixtures with no worker.

---

## State Flow

> How state moves through the app (server → client → store). Describe the data flow,
> not just the components.

1. Server component fetches data in `app/` and passes props down
2. Client components call `<feature>Controller` for mutations
3. `queryClient` caches/invalidates on mutations

---

## User app — F5 wiring (branch 004-user-app-build)

### Local run (Android 36 emulator, 2026-09-30, ADR-028)
```
dev machine → emulator shodasha_api36 (pixel_7, google_apis x86_64, API 36 / Android 16)
  └─ flutter build apk --debug (compileSdk 36, targetSdk 36, minSdk 24)
       └─ adb -s emulator-5554 install -r build/app/outputs/flutter-apk/app-debug.apk
            └─ monkey -p com.shodasha.shodasha_app → MainActivity (resumed, foreground)
```
- Re-run after edits: rebuild debug APK + `adb install -r` (no AVD/SDK reinstall needed). Platform-37 coexists harmlessly.

### CI/CD — GitHub Actions (ADR-035, `.github/workflows/`, live on main)```
push to PR / non-main branch ──▶ ci.yml ──▶ analyze + test + debug APK (artifact, no release)
push to main ──▶ release.yml ──▶ analyze + test ──▶ next patch from latest v* tag (none → v1.0.1)
  ──▶ flutter build apk --release --build-name=X.Y.Z --build-number=run_number
  ──▶ tag vX.Y.Z + GitHub Release (auto changelog via generate_release_notes)
       + assets: shodasha-vX.Y.Z.apk + SHA256SUMS.txt
```
- Pins mirror the release-verified local machine: Flutter 3.44.9 (flutter-action v2), JDK 17 Temurin (AGP 9.0.1's documented JDK; bytecode target is 17 so the APK matches local JBR-25 builds), Gradle 9.1.0 wrapper + SDK/build-tools 36.0.0 from the repo.
- No push-loop: version passed via --build-name/--build-number (pubspec untouched); tag pushes can't retrigger (branches:main filter); release writes via API. Signing is debug keys (direct-install OK; real keystore = pre-Play TODO).

### Backend deploy — Cloudflare Python Worker (ADR-036, `workers/api/`, project `water`)
```
dashboard (root workers/api, deploy `npm run deploy`) or `uv run pywrangler deploy`
  └─ src/entry.py:Default.fetch → asgi.fetch(app, request, env.DB/vars/secrets)
  └─ scheduled (cron */15) → logged no-op until async-D1 conversion (T2)
local/pytest: app.main:create_app() + sqlite unchanged (153 green)
```
- T1 only: D1 id placeholder + secrets + async repo conversion + pure-Python Firebase RS256 still open (T2).

### Checkout call map (005-home-ux, 2026-10-01, ADR-029)
```
HomeScreen (address bar + search + chips + photo cards)
  └─ showProductDetail (buy-box: qty + deliveryType + related SKU)
       └─ _UserShellState._openCheckout → showCheckoutSheet
            ├─ api.windows(date, pincode) → slot chips (capacity-aware)
            ├─ placeCheckout: once → createQuote → createOrder(+Idempotency-Key)
            │    └─ STALE_QUOTE → one re-quote retry; UPI → upiIntent
            │         ├─ provider_ref order_* → Razorpay gateway → getOrder verify
            │         └─ provider_ref FAKE-* → upi:// external link
            ├─ recurring → createSubscription(schedule_type daily|alternate|weekly)
            └─ showOrderConfirm (server id + Track → Orders tab / subs shortcut)
MapPicker (flutter_map OSM, drag-under-pin + geolocator) → lat/lng → address form

### Auth-first-run + stepper checkout (006-auth-flow, 2026-10-01, ADR-032)
```
SplashScreen (logo + trust, animate entry) → AuthGate → PhoneScreen / guest
  └─ OtpScreen (MaterialPinField 6-digit, autofill, paste, error-shake)
       └─ UserShell init → maybeOfferFirstRun (0 addresses + flag unset)
            └─ location (geolocator) → notify (FCM requestPermission) → address-pin
Checkout sheet steps: 0 Address → 1 Schedule → 2 Pay (state preserved, Back kept)
  └─ Schedule: once → windows slots; daily/alternate/weekly → rhythm note;
       custom → table_calendar multi-dates (≤6) → recurrence ISO list
OrdersScreen: Bulk badge (N≥6) + First/Repeat tags (timestamps else untagged)
  └─ Order again → booking qtys refilled → home tab → _openCheckout
```
```

Composition root `apps/user_app/lib/main.dart` — one of each, shared:

```mermaid
flowchart TD
    M[main: ShodashaApp] --> T[core/theme.dart buildShodashaTheme]
    M --> API[core/api_client.dart ApiClient]
    M --> AUTH[AuthController F2 seams]
    AUTH -.impl.-> APIIMPL[core/auth_impls.dart ApiBackedAuthApi + StubPhoneVerifier]
    AUTH --> STORE[core/session_store.dart SecureSessionStore]
    M --> GATE[AuthGate F2: splash→login/shell]
    GATE --> SHELL[UserShell: NavigationBar 4 tabs IndexedStack]
    SHELL -->|Home| BK[BookingController F3 + HomeScreen]
    SHELL -->|Orders| OC[OrdersController F4 + OrdersScreen]
    SHELL -->|Support| SC[SupportController: complaints §4.7]
    SHELL -->|Profile| PC[ProfileController: ledger §4.6 + returns]
    PC -->|routes| AD[AddressController §4.3]
    PC -->|routes| SUB[SubscriptionController §4.5]
```

- Authed calls: `ApiClient.send()` adds `Authorization: Bearer` (live via `accessTokenGetter`) + `X-Device-Id`; `Idempotency-Key` on orders create/cancel/reschedule. Errors throw `ApiException{code}` — screens show offline banner on `NETWORK` (States.md).
- Tab gates: guest browse keeps Home prices visible (flow 1); Profile shows login CTA when un-authed; OTP enforced at booking commit + profile data only.
- Dev OTP: StubPhoneVerifier accepts `123456` until F1's Firebase verifier swap (one file, seams unchanged).

### Client State Machines (Phase 2, ADR-204)
1. **Customer Subscription Lifecycle (`SubscriptionController` & `SubscriptionScreen`)**:
   - Explicit enum: `SubscriptionLifecycle { canceled, paused, awaitingPayment, lowBalance, active }`.
   - Precedence: `canceled` > `paused` > `awaitingPayment` > `lowBalance` > `active`.
   - UI status pills & action buttons switch exhaustively on `sub.lifecycle`.
2. **Customer Checkout Machine (`BookingSheet`)**:
   - `_Phase { form, paying, error }` & `_Recovery { none, retry, created, unconfirmed, checkOnly }`.
   - Post-order invariant: Once `_placed != null`, checkout creation is locked. Retries route strictly to `_recoverPayment()` (same idempotency key) or `_switchToCod()`.
   - PopScope lock is active while in-flight payment executes (`canPop: _allowPop || !_paying`).
3. **Vendor Outbox Replay & Quarantine (`SyncController`)**:
   - Terminal conflicts (`STALE_STOP`, `ALREADY_COMPLETED`, etc.) are dropped from `_queue` to prevent infinite batch loops.
   - Retained in `_rejected` with cash custody warning preserved across restarts (`vendor.outbox.rejected.v1`).

## UI lift — ADR-057 (010-grocery-ui, layout shapes only, zero logic change)
```
HomeScreen (home_screen.dart: greeting header → address bar → pill search + clear
  → chips → section header (filter-aware title + honest count) → GridView 2-col
  (_GridCard: photo + name + price + corner 48dp add; tap opens buy-box;
   flutter_animate fade+slideY stagger, reduced-motion static)
  └─ showProductDetail (_DetailSheet: close-over-photo + fade/scale photo,
       title+price row, Kitne-jar↔stepper single row, bordered fact rows,
       delivery chips, related link, BUY → checkout — controller API unchanged)
PhoneScreen (phone_screen.dart: 48px top space → _rise stagger hero/chips/CTA;
  inputs un-animated; first_run sheet flow untouched)
RouteScreen (route_screen.dart: bordered loading-sheet header row + SKIP header
  row with counts; bordered stop cards, 48dp seq avatars)
  └─ CascadeScope(itemCount) + CascadeItem(index) (core/cascade.dart: one
     AnimationController, per-item Intervals, fade+rise, zero Timers,
     reduced-motion static) — also wraps customers tiles + support queue tiles
StopDetailScreen: ledger block → bordered icon-lead fact rows (values read-only)
CustomersScreen: leading-mark + facts + chevron tile rows + detail sheet unchanged
SupportScreen: 'Vivaad queue (n)' header + bordered queue tiles (tap fills
  verify-by-id); verify form untouched
EarningsScreen / InventoryScreen: section-header rows (label + live count),
  bordered summaries (Card shadows removed)
```

## Address entry fix — ADR-058 (012-address-auth, root cause + dead-ends)

```
main.dart: ApiClient(deviceId, accessTokenGetter: () => _auth.session?.accessToken)
  └─ every authed call (addresses/orders/profile/subs) now carries the live
     Bearer; pre-fix all went bearer-less → server 401 → list/save dead
_ShellPage._openAddresses → openAddressesGated (main.dart: authed → push
  AddressScreen; guest → _LoginGatePage (PhoneScreen, no guest hatch) →
  OTP success self-pops to first → re-check isAuthenticated → AddressScreen;
  demo path closes via isCurrent listener rule; back cancels)
_MapPickerState.initState → post-frame _locate() (pin-first, Delhi fallback)
AddressController.load() → re-adopts store.selectedId when still unresolved
```

## Admin & Vendor Web Auth and Session Flow — ADR-105

```
Admin Web (/auth/v1/login):
  AdminLoginForm: 10-digit Indian number + admin access code
    └─ loginCodeServer (admin-session.ts)
         └─ callWorkerPublic → POST /v1/auth/admin/login
              └─ Assert role == "admin"
              └─ setCookie("sh_admin_session", access_token, { maxAge: 24h, httpOnly: true, secure: true, sameSite: "lax" })
              └─ setCookie("sh_admin_refresh", refresh_token, { maxAge: 30d, httpOnly: true, secure: true, sameSite: "lax" })
  Dashboard Guard (dashboard/route.tsx):
    └─ hasSessionServer()
         ├─ false → refreshSessionServer() (deduplicated in-flight via activeRefreshPromise)
         │           ├─ success → auto-set sh_admin_session + sh_admin_refresh → proceed
         │           └─ fail → redirect /auth/v1/login?next=/dashboard
         └─ true → adminMeServer() → GET /v1/auth/me (real user: id, phone, name, role)
                     ├─ non-admin → redirect /auth/v1/login?reason=denied
                     └─ admin → DashboardLayout (passes user to AppSidebar & Header)
                          ├─ AppSidebar: NavUser (shows real user name, phone, role, WhatsApp link, working logoutServer)
                          ├─ SupportCard: Official WhatsApp Admin Support (+91 7828442476)
                          ├─ Header WhatsAppAdminButton: Direct link to WhatsApp Admin
                          └─ Header AccountSwitcher: Live user profile dropdown with logout

Vendor Web (/vendor/login):
  VendorLoginForm: 10-digit Indian number + vendor access code
    └─ loginVendorVerifyServer (vendor-session.ts)
         └─ callWorkerPublic → POST /v1/auth/vendor/login
              └─ Assert role == "vendor"
              └─ setCookie("sh_vendor_session", access_token, { maxAge: 24h, httpOnly: true, secure: true, sameSite: "lax" })
              └─ setCookie("sh_vendor_refresh", refresh_token, { maxAge: 30d, httpOnly: true, secure: true, sameSite: "lax" })
  Vendor Guard (vendor/(guard)/route.tsx):
    └─ hasVendorSessionServer()
         ├─ false → refreshVendorSessionServer() (deduplicated in-flight via activeVendorRefreshPromise)
         │           ├─ success → auto-set sh_vendor_session + sh_vendor_refresh → proceed
         │           └─ fail → redirect /vendor/login
         └─ true → VendorLayout (Header WhatsApp CTA, Logout CTA, sub-routes: overview, route, collections, etc.)
```

## 032 — Customer app replacement (branch 032-user-app-replacement, ADR-119…126)

Donor-based Flutter app at `apps/user_app`; legacy parked read-only at `apps/user_app_legacy_flutter`. One `ApiClient` (Bearer + X-Device-Id, https/loopback guard) is shared by every controller.

```
ShodashaApp (main.dart)
 ├─ deviceId (loadOrCreateDeviceId) → ApiClient → AuthController(store: SecureSessionStore)
 ├─ BookingController()        ← HttpCatalogApi attaches on Home mount (GET /catalog; no fallback)
 ├─ AddressController(api)     ←bindSelection→ SelectedAddressStore (shared_preferences id)
 ├─ OrdersController(repo: ApiBackedOrdersRepository(api))
 └─ ProfileController(api)
      └─ AuthGate(controller: auth, home: UserShell(...))   ← restoreSession owns cold start
           ├─ Home (S3): address bar → addresses gate; mode/qty/empties → quote estimate
           │    └─ shell onBuy → showCheckoutSheet(quote → order → cod | upiIntent)
           │         ├─ UPI: gateway → GET /orders/{id} poll ≤5×2s until payment_status == paid_upi
           │         └─ onDone → showOrderConfirm → Orders tab | Subscriptions tab
           ├─ Orders (S5): GET /orders (paging/search), detail/tracking, cancel/reschedule/rating/COD-confirm, bill
           │    └─ onReorder → setRefill/setContainer → Home → shell checkout
           ├─ Subscriptions (S6): guest-gated in shell; GET /subscriptions → pause/resume/skip/cancel + estimate/build
           │    └─ dues strip → POST /payments/dues-intent via api.send (stable key per amount; link never auto-launched)
           ├─ Wallet (S7): GET /ledger/me + GET /payments/me; returns via ReturnSheet(pickAddress: shell maps AddressEntry → ReturnAddress)
           └─ Profile (S8): GET/PATCH /auth/me, addresses, payment history, support; logout → auth.logout
```

- Shell composition law: `UserShell` is the only multi-feature importer. Props: `api`, `bookingController`, `addresses`, `ordersController`, `profileController`, `isAuthenticated()`, `onLoginRequested(BuildContext) → Future<bool>`, `onLogout`, optional `authListenable`, `razorpayKeyId`. It owns cross-tab pushes (payment history, support, addresses) and the checkout flow, so Home BUY and Orders reorder share one money path. `openAddressesGated` re-checks live auth after register; `openRegister` returns whether the user ended up authenticated.
- Ledger: shell post-frame + auth-change listener → `GET /ledger/me` → `BookingController.applyLedger(dues, held, depositPaid)`; the server remains the COD authority at commit.
- Lazy mount: each tab first mounts on visit, then `IndexedStack` retains state (ADR-112). Subscriptions is account-scoped and guest-gated at the shell, so guest mode fires zero authed requests.
- Money/idempotency: no client-computed payable amounts; one idempotency key per payload until input changes; delivery OTP server-owned (never minted client-side); COD and UPI first-class; UPI settlement only after the order itself reports `paid_upi`.
- Copy: English v1 (ADR-120). `authStringsHi` / `ordersStringsHi` map keys are stable, values English — a later l10n pass can swap values without touching screens.
- First run: after an authenticated Home sees `AddrStatus.loaded` + zero addresses, `maybeOfferFirstRun` → `first_run_sheet.dart` (flag `firstrun_done_v1`). Add address opens the normal Addresses screen (three-step form + OSM pin); Not now/completion persist the flag.
- Shell guards: `PopScope` returns to Home from sub-tabs; body + nav are centered at max 560px; `ApiClient.offline` drives the offline/back-online strips (Retry probes `GET /catalog`).
- Checkout dismissal: drag disabled; barrier/back while paying ask Stay/Leave; leaving never waits for the pending POST.
- List limits: Payment History shows the newest 50 and appends an honest cap note (no cursor exists server-side); complaints are unbounded server-side and the Support list builds every returned row (future pagination candidate, no v1 cap).
- Packaging/release: `flutter build apk --release --dart-define=SHODASHA_API_BASE=https://water.adityathakur452007.workers.dev/v1 --dart-define=RAZORPAY_KEY_ID=rzp_test_Thq4I47cEMIjbF` → `build/app/outputs/flutter-apk/app-release.apk`; per-ABI `libapp.so` scan confirms prod URL present and `http://localhost:8787` absent (Phase C: 55.8MB, SHA256 `5C372AAA754BE895E5FD3B61F756CC881B116BACB6295CDF0A0D7D490643C4A0`).

## 033 — Donor-parity customer clone (branch 033-donor-parity, ADR-127)

New customer-only app at `apps/user_app_donor`; `apps/user_app` stays in place as
the fallback. The donor customer screens/flows sit on the proven 032 core and
controllers; one `ApiClient` (Bearer + X-Device-Id) serves every call.

```
ShodashaDonorApp (main.dart)
 ├─ loadOrCreateDeviceId → ApiClient → AuthController(SecureSessionStore)
 ├─ BookingController / AddressController / OrdersController / ProfileController
 └─ AuthGate(login-first; bounded restore)
      └─ DonorShell (5 tabs: Home · My Orders · Subscriptions · Wallet · Profile)
           ├─ Home: donor top bar → mode cards → featured SKUs → quality card
           │    ├─ onOrder/instantOrder → shell _openCheckout → 032 quote → order → COD|UPI
           │    ├─ addresses gate → 032 AddressScreen (server CRUD + OSM pin)
           │    └─ notifications → real orders + subscriptions
           ├─ My Orders: 032 OrdersController + donor order card
           │    └─ Track / Bill only (no customer “deliver”, no fake PIN)
           ├─ Subscriptions: 032 real plan list/actions (donor title/cards/pills)
           ├─ Wallet: real GET /ledger/me + receipts/returns (no fake balance/top-up)
           └─ Profile (ADR-176 unslop): surface AppBar + token-aligned identity card (2 stats: Orders, Addresses; no vanity Session) + real GET/PATCH /auth/me, addresses, support, wallet, logout
```

- Auth: `AuthController.startOtp` → `POST /auth/otp/start` (`{phone}` → `{resend_after_s, channel}`); `verifyOtp` → `POST /auth/otp/verify` (`{phone, otp_code, device}`); 6 digits. A `channel=firebase` response is an honest configuration error (no Firebase SDK/config). QA path is the server-gated `/auth/demo` sheet; there is no guest path. `AuthGate` restores the stored session with a timeout and falls back to login.
- Shell: `DonorShell` is the only multi-feature importer. It owns cross-tab pushes (addresses, support, notifications), the shared checkout, the offline strip (Retry probes `GET /catalog`) and the 560px width cap. Tabs lazy-mount; Orders/Profile entry reloads orders; Wallet entry refreshes the ledger.
- Data law: unchanged from 032 — server quote/total, one idempotency key per payload, UPI settles only when the order reports `paid_upi`, COD is server-confirmed, delivery OTP/PIN server-owned, no client money math.
- Accepted reuse deviations: Subscriptions, saved addresses and support reuse the real 032 screens with donor copy/cards/pills; the donor's local `Rs 65` plan modal, hardcoded addresses and fake ticket dialogs are not cloned. Notifications derive from real order/subscription state; the donor's third “pump” product is omitted (no backend SKU).
- Verification: `flutter analyze` clean · `flutter test` **10/10** (6 OTP controller, donor order mapping, login smoke 360dp, five-tab shell smoke 390dp) · `flutter build apk --debug` succeeded. Release signing, physical-device smoke and live-backend smoke remain open.

## 034 — Password auth + 24h delivery code (branch 034-auth-password-delivery-otp, ADR-128)

Customer identity is mobile + password; customer OTP is retired. Delivery codes are
24h handoff secrets owned by the backend and surfaced only on tracking.

```
AuthGate (login-first, bounded restore)
 ├─ DonorLoginScreen
 │   ├─ Sign in: normalizePhone(raw) → POST /auth/user/login {phone,password,device}
 │   ├─ Create: name + optional email + mobile + password/confirm
 │   │    → POST /auth/user/register {name,email,phone,password,device}
 │   │    ├─ 409 ACCOUNT_EXISTS → sign-in mode, prefill mobile, no claim
 │   │    ├─ 422 ROLE_RESERVED → staff-number copy
 │   │    └─ 429 → retry_after_s countdown
 │   ├─ Forgot password → support reset dialog (no self-service endpoint)
 │   └─ Demo access → POST /auth/demo (server-gated QA only)
 ├─ 401/403 on any authed call → ApiClient.onUnauthorized
 │    → AuthController.forceLogout(sessionExpired:true)
 │    → one-shot sessionNotice shown on login; no authed retry loop
 └─ restoreSession failure/timeout → login + notice, never an infinite splash
```

### Backend auth

```
POST /v1/auth/user/register   validate → normalize phone/email → PBKDF2 hash
                              → insert user (never claims an existing row)
POST /v1/auth/user/login      rate limit → find by phone → verify password
                              → generic 401 INVALID_CREDENTIALS
POST /v1/admin/users/{id}/password-reset
                              require admin → set password → revoke sessions
                              → audit user.password_reset (no hash/password)
POST /v1/auth/otp/start|verify → 410 OTP_RETIRED (no body validation)
```

Passwords: PBKDF2-HMAC-SHA256, 100,000 iterations (Cloudflare WebCrypto maximum;
the original 600k target cannot run there), 16-byte salt, 32-byte key,
constant-time compare; unknown phones still verify a dummy hash. Local Python uses
`hashlib`; Cloudflare uses WebCrypto. Parameters are server constants.

### Delivery-code lifecycle

```
assign/reassign → mint 6-digit code, expiry NULL (state active)
dispatch        → code (mint if missing) + expiry = now + 24h in same transaction
read            → _delivery_view(order_state, stop)
                  active | expired | locked | unavailable | used | none
                  detail returns delivery_otp only when active
reissue         → POST /orders/{id}/delivery-code/reissue
                  owner + dispatched + pending stop + state in
                  {expired,locked,unavailable}; max 3/order/24h; audit
                  errors CODE_ACTIVE | RATE_LIMITED | NOT_FOUND | STATE_CONFLICT
vendor PoD      → compare code constant-time; wrong ×5 → locked (secret cleared)
                  expired/unavailable → explicit error; success → stop done,
                  code/expiry/attempts cleared, order delivered
PoD replay      → completed stop returns replay:true without a code
scheduler       → purge expired/terminal secrets, keep expiry tombstone
```

```
OrdersController.refreshOrder(id)
 ├─ success → update row, clear detailFailed/detailOffline/detailServerError
 └─ failure → keep last row, set detail flags, back off poll
TrackingScreen
 ├─ active + expiry → code + “Expires in Xh Ym”; local rollover at timestamp
 ├─ active, no expiry (assigned) → code + “Rider will ask at delivery.”
 ├─ expired/locked/unavailable → state copy + Get new code when owner/dispatched
 ├─ used → “Delivery complete — code used.”
 ├─ detailFailed → stale banner + Retry (offline/server/normal split)
 └─ app resume → refresh detail + recompute countdown
```

The secret is never rendered on order-list cards, never returned in list responses,
never logged, never put in a URL, and other users get 404 like a missing order.
`ApiException.isOffline == (code == 'NETWORK')`; 5xx is `isServerError` and must
not drive the offline strip. Demo login remains server-gated QA, not customer proof.

## 035 — Premium UI states and release foundation (branch 035-premium-ui-states-release, ADR-129)

WS1 added the shared foundation under `apps/user_app_donor`. WS2–WS5 have since
migrated every donor screen to it; the final wiring is in the last 035 section below.
Existing screens still import the donor constants facade only where compatibility
names remain.

```
core/theme.dart (ONE token source)
 ├─ ShodashaTheme: palette + radius + minTarget + text/button/input themes
 │    ├─ money CTA fill = greenDark; structure teal; white-on-teal = tealDeep
 │    └─ semantic: successDark · warning · link · skeleton · danger
 ├─ AppSpacing: xs 4 · sm 8 · md 12 · lg 16 · xl 24 · xxl 32
 ├─ kMaxContentWidth = 560
 └─ AppMotion: fast 150ms · normal 180ms · slow 220ms
      └─ AppMotion.reduce(context) → MediaQuery.disableAnimationsOf(context)

core/constants/app_constants.dart (compatibility facade)
 ├─ AppColors.*      → ShodashaTheme.* (error→danger, primaryDark→tealDeep)
 └─ AppConstants.*   → AppSpacing / kMaxContentWidth / minTarget / radius
```

```
shared/ui/shared_ui.dart (barrel)
 ├─ AppButton        kind: money|primary|secondary|danger|ghost; busy/disabled; ≥48dp
 │    └─ money = greenDark, primary = tealDeep, busy blocks taps + keeps full fill
 ├─ AppIconButton    48dp target, tooltip, selected/badge
 ├─ AppCard          surface + border + radiusLg + AppSpacing.lg padding; optional onTap
 ├─ AppSheet         safe-area sheet, title/close, scroll controller, sticky footer
 │    └─ showAppSheet<T>() → showModalBottomSheet (dismissible/drag policy explicit)
 ├─ AppStateView     loading | empty | error(isNetwork) | stale | content
 │    └─ error/stale expose one retry action; no raw status codes cross this boundary
 ├─ AppBanner        offline | stale | success (icon + text + optional retry)
 ├─ StatusPill       label + tone neutral|info|success|warning|danger|solar + icon
 ├─ SectionHeader    title + optional trailing, consistent vertical rhythm
 └─ AppTextField     label/helper/error/counter, autofill, keyboard/action, focus
```

- Contract: later workstreams import `core/theme.dart` and `shared/ui/shared_ui.dart`;
  they do not add screen-local hex, gradients, fonts, pill colours or one-off state
  widgets. The donor `AppColors`/`AppConstants` names stay only as a temporary facade.
- Money/state law: green remains money-CTA-only; `AppStateView.error(isNetwork:true)` is
  the offline branch and `isNetwork:false` is the server branch, matching
  `ApiException.isOffline == code == 'NETWORK'`; stale content must render `AppBanner`/
  `AppStateView.stale`, never silently pass as fresh.
- Motion: use `AppMotion` durations; callers pass reduced-motion-aware values through
  `AppMotion.reduce(context)`. No new animation package.
- Verification: `flutter test test/shared_ui_test.dart` **11/11** (buttons disabled/busy/
  48dp, state variants + retry, banners, pill semantics, token contrast). WS1 did not run
  the full suite or edit screens/workflows/Android; WS2 starts the migration.

## 035 — WS6–WS8 engineering (branch 035-premium-ui-states-release, ADR-130)

These are behavior/packaging changes under `apps/user_app_donor`; WS2-WS5 screen
wiring landed after this engineering slice, so see the final 035 section for the
current screen-level flow.

### Request path and session recovery

```
send(method, path, authed: true)
 └─ GET single-flight key = "GET <uri>|" + tokenFingerprint
      fingerprint = "<length>-<FNV-1a 32-bit hex>"   (raw bearer never in key/log)
      clearInflight() on login/logout/auth-boundary
 └─ _sendWithRetry (network/408/429/5xx rules unchanged)
      └─ HTTP response 401/403
           ├─ authed && notifyUnauthorized && !refreshed
           │    └─ await onUnauthorized()            // AuthController.recoverSession
           │         ├─ one shared in-flight POST /auth/refresh
           │         │    {refresh_token, device:{id}}     (unauthed, no auto-retry)
           │         ├─ true  → persist rotated pair, retry original request ONCE
           │         └─ false → forceLogout(sessionExpired:true); rethrow original
           └─ refreshed already / hook null / unauthed → rethrow (no loop)
```

- `refreshSession()` is the only `/auth/refresh` caller. A failed or malformed refresh
  (including transient network failure) forces logout with the expiry notice: the app
  never keeps a session it cannot prove.
- Cold restore: expired access + stored refresh → one `recoverSession()`; success
  authenticates, failure lands on login with the one-shot expiry notice.
- `logout()`: increment generation → wipe local store/prefs/state (`isLoggingOut`
  single-run) → fire-and-forget `POST /auth/logout` with the captured bearer and
  `notifyUnauthorized:false`, capped at 3s. A slow or failed revoke never blocks exit.
- Auth-management calls (logout) must not recurse into the refresh hook; everything else
  authed is eligible for exactly one transparent retry.

### Read cache

```
catalog({allowStale}) / windows({date,pincode,allowStale})
 └─ key = "GET <full uri>"          (date + pincode are part of the key)
      fresh ≤45s       → return cached
      else fetch       → store on success
      fetch fails (NETWORK/5xx) && allowStale && cached ≤5min
                       → return stale value (screen MUST label it)
      otherwise        → rethrow
```

No cache for wallet, orders, ledger, delivery code, session, complaints or money calls.
Default `allowStale: false`, so a failed refresh is never silently masked.

### Packaging and release

- Android: `Shodasha` label; INTERNET + fine/coarse location; optional location/GPS
  features; `<queries>` for `tel`/`mailto`/`https`/`upi`; debug-only cleartext; no
  notification/background-location/alarm/contacts/SMS/phone-state permissions.
- `ci.yml` matrix adds `app: donor` / `apps/user_app_donor` / `Shodasha (customer
  parity)`; user + vendor legs unchanged.
- `release.yml` builds user, vendor and donor into one tag with `fail-fast: true`.
  Donor uses the production Worker URL + Razorpay publishable test key, 2 ABIs
  (`android-arm,android-arm64`), and fails if the APK exceeds 40,000,000 bytes.
  Download, existence check, rename, SHA256SUMS, release body and `files:` all include
  the donor APK. Without owner keystore secrets the published APKs are debug-signed;
  the workflow says so explicitly.
- Release base URL guard: `kReleaseMode` + loopback host → `ArgumentError`.

## 035 — WS2–WS5 screen migration + final verification (branch 035-premium-ui-states-release, ADR-131)

All donor screens now import `core/theme.dart` and `shared/ui/shared_ui.dart`; the
runtime map below is the current shipped flow.

```
DonorShell (5 tabs: Home / Orders / Plans / Wallet / Profile)
 ├─ Home (CustomerHomeScreen)
 │   ├─ shell load: catalog + addresses + ledger (auth only; guest stays zero-network)
 │   ├─ mode cards: Instant order -> checkout sheet; Subscribe -> Plans tab
 │   ├─ address bar -> AddressScreen; search -> product detail sheet
 │   ├─ first-run/no-address states -> Add address CTA
 │   └─ featured products -> server catalog rates only
 ├─ Orders (MyOrdersScreen)
 │   ├─ active / past sections; server status labels in sentence case
 │   ├─ active: Track order; delivered: View bill + View details
 │   ├─ rejected/failed: View bill + Get help
 │   └─ pagination: next_cursor + single-flight loadMore + stale/offline banner
 ├─ Plans (SubscriptionScreen + plan builder)
 │   ├─ server-only slots/quote; no fabricated 08:00 fallback
 │   ├─ plan create is not an online payment: “Plan created / no charge collected”
 │   └─ dues: launch returned UPI deep link; Copy link + Wallet fallback
 ├─ Wallet (DonorWalletScreen)
 │   ├─ dues above hero; real ledger snapshot only (no fake ₹0 flash)
 │   ├─ stale ledger retained with label; pull-to-refresh
 │   ├─ receipts + payment history; return action hidden when held = 0
 │   └─ zero-held / zero-dues / empty states
 └─ Profile (DonorProfileScreen + support)
     ├─ identity load skeleton/error/stale; dirty baseline + save guard
     ├─ support complaint picker, validation, deadline, stale retention
     └─ expired-window recovery offers Call + WhatsApp
```

### Auth and session flow

```
LoginScreen (mobile + password; no customer OTP)
 ├─ register -> AuthGate; demo door remains server-gated QA
 ├─ login 401 -> generic wrong-credentials copy (no account oracle)
 ├─ 429 -> server retry window; offline vs 5xx split
 └─ AuthGate -> DonorShell

authed 401/403 -> ApiClient once -> AuthController.recoverSession()
 ├─ POST /auth/refresh (single-flight) -> persist rotated pair -> retry original once
 └─ failure -> forceLogout(sessionExpired) -> Login + one-shot notice

Logout -> wipe local store/prefs/state first -> fire-and-forget revoke (3s cap)
```

### Orders / tracking / returns

- `OrdersController.load()` / `loadMore()` keep cached rows on NETWORK/5xx with
  `isOffline` + stale banner; 4xx shows the error state. Money/ledger/order reads are
  never cached by `ApiClient`.
- `TrackingScreen` reads `GET /orders/{id}`: delivery code only when server returns
  `active`; expired/locked/unavailable/used states have their own copy; reissue is
  server-authorized; reschedule starts with no slot selected; cancel/reschedule failures
  get specific snackbars; polling pauses when the app is backgrounded and resumes on
  foreground.
- Rating maps `ALREADY_RATED`/409 to already-rated; failures keep the sheet open.
- Returns (ADR-177 unslop): ReturnSheet with 18px w700 title, AppSpacing tokens, VPA validation, 10 working days SLA, server-authoritative paise refund calculation, and Done CTA dismiss; maps 401/403 to sign-in recovery.

### Booking / addresses / subscriptions

- Checkout windows come only from `GET /windows`; a failed/empty response shows
  retry/empty state, never a fabricated slot. Quote invalidation is explicit; 401/403
  shows “Sign in again”; no-address shows an Add-address CTA.
- Map pin fixes keep coordinates on geocode timeout; address serviceability unknown is
  labelled, not guessed; unsaved edits trigger a dirty guard.
- Plan builder is capped at 10 jars, submit locks while in flight, and requires a
  loaded non-error estimate. Creating a plan does not collect money.
- Dues payment launches the server-returned UPI link; if unavailable, Copy link and
  Wallet fallback remain.

### Wallet / profile / support

- Wallet renders only `GET /ledger/me`; loading is a skeleton, all-zero is the honest
  empty state, and a failed refresh keeps stale data labelled.
- Profile load/edit is generation-guarded; save errors stay inline; sign-out wipes
  identity.
- Support uses delivered orders for the complaint picker, validates the deadline,
  and offers Call + WhatsApp when the response window has expired.

### Verification / release flow

- `dart format --output=none --set-exit-if-changed lib test` → 67 files, 0 changed.
- `flutter analyze` → No issues found.
- `flutter test` → **59/59**.
- `flutter build web --release` → success; Playwright mocked `/v1/**` smoke at
  **360×800** and **390×844** → login, home, orders, tracking without overflow.
  (The 360 `Subscriptions` wrap is fixed by the `Plans` nav label.)
- `flutter build apk --release --target-platform android-arm,android-arm64` with the
  production Worker URL + Razorpay test key → **38,405,077 bytes**; under the
  40,000,000-byte gate. Package `com.shodasha.shodasha_donor`, label `Shodasha`;
  only arm/arm64 engines; manifest has no NFC/phone-state/`POST_NOTIFICATIONS`.
- Production blocker: `/v1/catalog` is 200 but `/v1/auth/user/login` is 404 until the
  owner deploys the 034+ Worker. The artifact is debug-signed until owner keystore
  secrets are wired; no push/merge/deploy happened.

## 036 — P0 money fixes + monthly billing (2026-10-24, ADR-134)

### Billing modes

| Mode | Money at activation | Per delivery | Cancel |
|---|---|---|---|
| `per_delivery` | none (COD or UPI) | normal order payment | no prepaid balance |
| `monthly_prepaid` | `qty × rate × 30` by UPI (water only) | debit `water_bill` from credit; `paid_upi` or `partial_dues` | refund remaining credit to `refund_upi` |
| `monthly_postpaid` | none | order stays unpaid; dues post on delivery | delivered dues stay owed |

Monthly modes are UPI-only (server rejects COD). The jar deposit is never part of
the prepaid top-up: it is charged on the first delivery and refunded on pickup.

### Create → top-up → activation

```
plan_builder_sheet
 └─ POST /subscriptions {address_id, qty, sku_mix, schedule_type,
                         billing_mode, payment_method} + Idempotency-Key
     └─ SubscriptionService.create
         ├─ validate address/schedule/mode; monthly => payment_method=upi
         ├─ insert subscriptions (billing_status='pending_payment' for prepaid)
         └─ return first_cycle_estimate + monthly_topup_paise (qty×rate×30)

POST /payments/subscription-intent {subscription_id} + Idempotency-Key
 └─ PaymentService.subscription_intent
     ├─ SubscriptionService.begin_charge
     │   ├─ same key => replay stored charge (no provider call)
     │   └─ else reserve subscription_charges row (status pending)
     ├─ provider.create_intent (first attempt only)
     └─ attach_charge -> store provider_ref + provider_link

provider webhook -> PaymentService.webhook_ingest
 └─ find_charge_by_ref -> settle_charge
     ├─ append subscription_credit_entries(+amount) once per charge
     └─ billing_status='active' (idempotent; providers may retry)
```

The app polls `GET /subscriptions` and only treats `billing_status='active'` as
confirmed. `pending_payment` is rendered as `Awaiting payment`; no delivery is
generated in that state.

### Dues payment

```
GET /billing/dues -> PaymentService.get_dues (ledger dues, real value)
POST /payments/dues-intent + Idempotency-Key
 └─ reserve_dues_intent (dues_intents row, amount frozen)
    -> provider.create_intent -> attach_dues_intent(provider_ref, link)
    -> same key replay returns the stored intent/link, provider not called

webhook -> settle_dues_intent(provider_ref, amount)
 └─ allocate to open orders: payment row, order paid_upi/partial_dues;
    orders whose rupees already sit in ledger.dues reduce the ledger once
 └─ then clear any remaining ledger dues (canceled-order dues included);
    any over-capture is queued as a refund, never kept
```

### Subscription scheduler

```
entry.py scheduled() -> self.env (runtime passes env=None) -> cron_tick(D1Conn(env.DB))
 └─ run_due_subscriptions
     ├─ resume holds whose hold_to passed
     ├─ billing_status='pending_payment' -> low_balance[{reason: payment_pending}]
     ├─ monthly_prepaid balance < qty×rate -> low_balance[{reason: low_balance}]
     ├─ otherwise create the delivery order (idempotent per sub/date key)
     │   ├─ prepaid: append -water_bill credit entry, record synthetic
     │   │   subcredit:<sub_id>:<order_id> payment, paid_upi/partial_dues
     │   └─ postpaid: order stays unpaid; dues post when delivery completes
     └─ return {date, generated, resumed, low_balance}
```

```
POD / admin transition -> delivered
 └─ OrderRepo.transition
     ├─ read orders.idempotency_key = POST /v1/orders:sub:<sub_id>:<date>
     ├─ plan must be monthly_postpaid for the same user
     ├─ post total - paid as ledger dues (event ref order:<id>), once
     └─ dues then cleared by POST /payments/dues-intent
```

The rider door is `POST /v1/vendor/stops/{stop_id}/pod` (vendor session +
delivery code). Regression `tests/test_p0_money.py::test_real_pod_route_posts_postpaid_dues_once`
drives that real FastAPI route with a seeded vendor, route/stop and delivery code,
then replays the close: the order reaches `delivered`, dues post once, and the
replay does not post again.

### Cancel and late capture

```
POST /subscriptions/{id}/cancel {reason, upi_id}
 └─ SubscriptionService.cancel
     ├─ stop future runs; status='paused' + canceled_at (DB CHECK allows only active|paused)
     ├─ remaining = SUM(subscription_credit_entries.delta)
     ├─ refunds row (order_id NULL, subscription_id, upi_id) iff remaining > 0
     ├─ billing_status='canceled', credit_balance_paise=0
     └─ never clears ledger dues; deposit refund stays tied to pickup
```

```
POST /orders/{id}/cancel
 └─ order_repo.cancel
     ├─ void open payment links; canceled order is unpayable
     └─ refund only collected payments (never uncollected dues)

webhook for an already-canceled order
 └─ mark payment captured + queue pending refund
     └─ order stays un-paid (never paid_upi/paid_cash)
```

### New/changed API surface

- `POST /v1/payments/subscription-intent` — `{subscription_id}` + `Idempotency-Key`; returns `{charge, link, provider_ref}`.
- `POST /v1/payments/dues-intent` — no body; Idempotency-Key required; backed by `dues_intents`.
- `POST /v1/subscriptions/{sub_id}/cancel` — accepts `{reason, upi_id}`; returns refund fields for the confirmation sheet.
- `GET /v1/subscriptions` rows now include `billing_mode`, `payment_method`, `billing_status`, `credit_balance_paise`, `low_balance`, `monthly_estimate_paise`.
- `POST /v1/subscriptions/estimate` now also returns `monthly_topup_paise` (water × 30, deposit excluded).
- `GET /v1/admin/refunds` now returns `upi_id` and `subscription_id`.

### Closeout — QA cleanup + demo-door shutdown (owner-run, 2026-10-24)

Two reviewed SQL scripts closed the production-only leftovers on 2026-10-24
after `wrangler login`. The pre-flight caught a one-character allowlist typo
(`1f28f492…` vs the real `1f28b492…`); the corrected script was dry-run against
the fresh 18-user production backup before remote execution.

```
workers/api/scripts/cleanup_qa_20261024.sql
  └─ explicit 9-id allowlist (never a name/phone pattern)
     ├─ pre-flight: every id must have role='user'
     ├─ delete subscription/order children, then orders/subscriptions
     ├─ delete ledger/address/session/phone-keyed rows
     ├─ delete the users only when role='user'
     └─ verify remaining_qa=0, users_total=9, demo_user=1

workers/api/scripts/disable_demo_login.sql
  ├─ config.demo_login_enabled='0'
  ├─ DELETE FROM demo_codes
  └─ verify flag=0, demo_codes=0
```

Executed runbook (in `workers/api`):

```
npx wrangler d1 export shodasha --remote --output qa-backup-20261024.sql
npx wrangler d1 execute shodasha --remote --file scripts/cleanup_qa_20261024.sql
npx wrangler d1 execute shodasha --remote --file scripts/disable_demo_login.sql
```

Result: users **18 → 9**, QA ids **0**, `demo-user-1`/`demo-vendor-1`/admin
intact, the postpaid QA order deleted, `demo_login_enabled=0`, `demo_codes=0`,
`foreign_key_check` **0 violations**, live demo login **401**, catalog **200**.
Backup: `%TEMP%\opencode\shodasha_pre_closeout_20261024.sql`, SHA256
`A7C99F21C52C4CD3228A608C7A8E5C78E57E01FF7F4AFEB9871A632BE50A120D`.

Both scripts are idempotent. The cleanup script keeps `demo-user-1`,
`demo-vendor-1`, the admin, and every pre-existing customer; the demo accounts
remain available for local QA after the production door is closed.

### Donor app flow

- Plan builder: schedule chips → billing chips (`Pay for each delivery` / `Monthly prepaid` / `Monthly bill`) → payment chips (COD disabled for monthly) → server estimate. Prepaid shows the monthly top-up plus first-delivery deposit; the CTA says the top-up is paid by UPI now.
- After create, a prepaid plan immediately opens the top-up dialog: creates/replays the intent, launches/copies the UPI link, polls up to 5×3s, and never claims success while the server says `pending_payment`.
- Plan card: `Awaiting payment` pill, prepaid balance row, low-balance warning, `Add monthly top-up`. Skip is hidden while awaiting payment.
- Cancel sheet: reason + UPI (helper says "only if a refund is due after pickup"); result shows real refund amounts and `No refund is due because no deliveries were prepaid.` when zero.

### Customer-flow hardening — session, replay, COD fallback, money guards (2026-10-25, ADR-138)

```
Cold start / 401 recovery
  AuthGate._boot
    └─ AuthController.restoreSession  (20s bound, > ApiClient 12s refresh)
         └─ _restoreSession → read stored access/refresh
              ├─ no refresh token → forceLogout(sessionExpired) → login
              └─ refresh needed → ApiClient.refreshSession
                   ├─ success → persist rotated pair → authenticated
                   ├─ ApiException 401/403 → forceLogout(sessionExpired) → login
                   └─ NETWORK / timeout / 429 / 5xx / storage
                        └─ keep BOTH stored tokens, not authenticated
                           (next 401 or cold start may rotate; no forced login)
```

```
Checkout create/pay (once)
  _CheckoutSheet._pay
    ├─ guard: _placed != null → no-op (never create twice)
    ├─ guard: c.holdBlocked → Pay disabled (server blocks all new orders)
    └─ placeCheckout
         ├─ createOrder(+Idempotency-Key)
         │    └─ 409 IDEMPOTENT_REPLAY → reuse error.details.order
         │         (same key; never surface the 409 as a retry loop)
         ├─ UPI → upiIntent(same key)
         │    ├─ success → gateway/server link → poll GET /orders/{id}
         │    └─ failure → CheckoutResult.attention (order stays placed)
         │         └─ _Recovery.created
         │              ├─ Retry payment  → intent only, same key
         │              ├─ Use Cash on Delivery
         │              │    └─ POST /orders/{id}/switch-to-cod
         │              │         └─ asCod() → onDone (cash due at door)
         │              └─ Check Orders  → pending confirmation sheet
         └─ slot change → c.refreshIdempotencyKey()
              (window_start is part of the create payload)
```

```
Server COD switch (in place, no cancel/re-order)
  POST /v1/orders/{id}/switch-to-cod  (owner/user role)
    └─ PaymentService.switch_to_cod
         ├─ owned order? no → 404
         ├─ already COD → cod_confirm (replay)
         ├─ total > 200000 or ledger dues > 200000 → COD_NOT_ALLOWED 422
         └─ PaymentRepo.switch_to_cod  [WRITE_LOCK]
              ├─ cancelled/rejected → STATE_CONFLICT
              ├─ order paid_upi/paid_cash/partial_dues → STATE_CONFLICT
              ├─ any payments.status paid/partial → STATE_CONFLICT
              ├─ open link_sent payments → failed
              ├─ orders.payment_mode='cod', payment_status='unpaid'
              └─ cod_confirm → ledger dues posted once (idempotent ref)
```

```
Create-time money guards (server, ADR-138)
  OrderService.create
    ├─ payment_mode ∈ {upi, cod} (normalized; else VALIDATION)
    ├─ e <= ledger.held (else VALIDATION: no waived deposit for jars not held)
    ├─ held > 3 → HOLD_BLOCKED 422 (all modes)
    ├─ COD total > Rs 2,000 → COD_NOT_ALLOWED 422
    └─ COD carried dues > Rs 2,000 → COD_NOT_ALLOWED 422
  SubscriptionService.create / SubCreateIn / SubEstimateIn
    └─ qty <= 10 (else VALIDATION / 422)
```

New/changed API surface:
- `POST /v1/orders/{order_id}/switch-to-cod` — no body, owner from session; converts an unpaid UPI order to COD in place, voids open links, posts dues once, refuses captured money.
- `POST /v1/orders` now rejects non-`upi`/`cod` modes, `e > held`, COD totals/dues over Rs 2,000.
- `POST /v1/subscriptions` and `/v1/subscriptions/estimate` now cap `qty` at 10.
- `ApiClient.switchOrderToCod(id)`; `CheckoutResult.asCod()` / `payOnDelivery`; create `IDEMPOTENT_REPLAY` is consumed as the original order.

## Phase 1A - P0 correctness changes (staging verified 2026-10-26)

Spec: `Feature_docs/performance/2026-10-25-phase1-p0-correctness-spec.md`; results: `Feature_docs/performance/2026-10-25-phase1-results.md`. The call shapes below are the implemented behavior. Migration 029 is applied to `shodasha-staging` (28 migrations); the Worker is deployed with cron disabled, and the synthetic atomicity smoke passed (§5.1/§10 of the results doc). Production remains untouched.

```
Money mutations — one D1 batch() each, first statement is a SQL CAS
  OrderRepo.cancel_settle
    ├─ UPDATE orders ... WHERE id=? AND state=?        (mutation_token)
    ├─ claim payments (refund_id IS NULL) + fail open links
    ├─ stop-code clear + cancel event + deposit reversal (token-guarded)
    ├─ restore prepaid credit rows, then recompute balance (token-guarded)
    └─ insert cancel refund from SUM(payments.amount WHERE refund_id=token)
  PaymentRepo.apply_webhook
    ├─ UPDATE payments ... WHERE id=? AND status!='paid'  (settlement_token)
    ├─ claim refund path (refund_id) + INSERT refund (UNIQUE payment_id)
    └─ mark order paid OR refund if cancelled/rejected/COD/already paid
  PaymentRepo.settle_dues_intent
    ├─ UPDATE dues_intents ... WHERE id=? AND status!='paid'
    ├─ allocate per open order (guarded) + update order + fail old link
    ├─ clear posted dues
    └─ refund remainder derived in SQL (intent - allocated - ledger)
  OrderRepo.transition
    └─ UPDATE orders WHERE state=? + event + postpaid dues (token-guarded)
  SubscriptionService.cancel
    ├─ UPDATE subscriptions WHERE canceled_at IS NULL
    ├─ returns/credit/refund rows first
    └─ zero credit_balance_paise last
  PaymentRepo.switch_to_cod
    └─ CAS to COD only when no paid/partial payment; fail open links
```

```
Cron (scheduler.run_due_subscriptions)
  process_due(limit=60, ORDER BY next_run,id, retry filter)
    ├─ per descriptor: OrderService.create(key='sub:<id>:<date>')
    ├─ prepaid: settle_prepaid_order (idempotent debit)
    ├─ success → advance_due CAS (next_run=expected)
    └─ failure → record_due_failure (attempts++, retry_at 15m→24h)
  purge chunks = 90 bound params
```

New schema (migration 029, additive): `orders.mutation_token`, `payments.settlement_token`, `payments.refund_id`, `dues_intents.settlement_token`, `subscriptions.due_attempts/due_last_error/due_retry_at`, `delivery_code_reissues(order_id, seq, created_at)`, unique open dues intent per user, seven hot-path indexes plus the reissue and unique-open-intent indexes.

Webhook response shape: `POST /v1/webhooks/upi` strips `settlement_token`, `mutation_token`, and `refund_id` from payment/dues payloads; a dues duplicate is returned as top-level `duplicate` (not nested in `dues_intent`); `_refund_queued` is preserved. A cancel response keeps the cancel refund (`payment_id=order_id`); a late-capture refund is a separate row in the admin refunds list.

## Phase 1B - read-path N+1 batching (staging verified, ADR-142/143)

```
VendorService.today_route
  ├─ route + stop rows (schema probes cached after the first call)
  ├─ LedgerRepo.held_for_customers(stop customer_ids)   → 1 SELECT ... IN (chunk 90)
  ├─ PaymentRepo.paid_sums_for_orders(stop order_ids)   → 1 GROUP BY ... IN (chunk 90)
  └─ per-stop overlay reads the two maps (hold_blocked, paid_sum)

PaymentService.get_dues
  ├─ ledger.get(user) + open-orders SELECT (unchanged)
  ├─ PaymentRepo.paid_sums_for_orders(order_ids)        → 1 GROUP BY ... IN (chunk 90)
  ├─ PaymentRepo.dues_posted_for_orders(order_ids)      → 1 DISTINCT ... IN (chunk 90)
  └─ lines / order_due / dues computed from the maps
```

Helpers dedupe and drop empty ids; an empty list issues no query. Chunk = 90 (D1's 100-parameter cap). Single-order `paid_sum_for_order`/`_dues_posted` stay for `get_invoice` and `cod_confirm`. No migration, no `batch()` for reads, no write-path change. Measured on seeded SQLite: route **6 queries / 6 roundtrips** for 40 stops (was 85 statements at the endpoint), dues **4 / 4** for 40 open orders (was 15). Staging deployment and the atomicity smoke are verified (ADR-143); read-path latency is not staging-measured because the Free-plan 10 ms CPU ceiling kills the A/B/C harness.

## Phase 2 - P1 hot paths (implemented locally 2026-10-26, ADR-144)

```
GET /v1/orders/{id}  (OrderService.detail)
  ├─ OrderRepo.find_owned(order_id, user_id)          → owner-scoped row (404 if none)
  ├─ OrderRepo.events(order_id)                       → event list
  ├─ OrderRepo.stop_delivery_state(order_id)          → stop_columns() cached probe
  └─ assigned/dispatched only: ONE join
       stops s JOIN routes r JOIN users u LEFT JOIN vendor_profile p
       + COUNT(*) subquery for stops_ahead            → rider + stops_ahead
  Worst case 4 statements / 4 round trips (was 8). Endpoint adds the 1 auth
  statement: staging 5 warm / 6 cold.

Schema cache (app/db_schema.py)
  stop_columns(conn) / order_columns(conn)
    ├─ first call: SELECT name FROM pragma_table_info('<literal>')
    ├─ success → frozenset cached for the isolate lifetime
    └─ failure → empty set returned, retried on the next call
  Consumers: OrderRepo.stop_delivery_state, VendorService._has_pod_cols /
  _pod_lifecycle / _stop_field_cols / pod_complete.
  SubscriptionService._ensure_billing_mode: probe → ALTER missing 026/028
  columns → re-probe once → `_billing_ready` (0 queries after that).

GET /v1/admin/metrics, /v1/admin/metrics/overview
  ├─ key "metrics" or "overview:<days>" (days 1-90)
  ├─ hit within 60 s → return the cached dict (0 aggregate statements; the
  │   endpoint still runs the 1 auth statement — staging 1/1/2 rows)
  └─ miss → build aggregates, prune expired keys, store
  Response: Cache-Control: private, no-store (no ETag/CDN header).

GET /v1/admin/config, /v1/admin/zones
  └─ cached(..., private=True) → private, no-store

GET /v1/windows?date=
  ├─ past date → clamp to today
  ├─ date > today+30 → 400 VALIDATION
  └─ _next_serviceable_day → public 300 s cache

POST /v1/auth/user/login
  ├─ client_ip(request): CF-Connecting-IP, else socket peer
  ├─ _limit_checks([phone 5/900, ip 100/3600])
  │    ├─ L1 per-isolate check (instant deny)
  │    └─ one D1 batch: multi-row UPSERT + SELECT ... IN   (1 round trip)
  └─ user lookup + PBKDF2 verify (unchanged)
  Anon throttle: same client_ip key; map bounded at 2,048 keys.

Flutter public reads (ApiClient)
  catalog()/windows()
    ├─ fresh hit (≤300 s) → return cached map
    ├─ miss → send(maxAttempts: 1)
    ├─ success → store (prune >20 min)
    └─ 429/5xx/transport + allowStale + entry ≤20 min → return stale
  GET 429 never retries (cacheable or not).
  Auth boundary: clearInflight() + clearReadCache().
  TrackingScreen: after await refreshOrder, if (!mounted) return before
  startTracking.
```

No migration, no money-path change, no `batch()` for authed reads. Order detail keeps its response shape. Admin metrics may be up to 60 s stale; no money decision reads them. Staging verification (2026-10-26): `water-staging` `70e86bc9-4caf-4bdd-ae2a-ffacf6830895`; detail 5 warm / 6 cold, route 5 warm / 7 cold, metrics 5 first / 1 per cache hit; `/windows` far 400 `VALIDATION`; admin reads `private, no-store`; A/B/C still blocked by the Free-plan CPU ceiling. Production release is cumulative: back up `shodasha`, apply Phase 1A migration `029`, deploy Phase 1A/1B/2 code, then smoke — pending a separate explicit owner gate. Evidence: `Feature_docs/performance/2026-10-26-phase2-results.md` §3.2.

## Phase 3 - A/B validation (Phase 3F harness + local evidence; Phase 3P skipped on Free, ADR-148)

```
Phase 3F (Free, current)
  bench_phase0.py -> local uvicorn (127.0.0.1:8787) -> seeded SQLite
  phase3-a / phase3-b: 15% public / 70% authed / 5% session / 5% vendor / 5% admin
  compressed timeline (0.02): warmup -> steady -> burst -> recovery -> rampdown
  write probe -> local disposable DB (127.0.0.1:8788), COD only:
    quote -> create -> cancel/reschedule, probe-owned orders
  guards: loopback/staging only; --allow-writes; --allow-stress; provider paths refused
  results: JSON schema v2 + Markdown, counted vs all phases, expected 4xx separated

Phase 3P (Paid) - SKIPPED 2026-10-26 (ADR-148)
  owner rejected Workers Paid; no A/B/write/cron/soak/cost estimate
  login probe attempt (2026-10-26):
    prep_phase3_logins.py -> 90 synthetic users -> shodasha-staging
    bench_phase0.py --profile login -> 20 requests -> abort at 50% 5xx
    3x200, 7x409 (shared-device bug; fixed to per-credential IDs),
    3x503 exceededCpu at 10 ms, 7x500 ErrnoError, p99 3,381.81 ms
    single fresh-device login -> 200 (route works, CPU does not fit)
  staging restored: 6242eebe, OBS_LOG_SAMPLE_RATE=0.1, crons [], /health 200
  retained: 90 synthetic users (no credentials), pre-run backup outside repo

  The original Paid timeline, retained for a future paid decision only:
  harness -> water-staging -> shodasha-staging
  timeline: 2m warm-up 25% -> 10m steady avg -> 5m burst 2.5x
            -> 10m recovery avg -> 3m ramp-down
  A: 2.78 avg / 6.94 peak rps (50 concurrent)
  B: 5.56 avg / 13.89 peak rps (100 concurrent)

Separate probes (Paid only):
  login: 90 requests / 10 min (100/hr IP ceiling)
  writes: 1.11/s split 0.37 create / 0.37 cancel / 0.37 reschedule,
          COD only, probe-owned pool, no provider path
  cron: 60/tick; 500/1,000 drain; zero missed; next_run only after create
  soak: B average, 30 min

Evidence:
  harness JSON/MD -> p50/p95/p99, 5xx, bytes
  wrangler tail JSON -> db_queries/db_roundtrips/rows (sanitized, raw deleted)
  Cloudflare dashboard -> CPU p50/p95/p99 for the run window
  GO/NO-GO: SLO gate with 20% headroom; 5xx < 0.5%; cron zero missed
```

Phase 3F local results (2026-10-26): `phase3-a` 108 counted / 115 all, 0 errors/5xx, p99 64.5 ms; `phase3-b` 217 / 230, 0 errors/5xx, p99 24.2 ms; write probe 2 quotes / 2 creates / 2 cancels / 1 reschedule, all expected 2xx, p99 41.1 ms. The write probe must run on a fresh DB seeded at the current migrations; the stale migration-028 DB fails cancel with `no such column: mutation_token`. These are local SQLite numbers, not Workers CPU or 1,000-user certification. The staging correctness smoke passed (7 routes, 0 5xx); all Paid probes are **skipped** (ADR-148). Production is never a target.

Phase 3P stop (2026-10-26, ADR-148): the owner rejected Workers Paid. The login probe aborted at 20 requests with 50% 5xx (3×200, 7×409, 3×503 `exceededCpu` at 10 ms, 7×500 `ErrnoError`, p99 3,381.81 ms). The 409s were a shared-device harness bug, fixed to one device per credential; the 503/500s are the Free CPU ceiling. G3 independently measured auth CPU p99 1,269.746 ms vs ≤8 ms. No A/B, write, cron, or soak ran. 1,000-user A/B certification is out of scope on Free. Record: `Feature_docs/performance/results/phase3p-skipped-2026-10-26.md`.

## Free-tier gate execution (2026-10-26, ADR-146/147)

```
Owner approval G0/G6 + "start all" authorization
  |
  +-- G1 production (write boundary crossed after backup)
  |     backup shodasha -> SHA256 + Time Travel bookmark
  |     migration 029 (additive, 19 statements, 28 records)
  |     deploy Phase 1A/1B/2 -> f3778132
  |
  +-- G2 read-only smoke (production)
  |     20 x GET /health over ~10.5 min -> 18x200, 1x503/1102, 1x500
  |     GET /v1/catalog 200; GET /v1/windows 200
  |     -> FAIL -> rollback to 511879dc (code only, no D1 restore)
  |     -> /health + catalog + windows re-verified 200
  |
  +-- G3 auth probe (staging, cron off)
  |     1 registration + 5 logins -> 6x200, no 1102
  |     CPU p99 1,269.746 ms vs <=8 ms -> FAIL
  |     synthetic user + credentials deleted
  |
  +-- G4 cron probe (staging, temporary 1-min cron)
  |     0-due tick: backlog 0, processed 0, db_roundtrips=19, 5,896 ms
  |     3-due tick: backlog 3, processed 3, created 3, failed 0,
  |                 db_roundtrips=46 (gate <=45), 11,497 ms
  |     next tick: 0 due; orders 10,006 -> 10,009; zero missed; no 1102
  |     -> FAIL (46 > 45)
  |     temporary cron removed; staging 47dd50cc, 0 schedules, /health 200
  |
  +-- G5 not started (no pilot possible; owner email unnamed)
  |
  +-- G7 rollback exercised -> PASS

Decision: NO-GO on Free
  read-only canary: blocked by G2
  transactional pilot: blocked by G3 + G4
  next: Free-only workstream; Phase 3P skipped (ADR-148); C remains stress-only
```

Measured limits: Free CPU is 10 ms/request and per cron; the login path needs ~1.27 s p99. The cron pilot threshold is 45 `db_roundtrips`; the 3-due tick needs 46. `db_queries` (49) is a statement diagnostic, not the cap metric. GraphQL CPU values are microseconds; `wrangler tail` `cpuTime` is milliseconds.

## 035 — Merge to main, three side-by-side APKs (2026-10-26, ADR-149)

`main` now carries the 035 branch. The CI matrix verifies user + vendor + donor on every
branch/PR. A push to `main` runs `release.yml`, which builds three release APKs under one
tag — user (all ABIs), vendor (all ABIs), donor (arm + arm64 with a 40,000,000-byte gate) —
and publishes `shodasha-user`, `shodasha-vendor`, `shodasha-donor`, and `SHA256SUMS.txt`.
The donor calls `POST /v1/orders/{id}/switch-to-cod` (ADR-138). The backend is now live
at `c93ec134` (ADR-152), so the UPI-failure→COD route exists; `GET` on it returns 405,
as expected for a POST-only route. Merging locally does not trigger the release workflow;
only a push to `main` does.

## v1.0.65 — three-APK release published (2026-10-26, ADR-150)

`main` was pushed `a836fe8..9ba3a75`, which triggered `release.yml` run **40321611850**.
The pipeline computed the next tag once, built all three apps, and published one release:

```
push main (9ba3a75)
  |
  +-- compute next tag (once) -> v1.0.65
  |
  +-- build user   (prod defines, all ABIs) -> shodasha-user-v1.0.65.apk   58,552,926 B
  +-- build vendor (prod defines, all ABIs) -> shodasha-vendor-v1.0.65.apk 53,915,149 B
  +-- build donor  (prod defines, arm+arm64, <=40,000,000 B)
  |                                         -> shodasha-donor-v1.0.65.apk  38,454,185 B
  |
  +-- stage SHA256SUMS.txt (279 B)
  |
  +-- publish GitHub Release v1.0.65 (non-draft, non-prerelease)
        assets: user + vendor + donor + SHA256SUMS.txt
```

Verified after download: all three hashes match `SHA256SUMS.txt`; aapt2 reports
`com.shodasha.shodasha_app`, `com.shodasha.vendor_app`, `com.shodasha.shodasha_donor`,
versionCode **73**, versionName **1.0.65**; the production Worker URL is present and
`localhost:8787` is absent in every `libapp.so`; the donor engine is arm/arm64 only.
All three are debug-signed with the CI runner's ephemeral certs (user `843dc592…`,
vendor `5655e917…`, donor `a42dbfb9…`), so they are not production-signed.

The release workflow itself does not deploy the backend. An out-of-band deploy went live
at 2026-10-26T12:19:48Z as `4fd380e2`; the agent then deployed `c93ec134` on 2026-10-27
(ADR-152). The donor `switch-to-cod` route is live. The release-notes/docs commit uses
`[skip ci]`, because any `main` push without it would mint v1.0.66 and publish a second
release.

**Wiring verification (2026-10-27, ADR-151):** the donor APK embeds
`https://water.adityathakur452007.workers.dev/v1` (production URL present,
`localhost:8787` absent); live `/health`, `/v1/catalog`, and `/v1/windows` return 200.
The Worker is app-agnostic — no root route, no redirect, no per-app env var — so there
is nothing server-side to "switch" from the old app to the donor. The live Worker is
`c93ec134` (ADR-152); the donor already points at it.

## Backend deploy — c93ec134 (2026-10-27, ADR-152)

The production Worker was deployed from `main` (`d586bd5`; backend tree identical to
`9ba3a75`) after a D1 export backup (97,960 bytes, SHA256 `C9E281D1…D06A2`).

```
main (d586bd5)
  |
  +-- uv run pywrangler deploy
  |     tag: donor-backend-20261027
  |     message: donor backend parity: merged 035 code (ADR-152)
  |
  +-- version c93ec134-18ef-41f3-a8cb-0183eb283398 (100%)
  |     handlers: fetch + scheduled
  |     cron: */15 * * * *
  |     D1: shodasha
  |     secrets: AGENCY_UPI_VPA, UPI_KEY_ID, UPI_KEY_SECRET, UPI_WEBHOOK_SECRET
  |
  +-- live checks after warm-up
        GET /health                       -> 200 {"status":"ok"}
        GET /v1/catalog                   -> 200, public max-age=300 + ETag
        GET /v1/windows?date=2027-12-31   -> 400 VALIDATION (30-day horizon)
        GET /v1/orders/{id}/switch-to-cod -> 405 (POST-only route exists)
```

No migration was applied; migration 029 was already live. The first post-deploy requests
hit transient Free-tier 503/500 (cold start), then all checks passed. Production is no
longer on `511879dc`; the earlier out-of-band version was `4fd380e2`.

## Demo cleanup + one admin code (2026-10-31, ADR-154)

### D1 topology (both kept)

```
Cloudflare account
  +-- D1 shodasha (da762aad-1d5c-46eb-992e-acc79505cc95)
  |     bound to Worker water (production)
  |     696,320 B after cleanup; 8 users / 4 orders / 0 stops / 0 routes
  |
  +-- D1 shodasha-staging (05772775-a957-4852-8ec3-6b14082d4a62)
        bound to Worker water-staging (performance/test bench)
        ~14.5 MB seeded dataset; not used by any live app
```

Neither database is a dummy: `shodasha` is production, `shodasha-staging` is the
Phase 0/3 test bench. No database was deleted.

### Demo data removal

```
workers/api/scripts/cleanup_demo_20261031.sql
  +-- allowlist: demo-user-1, demo-vendor-1, demo-order-1,
  |              demo-route-1, demo-stop-1 and their phone-keyed rows
  +-- delete owned rows in FK-safe order (42 queries, 74 rows written)
  +-- verify demo users/orders/stops/routes = 0
```

Production result: demo users / orders / stops / routes **0**; the real admin,
six real customers and the real Bhopal vendor remain. Audit log retained.

### Admin access code

```
old live row c1743f07… -> revoked_at set (kept for audit)
old revoked row 921bae… -> untouched
new row                -> expected_role=admin
                          user_id=1a276f3033644bc496e31f115c5950f2
                          code=452007 (owner-approved)
                          masked_hint=..07
                          expires_at=2027-04-29 (180 days)
```

Verification: `POST /v1/auth/admin/login` with phone `+917828442476` and code
`452007` returns 200 / `role=admin`; exactly one live admin code remains.

### App flows after removal

```
Donor (apps/user_app_donor)
  LoginScreen -> AuthController.login(rawPhone, password)
              -> AuthApi.login -> POST /v1/auth/user/login
  Register    -> AuthController.register -> POST /v1/auth/user/register
  (no demo CTA, no UserDemoSheet, no AuthApi.demoLogin)

Vendor (apps/vendor_app)
  VendorCodeScreen -> AuthController.codeLogin(phone, code)
                   -> AuthApi.vendorCodeLogin -> POST /v1/auth/vendor/login
  (no demo CTA, no DemoSheet, no AuthApi.demoLogin)
```

The backend `POST /v1/auth/demo` route was **not** changed and remains
fail-closed (`demo_login_enabled=0`, no `demo_codes`). Files deleted:
`apps/user_app_donor/lib/features/auth/demo_sheet.dart`,
`apps/vendor_app/lib/features/auth/demo_sheet.dart`. The vendor test file was
renamed `demo_login_test.dart` → `vendor_code_login_test.dart`; it now covers
only the real access-code path.

### Verification

```
flutter analyze                 donor clean / vendor clean
flutter test                    donor 75 / vendor 68
flutter build apk --release     donor 38,437,749 B  SHA256 AA47D124…CBF3
  + production defines          vendor 53,899,221 B SHA256 40392F0F…F0F0
binary scan                     demo strings + seeded phones absent
                                prod Worker URL present
GET /health                     200 {"status":"ok"}
GET /v1/catalog                 200
```

Nothing was pushed; no GitHub release was created; both APKs are debug-signed
and live only under each app's `build/app/outputs/flutter-apk/`.

## Audited Flows (2026-10-31, ADR-156)

The UI/UX Unslop Audit identified key friction points in core operational flows. The following flow comparisons map the current state versus the proposed consolidated flows:

### 1. Vendor Doorstep Handover Flow
```mermaid
graph TD
  subgraph Current_Dual_Sheet_Friction
    A[StopDetailScreen] -->|Tap Triple| B[TripleSheet: Empties + Cash]
    B -->|Submit/Close| A
    A -->|Tap PoD| C[PoDSheet: OTP Entry]
    C -->|Submit| D[Delivery Marked Complete]
  end
  subgraph Proposed_Unified_Handover
    S[StopDetailScreen] -->|1-Tap Handover| U[UnifiedHandoverSheet]
    U -->|Step 1: Empties & Cash| U2[Step 2: OTP Verification]
    U2 -->|Single Submit| OK[Atomically Completed & Synced]
  end
```


### Slice 2 — Vendor AppButton Token Flow
```
handover_sheet.dart
  -> AppButton (kind: primary | secondary)
       -> apps/vendor_app/lib/shared/ui/app_button.dart
            -> ShodashaTheme.ink       (primary fill)
            -> ShodashaTheme.success   (money fill)
            -> ShodashaTheme.danger    (danger fill)
            -> AppSpacing.sm           (icon gap)
            -> AppMotion (not yet wired — available for future sheets)

Donor: ElevatedButton unstyled -> theme.dart elevatedButtonTheme
  backgroundColor: ShodashaTheme.tealDeep  # brand primary (was: greenDark = WRONG)

AppButton.money() -> ShodashaTheme.greenDark  # money CTAs ONLY (unchanged)
```

### 2. Donor Booking & Reorder Flow
```mermaid
graph TD
  subgraph Current_3_Sheet_Labyrinth
    H[HomeScreen] -->|Tap Product| P[ProductDetailSheet]
    P -->|Tap Buy| B[BookingSheet: Stepper & Slot]
    B -->|Tap Continue| Q[QuoteConfirmSheet: Mode & Pay]
    Q -->|Confirm| T[TrackingScreen]
  end
  subgraph Proposed_Optimized_Booking
    H2[HomeScreen] -->|1-Tap Reorder Card| QC[Quick Confirm Sheet]
    QC -->|Confirm| T2[TrackingScreen]
    H2 -->|Tap Product| SB[Consolidated Checkout Sheet: Qty + Slot + Pay]
    SB -->|Confirm| T2
  end
```

### Slice 4 Implementation — Vendor Shell & Duty Architecture (2026-10-31, ADR-160)
- `VendorShell` (`apps/vendor_app/lib/features/shell/vendor_shell.dart`) retired the Android side drawer (DEF-05); bottom tab 4 ('More') switches the shell's body directly to `MoreHubScreen` (`more_hub_screen.dart`).
- `MoreHubScreen` consolidates operational tools (Customers, Stock, Sync Log with pending queue badge, Duty Settings) and account tools (Profile, WhatsApp SOS, Logout with confirm dialog).
- Duty gate overhaul (DEF-07): Replaced blocking full-screen duty lockout with a persistent soft sticky banner `_OffDutyBanner` at the top of the app with an instant 'Go On Duty' CTA.
- When off-duty, Route tab displays `_OffDutyRouteLock` with route stops disabled, while Earnings, Support, and More tabs remain 100% interactive.

### Slice 3 Implementation — Quick Reorder & Search Retirement (2026-10-31, ADR-159)
- `DonorHomeTab` (`customer_home_screen.dart`) now renders `_QuickReorderCard` above `ModeSelectionCards` whenever `OrdersController.reorderCandidate` is non-null.
- 1-tap reorder flow: Tapping 'Reorder' invokes `onOrderProduct(refill: o.refillQty, container: o.containerQty)`, which opens the existing `BookingSheet` pre-configured with the customer's prior SKU mix.
- Retired `_SearchSheet` modal cul-de-sac and search bar UI from `DonorTopBar` (`top_bar.dart`) (DEF-13); 2 catalog SKUs remain immediately accessible via `FeaturedProductsShowcase` on the home scroll.

### Slice 1 Implementation (2026-10-31, ADR-157)
- `StopDetailScreen` now routes the delivery completion flow exclusively through `HandoverSheet` (`apps/vendor_app/lib/features/stops/handover_sheet.dart`).
- `HandoverSheet` executes a sequential 2-step modal:
  1. Step 1 collects jar counts, damaged bottle condition, missing caps, and cash/UPI tendered amounts.
  2. Step 2 validates delivery OTP, verifies seal integrity, captures GPS coordinates, and sequentially commits the triple mutation and completes PoD.
  3. If offline, mutations queue into `SyncController` (`QueuedTriple` outbox) for replay.
- `EarningsScreen` displays server-authoritative payouts only, eliminating client-side estimation.

## Update Protocol (MANDATORY)

Update this file when any of the following change:

- [ ] New, renamed, or removed function / component / hook / route
- [ ] Call chain between functions changed
- [ ] New user flow or a change to an existing flow
- [ ] New or removed API endpoint
- [ ] New dependency in a call chain (library, service)
- [ ] State management approach changed

When you update, keep the diagrams in sync with the code — a stale diagram is worse than no diagram.


### Rider App & Dispatch Flow (ADR-187)

```mermaid
sequenceDiagram
    autonumber
    actor R as Rider (apps/rider_app)
    actor C as Customer (Donor)
    participant API as workers/api
    participant DB as Cloudflare D1 (SQLite)

    Note over R,API: Authentication (Minimal Name + Phone)
    R->>API: POST /v1/auth/rider/login {phone, name}
    API->>DB: Lookup/Upsert rider user & assign active session
    API-->>R: 200 OK {token, rider: {id, name, phone, vendor_id}}

    Note over R,API: Today's Delivery Manifest
    R->>API: GET /v1/rider/routes/today
    API->>DB: Query stops WHERE rider_id = ? AND date = today
    API-->>R: 200 OK {stops: [{stop_id, customer_name, phone, address, has_lift, canes_count, is_cod, cod_amount}]}

    Note over R,C: Doorstep Handover & Verification
    R->>C: Arrives at address (Reads lift badge, dials phone if needed)
    C-->>R: Shows 6-digit delivery OTP from donor app
    R->>API: POST /v1/rider/stops/{stop_id}/complete {code, empties_collected}
    API->>API: VendorService.pod_complete (Timing-safe HMAC OTP check, max 3 attempts)
    API->>DB: Update stop/order status -> 'delivered', record cash collected, log jar returns
    API-->>R: 200 OK {status: "delivered", collected_cash: ...}
    R->>R: Update shift progress bar & mark stop card completed
```

#### Rider API Functions & Endpoints
- `POST /v1/auth/rider/login`: `AuthService.rider_login(db, phone, name)` -> Issues bearer token.
- `GET /v1/rider/me`: `RiderService.get_profile(rider_id)` -> Rider info.
- `GET /v1/rider/routes/today`: `RiderService.routes_today(rider_id)` -> Today's delivery stops with addresses, lift info, quantity, COD status.
- `POST /v1/rider/stops/{stop_id}/complete`: `RiderService.complete_stop(rider_id, stop_id, payload)` -> Validates OTP, updates order to delivered, records empty cans collected.
- `POST /v1/rider/stops/{stop_id}/fail`: `RiderService.fail_stop(rider_id, stop_id, reason_code, note)` -> Records delivery failure reason.
- `POST /v1/vendor/riders`: `VendorService.create_rider(...)` -> Adds new delivery rider to vendor's fleet.
- `GET /v1/vendor/riders`: `VendorService.list_riders(...)` -> Lists active riders for vendor.
- `POST /v1/vendor/stops/{stop_id}/assign-rider`: `VendorService.assign_rider(...)` -> Assigns a specific delivery stop to a rider.


### Delivery OTP Verification & Doorstep Handover (ADR-188)

```mermaid
sequenceDiagram
    autonumber
    actor C as Customer (user_app_donor)
    actor R as Rider (rider_app)
    participant API as workers/api
    participant DB as Cloudflare D1 (SQLite)

    Note over C,API: Order Dispatched & OTP Generation
    API->>DB: Stop created with 6-digit pod_otp & pod_otp_expires_at
    C->>API: GET /v1/orders/me
    API-->>C: Returns order with delivery_otp, delivery_otp_state: "active"
    C->>C: Displays OTP on Home Screen banner, Orders card, & Tracking screen

    Note over R,C: Doorstep Delivery Handover
    R->>API: GET /v1/rider/routes/today
    API-->>R: Stops with Customer Name, Phone, Address, Lift, Quantity (20L)
    R->>R: Opens PodSheet (views Name, Phone, Address, Lift, Bottle Count)
    C-->>R: Shares 6-digit OTP at doorstep
    R->>API: POST /v1/rider/stops/{stop_id}/complete {delivery_otp, empties_count, cash}
    API->>API: Check rate limit & IDOR rider assignment
    API->>API: Timing-safe HMAC OTP match, max 3 attempts
    API->>DB: Atomically set stops.rider_id, order state -> 'delivered', write_audit
    API-->>R: 200 OK {status: "delivered"}
    R->>R: Card marked Delivered & empties tracked
```

---

## Security gates (2026-11-20, ADR-210/211)

### Vendor rider onboarding — `POST /v1/vendor/riders`
`vendor.py:create_vendor_rider` → `VendorService.create_rider(vendor_id, name, phone)`
→ look up `users` by normalized phone:
- none → insert `role='rider'`, `assigned_vendor_id=<caller>`
- existing **rider of the caller** → rename + `suspended=0`
- existing anything else (customer, admin, another vendor's rider) → `409 STATE_CONFLICT`, zero writes
- after the write: `_issue_rider_code` → revoke the rider's live codes → mint a 6-digit code → `access_codes(code_hash=sha256, expected_role='rider', expires_at=+90d, created_by=<vendor>)` → returned **once** as `access_code` + `access_code_expires_at`

### Rider code rotation — `POST /v1/vendor/riders/{rider_id}/code`
`vendor.py:reissue_vendor_rider_code` → `VendorService.reissue_rider_code(vendor_id, rider_id)`
- guard: rider must be `role='rider'` **and** `assigned_vendor_id=<caller>` → else `404 Rider not found.` (no oracle); rider token → `403`
- same `_issue_rider_code` as onboarding: old code dies immediately, new one is valid; open sessions are untouched
- vendor app: key icon on each rider row → code dialog (same one shown after onboarding)

### Cookie session writes — `app/api/auth_deps.py`
`get_current_user` → `_reject_cross_site_cookie_write(request)`
- `Authorization` header present → skip gate (Bearer is not CSRF-able)
- token sourced from `sh_session` cookie + unsafe method (`POST/PATCH/DELETE`) → require `Origin` (or `Referer`) host == request `Host`, else `403 "Cross-origin request rejected."`
- `GET/HEAD/OPTIONS` unaffected

### Rider login — `POST /v1/auth/rider/login` (ADR-211)
`auth.py:rider_login` → `AuthService.rider_login(phone, name, code, device_id)`
- limit: 5/phone/15 min **and** 10/device/hr
- phone → `users WHERE role='rider'` → `AccessCodeRepo.find_valid(user_id)` → sha256(`code`) compared with `hmac.compare_digest` against rows whose `expected_role='rider'`
- user read through `UserRepo.find_by_phone` (normalized phone), not a raw SQL `OR` match; non-rider or suspended → treated as no match
- match → `touch_last_used` → issue session; `name` still only fills a blank name, never an identity claim
- no row, wrong/missing/expired/revoked code, code minted for another role, or `suspended=1` → one generic `401 Invalid credentials.` (no account oracle)
- missing `code` field → `400` from the `RiderLoginIn` schema
- clients: `apps/rider_app` login has the "Sign-in Code" field; `apps/vendor_app` shows the code once in a dialog after rider registration
- acceptance tests: `harness2.py` RIDER-01/02/03 (all PASS) + `tests/test_rider_login_code.py` (8)

### Full workflow check — `security-audit/pentest/e2e_http.py`
Real `uvicorn` server over TCP, 23 assertions: register → address → quote → COD order → admin assign → vendor triple → customer code → vendor PoD → delivered/paid → admin view → rider onboarding (returns code) → rider login with code → rider route → rider completion → delivered → cancel refused → ledger `dues=0`.

### Daily Jar Allowance & Extra-Jar Request Flow (ADR-250)
- `DonorHomeTab._loadAllowance()` → `GET /v1/orders/daily-allowance?address_id=...` → `JarLimitRepo.get_daily_allowance` (counts active subscription qty + today's non-cancelled/rejected orders against `users.daily_jar_limit`, default `10`).
- `OrderService.create()` enforces `used_today + n_total <= daily_limit` for customer-initiated orders (`not idempotency_key.startswith("sub:")`), raising `OverLimitError` (`DAILY_JAR_LIMIT_REACHED`) when exceeded.
- When `remaining <= 0`, `DonorHomeTab._handleOrderTap()` opens `_ExtraJarRequestSheet` (`Call vendor` → `SupportScreen`, or `Send request` → `POST /v1/orders/extra-requests` → `JarLimitRepo.create_extra_request`).
- `vendor_app` `RouteController.load()` → `GET /v1/vendor/extra-requests` → Approve/Decline via `POST /v1/vendor/extra-requests/{id}/decide`; Vendor/Admin can also update `users.daily_jar_limit` (`1..100`) via `PATCH /v1/vendor/customers/{id}/daily-limit` or `PATCH /v1/admin/users/{id}/daily-limit`.

### Admin RBAC, Broadcasts, CSV Reports & Live Content CMS Flow (ADR-360)
- **Session & Route RBAC:** `find_session_user_by_access_hash` + `AuthService.me` load `users.admin_role` & `users.admin_permissions_json` (`resolve_admin_permissions` in `workers/api/src/app/core/admin_rbac.py`). Every `/v1/admin/*` and `/v1/admin/refunds/*` handler enforces `AdminPerm(perm)` / `require_admin_perm(perm)`. In `apps/admin_app`, `adminMeStatusServer` carries `permissions[]` into `AppSidebar` → `filterSidebarItems(sidebarItems, user.permissions)`.
- **Team Management (`/dashboard/team`):** `GET /admin/team`, `POST /admin/team`, `PATCH /admin/team/{member_id}` (self-lockout + last active `team.manage` guard, revokes target sessions on change, writes `audit_log`).
- **Broadcast Notifications (`/dashboard/notifications`):** `POST /admin/notifications/broadcast` fans out active non-suspended `user`/`vendor`/`rider` rows into `notifications` (`entity_type='announcement'`) + records campaign in `admin_announcements` (`GET /admin/notifications/broadcasts`), read by clients via `GET /v1/notifications`.
- **Self-Serve CSV Reports (`/dashboard/reports`):** `GET /admin/reports/{orders,payments,revenue_commission,custody_dues,vendor_settlement}/export?from=&to=` via `adminDownloadCsvServer` with `_csv_safe` formula-injection neutralization.
- **No-App-Update CMS (`/dashboard/content` -> `user_app_donor`):** `PATCH /admin/content` writes allowlisted CMS keys into `config`, invalidates `catalog` memo & pricing epochs (`workers/api/src/app/core/cms.py`), surfaces on `GET /v1/catalog` & `GET /v1/app-config?app=user`, parsed by `CatalogRates.fromCatalog` and rendered in `DonorHomeTab` (`_CmsAnnouncementBanner`) + `FeaturedProductsShowcase` (`offerBadge`, `containerTitle`, `containerSubtitle`).
