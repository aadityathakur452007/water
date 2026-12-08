-- 038: Explicit offline-customer flag (SSDLC: never infer OTP bypass from empty password_hash).
ALTER TABLE users ADD COLUMN is_offline_customer INTEGER NOT NULL DEFAULT 0;
