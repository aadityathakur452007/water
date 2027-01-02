# Feature Spec — Delivery Timeline UI, Live Map Trail, Direct Rider Cancel, WhatsApp Receipt, Customer OTP Toggle & Universal Android Compatibility

Branch: `069-delivery-ux-maps-whatsapp-compat`
Status: `spec` / `clarify` complete — **Awaiting explicit user approval before code**

---

## 1. User Goals & Locked Decisions

1. **Post-delivery WhatsApp confirmation (`wa.me`):** After Rider or Vendor completes a delivery, provide a 1-tap (and optional auto-launch) pre-filled `https://wa.me/91<customer_phone>?text=...` action from the Rider/Vendor's own WhatsApp app stating today's delivery succeeded, jar count/cash/dues summary, and **including the Rider/Vendor's name & phone number**.
2. **Customer OTP preference (Profile, Subscriptions & Per-Order):** Customers can toggle whether they want to give a delivery OTP (`require_delivery_otp`) from their **Profile**, **Subscriptions page**, and **per order at Checkout** (`BookingSheet` / `PlanBuilderSheet`). When disabled, delivery completes with 1 tap (`No OTP`), verified server-side.
3. **Vendor delivered timestamp:** Vendor app displays the exact IST time the rider/vendor delivered each can (from `stops.synced_at`, e.g., `Delivered at 11:05 AM by Ravi`).
4. **Fix exact address location, maps config & live map trail:**
   - Solve `"Address exact location is not available"` / `"Pin not set"` across Customer, Rider, and Vendor.
   - Fix live maps config & add a **real live GPS breadcrumb trail** (polyline of rider's path today + planned OSRM route + animated marker) across Rider, Vendor, and Customer maps.
5. **Reference Route Timeline UI + User Order History (Rider & Vendor):** Replace the stop list on Rider `DeliveryScreen` and Vendor `RouteScreen` with the vertical route-timeline UI modeled on the user-provided reference image (vehicle/progress rail, dashed upcoming line, time/ETA/jars, house/status icons, success checkmarks). Clicking any stop (pending or completed/success) opens a **Customer History & Actions** sheet (past orders, timestamps, jar custody `held`, dues/payments, Call, WhatsApp, Navigate, Set Pin).
6. **Direct Rider Cancellation (No Vendor OTP):** Remove the vendor 4-digit `cancel_otp` gate. Riders select a mandatory cancellation reason and cancel directly; Backend settles order/holds/payments cleanly and notifies Vendor + Customer immediately.
7. **Universal Android Mobile Compatibility:** Build split APKs (`--split-per-abi`: `arm64-v8a` + `armeabi-v7a`) in `.github/workflows/release.yml`, harden `minSdk` / 16KB page-size alignment / GPU fallback / `<queries>` for WhatsApp & WhatsApp Business, and provide OEM battery/Autostart guidance for Xiaomi, Oppo, Vivo, Samsung, and Realme.

---

## 2. Deep Loophole Audit (Verified Against Current Codebase)

### Loophole 1 — Missing `lat` / `lng` on Rider & Vendor Stops (`"Address exact location is not available"`)
- **Finding:** `RiderService.routes_today` (`workers/api/src/app/services/rider_service.py`) queries `a.formatted, a.landmark, a.lift_flag` and **never selects `a.lat`, `a.lng`, or `o.address_snapshot_json`**, nor emits `lat`/`lng` in `stops[]`. `VendorRoutesMixin.today_route` (`workers/api/src/app/services/vendor/routes.py`) similarly omits `a.lat, a.lng`. Result: `stopLatLng(stop)` returns `null` for 100% of stops on Rider `RouteMapScreen` and Vendor `VendorFleetMapScreen`.
- **Fix:** Return `lat`, `lng`, and `pin_source` (`exact` | `approx` | `missing`) on every stop in both `routes_today` and `today_route` (preferring non-zero `address_snapshot_json` coords, falling back to `addresses.lat/lng`).

### Loophole 2 — SQLite `COALESCE(0.0, a.lat)` Null-Island Trap in `route_plan`
- **Finding:** `TrackingService.route_plan` (`workers/api/src/app/services/tracking_service.py`) uses `COALESCE(CAST(json_extract(o.address_snapshot_json, '$.lat') AS REAL), a.lat)`. In SQLite, `0.0` is **not** `NULL`, so if an order snapshot recorded `0.0`, updating the customer's address pin later is ignored.
- **Fix:** Wrap with `NULLIF(..., 0.0)` and `abs(...) > 0.0001`.

### Loophole 3 — Customer & Vendor Address Forms Save Without Coordinates (`(0,0)` Rejection)
- **Finding:** `AddressFormSheet` (`apps/user_app_donor/lib/features/addresses/address_form_sheet.dart`) defaults `_lat = 0, _lng = 0`. Saving without manually tapping `"Pin location on map"` triggers backend `400 GPS fix required — (0,0) is not a valid location`. Vendor `_AddCustomerSheet` (`apps/vendor_app/lib/features/customers/add_customer_sheet.dart`) has no map/geocode flow at all.
- **Fix:**
  1. Auto-request current GPS fix gently when opening New Address (non-blocking).
  2. Add **OpenStreetMap Nominatim search** (`searchAddress`) inside `PinPickerSheet` (shared between Customer & Vendor) so users can search their street/colony/pincode even if GPS is off or ordering for another house.
  3. On Save, if pin is still `(0, 0)`, auto-geocode `street + pincode + India` via Nominatim (with explicit confirmation prompt if found), or prompt user to drop pin on map.
  4. Allow **Rider & Vendor** to tap `"Update exact pin"` on any stop missing coordinates (`POST /v1/rider/stops/{id}/pin` / `POST /v1/vendor/customers/{id}/pin`) using Rider's current doorstep GPS or map tap.

### Loophole 4 — Maps Config, WebSocket Fallback & Missing Live Trail
- **Finding A (Gateway WS + Secret Circuit-Trip):** `entry_gateway.py` does not handle WebSocket upgrades cleanly on its own, and when `WS_TICKET_SECRET` is missing/misconfigured or `issueTrackingWsTicket()` fails, `rider_app` / `vendor_app` fall back to `baseUrl` (`water-gateway`), while `503` responses from `water-track` trip `WATER_TRACK` circuit breakers. Also `RouteMapScreen` lacks `BuiltInMapCachingProvider` and fallback tile URLs if Carto CDN is blocked by an Indian ISP.
- **Finding B (No Live Breadcrumb Trail):** `TrackingShardDO` (`tracking_shard.py`) only stores the single latest `(lat, lng)` per `rider_id` (`PRIMARY KEY`). Neither backend nor Flutter apps record or render the **live trail** (ordered GPS points traveled by the rider today).
- **Fix:**
  1. Store bounded recent trail points (`trail_json`, max 150 sampled points >25m apart per rider/shift) in `TrackingShardDO` SQLite + expose `trail: [[lat, lng], ...]` in vendor/admin live snapshots, rider tracking state, and owner-scoped customer tracking (for active `dispatched` order window only).
  2. Render the live breadcrumb `PolylineLayer` (soft glowing blue/orange trail behind the moving rider) on **Rider `RouteMapScreen`**, **Vendor `VendorFleetMapScreen`**, and **Customer `_LiveRiderMapCard`**.
  3. Ensure `RouteMapScreen` works even before initial GPS fix (fits camera to stop pins immediately, loads `route_plan` once first fix arrives, uses `BuiltInMapCachingProvider` + Carto-to-OSM tile fallback on repeated tile error).
  4. Verify `TRACK_WS_ORIGIN`, `WS_TICKET_SECRET`, and `GET /v1/app-config` / tracking map config return healthy raster tile URLs with OSM fallback.

### Loophole 5 — Rider Direct Cancel Bypasses Financial & Inventory Settlement
- **Finding:** `RiderService.cancel_stop` (`rider_service.py`) requires `cancel_otp` from vendor, wraps `OrderRepo.transition(..., "cancelled")` in `try/except: pass` (skipping `cancel_settle` for prepaid/UPI/ledger holds), and leaves `stops.status = 'failed'` without notifying vendor or customer.
- **Fix:**
  1. Remove `cancel_otp` requirement completely. Keep mandatory `reason` from allowlist + optional `note`, requiring `duty_status == 'on_duty'`.
  2. Use proper order settlement (`OrderRepo.cancel_settle` / clean state transition + restore prepaid/dues/sub state), mark stop `status = 'cancelled'` (matching `today_route` & `VendorRoutesMixin`), write `audit_log`, emit durable notifications + `emit_sync_signal` to both **Vendor** and **Customer**, and return clean JSON `{stop_id, status: "cancelled", reason}`.
  3. Update Rider `PodSheet` (`_buildCancelView`) to remove the `cancel_otp` field and show direct cancellation with reason chips/dropdown.

### Loophole 6 — OTP Toggle Security & Subscription Sync
- **Finding:** Currently OTP is skipped only for `is_offline_customer` (`password_hash IS NULL`). App customers have no way to opt out of delivery OTP.
- **Fix:**
  1. Expand-only migration `062_delivery_otp_pref_and_history.sql`: add `users.require_delivery_otp INTEGER NOT NULL DEFAULT 1` and `orders.require_otp INTEGER` (nullable; defaults from user preference at order/sub generation).
  2. Customer API: `PATCH /v1/auth/me` (or `PATCH /v1/account/preferences`) accepts `require_delivery_otp: bool`; `OrderIn` / `QuoteIn` / `Subscription` checkout accepts optional `require_otp: bool`.
  3. Server computes `otp_required` authoritatively on every stop (`routes_today`, `today_route`) and enforces it in `RiderService.complete_stop`, `RiderService.sync_batch`, and `VendorRoutesMixin.pod_complete`. Riders/Vendors cannot forge `otp_required = false`.
  4. Customer UI: Add `"Delivery OTP required"` switch in **Subscriptions screen**, **Profile screen**, and **Checkout (`BookingSheet` / `PlanBuilderSheet`)**.

### Loophole 7 — WhatsApp Receipt Phone Availability & Android 11+ Package Visibility
- **Finding:** Rider login/profile payload must guarantee `phone` & `name` are cached locally (`ApiClient.riderUser`) and Vendor `ProfileController` must expose vendor `phone` & `name` so the WhatsApp receipt includes `"Delivered by <Name> (<Phone>)"`. Android 11+ `canLaunchUrl` can return `false` for `wa.me` on some OEM ROMs unless `<package android:name="com.whatsapp"/>` and `<package android:name="com.whatsapp.w4b"/>` are declared in `<queries>`.
- **Fix:** Add WhatsApp `<queries>` entries in `rider_app` and `vendor_app` `AndroidManifest.xml`, launch `https://wa.me/91<10_digit_phone>?text=<encoded>` via `launchUrl(..., mode: LaunchMode.externalApplication)` in `try/catch` with clipboard fallback, and trigger a **Send WhatsApp Confirmation** prompt right on delivery success (plus quick WhatsApp button in Stop/History sheet).

### Loophole 8 — Vendor Delivery Timestamp & Clickable Customer Order History
- **Finding:** `VendorRoutesMixin.today_route` selects `s.synced_at` (and `RiderService.routes_today` omits `s.synced_at`), but neither `vendor_app` `RouteStop` nor `rider_app` parses or displays it. Neither app has a customer order history endpoint.
- **Fix:**
  1. Include `synced_at` (UTC ISO) in `RiderService.routes_today` and parse `syncedAt` in `vendor_app` `RouteStop` -> render formatted IST time (`11:05 AM`) on completed stops and timeline rows.
  2. Add vendor-scoped endpoints `GET /v1/vendor/customers/{customer_id}/history` and `GET /v1/rider/customers/{customer_id}/history` returning customer profile, address + pin status, jar custody (`held`), dues, recent orders (with delivered timestamps, qty, payment status), and ledger events.
  3. Build shared-pattern **Customer History & Stop Actions** bottom sheet/screen opened by tapping any stop on the new Vertical Route Timeline.

### Loophole 9 — Mobile Compatibility (`armeabi-v7a` Missing + OEM Battery / Impeller)
- **Finding:** `.github/workflows/release.yml` passes `--target-platform android-arm64`, making the release APK **uninstallable on all 32-bit `armeabi-v7a` Android phones**! `minSdk` uses `flutter.minSdkVersion` (fine at 23/24, we should verify and pin explicitly >= 23 for `flutter_map` + `geolocator` + `flutter_secure_storage`), and OEMs (Xiaomi/Oppo/Vivo/Samsung/Realme) kill background tracking if Autostart/Unrestricted Battery isn't guided.
- **Fix:**
  1. Update `release.yml` to build `--split-per-abi` (`arm64-v8a` + `armeabi-v7a`) and attach both APKs per app to the GitHub Release (keeping each <25 MB).
  2. Explicitly configure `minSdk = maxOf(flutter.minSdkVersion, 23)` and verify `ndkVersion` / AGP 16KB page-size compatibility across all 3 `build.gradle.kts`.
  3. Add an OEM-friendly **Battery & Background Setup** helper in `rider_app` Shift/Permission sheet (using existing `flutter_foreground_task` battery exemption + Android App Info / OEM instructions) and safe `<uses-feature android:required="false">` + OpenGL/Impeller fallback notes.

---

## 3. Visual Wireframe — Reference Route Timeline (Rider & Vendor)

Modeled directly on the uploaded route reference image, adapted to Shodasha's Light & Deep-Ocean Dark tokens (`ShodashaTheme`):

```
+-------------------------------------------------------+
| (<)               Route                    (Map) (📅) |
+-------------------------------------------------------+
|  +-------------------------------------------------+  |
|  | 🚚  25  min to Sharma Niwas · 3.2 km    11:40   |  |  <- Dark pill summary
|  |         4 stops left · 9 jars           finish  |  |     (tabular numerals)
|  +-------------------------------------------------+  |
|                                                       |
|  [Pending (4)]  [Delivered (3)]  [Skipped (0)]        |  <- Filter tabs + Search
|                                                       |
|    🚚   09:15 AM                                [✓]   |
|    │    Verma Residency · Delivered (Ravi)     Green  |  <- Tap -> User History
|    │    2 × 20L Jars · ₹60 Cash · WhatsApp     Home   |     & WhatsApp receipt
|    │                                                  |
|   (●)   11:05 AM (Next Stop)                   [🏠]   |
|    ┃    Sharma Niwas                           Orange |  <- Active stop highlight
|    ┃    3 × 20L Jars · 12 min · Pin ready      Shop   |     Tap -> History / Deliver
|    ┃    [ Deliver ]  [ Navigate ]  [ Call ]           |
|    ┆                                                  |
|   (○)   11:30 AM                               [🏠]   |
|    ┆    Patel Apartments                       Muted  |  <- Tap -> User History
|    ┆    2 × 20L Jars · 18 min · No OTP         Home   |
|    ┆                                                  |
|   (○)   12:00 PM                               [🏠]   |
|         Gupta House                            Muted  |
|         1 × 20L Jar · 25 min                   Home   |
+-------------------------------------------------------+
|  [ Home/Route | Customers | Cash/Shift | Profile ] (➤)|  <- Floating nav + Map FAB
+-------------------------------------------------------+
```

---

## 4. Planned Files & Module Map

- **Backend (`workers/api`):**
  - `src/app/db/migrations/062_delivery_otp_pref_and_history.sql` (expand-only: `users.require_delivery_otp`, `orders.require_otp`)
  - `src/app/services/rider_service.py` (return `lat/lng/synced_at/otp_required`, direct `cancel_stop` without OTP + settlement + notifications)
  - `src/app/services/vendor/routes.py` & `fleet_and_profile.py` (return `lat/lng/synced_at/otp_required`, `customer_history`)
  - `src/app/services/order_service.py`, `auth_service.py`, `api/v1/{auth,orders,rider,vendor}.py` (OTP opt-in/out endpoints & enforcement, customer history endpoints, stop pin update endpoints)
  - `src/app/services/tracking_service.py`, `durable_objects/tracking_shard.py`, `api/v1/tracking.py` (Null-Island SQL fix, live GPS breadcrumb `trail`, resilient tile/WS config)
- **Customer App (`apps/user_app_donor`):**
  - `features/addresses/{pin_picker_sheet,address_form_sheet,address_screen}.dart` (auto-GPS attempt, OSM Nominatim search/geocode fallback, clear inline pin status)
  - `features/profile/`, `features/subscriptions/`, `features/booking/` (Delivery OTP toggle in Profile, Subscriptions, and Checkout)
  - `features/orders/widgets/tracking_cards.dart` (live breadcrumb trail polyline + resilient tile fallback)
- **Rider App (`apps/rider_app`):**
  - `features/delivery/` (Reference vertical Route Timeline UI + Customer History sheet + Direct Cancel without OTP + Post-delivery WhatsApp confirmation + Set Pin action)
  - `features/route_map/route_map_screen.dart` & `features/tracking/tracking_service.dart` (live breadcrumb trail polyline, tile caching + fallback, route_plan even without initial GPS lock, OEM battery helper)
  - `android/app/{build.gradle.kts,src/main/AndroidManifest.xml}` (WhatsApp `<queries>`, `minSdk >= 23`)
- **Vendor App (`apps/vendor_app`):**
  - `features/route/` (Reference vertical Route Timeline UI + rider delivery IST timestamp + clickable Customer History sheet + WhatsApp confirmation + Set Pin)
  - `features/tracking/fleet_map_sheet.dart` & `tracking_models.dart` (live rider breadcrumb trail polyline + stop pins)
  - `features/customers/add_customer_sheet.dart` (OSM pin picker / geocode when adding customers)
  - `android/app/{build.gradle.kts,src/main/AndroidManifest.xml}` (WhatsApp `<queries>`, `minSdk >= 23`)
- **CI / Release (`.github/workflows/release.yml`):**
  - `--split-per-abi` (`arm64-v8a` + `armeabi-v7a`) multi-ABI release APKs so 32-bit and 64-bit Android devices both install cleanly.
