-- 053_referrals.sql — WS-E Referral program (ADR-322).
-- Additive migration on top of 052_office_flag.sql.

ALTER TABLE users ADD COLUMN referred_by_user_id TEXT REFERENCES users(id);

CREATE TABLE IF NOT EXISTS referral_credits (
    id TEXT PRIMARY KEY,
    referee_id TEXT NOT NULL UNIQUE REFERENCES users(id),
    referrer_id TEXT NOT NULL REFERENCES users(id),
    order_id TEXT REFERENCES orders(id),
    amount_paise INTEGER NOT NULL CHECK (amount_paise > 0),
    created_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_referral_credits_referrer
    ON referral_credits(referrer_id, created_at DESC);
