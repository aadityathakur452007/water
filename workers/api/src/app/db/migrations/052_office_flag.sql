-- 052_office_flag.sql — WS-C Office account flag and subscription start timestamp (ADR-320).
-- Additive migration on top of 051_p0_damage_charge.sql.

ALTER TABLE users ADD COLUMN is_office INTEGER NOT NULL DEFAULT 0;
ALTER TABLE subscriptions ADD COLUMN created_at TEXT;

CREATE INDEX IF NOT EXISTS idx_users_is_office ON users(is_office);
