-- 048: Single-container model (remove Rs 28 refill) + per-vendor Buy/Sell pricing.
-- Vendor Buy Price (what Admin pays vendor, default 2300p = Rs 23) and
-- Customer Sell Price (what Shodasha-acquired customer pays, default 3000p = Rs 30).
-- Admin Margin = customer_sell_paise - vendor_buy_paise (snapshotted per order).

ALTER TABLE vendor_profile ADD COLUMN vendor_buy_paise INTEGER;
ALTER TABLE vendor_profile ADD COLUMN customer_sell_paise INTEGER;
ALTER TABLE orders ADD COLUMN vendor_buy_paise INTEGER NOT NULL DEFAULT 0;

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('default_vendor_buy_paise', '2300', datetime('now'), 'migration_048', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('default_customer_sell_paise', '3000', datetime('now'), 'migration_048', datetime('now'));

UPDATE vendor_profile SET supports_refill = 0 WHERE supports_refill IS NULL OR supports_refill != 0;
UPDATE subscriptions SET sku_mix = 'container' WHERE lower(COALESCE(sku_mix, '')) != 'container';
UPDATE subscriptions SET schedule_type = 'alternate' WHERE lower(COALESCE(schedule_type, '')) = 'weekly';
