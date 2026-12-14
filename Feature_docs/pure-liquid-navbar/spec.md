# Pure 0-Opacity Liquid Glass Navigation Bar (`050-pure-liquid-navbar`)

## 1. Context & Branch Base
- Base: `main` (`0593e8d`, ADR-282) fast-forward merged with `047-payment-module-accuracy` (`ee135d4`, ADR-283).
- Excluded: `048-state-machines-and-bounds` UI/bounds and `049-liquid-glass-redesign`.

## 2. Design Requirements
1. **True 0-opacity liquid glass (`g1455`):**
   - `kPureClearLiquidFinish = GlassFinish.clear.copyWith(tint: const Color(0x00FFFFFF))` (`alpha == 0.0`, `blurSigmaLogical == 0.0`, measured `clear` refraction + `kCalibratedRim` specular edge).
   - `GlassSurface(labelled: false)` + `ShodashaGlassHost(minLabelContrast: null)` so `g1455` never dims the clear glass to meet a contrast floor.
2. **Full-width default docked bar, zero pill:**
   - Remove floating capsule margins, `BorderRadius.circular(38)`, `GlassTravel`, `GlassDropStretchDriver`, and the inner circular/pill droplet lens.
   - `LiquidGlassNavBar` fills `100%` of the bottom bar width (`BorderRadius.zero`) and absorbs `MediaQuery.viewPaddingOf(context).bottom` internally (no outer `SafeArea` or `DewScrollEdge` clipping it).
3. **Pure liquid effect & pure motion ONLY on the navigation bar across all 3 apps:**
   - Nav bar motion: GPU viscous liquid ripple (`kShodashaWaterRipple` via `GlassRipple`) on touch/drag, horizontal pointer-scrub across tabs with `HapticFeedback.selectionClick()`, and spring-eased icon water-fill + scale (`1.12x`) + lift (`-0.05`) on active/hovered tabs.
   - All non-nav-bar `g1455` glass surfaces (`AppGradientButton`, `BubbleIconButton`, `BubbleIconGroup`, `DewScrollEdge`, `AppSwitch`, `AppStepper`, `showAppToast`, `showAppSheet`/`showAppDialog`) use crisp non-glass Dew/Material primitives.
   - Shared automatically across `apps/user_app_donor` (`DonorShell`), `apps/vendor_app` (`VendorShell`), and `apps/rider_app` (`RiderShell`).

## 3. Acceptance Criteria
- `flutter analyze` and `flutter test` pass across `packages/shodasha_ui`, `apps/user_app_donor`, `apps/vendor_app`, and `apps/rider_app`.
- Only `glass_host.dart` and `liquid_glass_nav_bar.dart` import `package:g1455/g1455.dart`.
- Context files (`progress-tracker.md`, `flow.md`, `decision.md`) are synced.
