# Master Spec — Shodasha Mobile UI, Motion, Dew & Ink Upgrade

**Status:** `approve` (Decisions A1–A4 locked; awaiting explicit user approval of this spec before implementation)  
**Target Packages & Apps:**
- `packages/shodasha_ui` & `packages/shodasha_core` ([audit-shared-ui-motion.md](file:///C:/Users/Hp/Water/Feature_docs/ui-motion-ink-dew-upgrade/audit-shared-ui-motion.md))
- `apps/user_app_donor` ([audit-customer-app.md](file:///C:/Users/Hp/Water/Feature_docs/ui-motion-ink-dew-upgrade/audit-customer-app.md))
- `apps/vendor_app` ([audit-vendor-app.md](file:///C:/Users/Hp/Water/Feature_docs/ui-motion-ink-dew-upgrade/audit-vendor-app.md))
- `apps/rider_app` ([audit-rider-app.md](file:///C:/Users/Hp/Water/Feature_docs/ui-motion-ink-dew-upgrade/audit-rider-app.md))

**Governing Skills:** `dew-taste`, `ink-taste`, `emil-design-eng`, `apple-design`, `review-animations`, `improve-animations`, `find-animation-opportunities`, `animate`, `unslop`, `ui-checklist`, `flutter-ui-essentials`, `mobile-native`, `design-basics`, `States.md`.

---

## 1. Design Direction & Grammar Split: Dew + Ink Harmony

To prevent "glass candy shop" overload (`dew-taste`) or flat dark-wall chrome (`ink-taste`), the three Flutter apps share **one disciplined visual contract**:

1. **Calm Neutral Surfaces (Canvas & Cards):**
   - Page ground `#F8FAFC` (`ShodashaTheme.bg`), content cards `#FFFFFF` (`ShodashaTheme.surface`), `radiusLg` (`20px` for Dew cards, `14px` for compact rows), `0.5–1px` neutral hairline `#E2E8F0`, soft neutral drop shadow.
   - **Zero** decorative page gradients (`SkyWaterBackdrop` washes, gradient cards like `LiquidGlassCard(tinted: true)`, gradient hero boxes, or pastel full-width green banners).
2. **Dew (`dew-taste`) — Liquid-Glass Beads Strictly Where the Eye Should Land:**
   - **Where Dew lives:** Primary/affirmative/destructive CTAs (`AppGradientButton`, primary/danger `AppButton`), `AppSwitch` (recessed well + clip-fill + white bead knob), `AppStepper` readout capsule (white bead), `DewPipeline` progress beads + recessed tube, `AppToast` pill, `AppBadge`, and active semantic `StatusPill`s.
   - **Three hue beads + white only:**
     - `blue` (`#0EA5E9` → `#0284C7`): Primary navigation/next action, in-progress/selected/info.
     - `green` (`#22C55E` → `#15803D`): Money/payment/delivery confirm, affirmative/live/paid/done.
     - `red` (`#EF4444` → `#B91C1C`): Destructive cancel/RTO/SOS, urgent/failed/dues alert.
     - `white` (`#FDFDFD` → `#E9E9ED`): Neutral facts (jar counts, `No OTP`, `RO + UV`, `20L`, `Default`, `Paid today`), secondary controls, knobs.
   - **5-layer bead recipe (`DewBeadSurface`):** (1) `face` vertical/radial gradient + `0.75px` `spec.edge` hairline + tinted drop shadow (neutral black on white/dark); (2) `glass` bottom cyan-shifted light pool + bright inner rim; (3) **radial** top half `gloss` (never a hard-edged rectangular band); (4) `sink` inset darken on press (`opacity 0 → 1` over `140ms`); (5) `ink` white text/icon with `1px` dark-hue drop shadow (`#2C2C30` on white beads). **Never** white outer bevel rings, outer glows, or `> 8` hue beads visible simultaneously.
3. **Ink (`ink-taste`) — Unified Chrome, Poured Continuity & Vivid Icon Hues:**
   - **Where Ink lives:** Navigation/chrome bars (`LiquidGlassNavBar` kept as full-width clear glass over subtle edge scrim, plus floating/inline segmented filter rails `InkSegmentedBar`), action toolbars (`BubbleIconGroup` → `InkActionBar`), trigger-anchored dropdowns/popovers/menus (`InkMenu` / `InkPopover`), and grouped list chrome (`MoreHubScreen`, `DonorProfileScreen` menu rows, `DonorWalletScreen` action tiles).
   - **Ink surface:** `#FDFDFD` paper in light mode (dark mode ready `#1B1C1F` graphite): `1px` ring (`black 9%` light / `white 4.5%` dark), inner top light + subtle pooled bottom shade, neutral drop shadow, `10–12px` radius. **Zero** gloss bands, **zero** gradients, **zero** font-weight changes on hover/selection.
   - **Vivid colour strictly inside icons:** Each sibling row or toolbar button in an Ink menu/list carries its own distinct calibrated icon hue (e.g., Sync cyan, Support violet, Profile blue, WhatsApp green, Logout red; Navigate blue, Call green) while labels remain neutral (`#0F172A` / `#475569`). Adjacent sibling icons never share the same hue.
   - **Liquid continuity:** Filter/segment highlights slide smoothly (`InkSegmentedBar`) rather than blinking; panels, pickers, and inline confirmations pour from their trigger (`AnimatedSize` + top-aligned `AnimatedSwitcher` or anchor-scaled `InkPopover`) rather than popping stacked sheets or jumping from screen center.

---

## 2. Priority Matrix (`P0` → `P1` → `P2`)

### `P0` — Critical Correctness, Overlaps, Lifecycle Crashes, `48dp` & `1.35x` Fixes

| ID | Surface | Issue & Exact Location | Spec Fix |
|---|---|---|---|
| **P0-1** | `shodasha_ui` `AppToast` | `app_toast.dart:10-86, 150-169`: dead `_activeToastTimer`, hard `entry.remove()` flash-cuts consecutive toasts, `math.max(widget.bottomOffset, ...)` traps toast 380dp in mid-air after keyboard closes, `reverseCurve: Curves.easeIn` violates easing rules, unbounded lines + `+80dp` offset even without nav bar. | Single retargetable `_DewToastHost` overlay controller (crossfades/morphs content & resets timer in-place); reactive `MediaQuery.viewInsetsOf(ctx).bottom` animated smoothly; `ShodashaNavBarScope` adds nav clearance only when nav bar is visible & keyboard closed; `reverseCurve: AppMotion.easeOut` (`90ms` out / `160ms` in); compact `14×9` padding, `maxLines: 2`. |
| **P0-2** | `shodasha_ui` `AppSheet` & Caller Lifecycle | `app_sheet.dart:41-60, 147-174`: callers dispose `TextEditingController`s immediately after `await showAppSheet(...)` while sheet exit animation still runs (`vendor_app`: `daily_sheet_screen.dart:236`, `stop_detail_screen.dart:385`, `duty_screen.dart:113`, `profile_screen.dart:251`, `riders_screen.dart:203`; `rider_app`: `rider_customers_screen.dart:326`). Also `SafeArea` wraps scrollables; `expandable`/`initialLarge` are dead params; missing `unfocus()` & `sheetAnimationStyle`. | Add `AppSheetScope` / route-animation-gated disposal (`ModalRoute.animation` `dismissed` callback or `StatefulWidget` per sheet) and fix all 6 caller sites; unfocus before `showModalBottomSheet`; set `sheetAnimationStyle` (`220ms` in / `180ms` out, `AppMotion.spring`/`easeOut`, `disableAnimationsOf` guarded); move `SafeArea` solely to `footer` and use `BottomPadding` inside scrollable body. |
| **P0-3** | `user_app_donor` Hidden Snackbars & Unbounded Sheets | `ScaffoldMessenger.showSnackBar` paints behind open sheets (`rating_sheet.dart:63`, `support_screen.dart:803, 829, 863`, `home_allowance_widgets.dart:279`, `address_screen.dart:128`, `my_orders_screen.dart:78`, `bill_screen.dart:32`, `tracking_screen.dart:155+`); `_PauseSheet` (`subscription_sheets.dart:145-211`) is non-scrollable and overflows at `1.35x` when `Custom Dates` opens; 8 sheets bypass `AppSheet` (`booking_sheet.dart:821`, `plan_builder_sheet.dart:407`, `return_sheet.dart:102`, `address_form_sheet.dart:230`, `support_screen.dart:869`, `home_allowance_widgets.dart:308`, `home_delivery_cards.dart:468, 558`, `privacy_policy_screen.dart:325`). | Replace all sheet/screen `ScaffoldMessenger` calls with `showAppToast` (root `Overlay`); migrate every raw bottom sheet to `AppSheet` (enforcing `mqHeight - keyboardInset - topPad - 16`, `Scrollbar`, `onDrag` dismiss, and sticky `footer`). |
| **P0-4** | `vendor_app` Toast-After-Pop & Offline PoD Race | `placed_sheet.dart:39-46` & `customers_screen.dart:1497-1522` pop before calling `showAppToast(context)` on deactivated context; `StopDetailScreen._onChange` (`stop_detail_screen.dart:55-73`) calls `clearNotice()` synchronously in listener; offline PoD triggers red error toast on valid offline enqueue (`handover_sheet.dart:265-276`, `stops_controller.dart:277-284`). | Pass toast up / fire on parent `Scaffold` context *before* pop; defer `clearNotice` or use an explicit notice event; emit `AppToastTone.info` (`'Saved offline · Ready to sync'`) on successful offline enqueue. |
| **P0-5** | `rider_app` `_CollectDuesSheet`, Nested PaymentDays & Silent Reload | `_CollectDuesSheet` (`rider_money_screen.dart:778-1039`) bypasses `AppSheet` (no handle, no `maxHeight`, CTA scrolls under keyboard); `_openRiderPaymentDaysSheet` (`pod_sheet.dart:945-1078`) stacks a 2nd sheet, fails to recalculate `cashCtrl` on `settleDues` toggle, and collides toast behind `PodSheet`; `RiderCustomersScreen._load()` (`rider_customers_screen.dart:48-52`) wipes list to full-screen spinner after Quick Deliver. | Wrap `_CollectDuesSheet` in `AppSheet` with sticky `footer`; convert `_openRiderPaymentDaysSheet` into an in-sheet `AppStepContainer` view (or fix `settleDues` math + `footer` + parent toast); add `silent: true` reload on `RiderCustomersScreen`. |
| **P0-6** | Cross-App `1.35x` Text Scale Overflows & `< 48dp` Targets | **Overflows/Clipping:** `plan_builder_sheet.dart:735-769` (`~₹X/month` + `ShadBadge`); `rider_money_screen.dart:607-643` (`customer.name` crushed to `"Ra..."` by `'Pickup requested · Code'`); `delivery_screen.dart:256` (`Wrap` shrink-wrapped); `riders_screen.dart:566-654` (`name` crushed by 2 pills); `earnings_screen.dart:200-363` (KPI & chart headers); `stop_detail_screen.dart:746` (contact `Row`); `route_screen.dart:577` (summary `Row`); `daily_sheet_screen.dart:116, 781` (Qty+Rate & `24dp` value); `liquid_glass.dart:196` & `liquid_glass_nav_bar.dart:258` (1-line header/`Customers` truncation). **Sub-48dp targets:** `login_screen.dart:263, 412`, `home_allowance_widgets.dart:201`, `home_delivery_cards.dart:306`, `order_card.dart:286`, `incoming_order_sheet.dart:165, 321`, `plan_builder_sheet.dart:941`, `subscription_cards.dart:221`, `address_form_sheet.dart:179`, `daily_sheet_screen.dart:504, 771`, `earnings_screen.dart:630`, `fleet_map_sheet.dart:217`, `rider_money_screen.dart:542, 732`, `pod_sheet.dart:660`. | Move pills/badges into `Wrap` or second metadata line; allow `maxLines: 2` on scaled titles; replace tight `Row`s with `Wrap` / `Expanded`; clamp bottom nav label scaler cleanly or shorten tab text (`Customers`); enforce `minTarget = 48.0` and `HitTestBehavior.opaque` everywhere. |

---

### `P1` — Smooth Sheet Choreography & Compact Confirmation UX

| ID | Surface | Issue | Spec Fix |
|---|---|---|---|
| **P1-1** | `shodasha_ui` `AppStepContainer` | Multi-step sheets snap height or overlap centered widgets mid-crossfade (`BookingSheet`, `PlanBuilderSheet`, `HandoverSheet`, `PodSheet`, `ReturnSheet`). | Introduce `AppStepContainer` inside `shodasha_ui` (`AnimatedSize` `220ms` `AppMotion.spring` aligned `topCenter` + directional `AnimatedSwitcher` `220ms`/`120ms` `AppMotion.easeOut` with `Stack(alignment: Alignment.topCenter)` `layoutBuilder` + `±0.04` horizontal slide, `disableAnimationsOf` guarded). Animate `AppSheet` `title` and `footer` transitions cleanly. |
| **P1-2** | Dynamic Field & Error Reveals | Conditional inputs (`HandoverSheet` & `PodSheet` cash/Udhaar, `AddressFormSheet` `Other` label, `RatingSheet` 1–3★ support button, `Subscription` `Custom Dates` & advance days, all inline error banners, `AssignRiderSheet` loading→list) snap in 1 frame. | Wrap all conditional blocks in `AppReveal` (`AnimatedSize` `180ms` `AppMotion.easeOut` + `AnimatedOpacity`, `disableAnimationsOf` guarded). Defer `autofocus` on `HandoverSheet._otp` until transition finishes. |
| **P1-3** | Eliminating Stacked Sheets & Double-Pops | `donor_shell.dart:389` pops `_CheckoutSheet` then opens `_ConfirmSheet`; `vendor_app` `customers_screen.dart:1279, 1486` stacks 3 sheets (`Detail` -> `Subscription` -> `Confirm`) and double-pops; `PodSheet` stacks `_openRiderPaymentDaysSheet`. | Replace stacked confirmations with inline Ink-poured confirmation expansion inside the active sheet; use single-sheet step modes (`AppStepContainer`); replace double-pop + `_ConfirmSheet` jump with unified inline completion or direct pop + compact toast/receipt. |
| **P1-4** | Compact Success & Elimination of Bloated Green Banners | 12+ verbose green boxes/dialogs/receipts across `user_app_donor` (`quote_confirm.dart`, `booking_sheet.dart:1060`, `return_sheet.dart:255, 333`, `plan_builder_sheet.dart:823` + double toast, `donor_wallet_screen.dart:473, 618`, `subscription_cards.dart:148`, `subscription_screen.dart:234, 279`, `tracking_cards.dart:972`), duplicate off-duty banners in `vendor_shell.dart`, wiped `SyncScreen` result (`sync_screen.dart:91`), and verbose Rider PoD/primer banners. | Adopt **Compact Confirmation Standard** (§4 below): 1 concise title + max 2 scannable data chips + 1 primary CTA (or immediate pop + `AppToast`), zero raw 32-char UUIDs, zero `!`, zero redundant COD/refund paragraphs, calm white surfaces with Dew green check/status beads. |
| **P1-5** | Sticky Sheet Footers | `AddCustomerSheet`, `QuickDeliver`, `_CollectDuesSheet`, `_openRiderPaymentDaysSheet`, `_showFailSheet`, `showLocationPrimerSheet`, `_ComplaintFormSheet` put primary CTA inside `SingleChildScrollView`, hidden behind keyboard. | Move every sheet's primary CTA into `AppSheet.footer` so it stays pinned above `viewInsets.bottom` at `>= 48dp`. |

---

### `P2` — Dew Beads, Ink Chrome, Icon Unification & Micro-Interactions

| ID | Surface | Issue | Spec Fix |
|---|---|---|---|
| **P2-1** | True 5-Layer `DewBeadSurface` & `AppSwitch` | `AppGradientButton` uses linear rectangular gloss + inner white ring + hides label when busy; `AppButton` is flat Material; `AppSwitch` is raw `Switch.adaptive`; `AppStepper` uses flat `blueTint` chip. | Build `DewBeadSurface` (`face` + `glass` bottom pool/rim + **radial** top gloss + press `sink` + `inkShadow`, zero outer bevel rings); upgrade `AppGradientButton` (keep label when `busy`), `AppButton` (`primary`/`money`/`danger` Dew beads, `secondary` white bead), `AppSwitch` (`48×28` well + `380ms` left-to-right clip fill + `22px` stretching white knob), `AppStepper` (white bead + `0.97` press scale). |
| **P2-2** | Ink Chrome Primitives (`InkSurface`, `InkSegmentedBar`, `InkPopover`) | No shared Ink chrome exists: `MoreHubScreen`, `DonorProfileScreen`, `DonorWalletScreen`, `LoginScreen` repeat monochrome blue icons across sibling rows; `DailySheetScreen`, `CustomersScreen`, `RiderMoneyScreen`, `RiderCustomersScreen` use mismatched `ChoiceChip` / `SegmentedButton` / `_WindowChips`; `DropdownButtonFormField` / `PopupMenuButton` pop unanchored Material menus. | Build `InkSurface` (`#FDFDFD` paper / `#1B1C1F` graphite, 1px ring, pooled bottom shade, zero gloss), `InkSegmentedBar` (sliding active highlight, `48dp` targets, `AppMotion.spring`), and `InkMenu`/`InkPopover` (trigger-anchored pour, `scale 0.95 -> 1.0`, `160ms`/`90ms`). Assign distinct vivid icon hues across all sibling lists & toolbars. |
| **P2-3** | `DewFlow` & `DewPipeline` Everywhere | Numeric counters (`BookingSheet`, `PlanBuilderSheet`, `ReturnSheet`, `DailySheetScreen`, `EarningsScreen`, `RiderMoneyScreen`, `ShiftScreen`, nav/header badges) swap plain text or use `ScaleTransition(0.92)`. Static step dots in `BookingSheet` & `HandoverSheet`. | Roll all changing amounts/counts/badges with `DewFlow` (upgrade `DewFlow` from `ScaleTransition` to blur/opacity+vertical slide, `AnimatedSize` only on digit-count change); replace `_StepHeader` / step pill with `DewPipeline` (fractional clip-pour, no layout `width` animation); tween `DeliveryScreen` `LinearProgressIndicator`. |
| **P2-4** | `LiquidGlassNavBar` & `AppIcon` | `LiquidGlassNavBar` mutates `fontWeight` (`w600 -> w700`), scales `1.12x`, and uses negative tracking on `11.5px` text; zero `AppIcon` wrapper across 70+ files (mixed sharp/outlined/rounded Material icons). | Stabilize `LiquidGlassNavBar` font weight & remove `1.12x` pop; introduce `AppIcon` + `AppIcons` wrapper backed by one unified icon pack; promote `AppBanner` & `StatusPill` into `shodasha_ui`; configure `TooltipThemeData(exitDuration: Duration.zero)`; neutralize `ShimmerSkeleton` to grey ramp; gate remaining unguarded animations (`incoming_order_sheet.dart:55`, `cascade.dart:60`, `app_card.dart:73`, etc.) via `AppMotion.responsive`. |

---

## 3. Exact Component & Motion Specification (Before / After)

### 3.1 Motion Tokens (`packages/shodasha_ui/lib/src/theme/shodasha_theme.dart`)

| Token | Value | Curve / Behavior | Usage |
|---|---|---|---|
| `AppMotion.press` | `140ms` | `AppMotion.spring` (`Cubic(0.32, 0.72, 0.2, 1.0)`) | Button/bead `0.97` sink, switch knob stretch, card press |
| `AppMotion.fast` | `120ms` | `AppMotion.easeOut` (`Cubic(0.23, 1.0, 0.32, 1.0)`) | Outbound step crossfade, micro reveals |
| `AppMotion.toastIn` / `toastOut` | `160ms` / `90ms` | `AppMotion.spring` in / `AppMotion.easeOut` out | `AppToast` enter/exit (`Curves.easeIn` **banned**) |
| `AppMotion.normal` | `220ms` | `AppMotion.spring` (size) / `AppMotion.easeOut` (fade) | `AppStepContainer`, `AppSheet` enter (`220ms`) / exit (`180ms`), `InkSegmentedBar` slide |
| `AppMotion.flow` | `320ms`–`380ms` | `AppMotion.spring` | `DewFlow` digit roll (`280ms`), `AppSwitch` clip-fill (`360ms`) |
| `AppMotion.pourDuration` | `520ms`–`620ms` | `AppMotion.pour` (`Cubic(0.45, 0.0, 0.25, 1.0)`) | `DewPipeline` tube pour only |
| `Tooltip` exit | `0ms` | Instant unmount | Prevents ghost overlaps between adjacent tooltips |
| Reduced motion | `Duration.zero` (travel/scale) | `FadeTransition` (`120ms`) kept where needed | Every motion widget uses `AppMotion.responsive(context, d)` / `MediaQuery.disableAnimationsOf(context)` |

### 3.2 `AppSheet` + `AppStepContainer` Layout & Choreography Pattern

```dart
// Inside packages/shodasha_ui/lib/src/widgets/app_sheet.dart
// 1. Before opening modal: FocusManager.instance.primaryFocus?.unfocus();
// 2. Route animation:
//    sheetAnimationStyle: AnimationStyle(
//      duration: reduce ? Duration.zero : const Duration(milliseconds: 220),
//      reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 180),
//      curve: AppMotion.spring,
//      reverseCurve: AppMotion.easeOut,
//    )
// 3. Stateful AppSheet internals:
//    - Owns fallback ScrollController (disposed only if internally created).
//    - SafeArea(top: false) wraps ONLY sticky `footer` when non-null; scrollable body uses `BottomPadding`.
//    - `title` & `footer` wrapped in top/bottom aligned `AnimatedSwitcher(duration: normal, reverseDuration: fast)`.
//    - Optional `AppSheetControllerScope` / `onRouteDismissed` defers controller disposal until ModalRoute.animation == dismissed.

class AppStepContainer extends StatelessWidget {
  // AnimatedSize(duration: 220ms, reverseDuration: 120ms, curve: AppMotion.spring, alignment: Alignment.topCenter)
  //   -> AnimatedSwitcher(
  //        duration: 220ms, reverseDuration: 120ms,
  //        switchInCurve: AppMotion.easeOut, switchOutCurve: AppMotion.easeOut,
  //        layoutBuilder: (current, previous) => Stack(
  //          alignment: Alignment.topCenter, // Prevents center-stack overlap when step heights differ!
  //          children: [...previous, if (current != null) current],
  //        ),
  //        transitionBuilder: (child, anim) => reduce || direction == 0
  //          ? FadeTransition(opacity: anim, child: child)
  //          : FadeTransition(
  //              opacity: anim,
  //              child: SlideTransition(
  //                position: Tween(begin: Offset((isEntering ? 0.04 : -0.04) * direction, 0), end: Offset.zero).animate(anim),
  //                child: child,
  //              ),
  //            ),
  //      )
}
```

### 3.3 `AppToast` Interruptible Host Pattern
- **Single persistent host:** `_DewToastHost` owns one `OverlayEntry`, one `AnimationController`, one `Timer`, and a `ValueNotifier<_ToastPayload>` (message, tone, icon). Calling `showAppToast` while visible updates `_ToastPayload` via `AnimatedSize` + `AnimatedSwitcher(140ms)` and resets the auto-dismiss timer without tearing down the overlay.
- **Reactive bottom offset:** Uses `AnimatedPositioned(duration: AppMotion.normal, curve: AppMotion.easeOut)` driven strictly by live `MediaQuery`:
  ```dart
  final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
  final viewPaddingBottom = MediaQuery.viewPaddingOf(context).bottom;
  final hasNavBar = ShodashaNavBarScope.hasNavBarOf(context); // false inside sheets/auth/pushed screens
  final liveBottom = viewInsetsBottom > 0
      ? viewInsetsBottom + 12.0
      : viewPaddingBottom + (hasNavBar ? 76.0 : 16.0);
  ```
- **Compact geometry:** `EdgeInsets.symmetric(horizontal: 14, vertical: 9)`, `maxLines: 2`, `TextOverflow.ellipsis`, 5-layer `DewBeadSurface` (`green`/`blue`/`red`—no outer white border).

### 3.4 Compact Success Confirmation Spec (Across All 3 Apps)

Replacing multi-box green banners, raw UUIDs, and redundant modals with **1 concise title + max 2 data chips + 1 action (or pop + toast)**:

| Flow | Before (Bloated / Verbose) | After (Compact Dew + Ink Spec) |
|---|---|---|
| **Customer: Water Order Placed** (`quote_confirm.dart`, `donor_shell.dart:389`) | Pop `_CheckoutSheet` -> re-open 450dp gradient `_ConfirmSheet` with 5 stacked cards, 65 words, 2 buttons + link. | **Inline Final Step** inside `BookingSheet` via `AppStepContainer` (or single compact `AppSheet` state): Green Dew check bead + `'Order placed'` + 2 white Dew chips (`OTP 4821`, `Tomorrow 7–10 AM`) + 1 primary `AppGradientButton('Track order')` + close `×`. Zero gradient wash, zero deposit essay. |
| **Customer: Plan Created** (`plan_builder_sheet.dart:823`, `subscription_screen.dart:98`) | Gradient `_SemanticAlertCard.success` (20 words) + `'Done'` button + second 14-word `showAppToast` on pop. | Pop sheet immediately on API `200` and show 1 crisp `showAppToast(ctx, 'Daily plan started · 2 × 20L Refill', tone: AppToastTone.success)`. |
| **Customer: Address Saved** (`address_screen.dart:128, 150`) | 18-word `ScaffoldMessenger` / `SnackBar`. | Pop `AddressFormSheet` -> `showAppToast(ctx, 'Address saved · Home', tone: AppToastTone.success)`. |
| **Customer: Jar Return Requested** (`return_sheet.dart:255, 333`) | 3 duplicate refund sentences + 320dp `_success` card with raw 36-char UUID. | Remove green box & duplicate refund sentences (keep 1 muted line `'Cash refund at pickup · 10 working days'`). On submit: pop sheet + `showAppToast(ctx, 'Return requested · 2 jars', tone: AppToastTone.success)` (or compact 2-chip inline confirmation `#A4F2C190` · `2 jars`). |
| **Customer: Cash Dues Pickup & Receipt** (`donor_wallet_screen.dart:473, 618`, `subscription_cards.dart:148`, `subscription_screen.dart:234`) | Full-width `#F0FDF4` green boxes + duplicate `AlertDialog` on subscription pickup request. | Remove duplicate `AlertDialog`. Render calm `#FFFFFF` card (`1px` hairline) with green Dew status bead `'Pickup requested'`, `DewFlow` amount, prominent `4821` settlement code bead, and `Cancel`. Settled receipt: calm white row with green check bead `'Cash dues settled · ₹280'` + `'Rahul'`. |
| **Vendor: PoD / Daily Sheet / Duty** (`handover_sheet.dart`, `daily_sheet_screen.dart`, `duty_screen.dart`, `sync_screen.dart`) | Red error toast on offline PoD; `placed_sheet` toast on dead context; `SyncScreen` hides result card; `Duty` ON has no feedback. | `HandoverSheet`: `showAppToast` `'Delivered · ₹280 cash'` (or `'Saved offline · Ready to sync'` in `info` tone). `DailySheet`: brief green `'Saved'` button confirmation (`800ms`) + toast `'Sheet saved · 14 deliveries'`. `Duty`: `'On duty · Route active'` toast. `SyncScreen`: keep compact result chip visible after queue clears. |
| **Rider: PoD / Quick Deliver / Money POS** (`delivery_screen.dart`, `pod_sheet.dart`, `rider_customers_screen.dart`, `rider_money_screen.dart`) | `'Delivery marked as completed'`, `'Synced with vendor ledger'` + spinner wipe, 13-word off-duty box, 83-word primer. | `PoD`: `'Delivered · ₹280 cash · 2 empties'`. `Quick Deliver`: silent list refresh + `'2× 20L · ₹60 cash'`. `Collect Dues`: `'₹280 collected · Priya clear'`. `Delivery`: tappable pill `'Off duty · Start shift'`. |

---

## 4. Screen-Level Wireframe & Component Architecture

### 4.1 Typical Multi-Step Sheet (`BookingSheet` / `PlanBuilderSheet` / `HandoverSheet` / `PodSheet`)

```text
AppSheet (maxHeight: mq - viewInsets - topPad - 16, spring route 220ms/180ms)
├── Drag Handle (40×4 neutral #CBD5E1)
├── Header (title Crossfade + 48×48 AppIconButton close)
├── DewPipeline (52px/42px beads + 10px/8px recessed well, 520ms pour on step advance)
├── Flexible -> Scrollbar(controller) -> SingleChildScrollView(onDrag dismiss)
│   └── AppStepContainer (AnimatedSize 220ms spring topCenter + AnimatedSwitcher topCenter)
│       ├── Step 1 (e.g., Qty & Empties AppStepper w/ DewFlow + InkSegmentedBar mode)
│       ├── Step 2 (e.g., Schedule / Address / Customer OTP, AppReveal on conditional cash/errors)
│       └── Inline Completion (only for Order OTP receipt: 1 title + 2 chips)
└── SafeArea(top: false) -> Footer (pinned above keyboard, AnimatedSwitcher)
    └── AppGradientButton (Dew 5-layer bead: green for cash/confirm, blue for next, red for cancel/RTO)
```

### 4.2 Typical List / POS Screen (`DeliveryScreen`, `RiderMoneyScreen`, `CustomersScreen`, `MyOrdersScreen`)

```text
Scaffold(bg: #F8FAFC, extendBody: true)
├── LiquidGlassPageHeader (24–26sp w700, multi-line safe at 1.35x, InkActionBar trailing actions)
├── Expanded -> Scrollbar -> ListView/CustomScrollView (BottomPadding 116dp)
│   ├── Hero Card (LiquidGlassCard #FFFFFF, max 1 Dew hue bead + DewFlow headline figure)
│   ├── InkSegmentedBar (#FDFDFD paper, 1px hairline, sliding highlight, 48dp height, DewFlow counts)
│   └── Content Cards (#FFFFFF, 20px radius, 0.5–1px border)
│       ├── Neutral facts -> White Dew glass badges (never flat grey chips)
│       ├── Status -> Green/Blue/Red Dew bead (<= 8 hue beads on screen)
│       └── Sibling actions -> InkActionBar (distinct vivid icon hues, 48×48dp)
└── LiquidGlassNavBar (ShodashaNavBarScope, full-width, stable fontWeight, DewFlow AppBadge)
```

---

## 5. Locked Design Decisions (A1–A4)

Per `Agent.md` Design-First Workflow, **A1–A4 are locked** per your selections; **awaiting explicit approval of this spec** before any implementation code is written:

1. **Success Confirmation Pattern (A1 — Locked):** Pop immediately on success and fire a compact Dew `AppToast` for standard actions (`PlanBuilderSheet`, `ReturnSheet`, `AddressFormSheet`, `CollectDues`, `QuickDeliver`, `DailySheet`, `Duty`); render a compact **inline 2-chip receipt** inside the sheet *only* when an OTP/settlement code must be read (e.g., `Order placed` with 4-digit delivery OTP + arrival window).
2. **Icon Pack Strategy (A2 — Locked):** Adopt **Lucide** (`lucide_icons_flutter`, `1.8` stroke) behind a single `AppIcon` + `AppIcons` wrapper in `packages/shodasha_ui` across all 3 Flutter apps.
3. **Motion Cadence & Choreography Speed (A3 — Locked):** Crisp `<= 220ms` UI transitions (`140ms` press sink, `160ms`/`90ms` `AppToast`, `220ms` `AppStepContainer` height+crossfade on `AppMotion.spring`, `360ms` `AppSwitch` clip-fill, `520ms` `DewPipeline` pour), all gated by `MediaQuery.disableAnimationsOf(context)`.
4. **Ink Chrome Polarity & Scope (A4 — Locked):** **Light Paper Ink** (`#FDFDFD` with `9%` black hairline ring, pooled bottom shade, and distinct vivid icon hues) across navigation/filter bars, menus, popovers, and grouped chrome rows—harmonizing with Dew glass beads (`blue`/`green`/`red`/`white`) strictly on CTAs, switches, steppers, pipelines, badges, and status beads.
