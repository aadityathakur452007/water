-- 046: platform margin + amount-based advance credit + refill default-off.
-- Margin: configured in `config` (platform_margin_paise), snapshotted per order.
-- Advance: customer credit balance consumed by future charges (COD derive model).
-- Refill: single-container exchange model is the default for every vendor;
-- admin may still re-enable per vendor via PATCH /admin/vendors/{id}/capabilities.

ALTER TABLE ledger ADD COLUMN advance_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE ledger_events ADD COLUMN d_advance INTEGER NOT NULL DEFAULT 0;
ALTER TABLE orders ADD COLUMN platform_margin_paise INTEGER NOT NULL DEFAULT 0;

UPDATE vendor_profile SET supports_refill = 0 WHERE supports_refill IS NULL OR supports_refill != 0;
UPDATE subscriptions SET sku_mix = 'container' WHERE lower(COALESCE(sku_mix, '')) LIKE '%refill%';
