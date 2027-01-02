-- 062_delivery_otp_pref_and_history.sql — customer delivery OTP opt-in/out preference.
-- Expand-only: existing users keep OTP enabled by default (require_delivery_otp = 1);
-- orders.require_otp overrides per-order when set (NULL falls back to user pref).

ALTER TABLE users ADD COLUMN require_delivery_otp INTEGER NOT NULL DEFAULT 1;
ALTER TABLE orders ADD COLUMN require_otp INTEGER;
