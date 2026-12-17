# Audit: `packages/shodasha_ui` & `packages/shodasha_core` — Dew + Ink UI & Motion Upgrade

**Scope audited:** All source & test files in `packages/shodasha_ui/lib/`, `packages/shodasha_ui/test/`, `packages/shodasha_core/lib/`, plus `apps/user_app_donor/lib/shared/ui/app_banner.dart` (and real sheet/toast call sites across `user_app_donor`, `vendor_app`, and `rider_app`).  
**Standards referenced:** `.agents/skills/dew-taste/SKILL.md` + `references/recipes.md`, `.agents/skills/ink-taste/SKILL.md` + `references/motion.md` + `references/recipes.md`, `.agents/skills/emil-design-eng/SKILL.md`, `.agents/skills/apple-design/SKILL.md`, `.agents/skills/unslop/SKILL.md`, `.agents/skills/flutter-ui-essentials/SKILL.md`, and `States.md`.

---

## 1. Executive Summary & Surface Inventory

`packages/shodasha_ui` already establishes a solid baseline for Dew-calibrated tokens (`AppMotion`, `AppGlassTone`, `AppGlassToneSpec`), `g1455` GPU glass integration (`ShodashaGlassHost`, `LiquidGlassNavBar`), rolling numbers (`DewFlow`), and a liquid-pour stepper (`DewPipeline`). However, an end-to-end audit reveals **structural choreography gaps, motion-token violations, Dew vs. Ink boundary confusion, and lifecycle bugs** that prevent the shared kit from delivering cohesive Dew + Ink craft:

1. **Sheets (`AppSheet` / `showAppSheet`) have no built-in step or size choreography and leak caller controllers on exit:** `AppSheet` lacks `AnimatedSize` + `AnimatedSwitcher`, causing multi-step callers to either snap/jump (`pod_sheet.dart`) or re-implement their own transitions (`plan_builder_sheet.dart`). `showAppSheet` ignores its own `expandable` and `initialLarge` parameters, omits `sheetAnimationStyle`, and offers no route-exit lifecycle hook—leading at least four screens across `vendor_app` and `rider_app` to `.dispose()` `TextEditingController`s while the sheet exit animation is still running.
2. **Toasts (`showAppToast`) are non-interruptible, oversized, and mispositioned on keyboard close:** A dead `_activeToastTimer` and abrupt `entry.remove()` cause consecutive toasts to flash-cut instead of smoothly retargeting; `math.max(widget.bottomOffset, ...)` traps a keyboard-elevated toast in mid-air after the keyboard dismisses; and `reverseCurve: Curves.easeIn` violates `emil-design-eng` and `apple-design` symmetric easing rules.
3. **Dew vs. Ink boundaries are blurred and 5-layer Dew depth is incomplete:** Controls that should be Dew beads (`AppSwitch`, `AppButton` primary/danger) fall back to flat Material/adaptive widgets without press-sink or radial gloss; `AppGradientButton` uses a linear rectangular gloss band and an extra white circular ring around its icon; `LiquidGlassNavBar` mutates `FontWeight` (`w600 -> w700`) on selection and scales icons to `1.12`; and **no Ink chrome primitive** (`#FDFDFD` paper / `#1B1C1F` graphite bars, menus, or trigger-poured popovers) exists yet.
4. **No unified icon system:** Every widget uses raw `Icon(Icons.*)` across mixed weights/styles (`_rounded`, `_outlined`, sharp/filled) and inconsistent sizes (`17–40dp`), with zero `AppIcon` wrapper.
5. **App-level shared UI drift:** `AppBanner` lives inside `apps/user_app_donor/lib/shared/ui/app_banner.dart` instead of `packages/shodasha_ui`, leaving `vendor_app` and `rider_app` without it.

### Surface Inventory (`packages/shodasha_ui`)

| File | Lines | Role / Surface |
|---|---:|---|
| `packages/shodasha_ui/lib/shodasha_ui.dart` | 14 | Barrel library exporting theme and all 11 widget modules. |
| `packages/shodasha_ui/lib/src/theme/shodasha_theme.dart` | 340 | Design tokens (`ShodashaTheme`, `AppSpacing`, `kMaxContentWidth`), motion curves/durations (`AppMotion`), Dew hue specs (`AppGlassTone`, `AppGlassToneSpec`), `AppleBouncingScrollBehavior`, `buildFriendlyErrorWidget`, and `buildShodashaTheme()`. |
| `packages/shodasha_ui/lib/src/widgets/app_button.dart` | 219 | Standard CTA (`AppButton` with `AppButtonKind`: `money`, `primary`, `secondary`, `danger`, `ghost`) + private `_PressScaleWrap` (`0.97` scale). |
| `packages/shodasha_ui/lib/src/widgets/app_controls.dart` | 182 | `AppSwitch` (thin wrapper over `Switch.adaptive`) and `AppStepper` (tactile `-`/`+` capsule paired with `DewFlow` readout). |
| `packages/shodasha_ui/lib/src/widgets/app_gradient_button.dart` | 261 | Dew-calibrated glossy CTA (`AppGradientButton`) with explicit `_ButtonVisualState` (`idle`, `pressed`, `busy`, `disabled`), press scale `0.97`, and optional pill arrow circle. |
| `packages/shodasha_ui/lib/src/widgets/app_icon_button.dart` | 106 | `48x48` circular `AppIconButton` with optional `solar` notification badge and `Tooltip`. |
| `packages/shodasha_ui/lib/src/widgets/app_sheet.dart` | 306 | `AppSheet` modal body container, `showAppSheet<T>()`, `AppDialogAction<T>`, `showAppDialog<T>()`, and `showConfirmSheet()`. |
| `packages/shodasha_ui/lib/src/widgets/app_toast.dart` | 263 | `AppToastTone` (`info`, `success`, `error`), global overlay lifecycle (`_activeToastEntry`), `showAppToast()`, and `_DewToastOverlay`. |
| `packages/shodasha_ui/lib/src/widgets/dew_flow.dart` | 446 | `DewFlow` (right-keyed rolling digit counter) and `DewPipeline` / `DewStage` (liquid-poured bead progress stepper with rotating working arc). |
| `packages/shodasha_ui/lib/src/widgets/glass_host.dart` | 74 | `precacheShodashaGlass()`, `kShodashaWaterRipple`, `kPureClearLiquidFinish`, `ShodashaGlassHost` (`g1455` `GlassHost`), and legacy passthrough `AppLiveGlassRegion`. |
| `packages/shodasha_ui/lib/src/widgets/liquid_glass.dart` | 606 | `SkyWaterBackdrop` / `kSkyWaterHeaderGradient`, `LiquidGlassIcon`, `LiquidGlassPageHeader`, `BubbleIconButton`, `BubbleIconGroup` / `BubbleIconAction`, `LiquidGlassCard`, `ShimmerSkeleton`, `BottomPadding`, and legacy passthroughs (`SkyWaterBackdropRegion`, `DewScrollEdge`). |
| `packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart` | 373 | `LiquidGlassNavBar` / `LiquidNavItem`: full-width docked `g1455` `GlassSurface` bottom bar with horizontal finger scrub, ripple, badge, and `_AnimatedWaterFillIcon`. |
| `packages/shodasha_ui/lib/src/widgets/section_header.dart` | 49 | `SectionHeader` title + optional trailing widget with `28dp` top / `12dp` bottom rhythm. |
| `packages/shodasha_ui/test/shodasha_ui_test.dart` | 262 | Widget tests for `LiquidGlassNavBar`, `DewFlow`, `DewPipeline`, `showAppToast`, `showConfirmSheet`, and `showAppSheet`. |

### Surface Inventory (`packages/shodasha_core` & App-Local Shared Primitives)

| File | Lines | Role / Surface |
|---|---:|---|
| `packages/shodasha_core/lib/shodasha_core.dart` | 9 | Barrel library exporting auth, constants, formatters, network, and validation. |
| `packages/shodasha_core/lib/src/auth/session_store.dart` | 93 | `SessionStore`, `SecureSessionStore`, `loadOrCreateDeviceId()`, `newIdempotencyKey()`. |
| `packages/shodasha_core/lib/src/constants/support_constants.dart` | 4 | `ShodashaSupport.phone` (`+91 93021 90067`). |
| `packages/shodasha_core/lib/src/format/date_utils.dart` | 46 | `kShortMonths`, `kShortWeekdays`, `formatDayOrDate()`, `formatDateTimeWithDay()`. |
| `packages/shodasha_core/lib/src/format/money.dart` | 55 | `formatInr()`, `rupees()`, `depositDueRs()`, `capChargeRs()`. |
| `packages/shodasha_core/lib/src/network/api_exception.dart` | 26 | `ApiException` (`isOffline`, `isServerError`, `isNetwork`). |
| `packages/shodasha_core/lib/src/network/http_transport.dart` | 196 | `HttpTransport` (12s timeout, single-flight token refresh, error envelope parser). |
| `packages/shodasha_core/lib/src/validation/phone_validator.dart` | 21 | `validateIndianMobile()` (10-digit Indian mobile & dummy-sequence guard). |
| `apps/user_app_donor/lib/shared/ui/app_banner.dart` *(app-local)* | 144 | `AppBanner` (`offline`, `stale`, `success` inline state strip). **Not yet promoted to `shodasha_ui`.** |

*(Note: `shodasha_core` is pure infrastructure/formatting with zero UI coupling; the only UX-adjacent detail is that `formatInr`/`rupees` in `money.dart:2-40` return plain strings that UI widgets must pair with `FontFeature.tabularFigures()` or `DewFlow`, and `formatDateTimeWithDay` in `date_utils.dart:40-46` correctly keeps `Today`/`Yesterday`/`24 Jul 2026` consistent with `flutter-ui-essentials`.)*

---

## 2. Sheet Container & Step Choreography (`AppSheet` / `showAppSheet` / `showConfirmSheet` / `showAppDialog`)

### 2.1 Abrupt Height/Size Transitions & Missing Step Choreography
- **`AppSheet` (`packages/shodasha_ui/lib/src/widgets/app_sheet.dart:108-137`) has zero internal size or content transition:**
  ```dart
  // app_sheet.dart:108-119
  Flexible(
    child: Scrollbar(
      controller: controller,
      child: SingleChildScrollView(
        controller: controller,
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        padding: padding,
        child: child,
      ),
    ),
  ),
  ```
  - When a sheet transitions between steps (e.g., handover -> cancel, step 1 -> step 2, loading -> form -> error), `AppSheet` snaps its height immediately on the next frame.
  - Worse, `title` (`app_sheet.dart:77-107`) and `footer` (`app_sheet.dart:120-136`) also hard-swap without crossfade or size interpolation.
  - Callers compensate inconsistently:
    - `apps/rider_app/lib/features/delivery/widgets/pod_sheet.dart:208-215` wraps `AppSheet.child` in a bare `AnimatedSwitcher` *without* `AnimatedSize`, causing the sheet height to snap instantaneously to the incoming child's bounds while the old and new children crossfade inside the `Stack`.
    - `apps/user_app_donor/lib/features/subscriptions/plan_builder_sheet.dart:454-491` manually builds `AnimatedSize(duration: 220ms, curve: _kEaseOut, alignment: Alignment.topCenter)` + `AnimatedSwitcher(...)`—duplicating choreography logic outside `shodasha_ui`.

### 2.2 Keyboard `viewInsets.bottom`, `maxHeight`, Scrollability & Sheet Parameters
- **Redundant/compounding `keyboardInset` handling (`app_sheet.dart:38-48, 157-173`):**
  - `AppSheet.build` computes `maxHeight` subtracting `keyboardInset` (`MediaQuery.viewInsetsOf(context).bottom` at `40-44`) AND wraps the sheet `Material` in `Padding(padding: EdgeInsets.only(bottom: keyboardInset))` at `46-47`.
  - Meanwhile, `showAppSheet` passes `useSafeArea: true` (`152, 160`) to `showModalBottomSheet` (`157`). When the host `Scaffold` or `showModalBottomSheet` route already shifts or when `MediaQuery.viewPaddingOf(context).bottom` is nonzero, `SafeArea(top: false)` inside `AppSheet` (`59-60`) adds bottom padding *below* the `SingleChildScrollView` **and** below the `footer`, creating excessive dead gap when `keyboardInset > 0` (`SafeArea` inside `Padding(bottom: keyboardInset)` keeps full `viewPadding.bottom` unless `maintainBottomViewPadding` / `removeBottom` is handled properly).
  - Furthermore, per `flutter-ui-essentials` ("Don't wrap a scrollable list with `SafeArea`", `SKILL.md:23`), wrapping the entire `Column` in `SafeArea(top: false)` prevents scrollable sheet bodies (without a sticky `footer`) from scrolling cleanly behind the bottom home indicator; `BottomPadding` (already defined in `liquid_glass.dart:592-606`) should pad the scroll content when `footer == null`, while `SafeArea(top: false)` only wraps the sticky `footer` when present.
- **`Scrollbar` UX (`app_sheet.dart:109-118`):**
  - `Scrollbar` uses default `thumbVisibility` (`false`) and relies on `controller`. When `controller == null` (the common case across callers), `Scrollbar` listens to scroll notifications, which works for single scrollables, but if a caller nests a horizontal `ListView` inside `child`, `Scrollbar` without a `notificationPredicate` or dedicated `ScrollController` can receive nested scroll notifications. Creating an internal fallback `ScrollController` in a stateful `AppSheet` (when `widget.controller == null`) guarantees safe `Scrollbar` + `PrimaryScrollController` attachment.
- **Unused `showAppSheet` API flags & missing route motion (`app_sheet.dart:147-174`):**
  - `bool expandable = true` (`153`) and `bool initialLarge = false` (`154`) are declared on `showAppSheet` and passed by callers (`plan_builder_sheet.dart:55`, `booking_sheet.dart:53`, `app_sheet.dart:268`), **yet never read inside `showAppSheet`**!
  - `showModalBottomSheet` (`157-173`) does not pass `sheetAnimationStyle`, so Flutter falls back to Material's default `250ms` decelerate curve instead of `AppMotion.spring` (`Cubic(0.32, 0.72, 0.2, 1.0)`) and ignores `MediaQuery.disableAnimationsOf(context)` on the route transition itself.
  - `constraints: const BoxConstraints(maxWidth: kMaxContentWidth)` (`171`) is good for tablets, but `showAppSheet` sets `backgroundColor: ShodashaTheme.surface` (`164`) *and* `AppSheet` wraps another `Material(color: ShodashaTheme.surface)` (`50-52`)—double-painting opaque sheet backgrounds.
- **Pre-sheet keyboard focus leak (`flutter-ui-essentials` `SKILL.md:477`):**
  - `showAppSheet` does not call `FocusManager.instance.primaryFocus?.unfocus()` before pushing the modal route, so opening a sheet from a screen with a focused `TextField` causes the old field to regain focus and pop the keyboard back up when the sheet closes.

### 2.3 Exit Animation Controller Lifecycle Hazard (Active Bug Pattern)
When `Navigator.of(ctx).pop()` is called, `showModalBottomSheet`'s `Future` resolves **immediately** as the sheet begins its exit animation—not after the reverse animation completes (~200–250ms later). Because `showAppSheet` provides no post-exit disposal hook or sheet-scoped controller wrapper, multiple callers allocate `TextEditingController`s outside the sheet and dispose them immediately after `await showAppSheet(...)`:
- `apps/vendor_app/lib/features/profile/profile_screen.dart:116-251` (`reasonCtrl.dispose()` while sheet is still animating out)
- `apps/vendor_app/lib/features/daily_sheet/daily_sheet_screen.dart:74-238` (`labelCtrl.dispose(); rateCtrl.dispose(); emptiesCtrl.dispose();`)
- `apps/vendor_app/lib/features/duty/duty_screen.dart:49-113` (`reasonCtrl.dispose();`)
- `apps/rider_app/lib/features/customers/rider_customers_screen.dart:142-326` (`labelCtrl.dispose();`)

Any rebuild during the ~200ms exit transition (e.g., keyboard inset retracting or `MediaQuery` change) accesses the disposed controller on the still-mounted `TextField` and throws `A TextEditingController was used after being disposed`.

### 2.4 Proposed `AppSheet` & `AppStepContainer` Choreography Pattern

1. **Make `AppSheet` a `StatefulWidget`** owning a fallback `ScrollController` (disposed only if internally created), `SafeArea` scoped only to `footer` (using `BottomPadding` inside the scrollable when `footer == null`), and built-in animated `title` + `footer` + `child` transitions.
2. **Add `AppStepContainer`** inside `packages/shodasha_ui/lib/src/widgets/app_sheet.dart` (or `app_step_container.dart`) so every multi-step sheet gets identical Dew/Apple choreography automatically:
   - `AnimatedSize` with `alignment: Alignment.topCenter`, `duration: AppMotion.responsive(ctx, AppMotion.normal)` (`220ms`, `<= 300ms`), `curve: AppMotion.spring` (`Cubic(0.32, 0.72, 0.2, 1.0)`).
   - `AnimatedSwitcher` with `duration: AppMotion.responsive(ctx, AppMotion.normal)` (`220ms`), `reverseDuration: AppMotion.responsive(ctx, AppMotion.fast)` (`120ms`), `switchInCurve: AppMotion.easeOut` (`Cubic(0.23, 1.0, 0.32, 1.0)`), `switchOutCurve: AppMotion.easeOut`, and `layoutBuilder` aligned `Alignment.topCenter` (preventing center-jump overlap while heights differ).
   - Subtle horizontal directional slide (`±0.04` X-offset, or `Offset.zero` when `MediaQuery.disableAnimationsOf(ctx)` is `true`) + `FadeTransition` (never `scale(0)`).
   ```dart
   class AppStepContainer extends StatelessWidget {
     const AppStepContainer({
       super.key,
       required this.stepKey,
       required this.child,
       this.direction = 1,
     });

     final Object stepKey;
     final Widget child;
     final int direction; // +1 forward, -1 backward, 0 crossfade-only

     @override
     Widget build(BuildContext context) {
       final reduce = MediaQuery.disableAnimationsOf(context);
       final inDuration = AppMotion.responsive(context, AppMotion.normal);
       final outDuration = AppMotion.responsive(context, AppMotion.fast);

       return AnimatedSize(
         duration: inDuration,
         reverseDuration: outDuration,
         curve: AppMotion.spring,
         alignment: Alignment.topCenter,
         clipBehavior: Clip.hardEdge,
         child: AnimatedSwitcher(
           duration: inDuration,
           reverseDuration: outDuration,
           switchInCurve: AppMotion.easeOut,
           switchOutCurve: AppMotion.easeOut,
           layoutBuilder: (currentChild, previousChildren) => Stack(
             alignment: Alignment.topCenter,
             children: [
               ...previousChildren,
               if (currentChild != null) currentChild,
             ],
           ),
           transitionBuilder: (child, animation) {
             if (reduce || direction == 0) {
               return FadeTransition(opacity: animation, child: child);
             }
             final isEntering = child.key == ValueKey(stepKey);
             final dx = (isEntering ? 0.04 : -0.04) * direction;
             return FadeTransition(
               opacity: animation,
               child: SlideTransition(
                 position: Tween<Offset>(
                   begin: Offset(dx, 0),
                   end: Offset.zero,
                 ).animate(animation),
                 child: child,
               ),
             );
           },
           child: KeyedSubtree(key: ValueKey(stepKey), child: child),
         ),
       );
     }
   }
   ```
3. **Wire `showAppSheet` safely:**
   - Unfocus before opening: `FocusManager.instance.primaryFocus?.unfocus();`
   - Pass `sheetAnimationStyle: AnimationStyle(duration: reduce ? Duration.zero : AppMotion.normal, reverseDuration: reduce ? Duration.zero : const Duration(milliseconds: 180), curve: AppMotion.spring, reverseCurve: AppMotion.easeOut)`.
   - Either wire `initialLarge` / `expandable` to `DraggableScrollableSheet` when `expandable && initialLarge` (or remove dead parameters cleanly if not needed), and add an optional `onDismissed` / `AppSheetControllerScope` or `StatefulBuilder`-safe disposal helper so callers never dispose `TextEditingController`s until route teardown completes (`Future.delayed` / `ModalRoute.animation` status `dismissed`, or a dedicated `AppSheetTextController` / `StatefulWidget` pattern).
4. **Upgrade `showConfirmSheet` & `showAppDialog` (`app_sheet.dart:194-306`):**
   - `showAppDialog` (`233-251`) uses raw `TextButton`s with `fontWeight: w700` instead of Dew primary/danger bead CTAs (`AppButton` / `AppGradientButton`) or Ink neutral actions, and lacks reduced-motion dialog fade fallback.
   - `showConfirmSheet` (`285-301`) uses `AppButton` (flat `FilledButton` instead of Dew glass bead) and a raw `TextButton` for `cancelLabel` (lacking press-scale `0.97` and visual consistency with secondary Dew white beads).

---

## 3. `AppToast` Compactness, Placement & Interruptibility

Inspecting `packages/shodasha_ui/lib/src/widgets/app_toast.dart`:

### 3.1 Overlay Lifecycle & Rapid-Fire Non-Interruptibility
- **Dead singleton timer (`app_toast.dart:10-28`):**
  ```dart
  OverlayEntry? _activeToastEntry;
  bool _activeToastRemoved = false;
  Timer? _activeToastTimer;
  ```
  `_activeToastTimer` is declared at line `12` and cancelled at line `15`, **but never assigned anywhere**. The actual dismissal timer lives inside `_DewToastOverlayState._timer` (`116, 123`).
- **Hard-cut interruption on consecutive calls (`app_toast.dart:42, 83-85`):**
  Calling `showAppToast` while a toast is visible (or mid-exit) invokes `_dismissActiveToast()`, which calls `entry.remove()` immediately—snapping the old toast out of existence with zero transition and inserting a new `OverlayEntry` whose `_ctrl` restarts at `0.0`. Per `emil-design-eng` ("The Sonner Principles", `SKILL.md:569`) and `apple-design` (`SKILL.md:65-71`), rapidly triggered toasts should **retarget a single persistent overlay/controller** (crossfading/morphing message, tone, and height and resetting the timer smoothly without restarting from zero or flashing).
- **Dismissal race condition (`app_toast.dart:126-138`):**
  If a user taps to dismiss (`_dismiss`) and the toast is simultaneously replaced or the overlay is torn down, `await _ctrl.reverse()` completes asynchronously; while `if (mounted)` guards `widget.onDismissed()`, `_DewToastOverlayState` does not support `TickerMode` or tap-during-exit re-entry.

### 3.2 Compactness, Padding & Wordiness
- **Oversized vertical footprint (`app_toast.dart:217-249`):**
  - `padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12)` (`218-221`) plus `13.5 * 1.35 = 18.2px` text produces a ~44–48px single-line pill, and **there is no `maxLines` or `overflow` cap** (`235-246`).
  - Multiple call sites pass verbose or raw error strings (`profile_screen.dart:245` `'Request failed: $err'`, `duty_screen.dart:107` `'Report failed: $e'`), causing the toast to wrap to 3–4 lines and obscure screen content.
  - Recommendation: enforce compact `padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9)` (36–40dp single-line Dew pill, max 2 lines with `maxLines: 2, overflow: TextOverflow.ellipsis`) and `Text` `semanticsLabel` for screen readers.

### 3.3 Keyboard `viewInsets` & `LiquidGlassNavBar` Clearance Bugs
- **Keyboard-stuck positioning bug (`app_toast.dart:56-62, 150-156`):**
  ```dart
  // At call time (56-61):
  final bottomInset = math.max(
    MediaQuery.viewPaddingOf(context).bottom,
    MediaQuery.viewInsetsOf(context).bottom,
  );
  final bottomOffset = bottomInset + 80.0;

  // Inside _DewToastOverlayState.build (150-156):
  final liveBottomOffset = math.max(
    widget.bottomOffset,
    math.max(
      MediaQuery.viewPaddingOf(context).bottom,
      MediaQuery.viewInsetsOf(context).bottom,
    ) + 80.0,
  );
  ```
  - **Bug 1 (stuck in mid-air):** If the keyboard is open when `showAppToast` is called (e.g., validation error on form submit, `viewInsets.bottom = 300`), `widget.bottomOffset` freezes at `380.0`. If the user dismisses the keyboard 300ms later, `math.max(380.0, 80.0)` keeps the toast hovering 380px up in empty space!
  - **Bug 2 (excessive keyboard offset):** When the keyboard *is* open (`viewInsets.bottom > viewPadding.bottom`), the keyboard already covers `LiquidGlassNavBar`, so adding `+ 80.0` floats the toast 80dp above the keyboard instead of `12–16dp` above it.
  - **Bug 3 (nav-bar-less screens):** Adding hardcoded `+ 80.0` on screens *without* a `LiquidGlassNavBar` (login screens, pushed detail screens, full-screen sheets) leaves an awkward 80dp void below the toast. `ShodashaNavMetrics` / an `InheritedWidget` (or `Scaffold.maybeOf` / `hasBottomNav` parameter / `MediaQuery` padding) should supply nav-bar clearance only when a bottom bar is actually present; otherwise `viewPadding.bottom + 16.0` (or `viewInsets.bottom + 16.0` when keyboard is open).
  - Also animate `bottom` position changes smoothly with `AnimatedPositioned` (`AppMotion.normal`, `AppMotion.easeOut`) or `MediaQuery`-reactive `Padding` so keyboard open/close doesn't teleport the toast.

### 3.4 Entry/Exit Symmetry, Easing & Material Fidelity
- **Exit uses `Curves.easeIn` (`app_toast.dart:162`):**
  `CurvedAnimation(parent: _ctrl, curve: AppMotion.spring, reverseCurve: Curves.easeIn)` violates `emil-design-eng` ("Never use ease-in for UI animations") and `apple-design` §7 ("Mirror the easing on reversible transitions"). Replace `reverseCurve` with `AppMotion.easeOut` (or `AppMotion.spring.flipped` for exact path reversal), paired with `AppMotion.toastIn` (`160ms`) and `AppMotion.toastOut` (`90ms`).
- **One-way swipe & missing drag follow (`app_toast.dart:186-188`):**
  `onVerticalDragEnd` only triggers on `(d.primaryVelocity ?? 0) > 120` (no 1:1 finger tracking or rubber-banding before commit).
- **Incomplete Dew material (`app_toast.dart:195-215`):**
  Currently uses a flat 2-stop `LinearGradient` + `Colors.white.withValues(alpha: 0.45)` outer border (`205-208`). `dew-taste` §4 bans white outer bevel rings (`SKILL.md:84`) and requires the 5-layer bead (face gradient + `spec.edge` hairline + pooled bottom light + radial top gloss + `inkShadow`). Also note `app_toast.dart:30` doc comment inaccurately claims ``Dew + `g1455` glass toast pill`` when it uses zero `g1455` widgets.

---

## 4. `Dew` vs. `Ink` Primitive Gaps & Icon System

### 4.1 Explicit Style Boundary: Where **Dew** Belongs vs. Where **Ink** Belongs

| Style | Core Principle | Exact Visual Rules | Primitives That Should Own It |
|---|---|---|---|
| **Dew** (`dew-taste`) | **Colour arrives only as a liquid-glass bead** (`blue`, `green`, `red`, `white`) on calm `#FFFFFF` / `#F8FAFC` surfaces. | 5 layers (`face`, `glass` bottom pool + inner rim, radial top `gloss`, press `sink`, `ink` 1px drop shadow). Never add white outer bevel rings, outer glows, or linear rectangular gloss bands. Max ≤ 8 hue beads in view; neutral facts are *white* glass beads. | `AppGradientButton`, primary/danger/affirmative `AppButton`, `AppSwitch` (recessed well + clip-fill + white bead knob), `AppStepper` beads, `DewPipeline` beads + recessed well, `AppToast` pill, active/semantic `StatusPill` beads. |
| **Ink** (`ink-taste`) | **Chrome is one body of ink** (`#FDFDFD` paper in light mode, `#1B1C1F` graphite in dark mode); colour lives **only in icons**. | 1px ring (`black 9%` light / `white 4.5%` dark), top light hairline (`white 9%` dark), inner top light + bottom pooled shade, soft neutral drop shadow. **Zero gloss bands, zero gradients across surface, zero coloured shadows, zero font-weight jumps on selection.** Panels pour out of triggers on a liquid neck (`k = 260/24` open, `420/36` close). | Floating/docked navigation & toolbars (`LiquidGlassNavBar` / floating Ink pill bars), popovers, dropdown menus, action sheets/drawers anchored to triggers, `BubbleIconGroup` / segmented chrome bars, context menus. |
| **Neutral Surface** | Calm matte canvas holding content. | `#FFFFFF` card (`radius 20`, `18px` padding, `0.5px` hairline + soft neutral drop shadow), `#F4F4F6` recessed sidebar/wells, plain lists & text. | `LiquidGlassCard`, `AppCard`, `AppSheet` body, `SectionHeader`, `AppBanner` (quiet border + semantic icon, no loud tinted card box). |

### 4.2 Component-by-Component Gap Audit

1. **`AppButton` (`packages/shodasha_ui/lib/src/widgets/app_button.dart:10-219`):**
   - Uses flat `FilledButton` / `OutlinedButton` / `TextButton` (`146-164`) with flat `elevation: 0` (`98`). It has `_PressScaleWrap` (`0.97` at `212`), which is good, **but** primary/money/danger `AppButton`s sit next to `AppGradientButton` and look visually disconnected ("flat chips next to glass ones read as unfinished", `dew-taste` §2 line 57).
   - `secondary` uses a hard 1px blue border (`85-90`) instead of a Dew **white bead** (`AppGlassTone.white`).
   - `letterSpacing: 0.1` (`115`) and `fontWeight: w700` (`114`) are slightly heavy compared to Dew/Ink `500–600` weight discipline.
   - `disabled` uses opaque `ShodashaTheme.border` (`59`) instead of `opacity: 0.45` (`dew-taste` §5 line 94).

2. **`AppGradientButton` (`packages/shodasha_ui/lib/src/widgets/app_gradient_button.dart:10-261`):**
   - **Violates Dew 5-layer recipe (`122-149`):** Uses a `Positioned(top: 1.5, left: 8, right: 8, height: 18)` linear vertical gradient for gloss—on pill ends, rectangular gloss shows its horizontal cutoffs (`dew-taste` §4 line 80: "one soft *radial* highlight across the top half. Never a hard-edged band: rectangle gloss shows its ends on pills").
   - **Missing layers:** No `glass` bottom cyan-shifted pool + inner rim (`dew-taste` §4.2), no `sink` inset shadow on press (`dew-taste` §4.4), and no keyboard `focus` ring (`2px` outline in bead hue at 50%, 3px offset, `dew-taste` §5).
   - **Shadow & Border:** `pressed ? 9 : 16` blur (`113`) is good, but `borderRadius: 999` (`54`) conflicts with `dew-taste` §3 ("Button with a label → semi-rounded: `48 → 14`", line 64) when `pill: true`. Also, the trailing circular icon container (`177-192`) draws a `0.8px` white ring inside the button, creating a nested ring-in-bead artifact (`dew-taste` §4 line 84).
   - **State swap:** `busy` replaces the label entirely (`163, 236-245`), violating `dew-taste` §5 line 95 ("Pending: swap icon for spinner via `data-show`, keep label").

3. **`AppControls` — `AppSwitch` & `AppStepper` (`packages/shodasha_ui/lib/src/widgets/app_controls.dart:8-182`):**
   - **`AppSwitch` (`8-48`):** Simply delegates to `Switch.adaptive` (`24-37`) with flat `activeTrackColor` and flat `ShodashaTheme.border` inactive track. Missing the Dew 48×28 recessed well, left-to-right clip-path hue bead fill (`360-420ms`, `AppMotion.spring`), and 22px white glass knob that stretches +5px while pressed (`dew-taste/references/recipes.md:71`). Also defaults `activeColor` to `ShodashaTheme.blue` instead of `AppGlassTone` (`blue`/`green`) or theme accent.
   - **`AppStepper` (`52-182`):** Readout capsule (`84-104`) uses a flat `ShodashaTheme.blueTint` chip (`88`) with `DewFlow` (`95-103`) instead of a Dew **white glass bead** (or recessed well) — `dew-taste` §2 line 57: "A neutral fact (a count...) is a *white* glass badge, never a hue and never a flat grey chip". `_StepperIconButton` (`152-182`) uses Material `InkWell` splash with **zero press scale (`0.97`)** and **Material `Tooltip` default exit delay** instead of instant exit.

4. **`LiquidGlassNavBar` (`packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart:30-373`):**
   - **Ink violations:**
     - `fontWeight: highlighted ? FontWeight.w700 : FontWeight.w600` (`261`) mutates font weight on selection (`ink-taste` §3 line 61: "**Weight never changes on interaction**: a bolder hover makes the row jump").
     - `AnimatedScale(scale: highlighted ? 1.12 : 1.0)` (`242-245`) + `AnimatedSlide(offset: Offset(0, -0.05))` (`230-235`) + `ClipRect` vertical fill (`356-366`) creates bouncy/enlarging nav chrome instead of Ink's calm sliding highlight / colour-in-icon discipline (`ink-taste` §5: "One highlight slides between rows; it never blinks from one to the next").
     - Uses `g1455` clear glass (`kPureClearLiquidFinish`) over a white fade mask (`133-143`), which is visually pleasant in light mode, but provides **zero Ink dark/graphite mode**, **zero floating Ink bar option**, and **zero sliding indicator pill** between tabs.
     - Note `letterSpacing: -0.1` (`262`) on `11.5px` small label text violates `unslop` §5 ("Small text never gets negative letter spacing") and `apple-design` §15 ("small text wants slightly positive tracking").

5. **`DewFlow` & `DewPipeline` (`packages/shodasha_ui/lib/src/widgets/dew_flow.dart:10-446`):**
   - **`DewFlow` (`10-141`):**
     - Good: right-to-left keying (`chars.length - i` at `60`), `FontFeature.tabularFigures()` (`43`), `MediaQuery.disableAnimationsOf` guard (`45-47`).
     - Gaps: (a) `TransitionBuilder` (`113-131`) checks `child.key == ValueKey(char)` (`114`), which only identifies the entering child reliably if the exiting child has a different key; however, `ScaleTransition(0.92 -> 1.0)` shrinks digits on roll instead of **blur/fade + vertical slide** (`ink-taste/references/motion.md:49`: "the old digit slides out blurring while the new one slides in, in the direction the number moved"); (b) wrapping every single digit in `AnimatedSize(duration: 420ms)` (`98-100`) forces layout passes on every digit column even when `tabularFigures()` guarantees identical width unless digit count changes; (c) **not used enough**—`LiquidGlassCard` / `BubbleIconButton` / `AppIconButton` / `LiquidGlassNavBar` badges and `booking_sheet.dart:1498-1524` / `handover_sheet.dart:165-182` still hand-roll `AnimatedSwitcher` or swap plain `Text` instead of using `DewFlow`!
   - **`DewPipeline` (`159-446`):**
     - Good: recessed tube well (`237-248`) + `AnimatedContainer` left-to-right pour (`251-264`) with `AppMotion.pour` (`620ms`), circular beads (`332-391`), and `_BeadRingPainter` (`428-446`) with `disableAnimationsOf` guard (`197-202`).
     - Gaps: (a) Bead uses linear gloss (`362-380`) instead of radial gloss + lacks `glass` bottom pool/inner rim; (b) bead is `42px` / tube `8px` (`335, 236`) vs `dew-taste/references/recipes.md:74` (`52px` bead, `10px` tube); (c) `AnimatedContainer` animates `width` (`254`) on every frame (`620ms`) instead of `FractionallySizedBox(widthFactor: ...)` / `ClipRect` + `Align` / shader, causing layout recalculation on every tick; (d) `didChangeDependencies` calls `_syncSpin()` (`187`) while `MediaQuery.disableAnimationsOf` is read properly, good, though `_PipelineBeadColumn` lacks `Semantics(label: ..., selected: isWorking)` for accessibility.

6. **`LiquidGlassCard`, `BubbleIconButton`, `BubbleIconGroup`, `ShimmerSkeleton` (`packages/shodasha_ui/lib/src/widgets/liquid_glass.dart:80-590`):**
   - **`LiquidGlassIcon` (`81-153`):** Draws a white circular bead with `boxShadow` tinted by `color.withValues(alpha: 0.16)` (`118`) and linear top gloss (`140-143`)—should adopt the exact Dew `AppGlassToneSpec.white` 5-layer recipe (no coloured shadow on a white bead, radial gloss).
   - **`BubbleIconButton` (`239-358`):** Good press scale (`0.94`, though `0.97` is the `dew-taste`/`emil-design-eng` standard) and `minTarget` (`48dp`). However, its badge (`337-351`) uses `ShodashaTheme.solar` (yellow) with a `1.5px` white border, whereas `AppIconButton` (`app_icon_button.dart:82-95`) uses `ShodashaTheme.solar` with `borderRadius: 9` and NO border, and `LiquidGlassNavBar` (`liquid_glass_nav_bar.dart:299-313`) uses `ShodashaTheme.danger` (red) with `1.2px` white border. Three incompatible badge styles in one package! Furthermore, none use `DewFlow` for badge count changes.
   - **`BubbleIconGroup` (`381-454`):** Uses raw `InkResponse` (`432-449`) with **no press scale (`0.97`)**, **no Ink sliding highlight / liquid seam**, and Material splash circles clipped awkwardly inside a pill. This is prime **Ink chrome** (`ink-taste` §1: "It sits beside a sibling → touching: flush with an engraved seam"): should become an Ink pill/bar (`#FDFDFD` paper / `#1B1C1F` graphite, `10px` radius on `36px`–`44px` control, engraved 1px seam, vivid icon hues, `0.97` press scale).
   - **`LiquidGlassCard` (`457-501`):** `tinted: true` (`479-485`) puts a blue gradient wash (`#F0F9FF -> #FFFFFF`) and blue border (`488-490`) on a surface. Both `dew-taste` ("Never: Coloured surfaces, gradient page backgrounds, glass cards", line 161) and `unslop` ("No card highlights", `common` rules) forbid tinted/gradient card bands. Keep `LiquidGlassCard` pure `#FFFFFF` (or `#1B1C1F` in dark mode) with `0.5px` hairline + soft neutral shadow; put emphasis into one Dew bead inside the card instead.
   - **`ShimmerSkeleton` (`504-589`):** Uses a `1300ms` infinite shimmer gradient tinted blue (`ShodashaTheme.blueTint` at `580`) instead of a calm neutral ramp (`#E2E8F0` -> `#F1F5F9` -> `#E2E8F0`). Has a clean `MediaQuery.disableAnimationsOf` guard (`538-543, 554-565`).

7. **`AppBanner` (`apps/user_app_donor/lib/shared/ui/app_banner.dart:9-144`):**
   - **Location gap:** Lives in `user_app_donor` rather than `packages/shodasha_ui`, so `vendor_app` and `rider_app` cannot reuse it.
   - **Visual gap:** Uses full-width pastel-filled containers (`solarTint`, `blueTint`) with coloured borders (`57-75`). Per `dew-taste` / `unslop`, an inline status banner should sit on a quiet `#FFFFFF` / `#F4F4F6` surface with a single semantic Dew bead icon (amber/blue/green/red) and a `TextButton` retry action with `0.97` press feedback.

### 4.3 Icon System Audit
- **Current state:** Zero icon abstraction exists in `packages/shodasha_ui` or `packages/shodasha_core`.
  - Every widget imports `package:material_ui/material_ui.dart` and references raw `IconData` from `Icons.*` across **70+ files** in `shodasha_ui` and the 3 apps.
  - **Style & stroke inconsistency inside `shodasha_ui` itself:**
    - `app_sheet.dart:101` uses sharp `Icons.close` while `booking_sheet.dart:842` uses `Icons.close_rounded`.
    - `app_toast.dart:51-53` mixes `Icons.error_outline_rounded` (outlined) with `Icons.check_circle_rounded` (filled) and `Icons.info_outline_rounded` (outlined).
    - `shodasha_theme.dart:242` uses `Icons.water_drop_outlined`; `app_controls.dart:117,133` uses `Icons.remove_rounded` / `Icons.add_rounded`; `liquid_glass.dart:181` uses `Icons.arrow_back_rounded`.
    - Sizes vary ad-hoc: `14`, `17`, `18`, `19`, `20`, `24`, `30`, `40`.
  - **Standards mismatch:**
    - `dew-taste` (`SKILL.md:29`) specifies **Phosphor Regular** (`weight="regular"`) through **one `Icon` wrapper**.
    - `ink-taste` (`SKILL.md:30`) specifies **Lucide Regular** (`strokeWidth: 1.8`) through **one `Icon` wrapper**.
    - `unslop` (`SKILL.md:96-98, 225`) requires **one icon set at one size and stroke** across the product.
- **Concrete proposal:** Introduce `AppIcon` (in `packages/shodasha_ui/lib/src/widgets/app_icon.dart`) and a semantic icon registry `AppIcons` backed by **one** curated pack—recommended: `lucide_icons_flutter` (stroke `1.8` matching `ink-taste` and clean on `16–22dp` mobile surfaces) or `phosphor_flutter` (`PhosphorIconsRegular.*` matching `dew-taste`), with an optional `shadow` / `tone` parameter so Dew beads automatically apply `AppGlassToneSpec.inkShadow` and Ink bars automatically apply calibrated vivid icon hues (`ink-taste` `HUES`). Migrate `shodasha_ui` components to accept `AppIconData` / `IconData` via `AppIcon` first so the icon pack can be swapped in one file.

---

## 5. Animation Curves, Durations, Interruptibility & Reduced Motion Audit

Per `emil-design-eng` required review format:

| Before | After | Why |
|---|---|---|
| `app_toast.dart:162`: `reverseCurve: Curves.easeIn` on `_DewToastOverlayState` | `reverseCurve: AppMotion.easeOut` (or `AppMotion.spring.flipped`) with `AppMotion.toastOut` (`90ms`) | `ease-in` starts sluggish on dismissal and breaks spatial symmetry with `AppMotion.spring` entry (`emil-design-eng`, `apple-design` §7). |
| `app_toast.dart:42, 83-85`: `_dismissActiveToast()` calls `entry.remove()` immediately and inserts a fresh `OverlayEntry` | Single persistent/retargetable toast controller that crossfades/morphs content and resets timer in-place | Prevents jarring flash-cuts during rapid-fire consecutive toasts; matches Sonner interruptibility (`emil-design-eng:569`). |
| `app_toast.dart:12, 15`: Dead singleton `_activeToastTimer` never assigned while `_DewToastOverlayState._timer` runs independently | Remove dead `_activeToastTimer`; manage lifecycle inside a single `_ToastHostController` | Eliminates stale state and guarantees timer cancellation when replaced or dismissed. |
| `app_toast.dart:150-156`: `math.max(widget.bottomOffset, liveInset + 80.0)` | Track live `MediaQuery.viewInsetsOf(context).bottom` with smooth `AnimatedPositioned` (`AppMotion.normal`, `AppMotion.easeOut`), adding nav-bar clearance only when nav bar is visible | Fixes toast staying stranded 380dp in mid-air after keyboard closes, and stops double-padding 80dp above an open keyboard. |
| `app_sheet.dart:108-119`: Bare `child` inside `SingleChildScrollView` with no `AnimatedSize` / `AnimatedSwitcher` | Wrap step/dynamic bodies in `AppStepContainer` (`AnimatedSize` 220ms `AppMotion.spring` aligned `topCenter` + `AnimatedSwitcher` 220ms/120ms `AppMotion.easeOut` with `disableAnimationsOf` guard) | Eliminates abrupt height snaps when step content grows or shrinks (`pod_sheet.dart:208`) and removes duplicated step choreography (`plan_builder_sheet.dart:454`). |
| `app_sheet.dart:157-173`: `showAppSheet` omits `sheetAnimationStyle` and ignores `expandable` / `initialLarge` | Pass `sheetAnimationStyle: AnimationStyle(duration: 220ms, reverseDuration: 180ms, curve: AppMotion.spring, reverseCurve: AppMotion.easeOut)` gated by `disableAnimationsOf`, and wire or deprecate `expandable`/`initialLarge` | Aligns sheet presentation with Dew/Apple critically-damped timing (`<= 300ms`) and honors reduced motion on the modal route itself. |
| `profile_screen.dart:251`, `daily_sheet_screen.dart:236`, `duty_screen.dart:113`, `rider_customers_screen.dart:326`: Caller calls `ctrl.dispose()` immediately on `await showAppSheet(...)` | Add sheet-scoped controller lifecycle (`AppSheetControllerScope` or `onRoutePopped` after route animation completes) and migrate callers | Prevents `TextEditingController was used after being disposed` exceptions during the ~180–250ms sheet exit animation. |
| `app_gradient_button.dart:124-149`: Linear vertical gloss band + missing `sink` layer + `AppButton` has flat `FilledButton` (`app_button.dart:159`) | Use radial top `gloss` (`RadialGradient(center: Alignment.topCenter)`), add press `sink` overlay (`opacity: pressed ? 1 : 0`, `140ms` `AppMotion.easeOut`), and give primary/danger `AppButton` Dew 5-layer bead styling | Rectangle gloss shows hard ends on pills (`dew-taste` §4); `sink` + `shadow` tuck gives weighted press depth (`140ms`). |
| `app_controls.dart:24-37`: `AppSwitch` delegates to flat `Switch.adaptive` | Custom Dew 48×28 recessed well + `ClipRRect`/`Align` 380ms `AppMotion.spring` hue bead fill + 22px white glass knob stretching +5px on press (`140ms`), gated by `disableAnimationsOf` | Matches `dew-taste` §5–6 switch physics (weighted fill from left, no bounce, tactile stretch). |
| `app_controls.dart:152-182` & `liquid_glass.dart:432-449`: `_StepperIconButton` and `BubbleIconGroup` use `InkWell`/`InkResponse` with no press scale | Wrap in `_PressScaleWrap` (`scale: 0.97`, `140ms`, `AppMotion.spring`, `disableAnimationsOf` guard) | Every pressable control must respond on pointer-down with `0.97` scale (`emil-design-eng:199-213`, `apple-design` §1). |
| `liquid_glass.dart:293`: `BubbleIconButton` uses `scale: 0.94` | Standardize press scale to `0.97` (`140ms`, `AppMotion.spring`) | `0.94` reads overly squishy compared to `0.97` across `AppButton` and `AppGradientButton` (`dew-taste` §5). |
| `liquid_glass_nav_bar.dart:230-264`: `scale: 1.12`, `slide: -0.05`, and `fontWeight: w600 -> w700` on active tab | Keep constant `fontWeight: FontWeight.w500` (or `w600`), drop `1.12` bounce-up scale, and slide a single Ink highlight / tint smoothly (`220ms`, `AppMotion.spring`) | Weight changes make labels jump (`ink-taste` §3); Ink chrome settles horizontally with one sliding highlight instead of enlarging icons (`ink-taste` §5). |
| `dew_flow.dart:98-139`: `ScaleTransition(0.92 -> 1.0)` on digit columns + `AnimatedSize` on every digit + `420ms` fixed | Replace `ScaleTransition` with `ImageFiltered`/opacity + subtle vertical slide (`±0.35`, `240–320ms`, `AppMotion.spring`), and only run `AnimatedSize` when string length changes | Removes digit shrink-pop and per-frame layout jitter; matches Ink/Dew blur-slide rolling numbers (`ink-taste/references/motion.md:49`). |
| `dew_flow.dart:251-264`: `DewPipeline` animates `AnimatedContainer(width: tubeWidth * fraction)` (`AppMotion.pourDuration` 620ms) | Use `FractionallySizedBox` + `AnimatedFractionallySizedBox` or `TweenAnimationBuilder<double>` with `ClipRect`/`Align(widthFactor: t)` (`<= 420–620ms`, `AppMotion.pour`) | Avoids layout width thrashing and keeps pour strictly compositor/clip driven (`emil-design-eng:479`). |
| `app_icon_button.dart:72-98`, `liquid_glass.dart:330-355`, `liquid_glass_nav_bar.dart:292-316`: Static `Text` badges with inconsistent styles (yellow flat vs yellow bordered vs red bordered) | Unify into `AppBadge` (`Dew` red/white/blue glass bead) driving count changes with `DewFlow` | Enforces "every changing number rolls its digits" (`dew-taste` §6) and unifies badge semantics. |
| `liquid_glass.dart:417-453` (`BubbleIconGroup`), `app_controls.dart:165` (`Tooltip`): Uses default Material `Tooltip` (long exit fade, center-ish placement) | Add `AppTooltip` (Dew white bead pill / Ink solid pill, `150ms` `AppMotion.easeOut` enter, **instant `0ms` exit**) | Intersecting tooltips leave overlapping ghosts if exit is animated (`dew-taste` §6 line 103). |
| `shodasha_theme.dart:104-120`: `AppMotion.pourDuration` = `620ms`; `DewFlow` = `420ms`; `ShodashaTheme.lightTheme` omits `splashFactory` / `TooltipTheme` | Keep `pourDuration` strictly for pipeline pours (`420–620ms`), cap all UI state transitions `<= 300ms` (`fast: 120ms`, `press: 140ms`, `toastIn: 160ms`, `toastOut: 90ms`, `normal: 220ms`), and set `TooltipThemeData(exitDuration: Duration.zero)` in `buildShodashaTheme()` | Enforces `< 300ms` UI responsiveness rule (`emil-design-eng:135`) globally via theme. |

---

## 6. Prioritized Recommendations (`P0`, `P1`, `P2`)

### `P0` — Correctness, Lifecycle Safety & Broken Choreography (Fix First)

1. **Fix `AppToast` keyboard positioning & rapid-fire interruptibility**
   - **File:** `packages/shodasha_ui/lib/src/widgets/app_toast.dart:10-86, 150-169, 217-249`
   - **Changes:**
     - Replace `_activeToastEntry` / dead `_activeToastTimer` with a single controller (`_DewToastHost` / persistent `OverlayEntry`) that updates message, tone, and resets timer in-place when `showAppToast` is called rapidly, never hard-cutting an active toast.
     - Compute `bottomOffset` reactively from live `MediaQuery.viewInsetsOf(context).bottom` and `MediaQuery.viewPaddingOf(context).bottom` (remove `math.max(widget.bottomOffset, ...)` so closing the keyboard drops the toast back down; only add `LiquidGlassNavBar` `64.0 + 12.0` clearance when the keyboard is closed and a nav bar scope is present, via a lightweight `ShodashaNavBarScope` InheritedWidget).
     - Change `reverseCurve: Curves.easeIn` (`162`) to `AppMotion.easeOut`.
     - Compact padding (`horizontal: 14, vertical: 9`), `maxLines: 2`, `overflow: TextOverflow.ellipsis`.

2. **Add `AppStepContainer` + sheet `sheetAnimationStyle` + safe controller disposal lifecycle**
   - **File:** `packages/shodasha_ui/lib/src/widgets/app_sheet.dart:11-174` (and callers in `vendor_app` / `rider_app` / `user_app_donor`)
   - **Changes:**
     - Extract `AppStepContainer` (`AnimatedSize` + `AnimatedSwitcher` aligned `Alignment.topCenter`, `AppMotion.spring`/`AppMotion.easeOut`, `<= 220ms`, `disableAnimationsOf` guard) and optionally animate `AppSheet` `title` and `footer` transitions.
     - In `showAppSheet`: call `FocusManager.instance.primaryFocus?.unfocus()` before opening; pass `sheetAnimationStyle` synced with `AppMotion.normal`/`AppMotion.spring` and `disableAnimationsOf`; resolve dead `expandable` / `initialLarge` parameters (either wire `DraggableScrollableSheet` or remove dead flags); fix `SafeArea` placement so `BottomPadding` pads scrollable content when `footer == null` and `SafeArea` wraps only `footer`.
     - Provide `AppSheetScope` / `StatefulBuilder`-safe disposal (or a `showAppSheetWithControllers` / `AppSheetController` lifecycle helper tied to `ModalRoute.of(ctx)!.animation` dismissal) and fix the 4 immediate `.dispose()` call sites (`profile_screen.dart:251`, `daily_sheet_screen.dart:236-238`, `duty_screen.dart:113`, `rider_customers_screen.dart:326`).

---

### `P1` — Dew vs. Ink Material Fidelity, Icon System & Motion Polish

3. **Upgrade `Dew` beads to authentic 5-layer craft (`AppGlassBead` shared primitive)**
   - **Files:** `packages/shodasha_ui/lib/src/theme/shodasha_theme.dart:122-218`, `app_gradient_button.dart:91-222`, `app_button.dart:42-181`, `app_toast.dart:194-251`, `dew_flow.dart:332-391`, `liquid_glass.dart:81-153`
   - **Changes:**
     - Create an internal/shared `DewBeadSurface` (`face` gradient + `0.75px` `spec.edge` + `glass` bottom cyan-shifted pool/inner rim + **radial** top `gloss` + press `sink` overlay + `inkShadow`).
     - Migrate `AppGradientButton`, primary/danger `AppButton` (and `AppButtonKind.secondary` -> `AppGlassTone.white` bead), `AppToast`, `DewPipeline` beads, and `LiquidGlassIcon` onto `DewBeadSurface`.
     - Remove linear rectangular gloss bands (`app_gradient_button.dart:124-149`), white circular inner icon rings (`app_gradient_button.dart:177-192`), and white toast borders (`app_toast.dart:205-208`).
     - In `AppGradientButton` pending/busy state (`236-245`), keep the label visible and swap only the trailing icon for the spinner.

4. **Replace `AppSwitch` & upgrade `AppStepper` (`app_controls.dart`)**
   - **File:** `packages/shodasha_ui/lib/src/widgets/app_controls.dart:8-182`
   - **Changes:**
     - Build a true Dew `AppSwitch`: `48x28` recessed well (`#E2E2E6`), left-to-right animated hue bead fill (`380ms`, `AppMotion.spring`), and `22px` white Dew bead knob that stretches `+5px` horizontally on press (`140ms`).
     - Convert `AppStepper`'s value readout from flat `blueTint` (`88`) to a crisp white glass bead (`AppGlassTone.white`) using `DewFlow`, and wrap `_StepperIconButton` in `_PressScaleWrap` (`0.97`).

5. **Introduce Ink Chrome Primitives (`InkBar`, `InkPopover` / `InkMenu`) & refine `LiquidGlassNavBar` / `BubbleIconGroup`**
   - **Files:** `packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart:201-373`, `packages/shodasha_ui/lib/src/widgets/liquid_glass.dart:381-454`, new `ink_chrome.dart`
   - **Changes:**
     - Add `InkSurface` (supporting `#FDFDFD` paper in light mode and `#1B1C1F` graphite in dark mode with 1px ring, top light hairline, inner top/bottom shade, neutral drop shadow—zero gloss/glow) and `InkMenu` / `InkPopover` (trigger-anchored scale+height pour, `0.95 -> 1.0`, `AppMotion.spring`).
     - Refactor `BubbleIconGroup` (`liquid_glass.dart:381-454`) into an Ink segmented bar (`0.97` press scale, engraved 1px seam, no Material ripple overflow).
     - In `LiquidGlassNavBar`: remove `FontWeight` mutation (`261`), remove `1.12` icon enlargement (`243`), remove negative letter spacing on `11.5px` text (`262`), and slide a single subtle highlight across destinations.

6. **Unify the Icon System (`AppIcon` + `AppIcons`)**
   - **Files:** New `packages/shodasha_ui/lib/src/widgets/app_icon.dart`, `packages/shodasha_ui/pubspec.yaml`, then migrate `packages/shodasha_ui/lib/src/widgets/*.dart`
   - **Changes:**
     - Add one consistent icon dependency (`lucide_icons_flutter` stroke `1.8` or `phosphor_flutter` regular) and wrap every icon in `AppIcon(icon, size: ..., color: ..., shadow: ...)` so pack, stroke weight, and Ink/Dew shadows are controlled in one place.

---

### `P2` — Consolidation, Cross-App Parity & Theme Hygiene

7. **Promote `AppBanner` and `StatusPill` into `packages/shodasha_ui`**
   - **Files:** Move `apps/user_app_donor/lib/shared/ui/app_banner.dart` & `status_pill.dart` -> `packages/shodasha_ui/lib/src/widgets/`
   - **Changes:**
     - Restyle `AppBanner` off pastel full-box fills onto a quiet `#FFFFFF` / `#F4F4F6` surface with a semantic Dew icon bead (`1px` hairline border, `0.97` press scale on Retry).
     - Restyle `StatusPill` so active states render as calibrated Dew beads (`blue`/`green`/`red`) and neutral facts render as **white** glass beads (`dew-taste` §2).

8. **Clean `LiquidGlassCard`, `DewFlow`, `DewPipeline`, `ShimmerSkeleton`, and `AppBadge`**
   - **Files:** `packages/shodasha_ui/lib/src/widgets/liquid_glass.dart:239-589`, `dew_flow.dart:98-140, 251-264`, `shodasha_theme.dart:260-340`
   - **Changes:**
     - Remove tinted gradient card mode from `LiquidGlassCard` (`479-485`) or demote to plain `#FFFFFF` card with single header Dew bead; change `BubbleIconButton` press scale from `0.94` (`293`) to `0.97`.
     - Replace `DewFlow`'s `ScaleTransition` (`125-128`) with subtle blur+opacity+vertical slide, and gate `AnimatedSize` to string-length changes only.
     - Switch `DewPipeline`'s `AnimatedContainer(width: ...)` (`251-255`) to clip/fractional sizing (`Align(widthFactor: ...)` / `TweenAnimationBuilder`).
     - Change `ShimmerSkeleton` (`578-582`) from blue tint to calm neutral greys (`#E2E8F0` / `#F1F5F9`).
     - Extract unified `AppBadge` powered by `DewFlow` (replacing the three divergent badge implementations in `app_icon_button.dart:72`, `liquid_glass.dart:330`, `liquid_glass_nav_bar.dart:292`) and configure `TooltipThemeData(waitDuration: Duration(milliseconds: 400), showDuration: Duration(seconds: 2))` + instant exit behavior in `buildShodashaTheme()`.
     - Remove `letterSpacing: 0.1` / `-0.1` inconsistencies on small text (`shodasha_theme.dart` typography scale).
