-- 045_dues_collection_requests.sql — Cash dues pickup requests & Rider Money POS receipts.
-- Customer "Pay dues" generates a COD pickup request with a 4-digit settlement code.
-- Rider Money POS collects cash (strictly capped to live ledger.dues), clears dues,
-- credits vendor_profile.in_hand, and writes an immutable cash receipt + audit log.

CREATE TABLE IF NOT EXISTS dues_collection_requests (
    id TEXT PRIMARY KEY,
    customer_id TEXT NOT NULL REFERENCES users(id),
    vendor_id TEXT NOT NULL REFERENCES users(id),
    requested_amount_paise INTEGER NOT NULL CHECK (requested_amount_paise > 0),
    collected_amount_paise INTEGER NOT NULL DEFAULT 0 CHECK (collected_amount_paise >= 0),
    status TEXT NOT NULL DEFAULT 'requested'
        CHECK (status IN ('requested', 'collected', 'cancelled')),
    verification_code TEXT NOT NULL,
    collected_by_rider_id TEXT REFERENCES users(id),
    collected_by_role TEXT,
    idempotency_key TEXT,
    note TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL,
    collected_at TEXT
);

CREATE INDEX IF NOT EXISTS idx_dcr_vendor_status
    ON dues_collection_requests(vendor_id, status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_dcr_customer_status
    ON dues_collection_requests(customer_id, status, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_dcr_open_customer
    ON dues_collection_requests(customer_id) WHERE status = 'requested';

CREATE TABLE IF NOT EXISTS dues_cash_receipts (
    id TEXT PRIMARY KEY,
    vendor_id TEXT NOT NULL REFERENCES users(id),
    customer_id TEXT NOT NULL REFERENCES users(id),
    request_id TEXT REFERENCES dues_collection_requests(id),
    actor_id TEXT NOT NULL REFERENCES users(id),
    actor_role TEXT NOT NULL,
    amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
    dues_before_paise INTEGER NOT NULL CHECK (dues_before_paise >= 0),
    dues_after_paise INTEGER NOT NULL CHECK (dues_after_paise >= 0),
    verified_with_code INTEGER NOT NULL DEFAULT 0,
    sale_date TEXT NOT NULL,
    idempotency_key TEXT,
    note TEXT,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_dcash_vendor_date
    ON dues_cash_receipts(vendor_id, sale_date, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_dcash_customer_date
    ON dues_cash_receipts(customer_id, created_at DESC);
CREATE UNIQUE INDEX IF NOT EXISTS uq_dcash_actor_idem
    ON dues_cash_receipts(actor_id, idempotency_key) WHERE idempotency_key IS NOT NULL;
