# Feature Spec: First-5-Seconds Onboarding, Full-Bleed Hero, Deep-Ocean Dark Mode & Jelly Motion

> Status: **Pending Explicit User Approval** (Design-First Hard Gate — zero code written)
> Scope: `apps/user_app_donor` + `packages/shodasha_ui` (and regression verification across `apps/rider_app`, `apps/vendor_app`)

---

## 1. Locked Owner Decisions (Clarifying Interview)

1. **Step 2 Deposit Truth (A1):** Match the live app (`₹0 upfront jar deposit`, `₹650 only if a jar is damaged or lost`, and read live `deposit_per_jar` dynamically from `GET /v1/catalog` via `CatalogRates` when loaded).
2. **Hero Artwork (A2):** Generate a fresh wide **Sky-Water Blue 3D delivery hero scene** (Shodasha delivery auto + 20L jar on clear sky-water daylight backdrop with calm lower fade zone) replacing `assets/delivery_hero.png`, rendered edge-to-edge (`BoxFit.cover`, `42%–50%` viewport height) and feathered smoothly into `ShodashaTheme.bgOf(context)` in both Light and Deep-Ocean Dark mode.
3. **First-Launch Cadence & Step Visuals (A3):** Show the 3-step onboarding **once on first install** (persisted in `SharedPreferences` key `shodasha_onboarding_seen_v1`), using the Sky-Water Blue hero + crisp UI-preview cards and a top-right `Skip` button (`>= 48×48dp`). Returning guests boot straight into `DonorShell` (`Guest Mode`).
4. **Jelly Motion & Dark Ocean Palette (A4):** **Tactile & composed** Jelly Motion (`~8dp` max rubber-band follow + `1–2` subtle damped spring settles) on `AppButton` and `AppGradientButton`, paired with a **luminous Deep-Ocean Blue** dark palette (`#0C4A7E` → `#081629`) with single-hairline tonal surfaces.

---

## 2. Architecture & Component Tree

### 2.1 First-Launch Routing & Predictive Back State Machine (`AuthGate` + `DonorShell`)

```
Cold Start (_boot)
  ├─ Session valid & mustChangePassword ──▶ _ForcedPasswordChangeScreen
  ├─ Session valid ───────────────────────▶ DonorShell (Authenticated)
  └─ Unauthenticated:
       ├─ onboardingSeen == false ────────▶ OnboardingScreen (Steps 1 → 2 → 3)
       │     ├─ Skip / Explore App First ─▶ mark seen ──▶ DonorShell (Guest Mode)
       │     └─ Sign In / Create Account ─▶ mark seen ──▶ DonorLoginScreen
       └─ onboardingSeen == true ─────────▶ DonorShell (Guest Mode)
```

**Step-by-Step Android Back (`PopScope`):**

1. `DonorLoginScreen`:
   - If `_mode != AuthMode.welcome` (i.e. `signIn`, `create`, `inviteOtp`) and `widget.initialMode == null`: `PopScope(canPop: false)` intercepts Back and transitions back to `AuthMode.welcome`.
   - Else if `onBackToGuest != null` (opened from Guest Mode or Onboarding): Back returns cleanly to `Guest Home` (or Onboarding if `onBackToOnboarding` applies).
2. `OnboardingScreen`:
   - On Step 2 or Step 3 (`_page > 0`): `PopScope(canPop: false)` animates back to `_page - 1`.
   - On Step 1 (`_page == 0`): allows system exit (or pops if pushed from Help/Profile).
3. `DonorShell`:
   - Secondary tab (`Orders`, `Plans`, `Wallet`, `Profile`) → returns to `Home` tab.
   - `Home` tab → double-back toast (`Press back again to exit`) → `SystemNavigator.pop()`.

---

## 3. Screen Wireframes

### 3.1 3-Step Onboarding Stepper (`apps/user_app_donor/lib/features/auth/onboarding_screen.dart`)

```
+---------------------------------------------------+
|                                      [  Skip  ]   |  <- >=48dp touch target
|                                                   |
|   [ Step 1: Edge-to-edge Sky-Water Hero Scene ]   |
|   [ Step 2: Live UI-Preview Plan & ₹0 Deposit ]   |  <- 44% viewport height
|   [ Step 3: Live Map Route + 4-digit OTP Card ]   |
|                                                   |
|~~~~~~~~~ gradient fade into bgOf(context) ~~~~~~~~|
|                                                   |
|  o  ===  o                                        |  <- Animated pill dots
|                                                   |
|  Step 1: Pure 20L water, every morning            |
|  Delivered to your doorstep between 7 AM – 12 PM. |
|  No phone calls or chasing vendors.               |
|                                                   |
|  (Step 2: Flexible plans, ₹0 upfront deposit)     |
|  (Pause or resume anytime. Only ₹650 if a jar is  |
|   damaged or lost — zero lock-in.)                |
|                                                   |
|  (Step 3: Live rider map & doorstep OTP)          |
|  (Follow your rider in real time and confirm      |
|   every jar handover with a 4-digit OTP.)         |
|                                                   |
|  Steps 1–2: [         Next  ->         ]          |  <- AppGradientButton (Jelly)
|  Step 3:    [ Explore App First (Guest) ]         |  <- AppGradientButton (Primary)
|             [  Sign In / Create Account ]         |  <- AppButton (Secondary)
+---------------------------------------------------+
```

### 3.2 Full-Top Hero Welcome / Login (`DonorLoginScreen`)

```
+---------------------------------------------------+  <- SafeArea(top: false)
|                                                   |
|   Edge-to-edge Sky-Water Blue 3D Delivery Hero    |  <- Welcome: 45% screen height
|   (BoxFit.cover, NO floating circular back btn)   |     Form: compacts smoothly to 108dp
|                                                   |
|~~~~~~~~~ seamless multi-stop bottom fade ~~~~~~~~~|
|                                                   |
|  Shodasha · 20L Delivery                          |
|  Pure 20L water, delivered each morning           |
|                                                   |
|  [Sun] Morning doorstep delivery (7 AM – 12 PM)   |
|  [RO ] Sealed RO + UV purification                |
|  [Rs0] ₹0 upfront jar deposit (₹650 on damage)    |
|                                                   |
|  [              Sign in                 ]         |  <- AppButton (Jelly)
|  [           Create account             ]         |  <- AppButton (Jelly)
|       Have a family invite? Sign in with OTP      |
+---------------------------------------------------+
```

### 3.3 Clean Top-Bar Brand Mark (`DonorTopBar`)

```
Before: [ [logo] ]  Shodasha               (Bell)
         ^- 40x40 bordered/padded box

After:  [logo]  Shodasha                   (Bell)
         ^- Unboxed transparent mark (32dp height), crisp dark/light alpha
```

*Note on `assets/logo.png`*: Existing PNG has black `#040506` ink with near-white `(254,254,254,115)` edge pixels. We will clean its background alpha cleanly so it renders without white fringes on both Light (`#F8FAFC`) and Deep-Ocean Dark (`#0C4A7E`) surfaces (using `ColorFilter.mode` or dark-mode ink tinting).

---

## 4. Luminous Deep-Ocean Dark Mode & Zero Ghost Cards

### 4.1 Token Palette (`packages/shodasha_ui/lib/src/theme/shodasha_theme.dart`)

| Token | Old Dark Value | New Deep-Ocean Dark | Purpose / Contrast |
| --- | --- | --- | --- |
| `bgDark` | `#0B1220` | `#081629` | Deep ocean slate ground (high contrast, zero pitch black) |
| `surfaceDark` | `#131E33` | `#0F243E` | Tonal elevated card surface |
| `surfaceElevatedDark` | `#1A2842` | `#163152` | Raised rows, inputs, sheets |
| `borderDark` | `#337DD3FC` (20% cyan) | `#1FFFFFFF` (12% cool white) | Single crisp 1px hairline — zero neon halo |
| `blueAccentDark` | `#38BDF8` | `#38BDF8` | Crisp luminous sky-blue accent (>= 4.5:1 on `#0F243E`) |
| `blueTintDark` | `#0F2942` | `#113257` | Soft ocean-blue pill/badge tint |
| `AmbientWaterCanvas` Dark Stops | `#0C2A45` → `#0F223A` → `#0D182C` → `#0B1220` | `#0C4A7E` → `#0D355C` → `#0A213A` → `#081629` | Rich luminous ocean blue bleeding behind status bar |

### 4.2 Bug Fix in Light Theme (`buildShodashaTheme()`)
- Remove the misplaced `*Dark` tokens (`inkDark`, `surfaceDark`, `borderDark`) from Light Theme's `iconTheme`, `textTheme`, `bottomSheetTheme`, `dialogTheme`, `popupMenuTheme`, and `listTileTheme`.

### 4.3 Eliminating Overlapping Card Lines ("Ghost Cards")
- Refactor `LayeredGlassSurface` (`ambient_water_hero.dart`) and `LiquidGlassCard` (`liquid_glass.dart`):
  - **Single elevation rule:** Never stack outer `boxShadow` under a translucent `BackdropFilter` + inner `Border.all` inside the same silhouette.
  - Default cards use a **clean tonal fill** (`surfaceOf(context)` / subtle top-to-bottom single-hue tint) + **one crisp `1px` hairline border** (`borderOf(context)` in Dark, `Colors.white` hairline in Light over `AmbientWaterCanvas`), with **zero `BackdropFilter` inside scrolling lists** (`blurSigma` defaults to `0` on list cards; reserved solely for `LiquidGlassNavBar` via `g1455` or explicitly opted-in static overlays).
  - Where a floating element uses soft neutral shadow in Light Mode, omit the conflicting outer shadow in Dark Mode so elevation is purely tonal + hairline.

---

## 5. Interactive Jelly Motion Specification (`AppButton` & `AppGradientButton`)

### 5.1 Shared Physics Primitive (`JellyPressMotion` in `packages/shodasha_ui/lib/src/widgets/button_motion_parts.dart`)
- **Pointer Capture (`Listener`):** Tracks `onPointerDown`, `onPointerMove`, `onPointerUp`, `onPointerCancel` plus `VelocityTracker` (or timestamped delta sample).
- **Phase 1 — Instant Down (`0ms` lag):** Compresses scale smoothly to `0.968` (`AppMotion.press` 140ms `easeOut`) + `HapticFeedback.lightImpact()`.
- **Phase 2 — Rubber-Band Finger Follow:**
  - Displacement from grab origin `dx`, `dy` passed through Apple's rubber-band formula:
    `rubberBand(delta, maxTravel, c = 0.55) = (delta * maxTravel * c) / (maxTravel + c * delta.abs())`
  - Clamped safely to `maxX = 8.0dp`, `maxY = 5.0dp`, plus subtle proportional squash/stretch (`scaleX = 1.0 + (dx.abs() / 8.0) * 0.018`, `scaleY = 1.0 - (dy.abs() / 5.0) * 0.015`, clamped within `[0.955, 1.025]`).
- **Phase 3 — Velocity-Aware Spring Settle:**
  - On `onPointerUp` / `onPointerCancel`, hands off clamped release velocity into independent X & Y `SpringSimulation` (`SpringDescription(mass: 1.0, stiffness: 320.0, damping: 18.0)` — `~1–2` subtle damped settles, zero jitter) via `AnimationController.animateWith(...)`.
- **Safety Guards:**
  - **Drag-out cancel:** If pointer moves beyond `28dp` outside the button's hit rect before release, mark cancelled so `onTap` / `onPressed` / `onPressedAsync` **never misfires** on release, while still springing the button cleanly back to rest.
  - **Reduced Motion:** When `MediaQuery.disableAnimationsOf(context)` is true, skip translation, stretch, and spring simulation—falling back to an instant/opacity press state.
  - **Existing State Machine Preserved:** Keeps `_asyncBusy` double-tap lock, `DrawnCheckMark`, `SuccessShiftLabel`, `Semantics`, and `48dp` minimum touch targets intact.

---

## 6. Planned File Changes (After Approval)

- `apps/user_app_donor/assets/delivery_hero.png` — Fresh wide Sky-Water Blue 3D delivery hero scene (generated via `image-generator` and compressed cleanly).
- `apps/user_app_donor/assets/logo.png` — Cleaned transparent alpha channel (zero white fringe in Dark Mode).
- `packages/shodasha_ui/lib/src/theme/shodasha_theme.dart` — Deep-Ocean Dark tokens + Light `ThemeData` bug fix.
- `packages/shodasha_ui/lib/src/widgets/ambient_water_hero.dart` — Rich Deep-Ocean `AmbientWaterCanvas` + single-line `LayeredGlassSurface` (no ghost-card double lines).
- `packages/shodasha_ui/lib/src/widgets/liquid_glass.dart` — Align `LiquidGlassCard` single-elevation rules.
- `packages/shodasha_ui/lib/src/widgets/button_motion_parts.dart`, `app_button.dart`, `app_gradient_button.dart` — Shared `JellyPressMotion` physics widget.
- `apps/user_app_donor/lib/features/auth/onboarding_screen.dart` — New 3-step swipeable onboarding + `Skip` + Guest/Auth fork + `PopScope`.
- `apps/user_app_donor/lib/features/auth/auth_gate.dart` — First-install `onboardingSeen` check + step-by-step `PopScope` transitions.
- `apps/user_app_donor/lib/features/auth/login_screen.dart` — `45%` edge-to-edge hero cover with seamless bottom fade, remove floating circular back button, add `PopScope` step-back.
- `apps/user_app_donor/lib/features/home/widgets/top_bar.dart` — Plain unboxed brand mark with Dark Mode crispness.
- Tests & Context sync: `packages/shodasha_ui/test/*`, `apps/user_app_donor/test/*`, `context/{progress-tracker,flow,decision}.md`.
