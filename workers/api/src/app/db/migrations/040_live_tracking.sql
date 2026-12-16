-- 040_live_tracking.sql — Live rider tracking schema, indexes & configurable policy.
-- Free-plan calibrated: stores only latest rider state in D1 (coalesced from
-- TrackingShardDO SQLite via 120s alarm) to keep D1 writes well below 100k/day.

ALTER TABLE rider_profile ADD COLUMN tracking_armed INTEGER NOT NULL DEFAULT 0;

CREATE TABLE IF NOT EXISTS rider_live_status (
    rider_id TEXT PRIMARY KEY REFERENCES users(id),
    vendor_id TEXT NOT NULL,
    active_order_id TEXT,
    active_stop_id TEXT,
    lat REAL NOT NULL,
    lng REAL NOT NULL,
    accuracy_m REAL NOT NULL DEFAULT 0,
    heading_deg REAL NOT NULL DEFAULT 0,
    speed_mps REAL NOT NULL DEFAULT 0,
    tracking_state TEXT NOT NULL DEFAULT 'transmitting',
    connectivity TEXT NOT NULL DEFAULT 'online',
    is_mock INTEGER NOT NULL DEFAULT 0,
    battery_pct INTEGER,
    last_seq INTEGER NOT NULL DEFAULT 0,
    device_ts TEXT NOT NULL,
    server_ts TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_rider_live_vendor_updated
    ON rider_live_status (vendor_id, updated_at DESC);

CREATE INDEX IF NOT EXISTS idx_rider_live_order
    ON rider_live_status (active_order_id);

-- Configurable operational schedule & tracking policy (editable via Admin /config)
INSERT OR IGNORE INTO config (key, value, effective_from, updated_by, updated_at) VALUES
    ('tracking_enabled', '1', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_window_start_ist', '07:45', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_window_end_ist', '12:30', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_post_window_grace_min', '60', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_moving_interval_s', '10', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_stationary_interval_s', '45', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_distance_filter_m', '25', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_min_ping_interval_s', '5', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_stale_after_s', '45', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_offline_after_s', '180', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_shard_count', '2', datetime('now'), 'migration_040', datetime('now')),
    ('tracking_d1_flush_s', '120', datetime('now'), 'migration_040', datetime('now')),
    ('map_tile_style_url', 'https://tiles.openfreemap.org/styles/liberty', datetime('now'), 'migration_040', datetime('now')),
    ('map_raster_tile_url', '', datetime('now'), 'migration_040', datetime('now'));
