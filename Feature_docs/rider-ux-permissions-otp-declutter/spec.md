# Feature Spec — Rider App Permissions, UX Declutter & Extra-Jar OTP Confirmation (`ADR-310`)

## Problem Statement
1. **Background Location Friction:** On Android 11+ (`API 30+`), riders were never prompted on sign-in, and tapping `"Allow all the time"` later pushed them into generic App Info Settings instead of Android's Location permission page.
2. **Route & PoD Card Clutter:** Stop cards displayed `#seq` badges, raw phone numbers beside a functional Call icon, and `Lift / No Lift` badges. The Doorstep Handover (`PodSheet`) repeated those same fields and accepted 6-digit `Cash received` entries (`₹9,99,999`) without an advance cap.
3. **Customers Tab & Extra Jars Risk:** Quick Deliver allowed unbounded extra jar counts, rendered an unnecessary `Empties returned` stepper on quick deliveries, accepted 6-digit cash values, and did not highlight in the User App that a rider-initiated extra-jar order requires customer confirmation before sharing the delivery OTP.
4. **Money POS Clutter:** Stacked bulky pastel KPI boxes and verbose multi-tag customer rows hid the three essential signals (`Name`, `Location`, `₹ Amount`) alongside `Collect Cash`.

## Scope & Design Decisions (Approved)
1. **Two-Step Sign-In Location Permission Flow (`apps/rider_app`):**
   - Trigger location primer automatically once per session right after route loads on sign-in (`RiderShell`) if permission is not `always`.
   - Step 1 requests foreground (`While using the app`) via `Geolocator`.
   - Step 2 (Android 11+ compliant): once foreground is granted, present a focused `"Allow location all the time"` sheet and invoke Android native `ActivityCompat.requestPermissions([ACCESS_BACKGROUND_LOCATION])` over a tiny `MethodChannel("shodasha/rider_location_settings")` in `MainActivity.kt` so Android opens the **Location permission radio page** (`Allow all the time`) directly instead of generic App Info Settings, with safe fallback to `openAppSettings()`.
   - Also trigger `"Allow all the time"` upgrade prompt when switching **On Duty** if currently only granted `whileInUse`.

2. **Route & PoD Decluttering + Cash Bounds (`delivery_screen.dart`, `pod_sheet.dart`, `rider_service.py`):**
   - Drop `#seq` badge, raw phone number text (keep `Call` + `Navigate` icon buttons), and `Lift / No Lift` pills from `_buildStopCard`. Keep Customer Name, formatted address + landmark, `N × 20L Jar` pill, and concise payment/vendor status pill (`Collect ₹XX`, `Monthly plan · ₹0`, etc.).
   - In `PodSheet`, remove duplicate raw phone number text and `Lift / No Lift` row; keep compact Customer Name, Call icon, Address/Landmark, OTP box, Jars Delivered, Empties Collected, and Cash Received.
   - Cap `Cash received (₹)` to **4 digits (`maxLength: 4`, max ₹9,999)** and **max `+₹500` extra advance above `amount_due`** on both Flutter UI (`PodSheet` & Quick Deliver) and FastAPI backend (`RiderPodIn`, `RiderCounterSaleIn`, `RiderService.complete_stop`, `VendorService._record_counter_sale_tx` for `actor_role == "rider"`).

3. **Customers Tab & User App Extra-Jar OTP Prompt (`rider_customers_screen.dart`, `order_repo.py`, `order_service.py`, `home_delivery_cards.dart`):**
   - Remove raw phone number text from customer rows (keep Call icon).
   - Remove `Empties returned` stepper from Quick Deliver sheet.
   - Cap Quick Deliver / Counter Sale / Guest extra jars to **max 5 per transaction** (`1..5`) in Flutter UI + FastAPI (`RiderQuickOrderIn.qty <= 5`, `RiderService.record_counter_sale` when `actor_role == "rider"`).
   - Tag rider-created quick orders via `is_extra_jar_order` (`idempotency_key` prefix `"POST /v1/rider/quick-order:"`) in backend `order_repo` / `order_service` and parse it in User App `Order` model.
   - In Customer App (`_ActiveDeliveryCard` & `tracking_screen.dart`), when `isExtraJarOrder == true`, show a clear callout: *"Did you order X extra jar(s)? Share this OTP with your rider only if you requested them."*

4. **Money POS Declutter (`rider_money_screen.dart`):**
   - Replace tall dual KPI tiles with a compact 1-row 3-metric summary strip (`Collected`, `Pending dues`, `Requests`).
   - Simplify `_CustomerMoneyRow` to a crisp 2-line scan row: Name + concise status pill, compact Address (no raw phone/redundant `"Paid today: ₹X cash"` footer), right-aligned bold tabular ₹ Amount, and compact `Collect` action when dues > 0.
