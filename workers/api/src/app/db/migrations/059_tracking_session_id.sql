-- Track rider session_id alongside last_seq so D1 survives app reinstalls/session resets
-- and set default mobile raster tiles to OSM-attributed Carto Voyager CDN when blank.
ALTER TABLE rider_live_status ADD COLUMN session_id TEXT;

UPDATE config
SET value = 'https://basemaps.cartocdn.com/rastertiles/voyager/{z}/{x}/{y}.png',
    updated_at = datetime('now')
WHERE key = 'map_raster_tile_url' AND (value IS NULL OR TRIM(value) = '');
