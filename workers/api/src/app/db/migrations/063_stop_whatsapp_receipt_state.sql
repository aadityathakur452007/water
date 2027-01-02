-- 063_stop_whatsapp_receipt_state.sql (expand-only)
-- Stores optional vendor-initiated WhatsApp receipt queue status
-- (NULL/'pending' -> 'sent' | 'dismissed') per stop.
ALTER TABLE stops ADD COLUMN receipt_state TEXT;
