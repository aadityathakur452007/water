-- 040: Explicit state-machine CHECK constraints, rate bounds (₹25–₹100 on writes),
-- user access_level separation, and canonical runtime pricing defaults.

PRAGMA foreign_keys=OFF;

-- 1. Separate access_level from suspended_reason string encoding.
ALTER TABLE users ADD COLUMN access_level TEXT NOT NULL DEFAULT 'active';

UPDATE users SET access_level = CASE
    WHEN COALESCE(is_archived, 0) = 1 THEN 'deactivated'
    WHEN suspended = 1 AND COALESCE(suspended_reason, '') LIKE '[restrict]%' THEN 'restricted'
    WHEN suspended = 1 THEN 'suspended'
    ELSE 'active'
END;

CREATE TRIGGER IF NOT EXISTS trg_users_state_ins
BEFORE INSERT ON users
FOR EACH ROW
WHEN NEW.access_level NOT IN ('active','restricted','suspended','deactivated')
  OR NEW.kyc_status NOT IN ('none','unverified','pending','verified','rejected')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_USER_STATE_OR_KYC');
END;

CREATE TRIGGER IF NOT EXISTS trg_users_state_upd
BEFORE UPDATE OF access_level, kyc_status ON users
FOR EACH ROW
WHEN NEW.access_level NOT IN ('active','restricted','suspended','deactivated')
  OR NEW.kyc_status NOT IN ('none','unverified','pending','verified','rejected')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_USER_STATE_OR_KYC');
END;

-- 2. Enforce ₹25–₹100 (2500..10000 paise) on all new or updated custom rates
--    (preserves any pre-existing <2500 historical rows untouched until edited).
CREATE TRIGGER IF NOT EXISTS trg_vcr_bounds_ins
BEFORE INSERT ON vendor_customer_rates
FOR EACH ROW
WHEN NEW.refill_paise < 2500 OR NEW.refill_paise > 10000
  OR NEW.container_paise < 2500 OR NEW.container_paise > 10000
BEGIN
    SELECT RAISE(ABORT, 'RATE_OUT_OF_RANGE_2500_10000');
END;

CREATE TRIGGER IF NOT EXISTS trg_vcr_bounds_upd
BEFORE UPDATE OF refill_paise, container_paise ON vendor_customer_rates
FOR EACH ROW
WHEN NEW.refill_paise < 2500 OR NEW.refill_paise > 10000
  OR NEW.container_paise < 2500 OR NEW.container_paise > 10000
BEGIN
    SELECT RAISE(ABORT, 'RATE_OUT_OF_RANGE_2500_10000');
END;

-- 3. Align subscriptions.status CHECK to include 'canceled' and normalize canceled rows.
CREATE TABLE IF NOT EXISTS subscriptions_new (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    address_id TEXT NOT NULL,
    qty INTEGER NOT NULL CHECK (qty >= 1),
    sku_mix TEXT NOT NULL DEFAULT 'refill',
    window TEXT NOT NULL DEFAULT '',
    next_run TEXT NOT NULL DEFAULT '',
    schedule_type TEXT NOT NULL DEFAULT 'daily' CHECK (schedule_type IN ('daily','alternate','weekly','custom')),
    recurrence TEXT NOT NULL DEFAULT '',
    payment_method TEXT NOT NULL DEFAULT 'cod',
    tier TEXT,
    discount_pct INTEGER,
    perks TEXT,
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active','paused','canceled')),
    hold_from TEXT,
    hold_to TEXT,
    billing_mode TEXT NOT NULL DEFAULT 'monthly_postpaid'
        CHECK (billing_mode IN ('per_delivery','daily_bill','weekly_postpaid','monthly_postpaid','monthly_prepaid')),
    canceled_at TEXT DEFAULT NULL,
    cancel_reason TEXT NOT NULL DEFAULT '',
    refund_amount_paise INTEGER NOT NULL DEFAULT 0,
    billing_status TEXT NOT NULL DEFAULT 'active',
    credit_balance_paise INTEGER NOT NULL DEFAULT 0,
    refund_upi TEXT NOT NULL DEFAULT '',
    due_attempts INTEGER NOT NULL DEFAULT 0,
    due_last_error TEXT,
    due_retry_at TEXT,
    billing_cycle TEXT NOT NULL DEFAULT 'monthly' CHECK (billing_cycle IN ('daily','weekly','15_days','monthly')),
    paid_through_date TEXT,
    paid_days_count INTEGER NOT NULL DEFAULT 0
);

INSERT OR REPLACE INTO subscriptions_new (
    id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type,
    recurrence, payment_method, tier, discount_pct, perks, status, hold_from,
    hold_to, billing_mode, canceled_at, cancel_reason, refund_amount_paise,
    billing_status, credit_balance_paise, refund_upi, due_attempts,
    due_last_error, due_retry_at, billing_cycle, paid_through_date, paid_days_count
)
SELECT
    id, user_id, address_id, qty, sku_mix, window, next_run,
    CASE WHEN schedule_type IN ('daily','alternate','weekly','custom') THEN schedule_type ELSE 'daily' END,
    recurrence, payment_method, tier, discount_pct, perks,
    CASE
        WHEN canceled_at IS NOT NULL OR status = 'canceled' OR billing_status = 'canceled' THEN 'canceled'
        WHEN status = 'paused' THEN 'paused'
        ELSE 'active'
    END,
    hold_from, hold_to,
    CASE
        WHEN billing_mode IN ('per_delivery','daily_bill','weekly_postpaid','monthly_postpaid','monthly_prepaid') THEN billing_mode
        ELSE 'monthly_postpaid'
    END,
    canceled_at, COALESCE(cancel_reason, ''), COALESCE(refund_amount_paise, 0),
    COALESCE(billing_status, 'active'), COALESCE(credit_balance_paise, 0),
    COALESCE(refund_upi, ''), COALESCE(due_attempts, 0),
    due_last_error, due_retry_at,
    CASE WHEN billing_cycle IN ('daily','weekly','15_days','monthly') THEN billing_cycle ELSE 'monthly' END,
    paid_through_date, COALESCE(paid_days_count, 0)
FROM subscriptions;

DROP TABLE subscriptions;
ALTER TABLE subscriptions_new RENAME TO subscriptions;
CREATE INDEX IF NOT EXISTS idx_subs_user ON subscriptions (user_id);
CREATE INDEX IF NOT EXISTS idx_subscriptions_user_status ON subscriptions (user_id, status);

-- 4. Align returns.status CHECK to include 'assigned' (matches LEGAL_RETURN_TRANSITIONS).
CREATE TABLE IF NOT EXISTS returns_new (
    id TEXT PRIMARY KEY,
    user_id TEXT NOT NULL,
    qty INTEGER NOT NULL CHECK (qty >= 1),
    address_id TEXT NOT NULL,
    status TEXT NOT NULL DEFAULT 'requested'
        CHECK (status IN ('requested','assigned','picked','refunded','rejected')),
    sla_due TEXT NOT NULL DEFAULT '',
    created_at TEXT NOT NULL,
    upi_id TEXT NOT NULL DEFAULT ''
);

INSERT OR REPLACE INTO returns_new (id, user_id, qty, address_id, status, sla_due, created_at, upi_id)
SELECT
    id, user_id, qty, address_id,
    CASE WHEN status IN ('requested','assigned','picked','refunded','rejected') THEN status ELSE 'requested' END,
    COALESCE(sla_due, ''), created_at, COALESCE(upi_id, '')
FROM returns;

DROP TABLE returns;
ALTER TABLE returns_new RENAME TO returns;
CREATE INDEX IF NOT EXISTS idx_returns_user_created ON returns (user_id, created_at DESC);

-- 5. Domain guards on routes, complaints, payouts, and rider_profile.
CREATE TRIGGER IF NOT EXISTS trg_routes_status_ins
BEFORE INSERT ON routes
FOR EACH ROW
WHEN NEW.status NOT IN ('open','active','closed')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_ROUTE_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_routes_status_upd
BEFORE UPDATE OF status ON routes
FOR EACH ROW
WHEN NEW.status NOT IN ('open','active','closed')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_ROUTE_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_complaints_status_ins
BEFORE INSERT ON complaints
FOR EACH ROW
WHEN NEW.status NOT IN ('open','vendor_confirmed','under_review','resolved')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_COMPLAINT_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_complaints_status_upd
BEFORE UPDATE OF status ON complaints
FOR EACH ROW
WHEN NEW.status NOT IN ('open','vendor_confirmed','under_review','resolved')
  OR (OLD.status = 'resolved' AND NEW.status != 'resolved')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_COMPLAINT_TRANSITION');
END;

CREATE TRIGGER IF NOT EXISTS trg_payouts_status_ins
BEFORE INSERT ON payouts
FOR EACH ROW
WHEN NEW.status NOT IN ('pending','approved','paid','failed')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_PAYOUT_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_payouts_status_upd
BEFORE UPDATE OF status ON payouts
FOR EACH ROW
WHEN NEW.status NOT IN ('pending','approved','paid','failed')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_PAYOUT_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_rider_duty_ins
BEFORE INSERT ON rider_profile
FOR EACH ROW
WHEN NEW.duty_status NOT IN ('off_duty','on_duty','shift_ended')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_RIDER_DUTY_STATUS');
END;

CREATE TRIGGER IF NOT EXISTS trg_rider_duty_upd
BEFORE UPDATE OF duty_status ON rider_profile
FOR EACH ROW
WHEN NEW.duty_status NOT IN ('off_duty','on_duty','shift_ended')
BEGIN
    SELECT RAISE(ABORT, 'INVALID_RIDER_DUTY_STATUS');
END;

-- 6. Seed canonical runtime pricing & bounds keys if not already present.
INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at) VALUES
    ('refill', '2800', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('container', '3000', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('deposit', '0', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('cap', '300', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('damage', '65000', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('cod_max', '200000', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('hold_block_limit', '3', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('rate_min', '2500', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('rate_max', '10000', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('daily_jar_limit', '10', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z'),
    ('custody_watch_paise', '300000', '2026-12-11T00:00:00Z', 'migration-040', '2026-12-11T00:00:00Z');

