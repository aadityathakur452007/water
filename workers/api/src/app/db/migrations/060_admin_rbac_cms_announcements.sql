-- 060: Admin Team RBAC, Broadcast Announcements & Dynamic Home/Catalog CMS (expand-only)

ALTER TABLE users ADD COLUMN admin_role TEXT NOT NULL DEFAULT 'super_admin';
ALTER TABLE users ADD COLUMN admin_permissions_json TEXT NOT NULL DEFAULT '{}';

CREATE TABLE IF NOT EXISTS admin_announcements (
    id TEXT PRIMARY KEY,
    title TEXT NOT NULL,
    body TEXT NOT NULL,
    kind TEXT NOT NULL DEFAULT 'announcement',
    audience TEXT NOT NULL DEFAULT 'user',
    recipient_count INTEGER NOT NULL DEFAULT 0,
    created_by TEXT NOT NULL,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_admin_announcements_created
    ON admin_announcements(created_at DESC);

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES
    ('home_banner_enabled', '0', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('home_banner_title', '', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('home_banner_subtitle', '', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('home_banner_tone', 'info', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('home_offer_badge', '', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('catalog_container_title', '20L Water Container', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z'),
    ('catalog_container_subtitle', 'Pure RO + UV water · Food-grade 20L container', '2026-01-01T00:00:00Z', 'migration_060', '2026-01-01T00:00:00Z');
