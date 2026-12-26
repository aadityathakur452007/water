-- 054_cash_declarations_and_rider_pay.sql
-- F8 cash custody declaration chain (tally-only, never modifies vendor_profile.in_hand)
-- and rider pay config + pending cash declaration state on rider_profile.

CREATE TABLE IF NOT EXISTS cash_declarations (
    id TEXT PRIMARY KEY,
    actor_id TEXT NOT NULL REFERENCES users(id),
    actor_role TEXT NOT NULL,
    vendor_id TEXT NOT NULL REFERENCES users(id),
    duty_ref TEXT NOT NULL,
    system_total_paise INTEGER NOT NULL,
    declared_paise INTEGER NOT NULL,
    variance_paise INTEGER NOT NULL,
    note TEXT NOT NULL DEFAULT '',
    status TEXT NOT NULL DEFAULT 'submitted',
    confirmed_by TEXT REFERENCES users(id),
    confirmed_at TEXT,
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_cash_declarations_vendor_role_time
    ON cash_declarations(vendor_id, actor_role, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_cash_declarations_actor_time
    ON cash_declarations(actor_id, created_at DESC);

ALTER TABLE rider_profile ADD COLUMN monthly_pay_paise INTEGER;
ALTER TABLE rider_profile ADD COLUMN per_stop_fee_paise INTEGER NOT NULL DEFAULT 0;
ALTER TABLE rider_profile ADD COLUMN pending_duty_ref TEXT;
ALTER TABLE rider_profile ADD COLUMN pending_system_total_paise INTEGER NOT NULL DEFAULT 0;
