# `apps/vendor_app` — Dew + Ink UI & Motion Audit Report

**Scope:** `apps/vendor_app/lib/**` (39 Dart files) and shared primitives in `packages/shodasha_ui/lib/**`
**Standards Applied:** Dew (`dew-taste`), Ink (`ink-taste`), Emil Kowalski Design Engineering (`emil-design-eng`), `1.35x` clamped `TextScaler` (`apps/vendor_app/lib/main.dart:149-152`), `48dp` minimum tap targets (`ShodashaTheme.minTarget = 48.0`), `MediaQuery.disableAnimationsOf(context)` reduced-motion parity.

---

## 0. Complete `apps/vendor_app/lib/` Dart Inventory (39 Files)

- **App Entry & Core (4):**
  - `apps/vendor_app/lib/main.dart`
  - `apps/vendor_app/lib/core/api_client.dart`
  - `apps/vendor_app/lib/core/cascade.dart`
  - `apps/vendor_app/lib/core/vendor_locale.dart`
- **Auth (5):**
  - `apps/vendor_app/lib/features/auth/auth_api_impl.dart`
  - `apps/vendor_app/lib/features/auth/auth_controller.dart`
  - `apps/vendor_app/lib/features/auth/auth_gate.dart`
  - `apps/vendor_app/lib/features/auth/vendor_code_screen.dart`
  - `apps/vendor_app/lib/features/auth/vendor_strings.dart`
- **Shell (2):**
  - `apps/vendor_app/lib/features/shell/more_hub_screen.dart`
  - `apps/vendor_app/lib/features/shell/vendor_shell.dart`
- **Daily Sheet (2):**
  - `apps/vendor_app/lib/features/daily_sheet/daily_sheet_controller.dart`
  - `apps/vendor_app/lib/features/daily_sheet/daily_sheet_screen.dart`
- **Route & Stops (8):**
  - `apps/vendor_app/lib/features/route/placed_sheet.dart`
  - `apps/vendor_app/lib/features/route/route_controller.dart`
  - `apps/vendor_app/lib/features/route/route_screen.dart`
  - `apps/vendor_app/lib/features/route/widgets/route_widgets.dart`
  - `apps/vendor_app/lib/features/stops/handover_sheet.dart`
  - `apps/vendor_app/lib/features/stops/pickup_card.dart`
  - `apps/vendor_app/lib/features/stops/stop_detail_screen.dart`
  - `apps/vendor_app/lib/features/stops/stops_controller.dart`
- **Customers (3):**
  - `apps/vendor_app/lib/features/customers/add_customer_sheet.dart`
  - `apps/vendor_app/lib/features/customers/customers_controller.dart`
  - `apps/vendor_app/lib/features/customers/customers_screen.dart`
- **Earnings / Money (2):**
  - `apps/vendor_app/lib/features/earnings/earnings_controller.dart`
  - `apps/vendor_app/lib/features/earnings/earnings_screen.dart`
- **Riders & Tracking (6):**
  - `apps/vendor_app/lib/features/riders/riders_screen.dart`
  - `apps/vendor_app/lib/features/tracking/assign_rider_sheet.dart`
  - `apps/vendor_app/lib/features/tracking/fleet_map_sheet.dart`
  - `apps/vendor_app/lib/features/tracking/rider_live_card.dart`
  - `apps/vendor_app/lib/features/tracking/tracking_controller.dart`
  - `apps/vendor_app/lib/features/tracking/tracking_models.dart`
- **Duty, Sync, Support, Profile, Inventory (8):**
  - `apps/vendor_app/lib/features/duty/duty_controller.dart`
  - `apps/vendor_app/lib/features/duty/duty_screen.dart`
  - `apps/vendor_app/lib/features/inventory/inventory_screen.dart`
  - `apps/vendor_app/lib/features/profile/profile_screen.dart`
  - `apps/vendor_app/lib/features/support/support_controller.dart`
  - `apps/vendor_app/lib/features/support/support_screen.dart`
  - `apps/vendor_app/lib/features/sync/sync_controller.dart`
  - `apps/vendor_app/lib/features/sync/sync_screen.dart`

---

## 1. Abrupt Sheet / Dialog Transitions & Multi-Step Choreography

### 1.1 Shared `AppSheet` & `showConfirmSheet` (`packages/shodasha_ui/lib/src/widgets/app_sheet.dart`)
- **No spring entrance/exit or keyboard height smoothing (`app_sheet.dart:46-50, 147-174`):** `showAppSheet` delegates to raw `showModalBottomSheet` without `sheetAnimationStyle`, and `AppSheet.build` wraps the surface in `Padding(padding: EdgeInsets.only(bottom: keyboardInset))` + `ConstrainedBox(maxHeight: maxHeight)` (`app_sheet.dart:41-49`). When child content height changes dynamically (e.g., async fetch completes, step switches, or inline errors appear), `Column(mainAxisSize: MainAxisSize.min)` (`app_sheet.dart:62`) jumps in a single frame.
  ```dart
  // packages/shodasha_ui/lib/src/widgets/app_sheet.dart:46-50
  return Padding(
    padding: EdgeInsets.only(bottom: keyboardInset),
    child: ConstrainedBox(
      constraints: BoxConstraints(maxHeight: maxHeight),
      child: Material(...)
  ```
- **Stacked `showConfirmSheet` breaks liquid continuity (`app_sheet.dart:258-306`):** Calling `showConfirmSheet` from inside an already-open `AppSheet` (used in `_openSubscriptionSheet` at `customers_screen.dart:1279-1287` and `_confirmDeleteCustomer` at `customers_screen.dart:1486-1515`) pushes a 2nd/3rd `showModalBottomSheet` over a darkened scrim instead of morphing/expanding an inline Ink confirmation drawer from the triggering button.

### 1.2 `HandoverSheet` Multi-Step Choreography (`apps/vendor_app/lib/features/stops/handover_sheet.dart`)
- **Height jump + simultaneous overlap on step swap (`handover_sheet.dart:391-398`):**
  ```dart
  // apps/vendor_app/lib/features/stops/handover_sheet.dart:391-398
  AnimatedSwitcher(
    duration: reduceMotion ? Duration.zero : AppMotion.normal,
    switchInCurve: AppMotion.easeOut,
    switchOutCurve: AppMotion.easeOut,
    child: _step == _HandoverStep.bottlesAndCash
        ? _buildStepOne(capRs)
        : _buildStepTwo(c),
  ),
  ```
  - Step 1 (`bottlesAndCash`, lines `404-544`) is tall (up to 4 steppers + damage dropdown + Udhaar switch + cash `TextField`), whereas Step 2 (`customerOtp`, lines `546-713`) is compact. Because `AnimatedSwitcher` is **not** wrapped in `AnimatedSize`, the sheet snaps down abruptly on transition, while `AnimatedSwitcher`'s default `Stack` `layoutBuilder` overlaps Step 1 steppers and Step 2 OTP inputs during the 220ms fade.
- **Keyboard `autofocus` collision (`handover_sheet.dart:601-605`):** `_otp` sets `autofocus: true`, triggering keyboard `viewInsets` rise *during* the `220ms` cross-fade and causing `AppSheet.maxHeight` (`app_sheet.dart:41-44`) to re-clamp mid-transition.
- **Abrupt Udhaar / Cash field toggle (`handover_sheet.dart:499-531`):** Toggling `_unpaidToday` hides/shows the `Cash Collected (₹)` `TextField` (`lines 511-531`) without `AnimatedSize`, snapping the sheet height.
- **Missing `DewPipeline` (`handover_sheet.dart:312-352`):** Instead of using `DewPipeline` (`packages/shodasha_ui/lib/src/widgets/dew_flow.dart:159-289`) to pour liquid from Step 1 to Step 2, the header uses a static `Step 1 of 2 · Bottles` pill (`lines 314-334`) that hard-swaps text.

### 1.3 `AddCustomerSheet`, Subscription Setup & Dues/Daily Sheets (`add_customer_sheet.dart`, `customers_screen.dart`)
- **`AddCustomerSheet` scrolls primary CTA off-screen (`apps/vendor_app/lib/features/customers/add_customer_sheet.dart:98-100, 416-422`):** Uses `AppSheet` without `AppSheet.footer`. With 10 form fields + collapsible `_startSub` section (`lines 292-393`), opening the keyboard hides `Save customer` below the fold. Inline `_error` (`lines 394-414`) also snaps in without `AnimatedSize`.
- **Subscription Setup Sheet (`apps/vendor_app/lib/features/customers/customers_screen.dart:1131-1340`):**
  - Stacks **5** `SegmentedButton`s (`lines 1155, 1203, 1213, 1222, 1236`) inside one scrollable sheet; toggling `status == 'active'` (`lines 1245-1259`) snaps `Advance paid days` in/out with no `AnimatedSize`.
  - Tapping `Save subscription` with `Cancel` selected (`lines 1278-1289`) opens `showConfirmSheet` on top of `_openSubscriptionSheet` on top of `_CustomerDetailSheet` (**3-deep modal stack**).
  - Double-pop on save (`customers_screen.dart:1314-1315`) closes two modal routes in one frame, flashing two overlapping barriers.
- **Mark Today's Jar & Payment Days / Dues Sheets (`customers_screen.dart:960-1129, 1342-1481`):**
  - `_openMarkDailySheet` (`lines 991-1069`) snaps 4 controls in/out on `delivered` and `paidToday` switches without `AnimatedSize`, and pops both sheets simultaneously (`lines 1101-1102`).
  - `_openPaymentDaysSheet` (`lines 1342-1481`) snaps `sheetError` (`lines 1425-1431`) and double-pops (`lines 1454-1455`).
  - **Lifecycle workaround debt (`customers_screen.dart:1127-1129, 1339, 1480`):** Controllers (`cashCtrl`, `paidDaysCtrl`, `daysCtrl`) are intentionally leaked (never disposed) because `showAppSheet` resolves before the sheet's exit animation finishes.

### 1.4 `PlacedSheet`, `ExtraRequestsSheet`, RTO/Cancel & Tracking Sheets
- **`_PlacedSheet` (`apps/vendor_app/lib/features/route/placed_sheet.dart:31-47, 64-110`):** Pops the entire sheet after accepting a single order (`lines 39-40`), forcing the vendor to reopen the sheet for every additional placed order; list items have no exit/collapse animation.
- **`_ExtraRequestsSheet` (`apps/vendor_app/lib/features/route/widgets/route_widgets.dart:78-192`):** Removing an approved/declined card snaps remaining cards up without `AnimatedSize`, then hard-pops on `extraRequests.isEmpty` (`lines 93-95`).
- **RTO `_showFailSheet` (`apps/vendor_app/lib/features/stops/stop_detail_screen.dart:268-386`) & Stockout SOS (`apps/vendor_app/lib/features/duty/duty_screen.dart:46-114`):**
  - **Premature `TextEditingController.dispose()` hazard:** `noteCtrl.dispose()` (`stop_detail_screen.dart:385`), `reasonCtrl.dispose()` (`duty_screen.dart:113`, `profile_screen.dart:251`), `labelCtrl/rateCtrl/emptiesCtrl.dispose()` (`daily_sheet_screen.dart:236-238`), and `nameCtrl/phoneCtrl.dispose()` in `.whenComplete` (`riders_screen.dart:203-206`) run as soon as the `showModalBottomSheet` route pops—while the sheet's exit animation is still ticking if any rebuild fires!
  - `_showFailSheet` places `Mark RTO` inside scrollable `child` instead of sticky `AppSheet.footer` (`stop_detail_screen.dart:359-368`), so opening the keyboard on `Note (optional)` (`line 350`) pushes the primary destructive CTA off-screen.
- **Cancel OTP (`stop_detail_screen.dart:388-470, 1024-1033`):** Awaits `_api.issueCancelOtp` before opening the OTP sheet while `AppButton('Issue Rider Cancellation OTP')` has `busy: false` (default) — user gets no spinner on the tapped button.
- **`assign_rider_sheet.dart` (`apps/vendor_app/lib/features/tracking/assign_rider_sheet.dart:101-226`):** Jumps abruptly from a compact `CircularProgressIndicator` (`padding: vertical 20`, `lines 108-114`) to the full rider list (`lines 138-223`) without `AnimatedSize` / `AnimatedSwitcher`.
- **`fleet_map_sheet.dart` (`apps/vendor_app/lib/features/tracking/fleet_map_sheet.dart:84-283`):** Actually a pushed `Scaffold`, not a sheet. Toggling `_showList` (`lines 98, 177-279`) destroys/recreates `FlutterMap` with zero transition; the selected rider overlay (`lines 271-277`) pops in/out at `bottom` with no slide/fade transition.
- **`VendorCodeScreen` admin help sheet (`apps/vendor_app/lib/features/auth/vendor_code_screen.dart:106-158`):** Pops the sheet before `_launch(...)` (`lines 134-135, 144-145`) and silently drops errors if `canLaunchUrl` is false (`lines 154-158`).

---

## 2. Verbose / Oversized Success States, Banners & Feedback

| Surface | File & Lines | Diagnosis |
| --- | --- | --- |
| **Off-duty dual lock + banner** | `vendor_shell.dart:240-244, 379-469, 471-542` | When off-duty on Tab 0 (`Today`), the vendor sees **both** the amber `_OffDutyBanner` (`Currently Off Duty · Turn on duty to receive delivery stops · Go On Duty`) **and** the full-screen `_OffDutyRouteLock` (`You are currently Off Duty · Delivery stops are paused while off duty... · Go On Duty`) — duplicate warning + duplicate CTA stacked vertically. |
| **PoD completion / offline race** | `handover_sheet.dart:265-276`, `stops_controller.dart:274, 281-284, 337-341`, `stop_detail_screen.dart:55-73` | 1) `StopDetailScreen._onChange` calls `widget.controller.clearNotice()` (`line 62`), which calls `notifyListeners()` synchronously inside a listener callback (`stops_controller.dart:340`). 2) On offline PoD, `completePod` sets `_notice = 'Network unavailable — queue in Sync'` (`noticeIsError = true`), then `HandoverSheet` queues it offline (`handover_sheet.dart:265-270`) and pops — causing `StopDetailScreen` to flash a **red error toast** for a successful offline queue! |
| **Toast-after-pop deactivated context** | `placed_sheet.dart:39-46`, `customers_screen.dart:1497-1500, 1519-1522` | Calls `Navigator.of(context).pop()` **before** `showAppToast(context, ...)` using the popped sheet's own `BuildContext`. In `placed_sheet.dart:39-46`: `if (ok) { Navigator.of(context).pop(); } showAppToast(context, ...);` — `Overlay.maybeOf(context)` is invoked on a deactivated context. |
| **Toast-before-double-pop collision** | `customers_screen.dart:1097-1103, 1307-1316, 1451-1456` | Fires `showAppToast` *before* two back-to-back `Navigator.pop()` calls, causing the toast to animate in behind/during two simultaneous modal dismiss transitions. |
| **Sync result wiped on empty queue** | `sync_screen.dart:91-117, 132-173` | `SyncScreen._body` checks `if (c.queue.isEmpty && c.rejected.isEmpty)` (`line 91`) *before* rendering the `c.result` card (`line 132`). When `syncNow()` succeeds and clears the queue, the completion banner (`c.result`) is immediately discarded and replaced by the generic empty state (`All caught up — nothing pending`). |
| **Daily Sheet commit feedback** | `daily_sheet_screen.dart:44-62, 441-450` | Toast `'Daily ledger saved and synced'` fires cleanly, but the sticky footer CTA immediately snaps back to disabled `'No unsaved changes'` (`line 444`) with zero transitional confirmation state. Also `_buildGuestSection` (`lines 460-541`) prints verbose `DRAFT · ` and `recordedByRole` metadata above the grid. |
| **Duty toggle missing confirmation** | `duty_screen.dart:231-255, 266-278` | Toggling Duty **ON** gives zero toast/bead feedback; toggling **OFF** shows a multi-line text notice (`lastRepooled`, `lines 266-278`) instead of a crisp summary pill/toast. |
| **Profile double feedback** | `profile_screen.dart:285-293, 518-528` | `_saveProfile` displays **both** an inline `_profileNotice` (`Profile saved`) **and** `showAppToast(context, 'Profile saved')`. |
| **Verbose instructional copy** | `riders_screen.dart:438-482`, `add_customer_sheet.dart:107-117`, `support_screen.dart:360-367`, `stop_detail_screen.dart:843-892` | `RidersScreen` pins a permanent ~100dp tinted instruction card above the rider list even when riders exist (`riders_screen.dart:438-482`); `AddCustomerSheet` repeats its title in a 2-line subtitle (`add_customer_sheet.dart:107-117`). |

---

## 3. Text Scale `1.35x` Overflows & `48dp` Tap Target Audit

### 3.1 `< 48dp` Tap Targets (Violates `ShodashaTheme.minTarget = 48.0`)

| Widget / Control | File & Lines | Measured Size & Issue |
| --- | --- | --- |
| **`_CellStepper` `-` / `+` buttons** | `daily_sheet_screen.dart:767-805` | `SizedBox(width: 44, height: ShodashaTheme.minTarget)` (`lines 771, 797`) — **44dp width (`< 48dp`)**. |
| **Draft guest remove `IconButton`** | `daily_sheet_screen.dart:504-508` | `visualDensity: VisualDensity.compact` with no `constraints` — renders at **~40×40dp (`< 48dp`)**. |
| **`_WindowChips` (`7D`, `14D`, `30D`)** | `earnings_screen.dart:626-665` | `BoxConstraints(minWidth: 44, minHeight: ShodashaTheme.minTarget)` (`lines 630-633`) — **44dp width (`< 48dp`)**. |
| **Live fleet map markers** | `fleet_map_sheet.dart:215-245` | `Marker(width: isSel ? 46 : 38, height: isSel ? 46 : 38)` (`lines 217-218`) — **38×38dp (`< 48dp`)**, even selected is `46dp`. |
| **`ChoiceChip` filter pills** | `daily_sheet_screen.dart:347-351`, `customers_screen.dart:153-172, 1374-1377`, `add_customer_sheet.dart:372-376` | Default Material `ChoiceChip` without `materialTapTargetSize: MaterialTapTargetSize.padded` or 48dp wrapper — visual chip height ~32–38dp. |
| **Compact `AppButton` height override** | `placed_sheet.dart:102`, `support_screen.dart:208` | Passes `height: 44` to `AppButton` (`app_button.dart:34-36` clamps to `minTarget = 48` internally, so hit area is 48dp, but intent mismatches visual 44dp / breaks visual consistency). |
| **Unconstrained `TextButton`s** | `stop_detail_screen.dart:205, 217, 365, 749, 755`, `sync_screen.dart:248`, `riders_screen.dart:488`, `vendor_code_screen.dart:297, 431` | Default `TextButton` visual height `~36-40dp` (relies on Material hit-test padding, and at `1.35x` in tight rows neighbors can overlap hit boxes). |

### 3.2 `1.35x` Text Scale & `360dp` Narrow-Width Overflows / Truncation

- **`DailySheetScreen` (`daily_sheet_screen.dart`):**
  - `_openGuestSheet` Qty + Rate `Row` (`lines 116-162`): On 360dp (`312dp` inside `AppSheet`), `Rate (₹)` takes `112dp + 12dp` = `124dp`, leaving `188dp` for `'Qty'` + `Spacer` + 2 `IconButton`s (`96dp`) + count (`~24dp`). At `1.35x`, `'Qty'` + `'99'` overflows `188dp` horizontally.
  - Grid `SizedBox(width: 710)` (`line 395`) + `_CellStepper` `SizedBox(width: 24)` (`line 781`): At `1.35x`, 2-digit counts (`25`) clip inside `24dp` width; `170dp` customer column (`line 614`) clips customer names + `'Vendor · Held 12 · Due ₹1200'` to unreadable fragments.
- **`CustomersScreen` (`customers_screen.dart`):**
  - `_CustomerDetailSheet` limit `Row` (`lines 759-787`): `AppButton(label: 'Update')` gets `flex: 2` (`~126dp` on `360dp` minus `32dp` padding). With `AppButton`'s `horizontal: 20` padding (`app_button.dart:104`), text gets `~86dp` — at `1.35x` (`16 * 1.35 = 21.6sp`), `'Update'` truncates to `'Upd…'`.
  - `_CustomerDetailSheet` action `Row` (`lines 919-937`): `'Mark Today\'s Jar'` and `'Mark Days Paid'` share a 2-column `Row` (`~158dp` each, `~118dp` text area). At `1.35x`, `maxLines: 1` (`app_button.dart:136`) truncates both button labels.
  - `_openPaymentDaysSheet` (`lines 1382-1415`): Two `TextField`s side-by-side (`Days paid`, `Cash received (₹)`) squeeze `helperText: 'Max ₹...'` at `1.35x`.
- **`RouteScreen` & `LiquidGlassPageHeader` (`route_screen.dart`, `liquid_glass.dart`):**
  - `VendorPageHeader` (`liquid_glass.dart:174-230`): On `RouteScreen` (`route_screen.dart:166-195`), `BubbleIconGroup` has 3 actions (`3 * 48 = 144dp`). On `360dp` width minus `48dp` padding and `12dp` gap, title `"Today's route"` gets only `156dp` — at `1.35x` (`26 * 1.35 = 35.1sp`), `maxLines: 1` truncates to `"Today's r…"`.
  - `_todaySummaryCard` header `Row` (`route_screen.dart:577-609`): `Text("Today's summary")` + `'12/25 stops'` pill have no `Expanded`/`Flexible` — **RenderFlex overflow risk** on `360dp` at `1.35x` (especially in Hindi `"आज का हिसाब"`).
  - `_stopCard` (`route_screen.dart:883-924`): `customerName` and `moneyLine` force `maxLines: 1` (`lines 885, 900`), truncating `'3 jars · Collect ₹240 (₹84 + ₹156 dues)'` mid-amount at `1.35x`.
- **`StopDetailScreen` & `HandoverSheet` (`stop_detail_screen.dart`, `handover_sheet.dart`):**
  - `StopDetailScreen` contact `Row` (`stop_detail_screen.dart:746-768`): `Call customer` + `Navigate` `TextButton.icon`s sit in an unconstrained `Row` (card inner width `276dp` on `360dp`) — **overflows horizontally at `1.35x`** instead of wrapping.
  - `_riderAssignmentSection` (`stop_detail_screen.dart:153-228`): `Expanded` rider info + `Track` + `Change` `TextButton`s squeeze rider name + `RiderFreshnessBadge` at `1.35x`.
  - `HandoverSheet._buildStepTwo` (`handover_sheet.dart:676-710`): `Back` (`flex: 1`) + `Complete Delivery` (`flex: 2` `AppGradientButton` with `maxLines: 1` at `app_gradient_button.dart:248`) gives `'Complete Delivery'` `~144dp` text width — truncates to `'Complete Del…'` at `1.35x`.
  - `HandoverSheet._stepper` (`handover_sheet.dart:163-164`): `SizedBox(width: 38)` is tight for 2-digit values at `18 * 1.35 = 24.3sp`.
- **`EarningsScreen` (`earnings_screen.dart`):**
  - Primary KPI `Row` (`lines 200-273`): Left `Expanded` (`Your commission`, `28sp`) vs right unconstrained `Column` (`30d collected`, `20sp`, `'+12% vs prev 30d'`). At `1.35x` on `360dp` (`288dp` inner width), 5-digit rupees + delta text squeeze the `28sp` commission number.
  - `_MiniMetric` 3-column `Row` (`lines 278-294`): Uses `mainAxisAlignment: spaceBetween` with no `Expanded` — risks overflow if values grow at `1.35x`.
  - Chart header `Row` (`lines 307-328`) and Origin header `Row` (`lines 344-363`): `Text(...) + Spacer() + legends` has **no `Flexible`/`Expanded` on the title**, causing **RenderFlex overflow on `360dp` at `1.35x`**.
- **`RidersScreen` (`riders_screen.dart:566-654`):**
  - `_riderTile` `ListTile`: `leading` (`~56dp`) + `trailing` (two `48dp` `IconButton`s = `96dp`) + `32dp` horizontal padding leaves only `128dp` on `360dp` for `title: Row([Expanded(name), 'Active', RiderFreshnessBadge])`. With two pills (`~102dp` at `1.35x`), **rider `name` collapses to ~20dp (`"R…"`)**.
- **`LiquidGlassNavBar` (`packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart:258-269`):**
  - 5 tabs on `360dp` (`~68.8dp`/slot) with `fontSize: 11.5`, `maxLines: 1`. At `1.35x` (`15.5sp`), `'Customers'` truncates to `'Custom…'`.

---

## 4. Dew Beads vs Ink Chrome, Icons & Motion Mapping

### 4.1 Surface & Component Assignment Matrix

| Surface / Control | Style Role | Current Implementation | Target Dew / Ink Upgrade |
| --- | --- | --- | --- |
| **Primary / Affirmative / Money CTAs** (`Save sheet`, `Complete Delivery`, `Add customer`, `Save payment`, `Collect cash`, `Login`) | **Dew Glass Bead** (`AppGlassTone.green` for money/complete/save; `blue` for primary next/nav; `red` for destructive RTO/SOS) | Mixed: some use flat `AppButton` (`daily_sheet_screen.dart:441`, `stop_detail_screen.dart:1005, 1035`, `vendor_code_screen.dart:448`, `customers_screen.dart:1271`); others use `AppGradientButton` defaulting to `blue` even for cash/completion (`handover_sheet.dart:695`, `customers_screen.dart:1078, 1433`). | Standardize primary/money/affirmative CTAs onto `AppGradientButton` (`green` for `Complete Delivery`, `Collect cash`, `Save sheet`, `Save payment`; `blue` for `Next: Customer OTP`, `Deliver: ...`, `Login`; `red` for `Mark RTO` / `Report Stockout`). Keep secondary actions as crisp white Dew beads (`AppGlassTone.white`) or quiet outlines. |
| **Duty Toggle (`AppSwitch`) & Boolean Toggles** | **Dew Pill Bead** (liquid fill from left into white track) | `DutyScreen` uses `AppSwitch` (`duty_screen.dart:225`, plain `Switch.adaptive`); `HandoverSheet` (`499`), `AddCustomerSheet` (`275`), `CustomersScreen` (`982, 1046, 1416`) use raw `SwitchListTile.adaptive`. | Upgrade `AppSwitch` in `shodasha_ui` to a Dew liquid-fill capsule (green fill on Duty ON, blue on plan toggles, white knob bead) and replace all `SwitchListTile.adaptive` rows with a unified `DewSwitchRow`. |
| **Status & Count Badges** (`stops`, `Active`, `Offline`, `Vendor-added`, `₹28/jar`) | **Dew Glass Badge** (white bead for neutral facts; green/blue/red only for semantic status) | Flat `Container` chips with grey/amber/emerald tints (`customers_screen.dart:359-384, 1536-1572`, `riders_screen.dart:593-611`, `route_screen.dart:589-608`). | Replace flat grey chips with white Dew glass capsules (`AppGlassTone.white`); restrict green (`Live`/`Active`), blue (`App`), and red (`Offline`/`Due`) strictly to meaningful status beads (`<= 8` hue beads in view per Dew §9). |
| **Multi-Step Handover Progress** | **Dew `DewPipeline`** (liquid-poured connecting tube) | Static pill `'Step 1 of 2 · Bottles'` (`handover_sheet.dart:314-334`). | Replace with `DewPipeline` (`dew_flow.dart:159`) (`Bottles & Cash` → `Customer OTP`), pouring left-to-right on `AppMotion.pour` (`620ms`) when advancing to Step 2. |
| **Filter / Segmented Chrome** (`DailySheetScreen` filters, `CustomersScreen` origin chips, `EarningsScreen` `7D/14D/30D`, `SubscriptionSheet` segments) | **Ink Chrome** (one unified paper/graphite body, sliding selection highlight, vivid icon hues only) | Unstyled Material `ChoiceChip`s (`daily_sheet_screen.dart:347`, `customers_screen.dart:153`), tiny `44dp` `_WindowChips` (`earnings_screen.dart:607`), 5 stacked Material `SegmentedButton`s (`customers_screen.dart:1155-1244`). | Build a shared `InkSegmentedBar` / `InkFilterBar` (paper `#FDFDFD` pill/panel with hairline rim + inner bottom pool, animated sliding selection pill, `48dp` targets, zero gloss). Consolidate Subscription Sheet's 5 stacked `SegmentedButton`s into clean Ink pickers. |
| **Action Toolbars & Hub Menus** (`MoreHubScreen`, `RouteScreen` / `CustomersScreen` / `EarningsScreen` header groups, `StopDetailScreen` rider/contact actions) | **Ink Chrome + Vivid Per-Sibling Icons** | `MoreHubScreen` colors all 4 sibling icons with identical `ShodashaTheme.emeraldDark` (`more_hub_screen.dart:123, 146, 165, 184`) and duplicates `support_agent_outlined`; `BubbleIconGroup` (`route_screen.dart:169`) is a flat white pill with monochrome icons. | Give each sibling row/action its own distinct vivid icon hue (e.g., Sync: cyan/blue, Support: violet, Profile: indigo/amber, WhatsApp: green, Logout: red) with neutral `#0F172A` / `#FFFFFF` Ink labels, engraved dividers, and a sliding Ink highlight. Replace duplicate `support_agent_outlined` on WhatsApp Help (`more_hub_screen.dart:184`) with `Icons.chat_rounded`. |
| **Liquid-Poured Menus / Confirmations** | **Ink Poured Panel** (pours from trigger on a neck; drains back on close) | `showConfirmSheet` pops a separate bottom sheet over an open sheet (`customers_screen.dart:1279, 1486`); `MoreHubScreen` / `StopDetailScreen` pop full sheets for simple choices. | Replace nested `showConfirmSheet` calls with an inline Ink-poured confirmation expansion anchored to the triggering CTA (or `InkPopover` for menu triggers), keeping one unified object. |
| **Content Cards** (`RouteScreen`, `StopDetailScreen`, `DutyScreen`, `RidersScreen`) | **Calm White Surface** (`#FFFFFF`, hairline border, no decorative gradient) | `LiquidGlassCard(tinted: true)` (`route_screen.dart:572`, `stop_detail_screen.dart:632`, `duty_screen.dart:194`, `riders_screen.dart:438`) adds a blue gradient wash across card bodies. | Reserve `tinted: true` strictly for the single primary hero card (`Today's summary` or `Duty` status) or remove gradient wash in favor of clean `#FFFFFF` surface + hairline border (`dew-taste` §1 & Common rules: no card highlights/decorative gradients). |
| **Legacy `emerald*` Token Cleanup** | **Dew Palette Purity** | `apps/vendor_app/lib` references `ShodashaTheme.emerald`, `emeraldDark`, `emeraldTint`, `emeraldDeep` in 14+ files (`shodasha_theme.dart:28-35` silently maps them to `blue`). | Migrate `vendor_app` references to explicit `ShodashaTheme.blue*` vs `ShodashaTheme.green*` so blue (selected/info/nav) and green (affirmative/money/done) are never conflated. |

### 4.2 Motion, Easing, `DewFlow`, Press & Reduced-Motion Review (`emil-design-eng`)

| Before | After | Why |
| --- | --- | --- |
| `showModalBottomSheet` default linear/M3 transition in `showAppSheet` (`app_sheet.dart:157-173`) + un-animated `Padding(bottom: keyboardInset)` (`app_sheet.dart:46-47`) | Configure `sheetAnimationStyle` (`duration: 240ms`, `reverseDuration: 180ms`, `curve: AppMotion.spring`) and wrap `AppSheet` body in `AnimatedSize(duration: 200ms, curve: AppMotion.spring)` | Matches Dew weighted spring (`Cubic(0.32, 0.72, 0.2, 1.0)`); eliminates single-frame height snaps on async load or keyboard resize. |
| `HandoverSheet` `AnimatedSwitcher` (`handover_sheet.dart:391-398`) without `AnimatedSize`, plus `autofocus: true` on `_otp` (`handover_sheet.dart:605`) | Wrap `AnimatedSwitcher` in `AnimatedSize(curve: AppMotion.spring)`, replace static pill with `DewPipeline`, and request `_otp` focus via `addPostFrameCallback` after `AppMotion.normal` settles | Prevents simultaneous cross-fade overlap, vertical sheet jump, and keyboard-animation collision. |
| `HandoverSheet` Udhaar/Cash toggle (`handover_sheet.dart:511-531`) & `CustomersScreen` conditional inputs (`customers_screen.dart:991, 1056, 1245`) appear/disappear instantly | Wrap conditional form sections and inline error boxes in `AnimatedSize(duration: AppMotion.responsive(ctx, 180ms), curve: AppMotion.easeOut)` | Elements should not snap into/out of existence; `AnimatedSize` preserves spatial continuity. |
| Numeric readouts (`DailySheetScreen` `_FooterStat` `811-838`, `_CellStepper` `782`, `EarningsScreen` KPIs `215-293`, `HandoverSheet` `_stepper` `165-181`, `RouteScreen` stop count `600`) use plain `Text` or opacity fade | Use `DewFlow` (`packages/shodasha_ui/lib/src/widgets/dew_flow.dart:10-141`) with `tabularFigures` and `disableAnimationsOf` fallback | Per Dew §6 & Ink §6: every changing number must roll its digits directionally rather than swapping or blinking. |
| `DailySheetScreen` `_CellStepper` (`767-805`), `EarningsScreen` `_WindowChips` (`626-665`), `RouteScreen` `_newOrdersStrip` (`708`) use plain `InkWell` with no press scale | Apply weighted `140ms` `0.97` press sink (`AppMotion.press` + `AppMotion.spring`) on bead/chip controls and `BubbleIconButton` (`0.95–0.97`) | Per `emil-design-eng`: interactive beads must confirm press immediately without moving or bouncing. |
| `AppToast` exit uses `reverseCurve: Curves.easeIn` (`app_toast.dart:162`) | Use `reverseCurve: AppMotion.easeOut` with `AppMotion.toastOut` (`90ms`) | `ease-in` delays initial exit movement; `ease-out` at `90ms` makes dismissal feel crisp and responsive. |
| `VendorFleetMapScreen` hard-swaps `FlutterMap` and `ListView` (`fleet_map_sheet.dart:177-279`) and snaps `selected` `RiderLiveCard` (`lines 271-277`) | Keep `FlutterMap` alive in an `IndexedStack` or cross-fade overlay (`200ms` `AppMotion.easeOut`), and animate `selected` card with `AnimatedSlide` + `AnimatedOpacity` (`scale 0.95 -> 1.0`, `easeOut`) | Preserves map tile/camera state on toggle and avoids popping the rider card in from nothing. |
| `showConfirmSheet` stacked on top of open `AppSheet` (`customers_screen.dart:1279, 1486`) | Inline Ink-poured confirmation expansion inside the active sheet (or `AnimatedSwitcher` + `AnimatedSize`) | Eliminates double-scrim flashes and keeps liquid continuity anchored to the action button. |
| `CascadeScope._maybeStart` (`cascade.dart:60-64`) runs `_controller.forward()` even when `disableAnimationsOf` is true (`CascadeItem` skips visually, but controller still ticks `360ms`) | Guard `_maybeStart` with `if (MediaQuery.disableAnimationsOf(context)) return;` and set `Duration.zero` | Avoids unnecessary ticker frames in reduced-motion mode and test environments. |
| `RouteScreen._stopCard` (`route_widgets.dart:38-43`) uses custom `100ms`/`180ms` `0.985` scale while `AppButton` uses `140ms` `0.97` | Unify to `AppMotion.press` (`140ms`) + `AppMotion.spring` and ensure `minTarget` + consistent press feedback across cards | Unifies tactile feel across all pressable surfaces in `vendor_app`. |

---

## 5. Prioritized Action List (`P0`, `P1`, `P2`)

### `P0` — Correctness, Tap Targets (`< 48dp`), Overflows (`1.35x`) & Lifecycle Bugs
1. **Fix toast-after-pop & controller-disposal lifecycle bugs:**
   - Move `showAppToast` before `Navigator.pop()` using the parent/root-mounted `BuildContext` (or pass notice up to caller) in `apps/vendor_app/lib/features/route/placed_sheet.dart:39-46` and `apps/vendor_app/lib/features/customers/customers_screen.dart:1497-1500, 1519-1522`.
   - Fix `StopDetailScreen._onChange` (`apps/vendor_app/lib/features/stops/stop_detail_screen.dart:55-73`) calling `clearNotice()` synchronously during notification, and prevent red error toast on successful offline PoD enqueue (`apps/vendor_app/lib/features/stops/handover_sheet.dart:265-276`, `stops_controller.dart:277-284`).
   - Stop disposing `TextEditingController`s immediately after `await showAppSheet(...)` in `daily_sheet_screen.dart:236-238`, `stop_detail_screen.dart:385`, `duty_screen.dart:113`, `profile_screen.dart:251`, and `riders_screen.dart:203-206` (extract sheet contents into dedicated `StatefulWidget`s so `State.dispose()` runs post-exit animation, matching `add_customer_sheet.dart:32-43`).
2. **Fix every `< 48dp` tap target:**
   - `daily_sheet_screen.dart:771, 797`: Widen `_CellStepper` `-` / `+` buttons from `44dp` to `48dp` (`ShodashaTheme.minTarget`).
   - `daily_sheet_screen.dart:504-508`: Remove `VisualDensity.compact` / enforce `48x48` constraints on draft guest delete `IconButton`.
   - `earnings_screen.dart:630-633`: Widen `_WindowChips` `minWidth` from `44dp` to `48dp`.
   - `fleet_map_sheet.dart:217-218`: Increase `Marker` touch box to `48x48` (`ShodashaTheme.minTarget`) while keeping the inner visual circle `38/46dp`.
   - `daily_sheet_screen.dart:347`, `customers_screen.dart:153, 1374`, `add_customer_sheet.dart:372`: Ensure `ChoiceChip`s meet `48dp` touch height (`MaterialTapTargetSize.padded` or `ConstrainedBox(minHeight: 48)`).
3. **Fix `1.35x` / `360dp` overflows & unreadable truncations:**
   - `stop_detail_screen.dart:746-768`: Replace `Row` of `Call customer` + `Navigate` with `Wrap(spacing: 8, runSpacing: 4)`.
   - `route_screen.dart:577-609`: Wrap `"Today's summary"` `Text` in `Expanded`/`Flexible` inside `_todaySummaryCard`.
   - `earnings_screen.dart:200-294, 307-328, 344-363`: Wrap chart/origin headers in `Expanded` and make KPI + `_MiniMetric` rows responsive (`Wrap` or `Expanded`) at `1.35x`.
   - `riders_screen.dart:566-654`: Move `Active` + `RiderFreshnessBadge` pills out of the squeezed `title` `Row` (place in `subtitle` wrap or below rider name) so rider name never collapses to `< 20dp`.
   - `daily_sheet_screen.dart:116-162, 781`: Stack Qty and Rate on narrow/scaled viewports or use `Wrap`, and widen `_CellStepper` value slot from `24dp` to `32dp`+.
   - `customers_screen.dart:759-787, 919-937` & `handover_sheet.dart:676-710`: Allow 2-line wrap or stack wide action buttons (`Mark Today's Jar` / `Mark Days Paid`, `Update`, `Complete Delivery`) at `1.35x` instead of `maxLines: 1` ellipsis.
   - `liquid_glass_nav_bar.dart:258-269`: Cap or scale nav bar label / allow `FittedBox(fit: BoxFit.scaleDown)` so `'Customers'` never clips to `'Custom…'` at `1.35x`.

### `P1` — Sheet Choreography, Sticky Footers, Concise Feedback & Dew/Ink Primitives
1. **Smooth multi-step & dynamic sheets:**
   - `packages/shodasha_ui/lib/src/widgets/app_sheet.dart:46-50, 157-173`: Add spring `sheetAnimationStyle` (`AppMotion.spring`) and `AnimatedSize` around `AppSheet` content.
   - `apps/vendor_app/lib/features/stops/handover_sheet.dart:312-398, 511-531, 605`: Wrap step switcher in `AnimatedSize`, swap static step pill for `DewPipeline`, wrap Udhaar/Cash field in `AnimatedSize`, and defer OTP focus until after transition.
   - `apps/vendor_app/lib/features/tracking/assign_rider_sheet.dart:108-223`: Wrap loading/error/list states in `AnimatedSize` + `AnimatedSwitcher`.
   - `apps/vendor_app/lib/features/customers/add_customer_sheet.dart:98-100, 416-422` & `stop_detail_screen.dart:285-371`: Move primary CTAs (`Save customer`, `Mark RTO`) into `AppSheet.footer` so keyboard entry never hides the submit button; add `AnimatedSize` around conditional fields in `customers_screen.dart:991-1069, 1245-1259` and eliminate double-pops (`1101-1102, 1314-1315, 1454-1455`) + 3-deep `showConfirmSheet` stacks (`1279, 1486`).
2. **Eliminate redundant/broken feedback & verbose banners:**
   - `vendor_shell.dart:240-244, 379-542`: Suppress `_OffDutyBanner` when Tab 0 is already showing `_OffDutyRouteLock` (keep the banner only on Tabs 1–4).
   - `sync_screen.dart:91-173`: Render `c.result` banner even when `c.queue.isEmpty && c.rejected.isEmpty` so post-sync outcome remains visible.
   - `profile_screen.dart:285-293, 518-528`: Remove duplicate `_profileNotice` when `showAppToast` fires on save.
   - `duty_screen.dart:231-255`: Add subtle `showAppToast` / Dew bead state transition when Duty switches ON.
   - `riders_screen.dart:438-482`: Collapse the permanent 3-line instructional card once `_riders.isNotEmpty`.
   - `placed_sheet.dart:39-40`: Keep `_PlacedSheet` open while `rows.length > 1`, popping only when the last order is accepted.
3. **Adopt `DewFlow`, `AppSwitch`, & Dew Bead Tone Discipline:**
   - Wire `DewFlow` into `DailySheetScreen` (`_FooterStat` `811-838` & `_CellStepper` `782`), `EarningsScreen` (`215-293, 479`), `HandoverSheet` (`165-181`), and `RouteScreen` (`600`).
   - Upgrade `AppSwitch` (`app_controls.dart:8-48`) to a Dew liquid-fill pill and replace raw `SwitchListTile.adaptive` in `handover_sheet.dart:499`, `add_customer_sheet.dart:275`, and `customers_screen.dart:982, 1046, 1416`.
   - Convert primary/money/danger CTAs from flat `AppButton` to `AppGradientButton` with semantic Dew tones (`green` for money/save/complete, `blue` for primary next/login, `red` for RTO/Stockout) in `daily_sheet_screen.dart:441`, `stop_detail_screen.dart:1005, 1035`, `customers_screen.dart:1271`, `vendor_code_screen.dart:448`.

### `P2` — Ink Chrome System, Icon Hue Discipline & Visual Polish
1. **Build & roll out Ink Chrome primitives in `shodasha_ui`:**
   - Create `InkBar` / `InkSegmentedBar` / `InkMenuCard` (paper `#FDFDFD` with hairline ring + inner bottom shade, sliding selection highlight, zero gloss/glow, `48dp` targets) to replace Material `ChoiceChip`s (`daily_sheet_screen.dart:347`, `customers_screen.dart:153`), `_WindowChips` (`earnings_screen.dart:607`), and stacked `SegmentedButton`s (`customers_screen.dart:1155-1244`).
2. **Enforce Ink per-sibling vivid icon hues & remove duplicates:**
   - `more_hub_screen.dart:123, 146, 165, 184`: Assign distinct vivid hues per row icon (Sync, Support, Profile, WhatsApp, Logout) and replace duplicate `Icons.support_agent_outlined` on WhatsApp Help (`line 184`) with `Icons.chat_rounded`.
   - `route_screen.dart:169-189`, `customers_screen.dart:113-126`, `earnings_screen.dart:78-91`, `riders_screen.dart:353-375`: Give `BubbleIconGroup` actions distinct semantic icon hues and Ink-bar styling.
3. **Polish secondary screens & token hygiene:**
   - `fleet_map_sheet.dart:177-279`: Preserve `FlutterMap` state on map/list toggle and animate `selected` `RiderLiveCard` entrance/exit.
   - `stop_detail_screen.dart:1024-1033`: Add loading/busy state while `issueCancelOtp` is in flight.
   - `vendor_code_screen.dart:133-158`: Surface error toast if `canLaunchUrl` fails.
   - `cascade.dart:60-64`: Guard `CascadeScope._maybeStart` with `MediaQuery.disableAnimationsOf(context)`.
   - Replace flat grey chips (`customers_screen.dart:367, 1551`) with white Dew glass badges (`AppGlassTone.white`), and migrate legacy `ShodashaTheme.emerald*` aliases across `apps/vendor_app/lib` to explicit `blue*` / `green*` tokens.
   - Fix `AppToast` `reverseCurve: Curves.easeIn` (`app_toast.dart:162`) to `AppMotion.easeOut`.
