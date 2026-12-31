# Feature Spec — Resilience, Accessibility, Draft Persistence, Double-Tap Safety & Dark Mode

- **Branch:** `feat/ui-crystal-glass-elevation`
- **Status:** **Implemented & Verified** (`A1–A4` locked by user)
- **Skills Loaded:** `design-basics/guardrails.md`, `design-patterns/SKILL.md`, `flutter-ui-essentials/SKILL.md`, `apple-design/SKILL.md`, `emil-design-eng/SKILL.md`, `find-animation-opportunities/SKILL.md`, `ssdlc/SKILL.md`

---

## 1. Current Audit Findings (Observed Across Repo)

| Requirement | Current State | Gaps Found |
|---|---|---|
| **1. No internet (offline message + keep loaded + Retry)** | `DonorShell`, `Wallet`, `Orders`, `Subscriptions`, `Rider Delivery`, and `Vendor Route` use `AppBanner.offline` / `AppStateView.error` + cached snapshots. | Audit and align remaining tabs (`CustomerHome`, `Rider Shift/Money`, `Vendor Customers/Earnings`) so loaded cached lists never wipe on offline refresh and every offline banner exposes an actionable `Retry` callback. |
| **2. Large text (support max OS text scale, nothing cut off, buttons stay visible)** | **Defects:** All 3 `main.dart` files clamp `textScaler` to `max 1.35x` (`user_app_donor/lib/main.dart:192`, `rider_app/lib/main.dart:122`, `vendor_app/lib/main.dart:149`). Fixed heights/1-line truncations in `AppButton` (`height: 52`), `AppGradientButton`, `LiquidGlassPageHeader`, `LiquidGlassNavBar`, and summary headers risk clipping above `1.5x–2.0x`. | Remove `1.35` clamp; allow full system accessibility scale (tested at `2.0x+`), replace fixed heights with `ConstrainedBox(minHeight: ...)`, allow multi-line wrapping with `softWrap: true`, and keep primary/sheet footer buttons reachable on screen via scrollable bodies and non-clipped sticky footers. |
| **3. Saved forms (keep typed values across app close/reopen)** | **Gap:** Only `booking_sheet.dart` (`_damage_accepted`) and `plan_builder_sheet.dart` persist boolean agreement prefs. Half-typed text in Customer (`Login/Register`, `AddressFormSheet`, `SupportScreen`, `Booking`/`Plan` notes), Rider (`PodSheet`, `CashDeclaration`, `RiderMoneyScreen`), and Vendor (`AddCustomerSheet`, `AddRider`, `SupportScreen`, `DutyClose`) is lost on kill. | Create lightweight `FormDraftStore` over `SharedPreferences` (debounced write on change, restore in `initState`, clear on submit) across primary forms; never persist passwords or OTPs (`ssdlc` hygiene). |
| **4. Double taps (work once + busy until done)** | `AppButton` and `AppGradientButton` disable taps while `busy == true`, and several forms track `_submitting`. Some CTAs pass inline async callbacks or lack synchronous pre-`setState` re-entrancy guards. | Add synchronous `onTap`/`onPressed` re-entrancy lock + async `Future` busy tracking in `AppButton` and `AppGradientButton`, and wire explicit `busy` state across all remaining submit/retry CTAs. |
| **5. Dark mode (every text & icon readable in light & dark)** | **Missing:** `shodasha_theme.dart` only defines `buildShodashaTheme()` (light). None of the 3 `main.dart` apps pass `darkTheme` or `themeMode`. Shared widgets & screens reference static light `ShodashaTheme.ink`, `bg`, `surface`, `muted`, `border`, and `Colors.white`. | Add `buildShodashaDarkTheme()` + adaptive `Theme.of(context)` / `ColorScheme` helpers in `shodasha_theme.dart` (`ThemeMode.system` default + optional user toggle), update `AmbientWaterCanvas`, `LayeredGlassSurface`, `LiquidGlassCard`, `LiquidGlassNavBar`, `ShodashaType` consumers, and screen colors for WCAG AA contrast (`>= 4.5:1`) in both light and dark modes. |

---

## 2. Execution & Delivery Sequence (Subject to User Approval)

1. Implement & verify all 5 items across `packages/shodasha_ui`, `apps/user_app_donor`, `apps/rider_app`, and `apps/vendor_app`.
2. Add focused automated proof tests demonstrating all 5 behaviors passing cleanly.
3. Commit cleanly on `feat/ui-crystal-glass-elevation`, push to `origin`, and create a Pull Request to `main` via `gh pr create` **without merging**.
4. Launch the live app on Windows desktop / Chrome so the user can visually verify the UI and all 5 behaviors interactively.
