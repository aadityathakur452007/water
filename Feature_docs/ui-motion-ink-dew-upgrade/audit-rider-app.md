# `apps/rider_app` — Dew + Ink UI & Motion Upgrade Audit

**Target App:** `apps/rider_app` (16 Dart files in `apps/rider_app/lib/`)  
**Shared Design Package:** `packages/shodasha_ui` (`AppMotion`, `AppGlassTone`, `AppGradientButton`, `AppButton`, `AppSwitch`, `AppStepper`, `DewFlow`, `DewPipeline`, `AppSheet`, `showAppToast`, `LiquidGlassNavBar`, `LiquidGlassCard`, `LiquidGlassIcon`, `BubbleIconGroup`)  
**Text-Scale Envelope:** `0.85x–1.35x` clamped in `apps/rider_app/lib/main.dart:122-125`, tested against `360dp` narrow phone width.

---

## Complete File Inventory (`apps/rider_app/lib/`)

| # | File | Role |
|---|---|---|
| 1 | `apps/rider_app/lib/main.dart` | App root, `textScaler` clamp (`0.85–1.35`), `ShodashaGlassHost`, auth gate |
| 2 | `apps/rider_app/lib/core/api_client.dart` | HTTP / WS client for rider route, PoD, customers, Money POS, tracking |
| 3 | `apps/rider_app/lib/features/auth/login_screen.dart` | Welcome hero, 3-field rider sign-in form, rate-limit timer, help sheet |
| 4 | `apps/rider_app/lib/features/shell/rider_shell.dart` | 4-tab `IndexedStack`, `LiquidGlassNavBar`, duty toggle, 45s route + badge poll |
| 5 | `apps/rider_app/lib/features/delivery/delivery_screen.dart` | Today's route list, progress card, Pending/Completed tabs, stop cards |
| 6 | `apps/rider_app/lib/features/delivery/widgets/delivery_badges.dart` | `_FilterTab` and `_Badge` parts for `DeliveryScreen` |
| 7 | `apps/rider_app/lib/features/delivery/widgets/handover_mode.dart` | `HandoverMode` enum + `resolveHandoverMode()` pure resolver |
| 8 | `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart` | `PodSheet` (handover/cancel modes), `_openRiderPaymentDaysSheet` nested sheet |
| 9 | `apps/rider_app/lib/features/customers/rider_customers_screen.dart` | Vendor customer directory, search/chips, Quick Deliver & guest sale sheet |
| 10 | `apps/rider_app/lib/features/money/rider_money_controller.dart` | `RiderMoneyController`, `RiderMoneySummary`, `RiderMoneyCustomer`, receipts |
| 11 | `apps/rider_app/lib/features/money/rider_money_screen.dart` | Money POS KPIs, filter pills, customer rows, receipts, `_CollectDuesSheet` |
| 12 | `apps/rider_app/lib/features/shift/shift_screen.dart` | Duty toggle card, tracking card embed, progress stats, account/logout |
| 13 | `apps/rider_app/lib/features/tracking/location_buffer.dart` | SharedPrefs FIFO ring buffer (`maxEntries = 100`) |
| 14 | `apps/rider_app/lib/features/tracking/permission_primer_sheet.dart` | `showLocationPrimerSheet`, `TrackingStatusCard`, `TrackingStatusPill` |
| 15 | `apps/rider_app/lib/features/tracking/tracking_service.dart` | `RiderTrackingController`, foreground service, WS + HTTP ping loop |
| 16 | `apps/rider_app/lib/features/tracking/tracking_state.dart` | `RiderTrackingState`, `RiderTrackingSnapshot` copy (`title` / `subtitle`) |

---

## 1. Sheet Height Jumps & Multi-Step Transitions

### 1.1 `PodSheet` (`apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart`)

- **Abrupt height snap & center-aligned float on Handover ↔ Cancel switch (`pod_sheet.dart:190-216`):**
  ```dart
  return AppSheet(
    title: _sheetMode == _PodSheetMode.handover
        ? 'Doorstep handover'
        : 'Cancel stop',
    onClose: busy ? null : () => Navigator.of(context).pop(),
    footer: _sheetMode == _PodSheetMode.handover
        ? AppGradientButton(label: 'Verify & Complete', ...)
        : AppButton(label: busy ? 'Cancelling…' : 'Confirm Cancel', kind: AppButtonKind.danger, ...),
    child: AnimatedSwitcher(
      duration: reduceMotion ? Duration.zero : AppMotion.normal,
      switchInCurve: AppMotion.easeOut,
      switchOutCurve: AppMotion.easeOut,
      child: _sheetMode == _PodSheetMode.handover
          ? _buildHandoverView(...)
          : _buildCancelView(...),
    ),
  );
  ```
  1. `AppSheet` (`packages/shodasha_ui/lib/src/widgets/app_sheet.dart:108-119`) wraps `child` in `Flexible(child: SingleChildScrollView(...))` with **no `AnimatedSize`**. Because `pod_handover` (~650–800dp) is more than double the height of `pod_cancel` (~320dp), toggling `_sheetMode` snaps the sheet height immediately and leaves `pod_cancel` vertically centered inside `AnimatedSwitcher`'s default `Stack(alignment: Alignment.center)` until `pod_handover` finishes fading out at `220ms`, at which point the sheet snaps again.
  2. `AppSheet.footer` swaps `AppGradientButton` ↔ `AppButton` instantaneously without transition, and `title` snaps without `AnimatedSwitcher`.

- **Un-animated Cash Field & Udhaar Toggle Jump (`pod_sheet.dart:662-756`):**
  - Checking `_cashReceived` (`pod_sheet.dart:662-677`) or toggling `SwitchListTile.adaptive` (`pod_sheet.dart:736-753`) inserts/removes the `Cash collected (₹)` `TextField` (`pod_sheet.dart:704-731`) with a bare `if (_cashReceived && !_unpaidToday)` branch. That causes an instant ~88dp vertical jump inside the sheet, whereas `_errorBanner` in the same file (`pod_sheet.dart:772-780, 877-885`) *does* use `AnimatedSize(180ms)`.

- **Keyboard Squeeze on OTP & Cash Inputs (`pod_sheet.dart:404-449, 706-730, 823-843`):**
  - `AppSheet` (`app_sheet.dart:41-49`) caps height at `mqHeight - keyboardInset - topPad - 16.0`. On a 640dp phone with a ~280dp numeric keyboard, usable sheet height drops to ~310dp; after the `AppSheet` header (~72dp) and sticky footer (~85dp), only ~153dp remains for scroll content. The OTP field (`fontSize: 28` at `pod_sheet.dart:416`) plus surrounding cards require manual scrolling to inspect the cash section or `Cancel stop instead`, and `DropdownButtonFormField<String>` (`pod_sheet.dart:845-876`) opens an un-anchored Material popup menu over a squeezed sheet.

- **Stacked Modal Sheet in `_openRiderPaymentDaysSheet` (`pod_sheet.dart:763-770, 945-1078`):**
  - Tapping `OutlinedButton.icon('Mark Days Paid (Weekly / Monthly)')` (`pod_sheet.dart:765-769`) opens a *second* `showAppSheet` (`pod_sheet.dart:962`) over `PodSheet`.
  - **Missing sticky footer (`pod_sheet.dart:1036-1069`):** `AppGradientButton('Save payment')` is inline inside `Column`, so opening the numeric keyboard on `daysCtrl` / `cashCtrl` pushes the save button toward/under the fold.
  - **Missing `AnimatedSize` on `sheetError` (`pod_sheet.dart:1028-1034`):** Inline `Text(sheetError!)` snaps layout on error.
  - **Stale cash recalculation bug (`pod_sheet.dart:1023-1026`):** Toggling `settleDues` (`SwitchListTile.adaptive`) does **not** update `cashCtrl.text`, even though `daysCtrl.onChanged` (`pod_sheet.dart:985-994`) recalculates `cashCtrl.text` using `settleDues`.
  - **Toast collision (`pod_sheet.dart:1054-1057`):** Pops `sCtx` and calls `showAppToast(context, 'Payment days recorded')` while `PodSheet` is still mounted; `app_toast.dart:61` positions the toast at `bottomInset + 80.0`, directly overlapping `PodSheet`'s sticky `Verify & Complete` footer.

### 1.2 Quick Deliver Sheet (`apps/rider_app/lib/features/customers/rider_customers_screen.dart:116-327`)

- **No sticky `AppSheet.footer` (`rider_customers_screen.dart:148-322`):** `AppButton` (`rider_customers_screen.dart:260-319`) sits at the bottom of `child: Column(...)` instead of `footer:`. When `isGuest == true` and the keyboard opens for `Guest / Shop name` (`rider_customers_screen.dart:158-164`), the primary CTA gets pushed below the visible scroll viewport.
- **Un-animated validation jump (`rider_customers_screen.dart:249-258`):** `if (sheetError != null)` renders bare `Text` with no `AnimatedSize`.
- **Generic Material controls instead of Dew primitives:** Uses `SegmentedButton<String>` (`rider_customers_screen.dart:178-185, 238-248`) and hand-rolled `IconButton` + static `Text('$qty')` / `Text('$empties')` (`rider_customers_screen.dart:195-235`) instead of `AppStepper` (`packages/shodasha_ui/lib/src/widgets/app_controls.dart:52-182`) and Dew/Ink pill controls.

### 1.3 `_CollectDuesSheet` (`apps/rider_app/lib/features/money/rider_money_screen.dart:778-1039`)

- **Bypasses `AppSheet` completely (`rider_money_screen.dart:841-1037`):**
  ```dart
  return SafeArea(
    child: SingleChildScrollView(
      padding: EdgeInsets.fromLTRB(
        AppSpacing.lg,
        AppSpacing.md,
        AppSpacing.lg,
        AppSpacing.lg + MediaQuery.viewInsetsOf(context).bottom,
      ),
      child: Column(...)
  ```
  1. **No drag handle** (`AppSheet` provides the `40×4` pill handle at `app_sheet.dart:64-76`).
  2. **No `maxHeight` guard:** Unlike `AppSheet` (`app_sheet.dart:41-49`), opening the keyboard with 3 fields (`_amountCtrl`, `_codeCtrl` when `_needsCode`, `_noteCtrl`) plus preset `ActionChip`s (`rider_money_screen.dart:939-959`) allows the sheet to stretch all the way to the top `SafeArea`.
  3. **No sticky `footer`:** `AppButton('Confirm Cash ...')` (`rider_money_screen.dart:1005-1033`) scrolls out of reach behind the keyboard and uses label swap (`'Recording…'`) with `onPressed: null` instead of `AppButton(..., busy: widget.controller.submitting)` or `AppGradientButton`.
  4. **No `AnimatedSize` on `_sheetError` (`rider_money_screen.dart:993-1003`):** Error text snaps layout height.

### 1.4 Location Primer Sheet (`apps/rider_app/lib/features/tracking/permission_primer_sheet.dart:36-98`)

- Uses `AppSheet` (`permission_primer_sheet.dart:39-95`), **but omits `footer:`** — `AppGradientButton('Continue & Allow Location')` (`permission_primer_sheet.dart:88-92`) is inline inside `child`. At `1.35x` text scale on a `360dp` screen, the multi-line OEM battery bullet pushes the primary CTA near or below the fold.

### 1.5 Login Help Sheet & Auth Mode Switch (`apps/rider_app/lib/features/auth/login_screen.dart`)

- **Help sheet (`login_screen.dart:169-209`):** Uses `AppSheet` without `footer:`; `Call Support` + `Message on WhatsApp` sit inside `child`, and `_launch` runs *after* `Navigator.of(ctx).pop()` (`login_screen.dart:192-193, 202-203`).
- **Welcome ↔ Form switch (`login_screen.dart:245-259`):** `AnimatedSwitcher` crossfades views inside a `SingleChildScrollView` whose scroll offset is not reset on mode change; `_errorPanel` (`login_screen.dart:525-533`) properly uses `AnimatedSize(180ms)`.

---

## 2. Verbose Success Cards, Banners & Toasts

### 2.1 PoD & Stop-Card Feedback (`delivery_screen.dart`, `pod_sheet.dart`)

| Surface | Location | Current Copy / Pattern | Issue | Compact Dew + Ink Replacement |
|---|---|---|---|---|
| PoD completion toast | `delivery_screen.dart:96-100` | `'Delivery marked as completed'` | Generic; drops customer/cash/jar context | `'Delivered · ₹280 cash'` or `'Delivered · 2 jars'` (≤ 5 words) |
| PoD cancel toast | `delivery_screen.dart:104-108` | `'Order cancelled and returned to stock'` | Wordy; uses blue `info` tone | `'Stop cancelled · Stock updated'` |
| Delivered card footer | `delivery_screen.dart:622-640` | `'Delivered successfully'` | `'successfully'` is filler; omits cash/empties outcome | `'Delivered · 2 empties'` (green check bead) |
| Cancelled stop banner | `delivery_screen.dart:641-674` | `'Order cancelled — do not deliver. Return jar to vehicle stock.'` | ~68dp box, 10 words, em dash (`—`) | `'Cancelled · Return jar to vehicle'` (compact 1-line red pill) |
| Offline notice (`PodSheet`) | `pod_sheet.dart:379-393` | `'Offline customer — no OTP required'` | 48dp banner; em dash; duplicates stop badge | Compact white glass pill `'No OTP required'` next to header qty pill |
| Prepaid notice (`PodSheet`) | `pod_sheet.dart:550-582` | `'Paid Online (₹0 Cash) — Verify OTP only'` | Redundant 48dp green box with em dash | Inline status row `'Paid online · ₹0 cash'` |
| Monthly notice (`PodSheet`) | `pod_sheet.dart:585-633` | `'Monthly plan'` + `'Do NOT collect daily cash — ₹0 due today'` | 72dp 2-line box with em dash | Single concise line: `'Monthly plan · ₹0 due today'` |
| Cancel prompt (`PodSheet`) | `pod_sheet.dart:814-821` | `'Ask your vendor for the 4-digit cancellation OTP before cancelling this stop.'` | 12 words duplicating field label below | `'Enter vendor 4-digit cancel OTP'` |

### 2.2 Quick Deliver Feedback & Post-Submit Reload (`rider_customers_screen.dart`)

- **Vague toast (`rider_customers_screen.dart:295-300`):** `'Synced with vendor ledger'` hides *who* and *how much* was delivered. Replace with `'${qty}× 20L · ${pmode == 'udhaar' ? '₹$totalRs Udhaar' : '₹$totalRs cash'}'`.
- **Full-screen spinner flash after Quick Deliver (`rider_customers_screen.dart:49-52, 301, 412-413`):** `_load()` unconditionally sets `_loading = true`, replacing the entire customer list with `Center(child: CircularProgressIndicator())` right after the toast fires! Violates Doherty threshold (`< 400ms` perceived continuity). Add a `silent: true` path (matching `RiderMoneyController.load(silent: true)`) so existing cards remain visible while refreshing in the background.

### 2.3 Money POS Receipts, KPIs & Notices (`rider_money_screen.dart`)

- **Off-duty banner (`rider_money_screen.dart:166-196`):** `'You are Off Duty. Switch On Duty in the Shift tab to collect cash.'` (13 words, static container, not tappable). Meanwhile `DeliveryScreen` has **no** off-duty banner at all (only subtitle `'$riderName · Off duty'` at `delivery_screen.dart:146` and a toast when tapping `Mark Delivered` at `delivery_screen.dart:82-88`). Unify into a compact, tappable Dew white/warning pill `'Off duty · Tap to start shift'` that navigates directly to Shift (`onOpenShift`).
- **Sheet dues banner (`rider_money_screen.dart:896`):** `'Verified server pending dues (max allowed)'` uses backend jargon (`"server"`). Replace with `'Pending dues'`.
- **Collection toast (`rider_money_screen.dart:93-99`):** `'Cleared ${formatInr(col)} cash dues for ${customer.name}'` → tighten to `'${formatInr(col)} collected · ${customer.name} clear'` / `'${formatInr(col)} collected · ${formatInr(rem)} left'`.
- **Receipt subtitle (`rider_money_screen.dart:423-430`):** `'Collected by ${rec.collectorName} · 4-digit code verified'` → `'${rec.collectorName}'` + compact green `'Code verified'` badge so receipts stay single-line on 360dp.

### 2.4 Duty Toggle, Primer & Tracking Status Cards (`shift_screen.dart`, `permission_primer_sheet.dart`, `tracking_state.dart`)

- **Primer sheet (`permission_primer_sheet.dart:46-86`):** 83 words across an intro paragraph and 3 dense bullets (`'Set Battery Usage to Unrestricted in Android Settings on Xiaomi/Vivo/Oppo devices so GPS does not sleep.'`). Trim to 3 scannable icon rows (≤ 8 words each).
- **Tracking pill (`permission_primer_sheet.dart:206-278`, `delivery_screen.dart:155-159`):** Always rendered on `DeliveryScreen` (`~56dp` vertical footprint) even for passive states (`shiftActive`, `trackingStopped`, `deliveryCompleted`). Collapse passive states into a compact `DeliveryScreen` header status bead and reserve the full tappable alert strip for actionable/degraded states (`snap.needsAction`, `connectionInterrupted`, `locationStale`).
- **Background-permission tip (`permission_primer_sheet.dart:184-197`):** `'Tip: Allow location All the time for locked screen'` wraps onto 2+ lines inside `TextButton.icon`; replace with concise `'Allow "All the time" location'` + chevron.
- **Duty confirmation (`shift_screen.dart:30-43`):** `'You will pause delivery actions until you switch back on duty.'` — skip confirmation when `pending == 0`, and when `pending > 0` state exact count: `'${summary['pending']} pending stops remain.'`

---

## 3. Badge & Filter Transition Continuity + `1.35x` Overlap & `48dp` Checks

### 3.1 `< 48dp` Touch Targets & Missing `HitTestBehavior.opaque`

| Location | Element | Current Size / Behavior | Status | Fix |
|---|---|---|---|---|
| `rider_money_screen.dart:538-544` | `_FilterChipPill` | `BoxConstraints(minHeight: 40)` inside `InkWell` | **FAIL (< 48dp)** | Raise `minHeight` to `ShodashaTheme.minTarget` (`48.0`), add `Semantics(button: true, selected: selected)` |
| `rider_money_screen.dart:721-734` | `FilledButton.icon` (`Collect Cash`) | `minimumSize: Size(128, 44)` | **FAIL (44dp visual < 48dp)** | Use `48dp` minimum height (via Dew `AppGradientButton` / `minHeight: 48`) |
| `pod_sheet.dart:660-703` | Cash received checkbox row | Only `Checkbox` (`pod_sheet.dart:662`) is clickable; label text is dead | **FAIL (small target / dead row)** | Wrap full `Row` in `GestureDetector(behavior: HitTestBehavior.opaque)` or `InkWell` with `minHeight: 48` |
| `rider_customers_screen.dart:195-235` | Qty & Empties `-` / `+` buttons | Bare `IconButton` without explicit `48dp` box or `tooltip` | **WARN** | Replace with `AppStepper` (`app_controls.dart:52-182`, guarantees `48×48` + `DewFlow` + haptics) |
| `rider_customers_screen.dart:399-403` | `ChoiceChip` filter strip | M3 default `32dp` visual height | **WARN** | Replace with unified Ink segmented pill bar (`minHeight: 48`) |
| `delivery_screen.dart:481-501` & `pod_sheet.dart:291-297` | `SkyBubbleIconButton` (`size: 40` / `38`) | Visual `38–40dp`, padded to `48dp` inside `BubbleIconButton` (`liquid_glass.dart:269`) | **PASS (hit), WARN (spacing)** | `SizedBox(width: 8)` leaves 0dp between hit boxes; group `Navigate` + `Call` in `BubbleIconGroup` (`48×48` each) |
| `delivery_badges.dart:17-51` | `_FilterTab` | `HitTestBehavior.opaque` + `minHeight: 48` | **PASS** | Add `Semantics(button: true, selected: active)` |
| `rider_money_screen.dart:239-245` | Search clear `IconButton` | `48×48` M3 `suffixIcon` | **PASS** | Add `tooltip: 'Clear search'` |

### 3.2 `1.35x` Text Scale & `360dp` Width Clipping / Overlap Audit

1. **`RiderMoneyScreen` Customer Name + Tag Pill Row (`rider_money_screen.dart:607-643`):**
   ```dart
   Row(
     children: [
       Flexible(child: Text(customer.name, overflow: TextOverflow.ellipsis, ...)),
       const SizedBox(width: 6),
       if (isRequested)
         _TagPill(text: 'Pickup requested · Code', ...),
     ],
   )
   ```
   **Critical P0 clipping bug:** At `360dp` width (`328dp` inside `16dp` outer padding, `300dp` inside `14dp` card padding), after the right-hand price column (`~75dp`) + `10dp` gap, only `215dp` remains. At `1.35x` scale, `'Pickup requested · Code'` (`10.5sp * 1.35 = 14.2sp w700`) spans `~185dp`, squeezing `customer.name` down to **`~24dp` (`"Ra..."`)**! Move `_TagPill` into a `Wrap` below the name or on the card's metadata line.

2. **`RiderCustomersScreen` Page Header (`rider_customers_screen.dart:345-362`, `liquid_glass.dart:195-219`):**
   - `RiderPageHeader` enforces `maxLines: 1, overflow: TextOverflow.ellipsis` on `26sp` title (`35.1sp` at `1.35x`). Beside the 2-action `BubbleIconGroup` (`97dp` + `12dp` gap), `'Vendor customers'` gets only `203dp` on `360dp` phones and **truncates to `'Vendor cus...'`**. Subtitle `'${_customers.length} synced · OTP-less offline ready'` also `maxLines: 1` truncates at `1.35x`. Shorten copy (`'Customers'` / `'${_customers.length} synced'`) and allow `maxLines: 2` on `RiderPageHeader` title/subtitle when scaled.

3. **`DeliveryScreen` Progress Card `Wrap` Bug (`delivery_screen.dart:253-306`):**
   - `Column(crossAxisAlignment: CrossAxisAlignment.start)` wraps `Wrap(alignment: WrapAlignment.spaceBetween)`. Because `Column` gives `Wrap` loose width constraints, `Wrap` shrink-wraps to its children's intrinsic width — **`WrapAlignment.spaceBetween` does nothing** (`'0 of 12 delivered'` and `'12 remaining'` sit cramped together on the left). Wrap in `SizedBox(width: double.infinity, child: Wrap(...))` or `Row` + `Wrap` fallback.

4. **`DeliveryScreen` `_FilterTab` & CTA Truncation (`delivery_screen.dart:325-345, 704-708`, `delivery_badges.dart:39-48`, `app_gradient_button.dart:248-249`):**
   - `'Completed (12)'` at `1.35x` (`13.5 * 1.35 = 18.2sp w700`) inside `(312 - 8) / 2 = 152dp` (`128dp` inner) **truncates** (`maxLines: 1`) to `'Completed (1...'`.
   - `'Mark Delivered (No OTP)'` inside `AppGradientButton` (`maxLines: 1` at `app_gradient_button.dart:248`, `214dp` text width after pill circle icon) **truncates** to `'Mark Delivered (No...'` at `1.35x`. Same for `AppButton('Quick Deliver (No OTP)')` at `rider_customers_screen.dart:588`. Keep button labels to 2 words (`'Mark Delivered'`, `'Quick Deliver'`) and put `'No OTP'` in a white Dew badge.

5. **`DeliveryScreen` Stop Card `_Badge` Multi-Line Pill (`delivery_screen.dart:574`, `delivery_badges.dart:81-92`):**
   - `Flexible(child: Text(label, overflow: TextOverflow.ellipsis))` has **no `maxLines: 1`**. Long labels like `'Collect ₹1200 (₹200 + ₹1000 dues)'` wrap inside a `borderRadius: 999` pill at `1.35x`, creating an awkward tall capsule. Add `maxLines: 1` and shorten copy to `'Collect ₹1,200 (₹200 + ₹1,000)'` or split into a clean two-part metric line.

6. **`RiderMoneyScreen` KPI Tile Clipping & Unequal Heights (`rider_money_screen.dart:199-230, 481-519`):**
   - Each tile has `~132dp` inner width on `360dp` screens. At `1.35x`, `caption` (`'Dues ₹1,250 · Stops ₹640'`, `maxLines: 1`) truncates (`'Dues ₹1,250 · ...'`). Use `maxLines: 2` or 2 short lines, and wrap the `Row` in `IntrinsicHeight` (`CrossAxisAlignment.stretch`) so the two KPI cards share identical bottom edges (Dew §9 rule 3).

7. **`RiderMoneyScreen` Paid-Today + Action Row (`rider_money_screen.dart:706-736`):**
   - Putting `Expanded(Text('Paid today: ₹200 cash'))` in the same `Row` as `FilledButton.icon('Collect & Verify')` leaves only `~105dp` for the text at `1.35x`. Move `Paid today` note into the metadata row above or allow `Wrap`.

8. **`LiquidGlassNavBar` Tab Labels & Badges (`liquid_glass_nav_bar.dart:47, 231-319`):**
   - On `360dp`, each of the 4 tabs gets `86dp`. `'Customers'` (`11.5sp * 1.35 = 15.5sp w700`) measures `~80–84dp`, near truncation. And `_NavBadge` (`top: -4, right: -9`) scales up with `1.35x` font scaling inside a fixed `64dp` bar where active items also translate `-0.05` (`-2.2dp`) and scale `1.12`. Clamp badge `textScaler` inside `_NavBadge` (`MediaQuery.withClampedTextScaling(maxScaleFactor: 1.1)`) and test `'Customers'` at `1.35x` (or use `MediaQuery.withClampedTextScaling(maxScaleFactor: 1.15)` on bottom nav labels, matching iOS tab bar norms).

### 3.3 Badge & Filter Transition Continuity

1. **`RiderShell` Badges (`rider_shell.dart:297, 308`, `liquid_glass_nav_bar.dart:279-319`):**
   - `_NavBadge` snaps in/out abruptly (`if (count <= 0) return child;`) and hardcodes `ShodashaTheme.danger` (red) for **both** Route `pendingCount` (routine workload, not an error!) and Money `_moneyRequestCount`. Add `AnimatedScale`/`FadeTransition` (`scale: 0.92 → 1.0`, `AppMotion.normal`), `DewFlow` for digit rolls, and per-item `AppGlassTone` (`blue`/`white` for Route pending, `red`/`green` for Money pickup requests).
2. **`DeliveryScreen` Progress Bar & Filter Switch (`delivery_screen.dart:310-317, 348-399`):**
   - `LinearProgressIndicator(value: ...)` snaps without tweening on delivery completion. Wrap in `TweenAnimationBuilder<double>` (`AppMotion.flow`, `AppMotion.spring`).
   - Switching `Pending` ↔ `Completed` swaps `visibleStops` with zero transition. Wrap list content in a top-aligned `AnimatedSwitcher` (`AppMotion.normal`, `AppMotion.easeOut`).
3. **`RiderMoneyScreen` Filters & Empty Collapse (`rider_money_screen.dart:250-294, 333-364`):**
   - `_FilterChipPill` has no `AnimatedContainer`, no press scale (`0.97`), no `HapticFeedback.selectionClick()`, and static count strings. When a filter yields 0 customers, `SliverToBoxAdapter` collapses to ~48dp, causing `"Today's Cash Dues Receipts"` below to jump upward. Keep a calm empty `LiquidGlassCard` with consistent vertical rhythm.
4. **`RiderCustomersScreen` Badge Inconsistency (`rider_customers_screen.dart:544-585`):**
   - Renders `Vendor · No OTP`, `Plan active`, `Held $held`, and `₹$dues due` as bare unstyled `Text` spans in a `Wrap`, whereas `DeliveryScreen` uses `_Badge` and `RiderMoneyScreen` uses `_TagPill`. Unify onto one shared Dew pill component (`white` bead for neutral counts/origin, `green` for active plan, `amber/red` for dues).

---

## 4. Dew Beads vs Ink Chrome, Icons & Motion

### 4.1 Dew Glass Beads vs Ink Chrome Placement Map

> **Dew law:** Colour only arrives as a glass bead (`blue`, `green`, `red` + `white` for neutral facts); surfaces stay calm matte `#FFFFFF` (`LiquidGlassCard`, outer radius `20dp`, `≤ 8` hue beads in view).  
> **Ink law:** Chrome is one body of paper ink (`#FDFDFD` in light mode, hairline ring, pooled bottom shade), sliding active highlight instead of blinking, panels anchored to triggers, vivid distinct icon hues per sibling.

| Screen / Component | Element | Dew Bead or Ink Chrome | Exact Spec |
|---|---|---|---|
| `DeliveryScreen` | `Mark Delivered` CTA (`delivery_screen.dart:704`) | **Dew Bead (`blue`)** | `AppGradientButton(tone: AppGlassTone.blue, label: 'Mark Delivered')`; move `No OTP` to a white Dew card badge |
| `DeliveryScreen` | Stop card `Navigate` + `Call` (`481-501`) | **Ink Chrome (`BubbleIconGroup`)** | Paper white capsule (`48×48` each), engraved seam; vivid sibling icons: `blue` Navigate, `greenDark` Call |
| `DeliveryScreen` | Stop card neutral badges (`532-558`) | **Dew Bead (`white`)** | `20L Cane`, `Vendor · No OTP`, `Lift` → white Dew beads (`AppGlassTone.white`); reserve hue beads only for cash due (`Collect ₹X`) / status |
| `DeliveryScreen` | `TrackingStatusPill` (`155-159`) | **Dew Status Bead** | `green` when transmitting, `red` when permission/GPS fix needed, collapsed into header `white` bead when idle/stopped |
| `PodSheet` | `Verify & Complete` / `Confirm Cancel` (`196-206`) | **Dew Bead (`green`/`blue` vs `red`)** | `AppGradientButton(tone: AppGlassTone.green)` when cash verified/ready (or `blue` default); `AppGradientButton(tone: AppGlassTone.red)` in cancel mode |
| `PodSheet` | Empties stepper (`494-543`) | **Dew `AppStepper`** | Reuse `AppStepper` (`app_controls.dart:52`) with `DewFlow` capsule + `48dp` buttons |
| `RiderCustomersScreen` | Card CTA (`587-591`) | **Dew `white` / secondary `AppButton`** | Keep white/secondary on list cards so >8 hue beads never appear simultaneously |
| `RiderCustomersScreen` | Sheet `Confirm Delivery` (`260`) | **Dew Bead (`green` / `blue`)** | `AppGradientButton(tone: payment == 'cash' ? AppGlassTone.green : AppGlassTone.blue)` in `AppSheet.footer` |
| `RiderMoneyScreen` | KPI tiles (`202-228`) | **Calm White Surface + Dew Icon Bead** | Remove tinted green/blue surface fills (`#F0FDF4`, `#EFF6FF` violate Dew §1); use white `LiquidGlassCard` + `LiquidGlassIcon` (`green` / `blue`) + `DewFlow` |
| `RiderMoneyScreen` | `Collect Cash` / `Collect & Verify` (`721-734`) | **Dew Bead (`green` / `blue`)** | Replace `FilledButton` (`44dp`) with `48dp` Dew bead CTA (`green` for `Collect & Verify`, `blue` for `Collect Cash`) |
| `RiderMoneyScreen` | `Pickup requested · Code` pill (`621-627`) | **Dew Bead (`green`)** | `AppGlassTone.green` pill; `Unpaid` = `white`/amber; `Paid today` = `white` + green check |
| `ShiftScreen` | Duty control (`146-163`) | **Dew `AppSwitch` + Bead Icon** | Replace dual full-width buttons with `AppSwitch(activeColor: ShodashaTheme.greenDark)` on the duty card + `Dew` icon bead (`green` on duty, `white` off duty) |
| All 3 list screens | Segmented / Filter bars (`delivery:325`, `customers:387`, `money:250`) | **Ink Paper Segmented Bar** | One shared Ink paper rail (`#FDFDFD`, `1px` `black 9%` ring, `48dp` height) with a sliding active highlight (`AppMotion.spring`) & `DewFlow` counts |
| `RiderShell` | `LiquidGlassNavBar` (`286-316`) | **Ink Chrome + Dew Tab Badges** | Keep `LiquidGlassNavBar` water-fill icons; upgrade `_NavBadge` to white/blue Ink pill (Route) vs red/green Dew bead (Money) |

### 4.2 Motion, `DewFlow` & `disableAnimationsOf` Audit (Before / After / Why)

| Before | After | Why |
|---|---|---|
| `PodSheet` `AnimatedSwitcher` (`pod_sheet.dart:208-215`) swaps `pod_handover` and `pod_cancel` with default center-aligned `FadeTransition` and no `AnimatedSize` | Wrap `AnimatedSwitcher` (`layoutBuilder` with `Alignment.topCenter`, `AppMotion.normal`, `AppMotion.easeOut`) inside `AnimatedSize(duration: AppMotion.responsive(ctx, AppMotion.normal), curve: AppMotion.spring)` and animate `AppSheet.footer` with matching crossfade | Prevents abrupt sheet height snap and mid-air vertical centering jump when switching between handover and cancel modes |
| `PodSheet` cash `TextField` (`pod_sheet.dart:704-731`) and `QuickDeliver` / `CollectDues` / `PaymentDays` error texts (`customers:249`, `money:993`, `pod:1028`) appear with raw `if (...)` | Wrap conditional form fields and error banners in `AnimatedSize(duration: AppMotion.responsive(ctx, Duration(milliseconds: 180)), curve: AppMotion.easeOut)` + `AnimatedOpacity` | Eliminates jarring vertical snaps inside modal sheets when checkboxes or validation errors toggle |
| `showAppSheet` (`app_sheet.dart:157-173`) uses default Material `showModalBottomSheet` curve without `sheetAnimationStyle` | Pass `sheetAnimationStyle: AnimationStyle(duration: AppMotion.responsive(ctx, AppMotion.slow), reverseDuration: AppMotion.responsive(ctx, AppMotion.normal), curve: AppMotion.spring)` | Gives every sheet weighted critically damped spring entry (`300ms`) and snappier exit (`220ms`) with zero overshoot and full `disableAnimationsOf` compliance |
| `DeliveryScreen` progress bar (`delivery_screen.dart:310-317`) passes raw `delivered / total` to `LinearProgressIndicator` (snaps instantly) | Wrap in `TweenAnimationBuilder<double>(tween: Tween(end: ratio), duration: AppMotion.responsive(ctx, AppMotion.flow), curve: AppMotion.spring)` | Smoothly pours progress bar fill (`420ms`) as deliveries complete |
| `RiderMoneyScreen` KPI amounts (`rider_money_screen.dart:204, 219`), `ShiftScreen` `_StatCell` (`shift_screen.dart:179-195`), `RiderCustomersScreen` qty/empties (`customers:199, 224`), `PodSheet` empties (`pod_sheet.dart:508`), and filter tab counts use plain `Text` / `AnimatedSwitcher` | Replace all changing numeric readouts (KPI `₹` totals, stop counts, `AppStepper` jar counts, tab badge counts) with `DewFlow` (`app_controls.dart` / `dew_flow.dart`, `420ms`, `AppMotion.spring`) | Dew rule: *"Every changing number rolls its digits"*; `DewFlow` already guards `MediaQuery.disableAnimationsOf(context)` and uses `tabularFigures` |
| `RiderCustomersScreen._load()` (`rider_customers_screen.dart:48-52`) unconditionally sets `_loading = true` after Quick Deliver, wiping the list to `CircularProgressIndicator` | Add `silent: true` reload path keeping existing list mounted, and animate updated card count/held values with `DewFlow` | Preserves spatial context and meets Doherty threshold (`< 400ms` visual continuity) after confirming counter-sales |
| `_FilterChipPill` (`rider_money_screen.dart:538-573`), `ChoiceChip` (`customers:399`), and `_FilterTab` (`delivery_badges.dart:23`) snap or recolor independently | Unify into an Ink sliding-indicator bar (`AnimatedPositioned` / `AnimatedAlign` indicator at `AppMotion.responsive(ctx, AppMotion.normal)`, `AppMotion.spring`) + `0.97` press scale (`140ms`) | Ink rule: *"One highlight slides between rows; it never blinks from one to the next"* |
| `_NavBadge` (`liquid_glass_nav_bar.dart:279-319`) pops in/out at `count == 0 <-> 1` with zero transition | Animate badge entrance from `scale: 0.92, opacity: 0` (`AppMotion.responsive(ctx, AppMotion.normal)`, `AppMotion.easeOut`) and roll digits with `DewFlow` | Never animate from `scale(0)`; subtle `0.92 → 1.0` scale + opacity makes live badge updates feel cohesive |
| `RiderMoneyScreen`, `RiderCustomersScreen`, `ShiftScreen`, `TrackingStatusCard`, and `TrackingStatusPill` omit `MediaQuery.disableAnimationsOf` checks | Gate all new `AnimatedSize`, `AnimatedSwitcher`, `TweenAnimationBuilder`, and scale transitions via `AppMotion.responsive(context, ...)` | Guarantees zero travel/scale motion when `disableAnimationsOf(context)` is true while preserving instant state clarity |

---

## 5. Prioritized Action List (`P0`, `P1`, `P2`)

### P0 — Correctness, `1.35x` Overlap/Clipping, `48dp` Targets & Critical Sheet Bugs
1. **Fix `_CustomerMoneyRow` name squeezing/clipping at `1.35x` / `360dp`** — `apps/rider_app/lib/features/money/rider_money_screen.dart:607-643` (move `_TagPill('Pickup requested · Code')` out of the `Row` with `customer.name` into a `Wrap` or second metadata line).
2. **Raise `< 48dp` touch targets & fix dead checkbox row** —
   - `_FilterChipPill` `minHeight: 40` → `48.0` (`apps/rider_app/lib/features/money/rider_money_screen.dart:542`).
   - `_CustomerMoneyRow` `FilledButton.icon` `Size(128, 44)` → `minHeight: 48` Dew CTA (`apps/rider_app/lib/features/money/rider_money_screen.dart:732`).
   - `PodSheet` cash-collected row: make entire `Row` clickable (`HitTestBehavior.opaque`, `minHeight: 48`) instead of `Checkbox`-only (`apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart:660-703`).
3. **Migrate `_CollectDuesSheet` onto `AppSheet` with sticky `footer:`** — `apps/rider_app/lib/features/money/rider_money_screen.dart:778-1039` (restores drag handle, `maxHeight` keyboard guard, pinned `Confirm Cash` CTA, `busy` state, and `AnimatedSize` on `_sheetError`).
4. **Prevent `RiderCustomersScreen._load()` full-screen spinner wipe after Quick Deliver** — `apps/rider_app/lib/features/customers/rider_customers_screen.dart:48-71, 301` (add `silent: true` reload) + move `AppButton` into `AppSheet.footer` (`rider_customers_screen.dart:148-322`).
5. **Fix `PodSheet` nested `_openRiderPaymentDaysSheet` state/keyboard/toast bugs** — `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart:945-1078`:
   - Recalculate `cashCtrl.text` when `settleDues` toggles (`pod_sheet.dart:1023-1026`).
   - Move `Save payment` into `AppSheet.footer` (`pod_sheet.dart:1036-1069`).
   - Replace stacked modal `showAppSheet` (`pod_sheet.dart:962`) with an in-sheet mode (`_PodSheetMode.paymentDays`) or inline sub-view so toasts never collide behind/over `PodSheet`.
6. **Fix `DeliveryScreen` progress `Wrap` width & `1.35x` button/header truncations** —
   - Constrain `Wrap` to `double.infinity` (`apps/rider_app/lib/features/delivery/delivery_screen.dart:256`).
   - Shorten `'Mark Delivered (No OTP)'` → `'Mark Delivered'` (`delivery_screen.dart:705`), `'Quick Deliver (No OTP)'` → `'Quick Deliver'` (`rider_customers_screen.dart:588`), and `RiderPageHeader` `'Vendor customers'` (`rider_customers_screen.dart:346`) + allow multi-line scaling at `1.35x` (`packages/shodasha_ui/lib/src/widgets/liquid_glass.dart:196, 211`).
   - Add `maxLines: 1` to `_Badge` (`apps/rider_app/lib/features/delivery/widgets/delivery_badges.dart:82-91`) and `maxLines: 2` + `IntrinsicHeight` to `_PosKpiTile` (`apps/rider_app/lib/features/money/rider_money_screen.dart:199-230, 513`).

### P1 — Sheet Transitions, Dew + Ink Material & Motion Upgrades
7. **Smooth `PodSheet` Handover ↔ Cancel transitions & conditional cash field** — `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart:190-216, 704-731` (add `AnimatedSize` + top-aligned `AnimatedSwitcher` + `AppMotion.spring` footer crossfade + `AppSheet` `sheetAnimationStyle` in `packages/shodasha_ui/lib/src/widgets/app_sheet.dart:157-173`).
8. **Pin `footer:` on `showLocationPrimerSheet` & `_openHelp`** — `apps/rider_app/lib/features/tracking/permission_primer_sheet.dart:39-95`, `apps/rider_app/lib/features/auth/login_screen.dart:169-209`.
9. **Adopt existing `AppStepper`, `AppSwitch`, `AppGradientButton` tones & `DewFlow`** —
   - Replace hand-rolled steppers in `PodSheet` (`pod_sheet.dart:492-544`) and `QuickDeliver` (`rider_customers_screen.dart:195-235`) with `AppStepper`.
   - Upgrade `ShiftScreen` duty buttons (`apps/rider_app/lib/features/shift/shift_screen.dart:146-163`) to `AppSwitch` + Dew bead header; add `DewFlow` to `_StatCell` (`shift_screen.dart:179-195`).
   - Add `DewFlow` to `RiderMoneyScreen` KPIs (`rider_money_screen.dart:204, 219`), `TweenAnimationBuilder` to `DeliveryScreen` `LinearProgressIndicator` (`delivery_screen.dart:310-317`), and `AppGradientButton` tones (`green` for cash/verify, `red` for cancel, `blue` for standard).
10. **Apply Dew white-surface discipline & Ink segmented filter bar** —
    - Strip tinted surfaces on `RiderMoneyScreen` KPI tiles (`rider_money_screen.dart:211, 224`) to calm `#FFFFFF` `LiquidGlassCard` + `LiquidGlassIcon` bead.
    - Convert neutral `DeliveryScreen` `_Badge`s (`delivery_screen.dart:532-558`) and bare `RiderCustomersScreen` text metadata (`rider_customers_screen.dart:548-583`) into white Dew beads (`AppGlassTone.white`).
    - Group stop `Navigate` + `Call` buttons (`delivery_screen.dart:480-501`) into `BubbleIconGroup` with distinct vivid hues (`blue` / `greenDark`).
    - Unify `_FilterTab`, `ChoiceChip`, and `_FilterChipPill` onto one Ink sliding-highlight bar (`AppMotion.spring`).
11. **Trim verbose copy & enrich toast payloads** — `delivery_screen.dart:96-108, 622-674`, `pod_sheet.dart:379-393, 550-633, 814-821`, `rider_customers_screen.dart:295-300`, `rider_money_screen.dart:93-99, 166-196, 896`, `permission_primer_sheet.dart:46-86, 184-278`, `rider_shell.dart:183-189`.

### P2 — Polish, Nav Continuity & Accessibility Hardening
12. **Upgrade `_NavBadge` & `LiquidGlassNavBar` `1.35x` resilience** — `packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart:265-319` + `apps/rider_app/lib/features/shell/rider_shell.dart:293-310` (tone-separate Route pending vs Money requests, animate badge entrance `scale: 0.92 → 1.0`, clamp nav label/badge text scaling).
13. **Collapse passive `TrackingStatusPill` on `DeliveryScreen`** — `apps/rider_app/lib/features/tracking/permission_primer_sheet.dart:206-278`, `apps/rider_app/lib/features/delivery/delivery_screen.dart:155-159` (show full tappable strip only on `needsAction` / degraded states; move healthy state into a compact header bead).
14. **Unify `Icons.*_rounded` across `rider_app` & add `Semantics` to custom pills** — `rider_customers_screen.dart:197, 208, 223, 234`, `rider_money_screen.dart:178, 237, 244, 723`, `delivery_badges.dart:17-51`.
15. **Add `MediaQuery.disableAnimationsOf` (`AppMotion.responsive`) guards** across all new `RiderMoneyScreen`, `RiderCustomersScreen`, `ShiftScreen`, and `TrackingStatus*` animations, and fix `RiderMoneyScreen` empty-state height collapse (`rider_money_screen.dart:333-349`).
