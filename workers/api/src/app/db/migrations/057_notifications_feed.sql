-- 057_notifications_feed.sql
-- Task 9a (WS-I1): durable per-user notifications feed.
-- Note: 055 reserved for 064-live-gps-production; 056 used by WS-H1.
-- Additive only. Local/test until coordinated deploy.

CREATE TABLE IF NOT EXISTS notifications (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    type TEXT NOT NULL,
    entity_type TEXT,
    entity_id TEXT,
    payload_json TEXT NOT NULL DEFAULT '{}',
    read_at TEXT,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_notifications_user_created
    ON notifications(user_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_notifications_user_unread
    ON notifications(user_id, read_at)
    WHERE read_at IS NULL;
