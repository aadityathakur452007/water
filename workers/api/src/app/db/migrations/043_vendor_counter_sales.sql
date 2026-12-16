-- 043_vendor_counter_sales.sql — Counter/guest/extra jar ledger & analytics indexes.

CREATE TABLE IF NOT EXISTS vendor_counter_sales (
    id TEXT PRIMARY KEY,
    vendor_id TEXT NOT NULL REFERENCES users(id),
    recorded_by_user_id TEXT NOT NULL REFERENCES users(id),
    recorded_by_role TEXT NOT NULL CHECK (recorded_by_role IN ('vendor', 'rider', 'admin')),
    sale_date TEXT NOT NULL,
    sale_kind TEXT NOT NULL CHECK (sale_kind IN ('guest_order', 'extra_order', 'extra_jars')),
    customer_id TEXT REFERENCES users(id),
    customer_label TEXT NOT NULL DEFAULT '',
    sku TEXT NOT NULL CHECK (sku IN ('refill_20l', 'container_20l')),
    qty INTEGER NOT NULL CHECK (qty >= 1 AND qty <= 100),
    empties_returned INTEGER NOT NULL DEFAULT 0 CHECK (empties_returned >= 0 AND empties_returned <= 100),
    unit_paise INTEGER NOT NULL CHECK (unit_paise >= 2000 AND unit_paise <= 10000),
    total_paise INTEGER NOT NULL CHECK (total_paise >= 0 AND total_paise <= 10000000),
    payment_mode TEXT NOT NULL CHECK (payment_mode IN ('cash', 'upi', 'udhaar')),
    cash_paise INTEGER NOT NULL DEFAULT 0 CHECK (cash_paise >= 0),
    upi_paise INTEGER NOT NULL DEFAULT 0 CHECK (upi_paise >= 0),
    udhaar_paise INTEGER NOT NULL DEFAULT 0 CHECK (udhaar_paise >= 0),
    note TEXT NOT NULL DEFAULT '',
    idempotency_key TEXT UNIQUE,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_vcs_vendor_date ON vendor_counter_sales(vendor_id, sale_date);
CREATE INDEX IF NOT EXISTS idx_vcs_customer_date ON vendor_counter_sales(customer_id, sale_date);
CREATE INDEX IF NOT EXISTS idx_users_vendor_role_created ON users(assigned_vendor_id, role, created_at);
CREATE INDEX IF NOT EXISTS idx_routes_vendor_date ON routes(vendor_id, date);
