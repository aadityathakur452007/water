-- 056_assisted_reset_and_temp_password.sql
-- Task 8a (WS-H1): REQ-A16 assisted password reset & 24h temp-password forced change.
-- Note: 055 is reserved for 064-live-gps-production; this migration starts at 056.
-- Additive only. Safe for SQLite / Cloudflare D1.

ALTER TABLE users ADD COLUMN must_change_password INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN temp_password_expires_at TEXT;

CREATE TABLE IF NOT EXISTS assisted_reset_requests (
    id TEXT PRIMARY KEY,
    user_id TEXT,
    phone TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'completed', 'dismissed')),
    handled_by TEXT,
    handled_at TEXT,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_assisted_reset_status
    ON assisted_reset_requests(status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_assisted_reset_phone
    ON assisted_reset_requests(phone, status);
