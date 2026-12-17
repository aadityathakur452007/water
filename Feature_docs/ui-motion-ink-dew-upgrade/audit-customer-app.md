# Customer App (`apps/user_app_donor`) — Dew + Ink UI & Motion Upgrade Audit

**Scope:** All Dart UI/controller files under `apps/user_app_donor/lib/` (55 files discovered) audited against `shodasha_ui` primitives (`packages/shodasha_ui/lib/src/`), `States.md`, `dew-taste`, `ink-taste`, `unslop`, and `emil-design-eng`.

---

## Inventory of Audited Files (`apps/user_app_donor/lib/`)

- **App Root & Core:** `main.dart`, `core/api_client.dart`, `core/payment_config.dart`, `core/constants/app_constants.dart`
- **Auth:** `features/auth/auth_gate.dart`, `features/auth/login_screen.dart`, `features/auth/auth_controller.dart`, `features/auth/auth_api_impl.dart`
- **Shell & Home:** `features/shell/donor_shell.dart`, `features/home/customer_home_screen.dart`, `features/home/widgets/top_bar.dart`, `features/home/widgets/featured_products.dart`, `features/home/widgets/home_allowance_widgets.dart`, `features/home/widgets/home_delivery_cards.dart`, `features/home/notifications_screen.dart`
- **Booking & Checkout:** `features/booking/booking_sheet.dart`, `features/booking/booking_sheet_widgets.dart`, `features/booking/quote_confirm.dart`, `features/booking/stepper.dart`, `features/booking/booking_controller.dart`, `features/booking/checkout_service.dart`, `features/booking/product_catalog.dart`
- **Subscriptions:** `features/subscriptions/plan_builder_sheet.dart`, `features/subscriptions/widgets/plan_builder_cards.dart`, `features/subscriptions/subscription_screen.dart`, `features/subscriptions/widgets/subscription_cards.dart`, `features/subscriptions/widgets/subscription_sheets.dart`, `features/subscriptions/subscription_controller.dart`
- **Addresses:** `features/addresses/address_screen.dart`, `features/addresses/address_form_sheet.dart`, `features/addresses/address_controller.dart`, `features/addresses/selected_address_store.dart`
- **Returns:** `features/returns/return_sheet.dart`, `features/returns/returns_controller.dart`
- **Wallet & Payments:** `features/wallet/donor_wallet_screen.dart`, `features/wallet/payment_history_screen.dart`, `features/wallet/wallet_controller.dart`
- **Orders, Tracking & Rating:** `features/orders/my_orders_screen.dart`, `features/orders/order_card.dart`, `features/orders/tracking_screen.dart`, `features/orders/widgets/tracking_cards.dart`, `features/orders/bill_screen.dart`, `features/orders/rating_sheet.dart`, `features/orders/orders_controller.dart`, `features/orders/order_models.dart`, `features/orders/orders_repositories.dart`
- **Support, Profile & Legal:** `features/support/support_screen.dart`, `features/support/support_controller.dart`, `features/profile/donor_profile_screen.dart`, `features/profile/edit_profile_sheet.dart`, `features/profile/profile_controller.dart`, `features/legal/privacy_policy_screen.dart`
- **Shared:** `shared/ui/app_banner.dart`, `shared/ui/app_card.dart`, `shared/ui/app_state_view.dart`, `shared/ui/app_text_field.dart`, `shared/ui/incoming_order_sheet.dart`, `shared/ui/status_pill.dart`, `shared/audio/confirm_sound.dart`

---

## 1. Abrupt Sheet Resizing & Step-to-Step Overlaps

### Root Cause in Shared Sheet Infrastructure
- `packages/shodasha_ui/lib/src/widgets/app_sheet.dart:147-174` (`showAppSheet`) accepts `bool expandable = true` and `bool initialLarge = false` (lines 153-154), **neither of which is ever read or forwarded** inside `showModalBottomSheet(...)`. Callers passing `initialLarge: true` (`booking_sheet.dart:53`, `plan_builder_sheet.dart:55`) still shrink-wrap to Step 1's height and jump later.
- `AppSheet` (`app_sheet.dart:46-50`) adjusts `maxHeight` on `keyboardInset` cleanly, **but** 8 of the 12 sheets in `apps/user_app_donor` bypass `AppSheet` altogether and build raw `SingleChildScrollView` or bare `Column` containers with missing `maxHeight` guards or missing `AnimatedSize`.

### Sheet-by-Sheet Diagnosis

#### 1.1 `BookingSheet` / `_CheckoutSheet` (`features/booking/booking_sheet.dart`)
- **Hard step snap (no height or content transition):** Lines `853-874`:
```dart
Flexible(
  child: SingleChildScrollView(
    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
    padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
    child: Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_step == 0)
          _AddressRow(address: widget.address, onChange: widget.onChangeAddress)
        else if (_step == _payStepIdx)
          _payStep(busy)
        else
          _scheduleStep(),
      ],
    ),
  ),
),
```
  Step 0 (`_AddressRow`, ~76dp tall) -> Step 1 (`_scheduleStep` with `TableCalendar` ~430dp, or `_payStep` ~340–480dp) -> inline `_Phase.error` box (`1115-1223`, +110dp) -> loading/ready swap in `_moneyCard()` (`1378-1416`) all **snap instantaneously in 1 frame**.
- **Keyboard / small-screen top-clipping risk:** Lines `821-830` wrap `Padding(bottom: viewInsets.bottom)` around `ConstrainedBox(maxHeight: MediaQuery.sizeOf(context).height * 0.9)` without subtracting `viewInsets.bottom` or `viewPaddingOf(context).top` (unlike `AppSheet` at `app_sheet.dart:41-44`).
- **Double-sheet flash on completion:** `features/shell/donor_shell.dart:389-397` pops `_CheckoutSheet` (`Navigator.of(context).pop()`) and immediately calls `showOrderConfirm(...)`, causing a jarring drop-and-pop-up sheet swap instead of an inline transition or clean toast/receipt.

#### 1.2 `PlanBuilderSheet` (`features/subscriptions/plan_builder_sheet.dart`)
- **Step 1 -> Step 2 overlap & center collision:** Lines `454-492`:
```dart
AnimatedSize(
  duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
  curve: _kEaseOut,
  alignment: Alignment.topCenter,
  child: AnimatedSwitcher(
    duration: reduceMotion ? Duration.zero : const Duration(milliseconds: 220),
    switchInCurve: _kEaseOut,
    switchOutCurve: _kEaseOut,
    transitionBuilder: (child, anim) {
      if (reduceMotion) return child;
      final forward = _phase != _PlanBuilderPhase.selectJars;
      final slide = Tween<Offset>(
        begin: Offset(forward ? 0.05 : -0.05, 0),
        end: Offset.zero,
      ).animate(anim);
      return FadeTransition(opacity: anim, child: SlideTransition(position: slide, child: child));
    },
    child: switch (_phase) { ... },
  ),
)
```
  1. `AnimatedSwitcher` uses the **default `layoutBuilder`** (`Stack(alignment: Alignment.center)`), while `AnimatedSize` uses `Alignment.topCenter`. During the 220ms transition between Step 1 (`plan-step-1`, ~330dp) and Step 2 (`plan-step-2`, ~460dp), both children sit simultaneously in a centered `Stack`, causing Step 1's `Continue` button and Step 2's `_estimateCard` / `_damageAgreementCard` to **overlap mid-crossfade**.
  2. `final forward = _phase != _PlanBuilderPhase.selectJars;` is evaluated at build time for **both** the entering and exiting widgets, so exiting Step 1 slides in the same direction as entering Step 2 instead of reversing (`-0.05` out, `+0.05` in).
  3. **Header jump:** `title` and `subtitle` (`436-452`) are **outside** `AnimatedSize`/`AnimatedSwitcher`, so changing from Step 1 to Step 2 or `success` snaps header height immediately if `subtitle` wraps (especially at `1.35x` text scale).
  4. **Internal Step 2 snaps:** Inside `_stepTwo`: `_addressSection` (`855-994`) swaps a 48dp skeleton for a 56dp `DropdownButtonFormField` or 96dp empty card, and `_estimateCard` (`1010-1092`) swaps a 40dp `LinearProgressIndicator` for a ~170dp breakdown — neither has `AnimatedSize`, causing Step 2 to jolt after opening.
  5. **Viewport height bug:** `ConstrainedBox(maxHeight: MediaQuery.sizeOf(context).height * 0.90)` at lines `407-410` wraps the `SingleChildScrollView` *inside* `Padding(bottom: bottomInset)` (`405-406`), but does not subtract `bottomInset` or top safe padding from `maxHeight`.

#### 1.3 `ReturnSheet` (`features/returns/return_sheet.dart`)
- **Abrupt form -> success snap:** Lines `113-114`:
```dart
final done = _controller.lastRequest;
if (done != null) return _success(done);
```
  Replacing the ~470dp form `Column` with the ~320dp `_success(done)` `Column` inside `SingleChildScrollView` has **zero `AnimatedSize` and zero `AnimatedSwitcher`**. The bottom sheet collapses 150dp in a single frame on API success.
- **Unbounded height:** Lines `102-109` wrap `SingleChildScrollView` in `SafeArea` without `ConstrainedBox(maxHeight: ...)` (`mqHeight - keyboardInset - topPad - 16`).

#### 1.4 `AddressFormSheet` (`features/addresses/address_form_sheet.dart`)
- **Dynamic fields snap without `AnimatedSize`:**
  - Lines `320-338`: Tapping `'Other'` tag injects the ~64dp `'Custom Label'` `TextField` in 1 frame with no `AnimatedSize`.
  - Lines `567-577`: `_saveError` banner pops in above the CTA with no `AnimatedSize`. (Only `_serviceState` at lines `452-504` uses `AnimatedSize`.)
- **No `maxHeight` cap when keyboard opens:** Lines `230-244` use `Padding(bottom: viewInsets.bottom)` + `SingleChildScrollView` without `ConstrainedBox(maxHeight: ...)` (`AppSheet` is not used), risking collision with the status bar on 640dp-tall phones when `'Other'` + errors + keyboard are open.

#### 1.5 `EditProfileSheet` (`features/profile/edit_profile_sheet.dart`)
- Uses `AppSheet` (`131-220`), so `maxHeight` and `keyboardInset` are properly bounded.
- **Abrupt inline error appearance:** Lines `214-217`: `if (_serverError != null) ...[ _ServerError(...) ]` snaps in without `AnimatedSize`.

#### 1.6 `RatingSheet` (`features/orders/rating_sheet.dart`)
- **Abrupt height jump on 1–3 star tap:** Lines `156-170`:
```dart
if (widget.onSupport != null &&
    ((alreadyRated && (widget.order.stars ?? 0) <= 3) ||
        (!alreadyRated && _stars > 0 && _stars <= 3))) ...[
  const SizedBox(height: AppSpacing.sm),
  Center(child: TextButton(...)), // 48dp + 8dp = 56dp snap
],
```
  Tapping 3 stars then 4 stars abruptly grows/shrinks the sheet by 56dp without `AnimatedSize`. Also lacks `AppSheet` / `maxHeight` wrapper.

#### 1.7 `SupportScreen` `_ComplaintFormSheet` (`features/support/support_screen.dart`)
- **Unbounded sheet height with multiline keyboard:** Lines `869-881` use `SafeArea` + `SingleChildScrollView(padding: bottom: 20 + viewInsets.bottom)` with **no `ConstrainedBox(maxHeight: ...)`**. When the 3–5 line `What happened?` field (`1018-1036`) is focused and validation errors (`1005`, `1032`) appear simultaneously, the sheet can push behind the system status bar.
- **Invisible error snackbar behind sheet:** Line `863-865` calls `ScaffoldMessenger.of(context).showSnackBar(...)` while `_ComplaintFormSheet` is open; the snackbar paints on the underlying `Scaffold` *behind* the modal sheet!

#### 1.8 `Subscription` `_PauseSheet`, `_CancelSheet`, `_TopUpDialog` (`features/subscriptions/widgets/subscription_sheets.dart`)
- **`_PauseSheet` (`145-211`) — Critical Overflow + Snap Bug:**
  - Returns a bare `Padding` -> `Column(mainAxisSize: MainAxisSize.min)` with **NO `SingleChildScrollView` and NO `maxHeight`**!
  - Tapping `'Custom Dates'` (`177-190`) abruptly inserts two `_dateRow` widgets (~104dp) with zero `AnimatedSize`. At `1.35x` text scale on a 360×640 viewport, this causes a `RenderFlex overflowed` crash/clip.
  - Inline `_error` (`191-202`) also pops in without `AnimatedSize`.
- **`_CancelSheet` (`258-355`):** Wraps `SingleChildScrollView` without `AppSheet` or `maxHeight` constraint.
- **`_TopUpDialog` (`440-546`):** Uses `AppSheet(showHandle: false)`, but lines `504-536` swap `_checking` row and `_notice` text abruptly without `AnimatedSize`.

#### 1.9 Other Unwrapped Sheets
- `donor_shell.dart:294-355` (Extra jar confirmation sheet) & `416-449` (Pickup address picker): raw `Padding`/`ListView` without `AppSheet` or `maxHeight` bounds.
- `home_allowance_widgets.dart:308-444` (`_ExtraJarRequestSheet`): raw `SafeArea` + `SingleChildScrollView` without `maxHeight` cap or drag handle, and `ScaffoldMessenger.showSnackBar` on success (`279`).
- `home_delivery_cards.dart:468-528` (COD confirmation) & `558-605` (Not received sheet): bare `Padding` -> `Column` with no `SingleChildScrollView` or `AppSheet` (overflow risk at `1.35x` text scale).
- `privacy_policy_screen.dart:325-379` (Account deletion sheet): raw `SafeArea` + `SingleChildScrollView` without `AppSheet`.

---

## 2. Bloated Green Confirmation Banners & Verbose Success Screens (UX Laws Audit)

### Exhaustive Inventory of Bloated Green Surfaces & Verbose Confirmations

| # | Screen / Sheet | Exact File & Lines | Visual / Styling Bloat | Exact Copy & Word Count |
|---|---|---|---|---|
| 1 | Order / Plan Confirmation Sheet (`_ConfirmSheet`) | `features/booking/quote_confirm.dart:39-415` | ~420–520dp tall modal sheet: decorative sky gradient (`86-91`), animated badge, details card, separate blue OTP card (`259-306`) or gray OTP note (`307-328`), UPI note (`329-342`), `"Manage plan"` link (`343-354`), deposit safety box (`355-380`), **2 stacked full-width buttons** (`Track order` + `Done`, `382-394`), ref footer (`395-409`). | ~48–65 words across 5 stacked boxes (e.g., `"Refundable safety deposit tracked securely in your Wallet"`, `"Delivery OTP is visible on your Home & Orders screen."`) |
| 2 | Checkout COD Info Box | `features/booking/booking_sheet.dart:1060-1083` | Full-width green box: `Color(0xFFF0FDF4)`, border `Color(0xFFBBF7D0)`, `padding: 12`, `Icons.payments_outlined` (`0xFF15803D`), text `0xFF166534`. | `"Cash on Delivery only — pay cash when your delivery partner arrives."` (**11 words**, repeats info already on Home & button) |
| 3 | Return Sheet Refund Box | `features/returns/return_sheet.dart:255-282` | Full-width green box: `Color(0xFFF0FDF4)`, border `Color(0xFFBBF7D0)`, `padding: 12`, `Icons.payments_outlined` (`0xFF15803D`). | `"Your jar deposit is refunded in cash when your rider collects the empty jars."` (**14 words**) — **triplicated** on the same sheet with line `156` (`"Pickup + refund in 10 working days."`) and line `321` (`"Deposit is refunded after the jars are collected."`) |
| 4 | Return Sheet Success View (`_success`) | `features/returns/return_sheet.dart:333-443` | ~320dp inline replacement view with `30px` green `Icons.check_circle`, full bordered receipt box exposing raw 32–36 char UUID (`SelectableText(request.id)`), SLA text, refund line, `Done` button, and footer caption. | **26+ words + raw UUID** (`"Keep this request id for support. Refund is sent after pickup."`) |
| 5 | Plan Builder Success Card (`_SemanticAlertCard.success`) + Double Toast | `features/subscriptions/plan_builder_sheet.dart:823-844`, `widgets/plan_builder_cards.dart:130-222`, `subscription_screen.dart:98-104` | Gradient box (`[0xFFE0F2FE, 0xFFFFFFFF]`), `ShodashaTheme.greenTint` icon box (`147`), `1.2px` border, shadow, followed by full-width `Done` button, **AND** `subscription_screen.dart:98-104` fires a second verbose `showAppToast` on pop. | Sheet card: **20 words** (`"Monthly delivery plan created"` + `"X × 20L Refill daily. No payment is needed now — dues are collected via cash at month end."`). Follow-up toast: **14 words** (`"Plan created. No payment was collected. First delivery estimate ₹X — billed as usual."`) |
| 6 | Wallet Active Cash Pickup Banner | `features/wallet/donor_wallet_screen.dart:473-541` | ~105dp green box inside gradient `_duesCard`: `Color(0xFFF0FDF4)`, border `Color(0xFFBBF7D0)`, `padding: 12`, verbose instructions + boxed 4-digit code + separate `OutlinedButton('Cancel pickup request')`. | **19 words** (`"Rider notified for ₹X cash pickup"` + `"Share this 4-digit code with your rider when paying cash:"`) |
| 7 | Wallet Recent Cash Receipt Card (`_recentCashReceiptCard`) | `features/wallet/donor_wallet_screen.dart:618-655` | Full-width green card: `Color(0xFFF0FDF4)`, border `Color(0xFFBBF7D0)`, `padding: 14`, `Icons.verified_outlined` (`0xFF15803D`). | **10 words** (`"Cash dues paid: ₹X"` + `"Collected by [Name] · Code verified"`) |
| 8 | Subscriptions Dues Pickup Strip (`_DuesStrip`) | `features/subscriptions/widgets/subscription_cards.dart:148-244` | Entire dues strip flips to green `Color(0xFFF0FDF4)` + `Color(0xFFBBF7D0)` when `hasRequest` is true (~110dp tall). | **15 words** (`"Cash dues pickup requested"` + `"₹X"` + `"Share settlement code X X X X when paying your rider."`) |
| 9 | Subscriptions Cash Pickup Dialog | `features/subscriptions/subscription_screen.dart:234-251` | Modal `AlertDialog` duplicating the same inline strip that just updated behind it. | **24 words** (`"Cash pickup requested"` + `"Your delivery rider has been notified to collect ₹X in cash.\n\nShare 4-digit settlement code: XXXX when paying your rider."`) |
| 10 | Subscriptions Cancel Outcome Sheet | `features/subscriptions/subscription_screen.dart:279-337` | ~260dp `AppSheet` with multi-sentence paragraph + yellow solar warning box + jar count + `OK` button. | **30–40 words** (`"Our delivery partner will collect this Cash on Delivery amount at your doorstep."`) |
| 11 | Tracking Rated Banner | `features/orders/widgets/tracking_cards.dart:972-1005` | Full-width green box (`ShodashaTheme.greenSoft`, `ShodashaTheme.greenBorder`) replacing the Rate CTA. | **6 words** (`"You rated this delivery 5/5."`) |
| 12 | Exclamation-Mark & Filler Toasts | `home_delivery_cards.dart:544, 631`; `orders_controller.dart:76`; `address_screen.dart:128-132`; `home_allowance_widgets.dart:279` | Uses `showAppToast` with `!` or legacy `ScaffoldMessenger.showSnackBar` with filler text. | `"Delivery confirmed! 20L jar added to your account."`, `"Order rescheduled for today morning route!"`, `"Thanks! Your rating was received"` (controller `orders_controller.dart:76`), `"You can save up to 3 delivery addresses (Home, Work, Other). Edit or delete an address to change."` (18 words) |

### UX Laws & `unslop` Copy Critique + Compact Completion UX Proposals

1. **Hick's Law** (decision time increases with choices):
   - `_ConfirmSheet` (`quote_confirm.dart:382-394`) presents 2 full-width buttons (`Track order` + `Done`) + a `Manage plan in Plans tab` text link + 4 info cards after the user already completed checkout.
   - **Fix:** One primary Dew bead CTA (`Track order` or `View plans`) + close icon (`×`), or dismiss directly to the destination with a compact confirmation receipt card/toast.
2. **Miller's Law** (working memory ~4±1 chunks):
   - `_ConfirmSheet` splits 1 confirmation into 5 separate visual chunks (badge header, white summary card, blue OTP card, deposit shield banner, order ref). `ReturnSheet._success` splits 1 request into 4 chunks + raw 36-char UUID.
   - **Fix:** Collapse into **1 concise title + max 2 scannable data chips** (e.g., `OTP 4821` + `Tomorrow 7 AM–12 PM`, or `2 jars` + `Ref #A4F2C190`) on a plain white card with a green Dew affirmation bead (`check_rounded`).
3. **Tesler's Law** (conservation of complexity — system absorbs complexity, not the user):
   - `ReturnSheet` forces the user to read three different sentences about cash refund timing (`return_sheet.dart:156, 272, 321`) and manually copy a raw 32-char UUID (`399`).
   - `subscription_screen.dart:234-251` forces the user to dismiss a modal `AlertDialog` to return to a `_DuesStrip` showing the exact same 4-digit code.
   - **Fix:** Pop the sheet/dialog and render **one compact inline receipt card** or **one Dew `showAppToast`** with the 4-digit code / short 8-char ref, removing redundant dialogs.
4. **Fitts's Law** (target size & proximity):
   - `ReturnSheet._success` and `PlanBuilderSheet._successStep` place `'Done'` at the bottom of a vertically shifting sheet while the user's thumb is near the sheet CTA slot; `subscription_cards.dart` puts `Cancel` (44dp) and `Wallet` (44dp) stacked tightly beside a tall text column.
   - **Fix:** Pin the single primary CTA in a sticky footer (`AppSheet.footer`) with `>= 48dp` height so target coordinates stay predictable across steps.
5. **Doherty Threshold** (<400ms perceived response):
   - Double-confirmation (`PlanBuilderSheet._successStep` -> user taps `Done` -> `SubscriptionScreen` pops sheet -> fires `showAppToast`) adds an extra blocking step after the API already succeeded.
   - **Fix:** On `createSubscription` / `requestDuesPickup` / `return` / `editProfile` / `complaint` success, pop immediately (or show a 1-step compact receipt) and fire `showAppToast` (160ms spring in) without an extra modal tap.
6. **`unslop` Copy Rules** (no `!`, no filler sentences, no em-dashes where plain syntax works, sentence case):
   - Remove `!` in `home_delivery_cards.dart:544` (`"Delivery confirmed. 20L jar recorded"`), `home_delivery_cards.dart:631` (`"Rescheduled for today morning"`), `orders_controller.dart:76` (`"Rating submitted"`).
   - Replace verbose green banners:
     - `booking_sheet.dart:1073` -> remove green box; single muted line under total: `"Pay cash on delivery"` (already at `1481`, making `1060-1083` 100% duplicate!).
     - `return_sheet.dart:255-282` -> remove green box & line `321`; keep one line under subtitle: `"Cash refund at pickup · within 10 working days"`.
     - `return_sheet.dart:333-443` -> replace `_success` view with `showAppToast(context, 'Return requested · #${shortId}', tone: AppToastTone.success)` on pop (or a 2-row compact receipt card: Title `"Return requested"`, chips `['${qty} jars', '#${shortId}']`, single `Done` CTA).
     - `plan_builder_sheet.dart:823-844` -> pop on success and show `showAppToast(context, 'Daily plan started · $_qty × ${_sku.shortLabel}', tone: AppToastTone.success)`.
     - `donor_wallet_screen.dart:473-541` -> replace tall green box with a clean white card (`ShodashaTheme.surface` + hairline border), 1 green Dew status bead (`"Pickup requested"`), amount, and a prominent `4821` code chip + `Cancel` action.
     - `donor_wallet_screen.dart:618-655` -> render `_recentCashReceiptCard` as a calm white `AppCard` with a green Dew icon bead (`Icons.check_rounded`), `"Cash dues settled · ₹X"`, and `"${rec.collectorName}"`.
     - `tracking_cards.dart:972-1005` -> replace green box with a compact white `Dew` glass badge / `StatusPill`: `"Rated ${order.stars}/5"`.

---

## 3. Dew Beads vs Ink Chrome & Icon Mapping

### Design Grammar Split
- **Dew (`dew-taste`):** Page ground `#F8FAFC` / `#FFFFFF` stays calm neutral. Content cards are plain white `#FFFFFF` (radius `20`, `18px` padding, `1px` neutral hairline `#E2E8F0` + soft neutral drop shadow). Colour lives **only** in calibrated glass beads (`AppGlassTone.blue` / `.green` / `.red` / `.white`) on primary CTAs, switches, steppers, pipelines, and semantic status/fact pills (max 8 hue beads in view; neutral facts use white glass beads, never flat grey pills).
- **Ink (`ink-taste`):** Navigation chrome, pinned headers, menus, dropdowns, popovers, and inline selectors use **Ink paper `#FDFDFD`** (9% black hairline ring, subtle pooled bottom shade, neutral shadow, radius `10–12px` — no gloss bands or blue gradients). Vivid colour lives **strictly inside icons** (each sibling icon in a menu/list gets a distinct hue; adjacent icons never share the same hue). Menus/popovers pour from their trigger on a neck rather than popping at center or default Material positions.

### Screen-by-Screen Mapping & Current Violations

| Screen / Flow | Dew Beads (Where Colour Belongs) | Ink Chrome (Paper `#FDFDFD` + Vivid Icons + Pouring Menus) | Current Violations (`file:line`) |
|---|---|---|---|
| **Login & Splash** (`auth_gate.dart`, `login_screen.dart`) | Primary `Sign in` / `Create account` CTA via `AppGradientButton(tone: AppGlassTone.blue)`. Password met indicator -> subtle green Dew bead. | Top back button as Ink paper bead (`48×48`); promise row icons with distinct hues (amber sun, green shield, blue payment). | Decorative blue wash gradients (`auth_gate.dart:161`, `login_screen.dart:309, 456`); hand-rolled `_PrimaryGradientButton` (`login_screen.dart:992-1073`) missing Dew `<GlassLayers/>`; all 3 promise icons share `ShodashaTheme.blue` (`login_screen.dart:352-368`). |
| **Shell & Nav** (`donor_shell.dart`, `liquid_glass_nav_bar.dart`) | Notification / active order count badge = Dew red/blue bead (`AppGlassTone.red` / `.blue`). | Bottom nav bar & offline/restored strip = unified Ink paper `#FDFDFD` bar (or clear glass) with **distinct vivid icon hues** or clean single active tint, radius `10–12px`. | `_RestoredStrip` uses decorative gradient (`donor_shell.dart:696-698`); `LiquidGlassNavBar` scales icon `1.12x` + slides `-0.05` (`liquid_glass_nav_bar.dart:231-243`) whereas `ink-taste` requires weight/size/position stability on chrome selection. |
| **Home** (`customer_home_screen.dart`, `top_bar.dart`, `featured_products.dart`, `home_*.dart`) | 1) Primary `Order` / `Set up daily delivery` CTA (`AppGradientButton`); 2) Active delivery `Out for delivery` status bead (`blue`) & `Reorder` bead; 3) `RO + UV` as a **white** Dew glass badge (neutral fact). | `DonorTopBar` address capsule = Ink paper `#FDFDFD` (`9%` black hairline, no blue gradient icon well), pouring into address selector sheet/popover; notification button = Ink paper icon button. | Full-page sky gradient (`customer_home_screen.dart:196-206`); gradient jar tile (`featured_products.dart:279-285`) & card highlight border (`254-258`); hand-rolled `36dp` `'Order'` gradient pill (`featured_products.dart:359-393`); full-card blue gradient `_SubscriptionCtaButton` (`home_allowance_widgets.dart:43-49`); gradient `_QuickReorderCard` & `_ActiveDeliveryCard` (`home_delivery_cards.dart:41, 160`); all-caps `'HOME'` badge (`top_bar.dart:251`) & `'DELIVERY ATTEMPT FAILED'` / `'DELIVERY CHECK'` (`home_delivery_cards.dart:397, 673`). |
| **Checkout** (`booking_sheet.dart`, `quote_confirm.dart`, `stepper.dart`) | `Next` / `Place Order` (`AppGradientButton`), `QtyStepper` (`DewFlow`), `DewPipeline` step beads (`_StepHeader` upgrade). | Delivery type segmented/chips & address switcher as Ink paper controls (`radius 10–12px`) with distinct icon hues per delivery type (`bolt`, `repeat`, `event_repeat`). | Decorative gradient on `_ConfirmSheet` (`quote_confirm.dart:86-91`); green COD box (`booking_sheet.dart:1060-1083`); non-Dew `AnimatedSwitcher` on price/qty (`1498, 1554`); flat Material `Checkbox` (`1725`) instead of Dew bead checkbox; flat `_Dot` steppers (`booking_sheet_widgets.dart:72-105`) instead of `DewPipeline`. |
| **Subscriptions & Plan Builder** (`plan_builder_sheet.dart`, `subscription_screen.dart`, `subscription_*.dart`) | `Continue` / `Start this plan` (`AppGradientButton`), `AppStepper` (`DewFlow`), active/paused/canceled status beads (`green`/`white`/`red`), `Pay dues` Dew green/blue bead. | Address dropdown (`971`), cancel reason dropdown (`subscription_sheets.dart:322`), & 3-dot `PopupMenuButton` (`subscription_cards.dart:641`) -> Ink paper popovers pouring from triggers; `Pause` scenario chips as Ink paper segmented bar. | `ShadBadge.secondary` flat grey/blue pills (`plan_builder_sheet.dart:536, 758`) next to glass CTA; gradient empty-address card (`875`) & gradient `'Add'` button (`948`); `_SemanticAlertCard` gradient (`plan_builder_cards.dart:158`); raw `DropdownButtonFormField` & Material `PopupMenuButton`; green `_DuesStrip` (`subscription_cards.dart:151`). |
| **Addresses** (`address_screen.dart`, `address_form_sheet.dart`) | Primary `Save` / `Add delivery address` CTA (`AppGradientButton`), `AppSwitch` for lift toggle, `Default` as white Dew glass badge. | `Home` / `Work` / `Other` tag selector = Ink paper segmented control with vivid distinct icon hues (blue home, amber/violet work, green pin). | `SkyWaterBackdrop` wash (`address_screen.dart:204`); card highlight blue background + 1.5px border (`339-347`); flat `Switch.adaptive` (`address_form_sheet.dart:556`). |
| **Jar Return** (`return_sheet.dart`) | `Send request` (`AppGradientButton`), `AppStepper` with `DewFlow` qty. | Address row pouring into pickup address picker; header close `AppIconButton`. | Green refund box (`255-282`); raw `IconButton.outlined` + `AnimatedSwitcher` (`171-216`) instead of `AppStepper`; verbose `_success` view (`333-443`). |
| **Wallet & Payments** (`donor_wallet_screen.dart`, `payment_history_screen.dart`, `bill_screen.dart`) | `DewFlow` on deposit/jars/dues hero figure; `Pay dues` (`AppGradientButton`); Paid/Refunded Dew glass badges (green/white). | `_actionTile` list (`Request empty jar pickup`, `Payments & deposits`) on Ink paper/white surface with **distinct icon hues** (e.g., emerald recycling, blue receipt). | Solid blue hero box (`donor_wallet_screen.dart:310-384`); gradient `_duesCard` (`425-432`); green pickup & receipt boxes (`476, 622`); both `_actionTile` icons share `ShodashaTheme.blue` (`228, 250`); `SkyWaterBackdrop` wash. |
| **Orders, Tracking & Rating** (`my_orders_screen.dart`, `order_card.dart`, `tracking_screen.dart`, `tracking_cards.dart`, `incoming_order_sheet.dart`, `rating_sheet.dart`) | `DewPipeline` (`tracking_cards.dart:177`); `DewFlow` on lifetime delivered count (`my_orders_screen.dart:354`); primary `Track` / `Reschedule` / `Rate` (`AppGradientButton`); status pills as Dew beads (`green`/`blue`/`red`/`white`). | Search bar (`my_orders_screen.dart:183`), `DonorOrderCard` expand/collapse, `Bill`/`Help` action row, reschedule day/slot selector as Ink paper controls. | `SkyWaterBackdrop` wash; gradient `LiquidGlassCard(tinted: true)` (`my_orders_screen.dart:324`) + `'TOTAL JARS DELIVERED'` all-caps (`341`); gradient `DonorOrderCard` (`order_card.dart:128, 290`); hand-rolled `_BlueGradientButton` (`tracking_screen.dart:571`); gradient `incoming_order_sheet.dart:83, 276`; green rated box (`tracking_cards.dart:979`). |
| **Support & Profile** (`support_screen.dart`, `donor_profile_screen.dart`, `edit_profile_sheet.dart`, `privacy_policy_screen.dart`) | `Send complaint` / `Save changes` (`AppGradientButton`), `Log out` (`AppButtonKind.danger` or red Dew bead), `Open`/`In review`/`Resolved` status beads (`blue`/`white`). | `_menuTile` list (`donor_profile_screen.dart:284-325`: 5 rows!) and `_ComplaintFormSheet` reason dropdown (`support_screen.dart:919`) = Ink paper chrome with **5 distinct icon hues** (location, bell, headset, shield/water, lock) — never 5 identical blue icons. | Solid blue `_HelplineCard` (`support_screen.dart:266`); all 5 profile `_menuTile` icons share `ShodashaTheme.blue` (`428`); raw `DropdownButtonFormField` (`support_screen.dart:919`); all-caps tags (`privacy_policy_screen.dart:63-141`); `SkyWaterBackdrop` wash. |

### Icon Inventory Audit
- **Mixed icon weights/variants:** Sharp Material icons (`Icons.repeat`, `Icons.check`, `Icons.add`, `Icons.remove`, `Icons.schedule`, `Icons.error_outline`) sit beside `_rounded` (`Icons.water_drop_rounded`, `Icons.home_rounded`, `Icons.check_circle_rounded`) and `_outlined` (`Icons.wb_sunny_outlined`, `Icons.verified_outlined`) across every screen. There is **no single `AppIcon` wrapper** (`dew-taste`: *"Every icon goes through one Icon wrapper... One pack, one style"*; `ink-taste`: *"Stroke width 1.8 on every icon"*).
- **Adjacent identical icon colors:** `login_screen.dart:352-368` (3× blue), `donor_wallet_screen.dart:226-253` (2× blue), `donor_profile_screen.dart:284-325` (5× blue).

---

## 4. 48dp Targets, `1.35x` Text Scale, Motion & `States.md` Gaps

### 4.1 Sub-48dp Tap Targets & Missing `HitTestBehavior.opaque`

| Issue | File & Line | Actual Size / Behavior |
|---|---|---|
| Back button `< 48dp` | `features/auth/login_screen.dart:263-265` | `Container(width: 44, height: 44)` |
| Terms & Privacy link `< 48dp` | `features/auth/login_screen.dart:412-417, 656-660` | `InkWell` with `EdgeInsets.symmetric(horizontal: 8, vertical: 4)` (~24dp tall) |
| `'Request extra'` button `< 48dp` | `features/home/widgets/home_allowance_widgets.dart:201-216` | `minimumSize: Size.zero, tapTargetSize: MaterialTapTargetSize.shrinkWrap` (~22dp) |
| `'Track delivery'` button `< 48dp` | `features/home/widgets/home_delivery_cards.dart:306-309` | `SizedBox(height: 44)` |
| `'Track live order'` visual button `< 48dp` | `features/orders/order_card.dart:286-288` | `Container(height: 38)` |
| Close `IconButton` `< 48dp` | `shared/ui/incoming_order_sheet.dart:165-171` | `constraints: BoxConstraints(minWidth: 44, minHeight: 44)` |
| `'Call vendor'` button `< 48dp` | `shared/ui/incoming_order_sheet.dart:321-323` | `Container(height: 46)` |
| `'Add'` address pill `< 48dp` | `features/subscriptions/plan_builder_sheet.dart:941-942` | `BoxConstraints(minHeight: 40)` |
| `'Cancel'` & `'Wallet'` buttons `< 48dp` | `features/subscriptions/widgets/subscription_cards.dart:221-237` | `minimumSize: Size(88, 44)` and `Size(64, 44)` |
| Address tag pills (`Home`/`Work`/`Other`) `< 48dp` | `features/addresses/address_form_sheet.dart:179-225` | `padding: EdgeInsets.symmetric(vertical: 10)` (~38dp tall) |
| Close `IconButton` unpinned to 48dp | `address_form_sheet.dart:291-295`, `subscription_sheets.dart:288-292`, `donor_profile_screen.dart:228-235` | Raw `IconButton` without `AppIconButton` or `minWidth/minHeight: 48` |
| Return qty `IconButton.outlined` unpinned | `features/returns/return_sheet.dart:171-177, 210-216` | Default 40dp visual circle without explicit `48dp` or `AppStepper` |
| Missing `HitTestBehavior.opaque` | `home_allowance_widgets.dart:26`, `booking/stepper.dart:37` | `GestureDetector` omits `behavior: HitTestBehavior.opaque` |
| Dead tap padding around `InkWell` | `booking_sheet.dart:1699-1718`, `plan_builder_sheet.dart:1144-1158` | `Container(padding: 12)` wraps `InkWell` outside — 12px border margin ignores taps |

### 4.2 `1.35x` Text Scale Risks (`main.dart:186` clamps `textScaler` to `0.85..1.35`)
- **Horizontal `RenderFlex` overflow at `1.35x`:** `plan_builder_sheet.dart:735-769` places `~₹X / month · Daily` (`Expanded`) and `ShadBadge.secondary('Monthly bill · Cash on delivery')` (unconstrained) inside a single `Row` inside a 320dp inner-width sheet -> overflows horizontally at `1.35x`.
- **Single-line truncation / crowding at `1.35x`:**
  - `top_bar.dart:96-100, 169-171, 263-282`: `_AddressGlassCapsule` (`minHeight: 52`) + `maxLines: 1` on `addressTitle` & `addressSubtitle`.
  - `featured_products.dart:94-95, 310-314, 362`: `title` has `maxLines: 1` (`16.5 * 1.35 = 22.3sp`), and `'Order'` pill has fixed `height: 36`.
  - `booking_sheet_widgets.dart:42-58`: `_StepHeader` puts 3 steps + dividers in one `Row` with `maxLines: 1`, truncating `'Address'`, `'Schedule'`, `'Payment'` on 360dp phones.
  - `booking_sheet.dart:1467-1597`: `_moneyCard` puts `Total ₹X` (`20 * 1.35 = 27sp`) beside a 116dp `[- qty +]` stepper in one `Row`.
  - `order_card.dart:164-232`: `_title` (`maxLines: 1`) + `StatusPill`, and `_window` (`maxLines: 1`) + price + chevron.
  - `my_orders_screen.dart:350-377`: `DewFlow` (`26 * 1.35 = 35sp`) + `'across X deliveries'` (`maxLines: 1`) truncates.
  - `subscription_cards.dart:159-241` & `345-362`: `_DuesStrip` squeezes text beside an 88dp button column; `_PlanCard` truncates `addressLabel` (`maxLines: 1`) beside `_StatusPill`.
  - `liquid_glass_nav_bar.dart:265-269`: 5 equal nav columns (~70dp each at 360dp) with `maxLines: 1` at `11.5 * 1.35 = 15.5sp`.
  - `donor_profile_screen.dart:445-448`: `_menuTile` subtitle `maxLines: 1`.
  - `subscription_sheets.dart:145-211`: `_PauseSheet` non-scrollable `Column` overflows vertically at `1.35x` when `'Custom Dates'` is selected.

### 4.3 Missing `DewFlow` (Non-Rolling Changing Numbers)
- `booking_sheet.dart:1498-1524` (Total ₹) & `1554-1579` (Jar qty) — uses `AnimatedSwitcher`, not `DewFlow`.
- `plan_builder_sheet.dart:677-707` (Daily qty), `745-755` (Monthly estimate), `1107-1116` (Confirm total) — uses `AnimatedSwitcher` / plain `Text`, not `DewFlow`.
- `return_sheet.dart:180-208` (Return qty) — uses `AnimatedSwitcher`, not `DewFlow`.
- `home_allowance_widgets.dart:173-182` (`used/limit`), `356-380` (Extra jar qty) — uses plain `Text` / `AnimatedSwitcher`, not `DewFlow`.
- `donor_wallet_screen.dart:460-468` (Pending cash dues) & `subscription_cards.dart:184-191` (`_DuesStrip` amount) — plain `Text`.
- `donor_profile_screen.dart:251-257` (`Orders` / `Addresses` counters) — plain `Text`.

### 4.4 Missing `MediaQuery.disableAnimationsOf` Guards
- `shared/ui/incoming_order_sheet.dart:55-58`: `_pulseCtrl..repeat(reverse: true)` runs ticker unconditionally in `initState()` even when `reduceMotion` is true.
- `features/auth/login_screen.dart:213-216` (`AnimatedSwitcher` 220ms) & `888-890` (`AnimatedContainer` 200ms).
- `features/addresses/address_screen.dart:334-336` (`AnimatedContainer` 200ms) & `address_form_sheet.dart:185-186` (`AnimatedContainer` 150ms).
- `features/orders/order_card.dart:122-124` (`AnimatedContainer` 220ms) & `220-223` (`AnimatedRotation` 200ms).
- `features/booking/booking_sheet.dart:1498-1501, 1554-1557` (`AnimatedSwitcher` 180/160ms).
- `features/orders/tracking_screen.dart:793-795` (`AnimatedContainer` 160ms).
- `features/shell/donor_shell.dart:179-184` (`scroll.animateTo(0, duration: 280ms)`).
- `shared/ui/app_card.dart:73-75` (gates `scale` to `1.0`, but leaves `duration: 100/160ms` non-zero).

### 4.5 `States.md` Coverage Gaps
1. **Snackbars hidden behind active modal sheets (Feedback state failure):**
   - `rating_sheet.dart:63-65` (`RateResult.failed`) and `support_screen.dart:863-865` (`_ComplaintFormSheet._submit` error) call `ScaffoldMessenger.of(context).showSnackBar(...)`, which renders on the root `Scaffold` **underneath** the open bottom sheet! Also `home_allowance_widgets.dart:279`, `address_screen.dart:128`, `my_orders_screen.dart:78`, `bill_screen.dart:32`, and `tracking_screen.dart:155, 334, 348, 371` still use Material `SnackBar` instead of `showAppToast` (`Overlay` root).
2. **Skeletons without shimmer (`Skeleton loading state`):**
   - `featured_products.dart:405-436` (`_ProductsSkeleton`), `subscription_cards.dart:3-43` (`_SubsSkeleton`), `donor_profile_screen.dart:470-520` (`_ProfileSkeleton`), `support_screen.dart:676-698` (`_ComplaintsSkeleton`) render static flat boxes instead of `ShimmerSkeleton` (`shodasha_ui`).
   - `address_screen.dart:218` renders a bare `CircularProgressIndicator()` instead of a skeleton.
3. **Missing offline / stale banners (`Network` / `Stale data` states):**
   - `address_screen.dart:222-249`: When `c.items.isNotEmpty` and `c.status == AddrStatus.error`, **no stale/offline `AppBanner` is shown**.
   - `donor_profile_screen.dart:264-272`: Shows `AppBanner.stale` even when offline (never distinguishes `AppBanner.offline`).
   - `home_allowance_widgets.dart` / `customer_home_screen.dart:113`: Silently swallows `_loadAllowance()` errors.
4. **Missing serviceability `unknown` copy:** `address_form_sheet.dart:459-503` drops `_ServiceCheck.unknown` into `SizedBox.shrink()`, hiding `addressStrings['serviceUnknown']` (`address_screen.dart:83-84`).
5. **No disable/validation hint on Complaint submit:** `support_screen.dart:1038-1043` keeps `'Send complaint'` visually active even when `!_valid`, and `_orderCtrl` asks customers for a 32-character hex ID if `widget.orders` is empty (`1003`).

### 4.6 Before / After / Why Motion & UI Table (`emil-design-eng`)

| Before | After | Why |
|---|---|---|
| Instant `if (_step == 0) ... else ...` swap in `booking_sheet.dart:862-870` and `return_sheet.dart:113-114` | Wrap step body in `AnimatedSize(duration: AppMotion.responsive(ctx, AppMotion.normal), curve: AppMotion.spring, alignment: Alignment.topCenter)` + directional `AnimatedSwitcher` with top-aligned `layoutBuilder` | Prevents 150–350dp 1-frame height snaps and eliminates Step 1/Step 2 overlap inside `AnimatedSwitcher`'s default centered `Stack` (`plan_builder_sheet.dart:460-481`) |
| Bare `Column` in `_PauseSheet` (`subscription_sheets.dart:145-211`) & `booking_sheet.dart:826-830` ignoring `keyboardInset` in `maxHeight` | Route all sheets through `AppSheet` (`maxHeight: mqHeight - keyboardInset - topPad - 16`) with `AnimatedSize` on conditional fields (`Custom Dates`, `Other` tag, inline errors, 1–3★ complaint link) | Prevents `RenderFlex` overflow at `1.35x` text scale and smooths keyboard/conditional-section reveals |
| `AnimatedSwitcher` / plain `Text` on prices & quantities (`booking_sheet.dart:1498, 1554`, `plan_builder_sheet.dart:677, 745, 1107`, `return_sheet.dart:180`, `home_allowance_widgets.dart:356`) | Replace with `DewFlow` (`tabularFigures` + directional vertical digit roll gated by `disableAnimationsOf`) | Satisfies Dew & Ink's rolling-digit invariant so numeric updates read continuously without width jitter |
| Unconditional `_pulseCtrl..repeat(reverse: true)` in `incoming_order_sheet.dart:55-58` & unguarded `AnimatedContainer`/`AnimatedSwitcher` in `login_screen.dart`, `order_card.dart`, `address_screen.dart` | Gate ticker start in `didChangeDependencies()` and pass `AppMotion.responsive(context, d)` (`Duration.zero` when `disableAnimationsOf` is true) | Stops background 60fps ticker drain and honors OS reduced-motion accessibility settings |
| `ScaffoldMessenger.of(context).showSnackBar(...)` inside modal sheets (`rating_sheet.dart:63`, `support_screen.dart:863`, `home_allowance_widgets.dart:279`) | Replace with `showAppToast(context, ...)` (`Overlay` root, `160ms` spring in / `90ms` out) or inline `AppBanner` | Prevents error/status feedback from rendering invisibly behind open modal bottom sheets |
| Hand-rolled gradient pills (`login_screen.dart:992`, `featured_products.dart:360`, `order_card.dart:286`, `tracking_screen.dart:571`, `incoming_order_sheet.dart:271`) | Replace with canonical `AppGradientButton` (`140ms` press sink to `0.97`, 5-layer Dew gloss/shadow/ink) and `48dp` minimum height | Ensures every primary CTA shares weighted press feedback, >=48dp Fitts target, and calibrated Dew gloss |
| Decorative sky/blue gradient washes on pages & cards (`customer_home_screen.dart:196`, `SkyWaterBackdrop`, `order_card.dart:128`, `quote_confirm.dart:86`) + bloated green boxes (`return_sheet.dart:255`, `donor_wallet_screen.dart:476, 622`) | Calm `#F8FAFC` ground + plain `#FFFFFF` cards (`20px` radius, hairline border); Ink `#FDFDFD` chrome with distinct vivid icon hues; Dew glass beads solely on CTAs, switches, and status/fact pills | Restores clear visual hierarchy (1 bright focal bead per card/screen) and eliminates AI-slop gradient noise |
| Instant `if (_open)` toggle in `_Faq` (`support_screen.dart:423`) and `if (order.canCancel)` snaps | Wrap FAQ answer in `AnimatedSize(duration: AppMotion.responsive(ctx, AppMotion.normal), curve: AppMotion.easeOut)` + `AnimatedRotation` on chevron | Prevents jarring list jumps when expanding/collapsing FAQ rows |

---

## 5. Prioritized Action List (`P0`, `P1`, `P2`)

### P0 — Broken Layout, Invisible Feedback, Accessibility & Core Flow Bugs
1. **Fix `ScaffoldMessenger` snackbars hidden behind open sheets:** Replace `ScaffoldMessenger.showSnackBar` with `showAppToast` (or inline error state) in `features/orders/rating_sheet.dart:63-77`, `features/support/support_screen.dart:803-805, 829-833, 863-865`, `features/home/widgets/home_allowance_widgets.dart:279-283`, `features/addresses/address_screen.dart:128-132`, `features/orders/my_orders_screen.dart:78-80`, `features/orders/bill_screen.dart:32-34`, and `features/orders/tracking_screen.dart:155-157, 334-342, 348-350, 371-373`.
2. **Fix `_PauseSheet` non-scrollable overflow + missing `maxHeight` on sheets:** Migrate `_PauseSheet` (`features/subscriptions/widgets/subscription_sheets.dart:145-211`), `_CancelSheet` (`258-355`), `ReturnSheet` (`features/returns/return_sheet.dart:102-109`), `AddressFormSheet` (`features/addresses/address_form_sheet.dart:230-244`), `_ComplaintFormSheet` (`features/support/support_screen.dart:869-881`), `_ExtraJarRequestSheet` (`features/home/widgets/home_allowance_widgets.dart:308-444`), and `home_delivery_cards.dart:468-528, 558-605` to `AppSheet` (which enforces `mqHeight - keyboardInset - topPad - 16`). Fix `booking_sheet.dart:821-830` and `plan_builder_sheet.dart:407-410` `maxHeight` formulas to subtract `viewInsets.bottom` and `viewPaddingOf(context).top`.
3. **Fix `1.35x` horizontal overflow in `PlanBuilderSheet` estimate strip & `StepHeader`:**
   - `features/subscriptions/plan_builder_sheet.dart:735-769`: Replace `Row` (`~₹X / month` + `ShadBadge.secondary`) with `Wrap` or `Expanded` + Dew glass pill so `1.35x` text does not overflow 320dp width.
   - `features/booking/booking_sheet_widgets.dart:42-68`, `booking_sheet.dart:1467-1597`, `top_bar.dart:169-171, 263-282`, `subscription_cards.dart:159-241`: Allow wrapping / remove `maxLines: 1` / replace `_StepHeader` with `DewPipeline`.
4. **Fix sub-48dp tap targets & dead tap zones:**
   - Enforce `48×48dp` minimum on `login_screen.dart:263-265, 412-417, 656-660`, `home_allowance_widgets.dart:201-216`, `home_delivery_cards.dart:306-309`, `incoming_order_sheet.dart:165-171, 321-323`, `plan_builder_sheet.dart:941-942`, `subscription_cards.dart:221-237`, `address_form_sheet.dart:179-225, 291-295`, `subscription_sheets.dart:288-292`, `return_sheet.dart:171-216`, `donor_profile_screen.dart:228-235`.
   - Add `HitTestBehavior.opaque` on `home_allowance_widgets.dart:26` and `booking/stepper.dart:37`; move `InkWell` outside `Container` padding on `booking_sheet.dart:1699-1718` and `plan_builder_sheet.dart:1144-1158`.

### P1 — Smooth Sheet Resizing, Completion UX Unslop, Dew/Ink & Motion Compliance
1. **Smooth step transitions & eliminate overlaps in multi-step/dynamic sheets:**
   - `booking_sheet.dart:853-874`: Wrap step content in `AnimatedSize` + directional `AnimatedSwitcher` with top-aligned `layoutBuilder`; replace `_StepHeader` with `DewPipeline`; wrap `_Phase.error` and `_moneyCard` loading/ready transitions in `AnimatedSize`.
   - `plan_builder_sheet.dart:436-492`: Move `title`/`subtitle` inside the transition or wrap in `AnimatedSize`, fix `AnimatedSwitcher.layoutBuilder` to `Alignment.topCenter`, fix bidirectional slide direction for exit vs enter, and add `AnimatedSize` around `_addressSection` and `_estimateCard`.
   - `return_sheet.dart:113-114`, `rating_sheet.dart:156-170`, `address_form_sheet.dart:320-338, 567-577`, `edit_profile_sheet.dart:214-217`, `subscription_sheets.dart:177-202, 504-536`: Add `AnimatedSize` (`AppMotion.responsive(ctx, AppMotion.normal)`, `AppMotion.spring`).
   - `donor_shell.dart:389-397`: Eliminate pop-then-reopen double-sheet flash between `_CheckoutSheet` and `_ConfirmSheet`.
2. **Collapse bloated green banners & verbose confirmations:**
   - Condense `_ConfirmSheet` (`quote_confirm.dart:39-415`) to 1 concise header + max 2 scannable data chips (OTP + Window) + 1 primary CTA.
   - Remove redundant green info boxes in `booking_sheet.dart:1060-1083` and `return_sheet.dart:255-282` + `321`.
   - Replace `ReturnSheet._success` (`return_sheet.dart:333-443`), `PlanBuilderSheet._successStep` (`plan_builder_sheet.dart:823-844` + double toast at `subscription_screen.dart:98-104`), and `SubscriptionScreen._payDues` dialog (`subscription_screen.dart:234-251`) with immediate sheet pop + compact `showAppToast` or single compact receipt card (no raw 36-char UUIDs).
   - Convert `donor_wallet_screen.dart:473-541, 618-655`, `subscription_cards.dart:148-244`, and `tracking_cards.dart:972-1005` from green-filled boxes to calm white surfaces with Dew status/code beads.
3. **Purge decorative gradients, card highlights & standardize Dew CTAs:**
   - Remove page/card/sheet linear gradients in `customer_home_screen.dart:196`, `SkyWaterBackdrop` (`liquid_glass.dart:36-56`), `auth_gate.dart:161`, `login_screen.dart:309, 456`, `featured_products.dart:279`, `home_allowance_widgets.dart:43`, `home_delivery_cards.dart:41, 160`, `order_card.dart:128`, `quote_confirm.dart:86`, `incoming_order_sheet.dart:83`, `plan_builder_sheet.dart:875`, `plan_builder_cards.dart:158`, `donor_wallet_screen.dart:425`, `donor_shell.dart:696`.
   - Replace all hand-rolled gradient buttons (`login_screen.dart:992`, `featured_products.dart:360`, `order_card.dart:286`, `tracking_screen.dart:571`, `incoming_order_sheet.dart:271`, `plan_builder_sheet.dart:948`, `home_allowance_widgets.dart:424`) with `AppGradientButton` / `AppButton`.
   - Replace `ShadBadge.secondary` (`plan_builder_sheet.dart:536, 758`) with Dew white glass badges.
4. **Roll all changing numbers with `DewFlow` & gate all motion with `disableAnimationsOf`:**
   - Apply `DewFlow` at `booking_sheet.dart:1498, 1554`, `plan_builder_sheet.dart:677, 745, 1107`, `return_sheet.dart:180`, `home_allowance_widgets.dart:173, 356`, `donor_wallet_screen.dart:460`, `subscription_cards.dart:184`, `donor_profile_screen.dart:251-257`.
   - Gate `_pulseCtrl` (`incoming_order_sheet.dart:55-58`) and all remaining `AnimatedContainer` / `AnimatedSwitcher` / `AnimatedRotation` / `scroll.animateTo` durations with `AppMotion.responsive(context, ...)`.

### P2 — Ink Chrome Polish, Icon Unification, Copy Hygiene & `States.md` Completeness
1. **Unify icons & assign distinct vivid hues in Ink chrome/lists:** Introduce a single `AppIcon` wrapper (uniform stroke/weight across `apps/user_app_donor`), and assign distinct hues to sibling icons in `donor_profile_screen.dart:284-325`, `donor_wallet_screen.dart:226-253`, and `login_screen.dart:352-368`.
2. **Convert Material dropdowns/menus to Ink-style pouring popovers:** Replace `DropdownButtonFormField` (`plan_builder_sheet.dart:971`, `subscription_sheets.dart:322`, `support_screen.dart:919`) and `PopupMenuButton` (`subscription_cards.dart:641`) with Ink paper (`#FDFDFD`, hairline ring, pooled bottom shadow) menus anchored to their trigger.
3. **Eliminate all-caps tracked labels & exclamation marks (`unslop`):**
   - Sentence-case `top_bar.dart:251` (`addressTag`), `home_delivery_cards.dart:397, 673`, `my_orders_screen.dart:341`, `support_screen.dart:648-650`, `privacy_policy_screen.dart:63-141`.
   - Remove `!` in `home_delivery_cards.dart:544, 631` and `orders_controller.dart:76`.
4. **Close remaining `States.md` gaps:**
   - Replace static skeleton boxes with `ShimmerSkeleton` in `featured_products.dart:405`, `subscription_cards.dart:3`, `donor_profile_screen.dart:470`, `support_screen.dart:676`, and `address_screen.dart:218`.
   - Add offline/stale `AppBanner` when `address_screen.dart:222` has cached items + refresh error; distinguish `AppBanner.offline` vs `AppBanner.stale` in `donor_profile_screen.dart:264`; render `serviceUnknown` in `address_form_sheet.dart:459`; animate `_Faq` expand/collapse in `support_screen.dart:423`.
