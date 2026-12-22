# Feature Spec: UI Liquid Glass, Sky-Water Gradient, Lucide Icon Gradient & Message Elevation

## Status
Approved (2026-12-22)

## Problem Statement
Following the ADR-298 (`feat/ui-motion-ink-dew-upgrade`) pass, three visual regressions and polish gaps were reported across the Flutter apps (`user_app_donor`, `vendor_app`, `rider_app`):
1. **App Gradient Removed:** `kSkyWaterHeaderGradient` and `SkyWaterBackdrop` in `packages/shodasha_ui` were flattened to `#F8FAFC` / `SizedBox.shrink()`, and `apps/user_app_donor` tabs (`customer_home_screen.dart`, `my_orders_screen.dart`, `subscription_screen.dart`, `donor_wallet_screen.dart`, `donor_profile_screen.dart`, `donor_shell.dart`) and missing tabs in `vendor_app`/`rider_app` (`earnings_screen.dart`, `rider_money_screen.dart`) lost the signature Sky-Water Blue header gradient.
2. **Buttons Lack Liquid Glass + Repel Effect:** `AppGradientButton` and `AppButton` render static painted `DewBeadSurface` boxes without `g1455` `GlassSurface`, `kShodashaWaterRipple` (`GlassRipple` water-wave repel impulse), or pointer hover sheen.
3. **Lucide Icons & Icon Buttons Feel Flat:** `AppIcon`, `LiquidGlassIcon`, `BubbleIconButton`, `AppIconButton`, and `BubbleIconGroup` render flat single-color icons inside plain `#FDFDFD` circles/pills without blue gradients, liquid glass + ripple, or touch + hover animation.
4. **Message UI Elevation Opportunity:** `showAppToast` and `AppBanner` work cleanly, and can be elevated with tinted Liquid Glass + ripple, animated status icons, an auto-dismiss progress hairline (pausing on hold/drag), and an upgraded `AppBanner` with a liquid-glass icon bead and pill Retry button.

## Non-Negotiable Constraints
- **Do NOT touch `LiquidGlassNavBar`** (`packages/shodasha_ui/lib/src/widgets/liquid_glass_nav_bar.dart`) — the current 0-opacity liquid glass homebar is locked as-is.
- Keep `packages/shodasha_ui` as the single reusable component source across all 3 Flutter apps (`user_app_donor`, `vendor_app`, `rider_app`).
- Keep `DewBeadSurface` inside `AppButton` / `AppGradientButton` so existing contrast/enabled invariants and tests stay intact.
- Honor `MediaQuery.disableAnimationsOf(context)` everywhere; animate only `transform`, `opacity`, and `g1455` GPU shader effects.
- Keep all interactive targets `>= 48dp` (`ShodashaTheme.minTarget`) and preserve WCAG AA contrast (`white` icons on solid colored primary/money/danger buttons; blue gradient on light/clear liquid glass icon surfaces).

## Requirements

### 1. Reusable App Gradient (`SkyWaterBackdrop`, `SkyWaterBackdropRegion`, `SkyWaterScaffoldBody`)
- Restore `kSkyWaterHeaderGradient`:
  `#93C5FD` (`skyLight`) → `#BAE6FD` (`skyWash`) → `#E0F2FE` (`blueTint`) → `#F8FAFC` (`bg`) with smooth stops `[0.0, 0.34, 0.72, 1.0]`.
- Restore `SkyWaterBackdrop` (positioned top gradient band `height + topPad`) and `SkyWaterBackdropRegion` (`GlassBackdrop.painter(SkyWaterProxyPainter)`).
- Add a clean reusable wrapper `SkyWaterScaffoldBody` (or backdrop helper) in `shodasha_ui` and apply `SkyWaterBackdrop` consistently across:
  - `apps/user_app_donor`: `DonorShell` (and `DonorHomeTab` transparent over `DonorShell` gradient), `MyOrdersScreen`, `SubscriptionScreen`, `DonorWalletScreen`, `DonorProfileScreen`, `AddressScreen`, `SupportScreen`, `NotificationsScreen`, `PaymentHistoryScreen`, `TrackingScreen`, `BillScreen`.
  - `apps/vendor_app`: already has `EmeraldGlassBackdrop`/`SkyWaterBackdrop` on most screens; add to `EarningsScreen` and `DailySheetScreen`.
  - `apps/rider_app`: already has `SkyWaterBackdrop` on Delivery/Customers/Shift/Login; add to `RiderMoneyScreen`.

### 2. Liquid Glass + Repel/Ripple + Hover Buttons (`AppGradientButton`, `AppButton`, `AppPressWrap`)
- **Primary / Money / Danger (`AppGradientButton`, `AppButtonKind.{primary, money, danger}`):**
  - Keep calibrated Dew tone gradient fill (`DewBeadSurface`) as the base color & contrast anchor.
  - Layer `g1455` `GlassSurface` (`finish: kClearButtonGlassFinish`, `labelled: false`, `ripple: kShodashaButtonRipple`) inside the clipped rounded shape so touch triggers the same viscous water-wave/repel dimple as the homebar, without losing button color readability.
  - Add pointer hover state (`MouseRegion` + `SystemMouseCursors.click`) that gently lifts (`scale 1.015`) and brightens the specular gloss (`hovered` state in `AppPressWrap` / `DewBeadSurface`), while press sinks (`scale 0.97`).
- **Secondary (`AppButtonKind.secondary`):**
  - Clear/frosted Liquid Glass surface (`GlassSurface` + `kSecondaryGlassFinish` with subtle `#0284C7` blue border + `kShodashaButtonRipple`), crisp `#0369A1` blue text & blue-gradient Lucide icon, hover sheen + press sink.
- **Ghost (`AppButtonKind.ghost`):**
  - Keep lightweight text button with subtle hover tint & `0.97` press sink.

### 3. Lucide Icons — Blue Gradient + Liquid Glass + Touch & Hover (`AppIcon`, `LiquidGlassIcon`, `BubbleIconButton`, `AppIconButton`, `BubbleIconGroup`)
- Add `AppGradientIcon` / `AppIcon(..., gradient: ...)` using `ShaderMask` (`BlendMode.srcIn`) with `kShodashaIconGradient` (`#38BDF8 -> #0284C7 -> #0369A1`), defaulting automatically on light/clear liquid glass icon surfaces (`LiquidGlassIcon`, `BubbleIconButton`, `AppIconButton`, `BubbleIconGroup` when using brand blue) while keeping `white` icons on dark/colored CTA buttons (`AppGradientButton`, `AppButtonKind.{primary, money, danger}`).
- Upgrade `LiquidGlassIcon`, `BubbleIconButton`, `AppIconButton`, and `BubbleIconGroup` to:
  - Render over a crisp `GlassSurface` (`finish: kClearIconGlassFinish`, `labelled: false`) + `kShodashaButtonRipple` (`GlassRipple`) for tactile water-wave repel on tap.
  - Add `MouseRegion` hover animation (subtle `1.05` scale + brighter inner rim/gloss + pointer cursor) and `AppPressWrap` touch press (`0.95` sink + haptic).

### 4. Elevated Success & Message UI (`showAppToast`, `AppBanner`)
- **`showAppToast` (`app_toast.dart`):**
  - Tinted Liquid Glass pill (`GlassSurface` over `DewBeadSurface` or tinted `GlassFinish` + `kShodashaWaterRipple` on tap/drag).
  - Animated Lucide status icon: spring pop (`0.65 -> 1.0`) for success check, subtle horizontal micro-nudge (`±3px` once) for error.
  - Thin 2px translucent auto-dismiss progress hairline along the bottom of the pill that drains over `displayDuration` and pauses while the user holds/drags the toast.
- **`AppBanner` (`app_banner.dart`):**
  - Subtle status-tinted surface wash (`dangerTint` / `blueTint` / `greenTint` blended on white) + hairline border.
  - Leading liquid-glass icon bead (`DewBeadSurface` + `GlassSurface` rim).
  - Replace plain `TextButton` Retry/Refresh with a compact, 48dp-target liquid-glass pill action button (`GlassSurface` + `kShodashaButtonRipple` + touch/hover scale).

## Acceptance Criteria
1. `LiquidGlassNavBar` is byte-for-byte untouched.
2. Top Sky-Water gradient is visible across Customer, Vendor, and Rider screens.
3. Buttons and Lucide icon controls show `g1455` Liquid Glass + `GlassRipple` repel + blue icon gradient (on light glass) + touch/hover motion, all gated by `MediaQuery.disableAnimationsOf`.
4. Toasts and banners reflect the elevated liquid-glass, animated icon, progress hairline, and pill action design.
5. `flutter analyze` (0 issues) and `flutter test` pass across `shodasha_ui`, `user_app_donor`, `vendor_app`, and `rider_app`.
