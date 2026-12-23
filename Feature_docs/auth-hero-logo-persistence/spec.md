# Feature Spec — Persistent Half-Screen Auth Hero Logo in Vendor & Rider Apps (`ADR-311`)

## Problem
On `apps/user_app_donor/lib/features/auth/login_screen.dart`, switching from Welcome (`AuthMode.welcome`) to Login or Create Account keeps the large top `_buildHeroBanner` (`delivery_hero.png`) visible across both states. In `apps/vendor_app` (`VendorCodeScreen`) and `apps/rider_app` (`LoginScreen`), the large `assets/logo.png` header was shown on the welcome screen (`heroHeight = minHeight * 0.36`) and disappeared completely on `_buildFormView`.

## Design
1. Extract a shared `_buildHeroBanner({required double minHeight, required bool showBackButton})` helper in both `apps/vendor_app/lib/features/auth/vendor_code_screen.dart` and `apps/rider_app/lib/features/auth/login_screen.dart` using `heroHeight = (minHeight * 0.42).clamp(220.0, 340.0)` and `Image.asset('assets/logo.png', width: double.infinity, fit: BoxFit.contain)` (matching User App's top back-button + full-width large hero proportion).
2. Render `_buildHeroBanner` identically at the top of both `_buildWelcomeView` and `_buildFormView` in both apps (`showBackButton: false` on welcome, `showBackButton: true` on sign-in form), replacing `VendorCodeScreen`'s standalone back icon and `RiderPageHeader`'s duplicate back row in `_buildFormView`.
3. Keep `SingleChildScrollView` + keyboard `viewInsets` padding so form inputs remain reachable with zero `RenderFlex` overflow.
