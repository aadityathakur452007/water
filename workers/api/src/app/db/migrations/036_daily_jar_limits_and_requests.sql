-- 036: Per-user configurable daily jar limit (default 10) + extra-jar requests
-- Supports indexed daily (subscription + one-time) jar quota checks and
-- vendor approval workflow for extra jars.

ALTER TABLE users ADD COLUMN daily_jar_limit INTEGER NOT NULL DEFAULT 10;

CREATE TABLE IF NOT EXISTS extra_jar_requests (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    vendor_id TEXT,
    address_id TEXT NOT NULL,
    requested_qty INTEGER NOT NULL CHECK (requested_qty >= 1 AND requested_qty <= 50),
    note TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'pending' CHECK (status IN ('pending', 'approved', 'rejected')),
    created_at TEXT NOT NULL,
    decided_at TEXT,
    decided_by TEXT
);

CREATE INDEX IF NOT EXISTS idx_orders_user_window ON orders(user_id, window_start);
CREATE INDEX IF NOT EXISTS idx_orders_addr_window ON orders(address_id, window_start);
CREATE INDEX IF NOT EXISTS idx_ejr_vendor_status ON extra_jar_requests(vendor_id, status, created_at);
CREATE INDEX IF NOT EXISTS idx_ejr_user ON extra_jar_requests(user_id, created_at);
