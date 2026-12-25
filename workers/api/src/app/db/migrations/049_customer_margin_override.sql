-- 049: Admin-settable margin overrides for vendor-entered customers + DB defaults.
-- NULL means Rs 0 margin (default for created_via = 'vendor' customers).

ALTER TABLE vendor_profile ADD COLUMN vendor_customer_margin_paise INTEGER;
ALTER TABLE vendor_customer_rates ADD COLUMN admin_margin_paise INTEGER;

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('default_vendor_buy_paise', '2300', datetime('now'), 'migration_049', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('default_customer_sell_paise', '3000', datetime('now'), 'migration_049', datetime('now'));
