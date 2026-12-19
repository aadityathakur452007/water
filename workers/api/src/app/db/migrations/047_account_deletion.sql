-- 047_account_deletion.sql — delayed account deletion + tombstone (055, ADR-303).
-- Request: deletion_requested_at/deletion_purge_after set (20d grace, config
-- deletion_grace_days); fresh login before purge_after cancels (columns cleared).
-- Purge (cron): PII scrubbed into a tombstone row (deleted_at set, phone freed for
-- re-register), earnings snapshot kept for admin accountability. Additive only.

ALTER TABLE users ADD COLUMN deletion_requested_at TEXT;
ALTER TABLE users ADD COLUMN deletion_purge_after TEXT;
ALTER TABLE users ADD COLUMN deleted_at TEXT;
ALTER TABLE users ADD COLUMN deleted_earnings_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE users ADD COLUMN deleted_orders INTEGER NOT NULL DEFAULT 0;
CREATE INDEX IF NOT EXISTS idx_users_deletion_purge ON users (deletion_purge_after);

INSERT OR IGNORE INTO config(key, value, updated_by, updated_at)
VALUES ('deletion_grace_days', '20', 'migration-047', datetime('now'));
