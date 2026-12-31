-- 061_optimistic_version_columns.sql
-- Expand-only migration: add optimistic locking version column to orders and subscriptions.
ALTER TABLE orders ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
ALTER TABLE subscriptions ADD COLUMN version INTEGER NOT NULL DEFAULT 1;
