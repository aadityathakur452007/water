# Spec: Sleek Non-Overwhelming Vendor WhatsApp Receipts Section (070)

## Problem
When riders or the vendor complete multiple deliveries throughout the day, auto-popping toasts or asking for per-stop confirmations overwhelms the vendor when opening the app. At the same time, delivery confirmations should go from the **vendor's own WhatsApp number** cleanly, optionally, and without spam.

## Goals
1. **Zero Flood / Zero Interruption:** Never pop up dialogs or stack multiple "Send WhatsApp" toasts when deliveries happen or when the vendor opens the app.
2. **One Calm Section / Strip:** Surface at most **one** compact, dismissible glass strip on the Vendor `Today's route` screen (`"N receipts ready · Optional"`) plus a clean header shortcut, only when today has un-sent delivered stops with valid mobile numbers.
3. **Minimal, Instant-Scan Sheet (`VendorWhatsAppReceiptsSheet`):**
   - Header: `"WhatsApp receipts"` + subtitle `"Today's deliveries · Optional"` + 1-tap `"Clear all"`.
   - Row: 1 primary title line (`Customer Name`), 1 scannable metadata line (`8:45 AM · 2 jars · ₹140`), a sleek `Send` pill (launches pre-filled WhatsApp from the vendor's phone with the vendor's name + mobile number in the receipt footer), and a quiet `×` dismiss icon (plus swipe-to-dismiss).
   - Smoothly animates dismissed/sent rows out (`AnimatedSize` + opacity, reduced-motion aware).
4. **Ignore Anytime / Midnight Reset:** Only **today's** (`routes.date = ist_today_iso()`) delivered stops with valid Indian mobile numbers appear. Yesterday's deliveries never pile up.
5. **Approved Decisions:**
   - **Vendor-Only Calm Queue:** Riders do not get auto-launched WhatsApp prompts after delivery so receipts come strictly from the Vendor's phone number.
   - **Zero Toasts / Zero Popups:** Background completions silently update the `"N WhatsApp receipts ready"` count; tapping `Send` optimistically marks the stop `'sent'` and opens pre-filled `wa.me` with the vendor's name and phone number.

## Architecture (Ponytail Minimal)
- **Database (`workers/api/src/app/db/migrations/063_stop_whatsapp_receipt_state.sql`):**
  - `ALTER TABLE stops ADD COLUMN receipt_state TEXT;` (`NULL`/`'pending'` | `'sent'` | `'dismissed'`). Expand-only.
- **Backend (`workers/api`):**
  - `VendorRoutesMixin._stop_out()` (`today_route()`): already selects `stops.*`, expose `'receipt_state': (s['receipt_state'] or 'pending')`.
  - `POST /v1/vendor/stops/receipts/mark` (`vendor.py` + `routes.py`): accepts `{ stop_ids: list[str], state: Literal['sent', 'dismissed'] }`, scopes `WHERE id IN (...)` to routes owned by `vendor_id` (`vendor_id` ownership invariant), updates `receipt_state`, returns `{ updated: n }`.
- **Vendor App (`apps/vendor_app`):**
  - `RouteStop.receiptState` (`route_controller.dart`) + helper getter `List<RouteStop> get pendingWhatsappReceipts` (today's `isDone`, `WhatsAppReceipt.normalizeIndianDigits(customerPhone) != null`, `receiptState == 'pending'`).
  - Optimistic `markWhatsappReceipts(List<String> stopIds, String state)` on `RouteController` -> calls `ApiClient.markWhatsappReceipts(...)`.
  - `VendorWhatsAppReceiptsSheet` (`features/route/widgets/vendor_whatsapp_receipts_sheet.dart`): sleek glass/surface sheet with per-row `Send`, `×` dismiss, swipe-to-dismiss, and `Clear all`.
  - Calm entry pill on `RouteScreen` (`_whatsappReceiptsStrip`): hidden when `pendingWhatsappReceipts.isEmpty`; shows single pill `"N receipts ready"` with `Review` arrow and `×` quick-ignore button.
