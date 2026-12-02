-- 035: Per-vendor custom jar rates for customers (paper-register digitization)
CREATE TABLE IF NOT EXISTS vendor_customer_rates (
    vendor_id TEXT NOT NULL,
    customer_id TEXT NOT NULL,
    refill_paise INTEGER NOT NULL CHECK (refill_paise >= 2000 AND refill_paise <= 10000),
    container_paise INTEGER NOT NULL CHECK (container_paise >= 2000 AND container_paise <= 10000),
    updated_at TEXT NOT NULL,
    PRIMARY KEY (vendor_id, customer_id)
);

CREATE INDEX IF NOT EXISTS idx_vcr_customer ON vendor_customer_rates(customer_id);
