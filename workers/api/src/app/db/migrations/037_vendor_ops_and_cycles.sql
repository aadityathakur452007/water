-- 037: Vendor ops fixes — soft-archive customers, non-refill vendor flag,
-- flexible billing cycles, and paid-days tracking.

ALTER TABLE users ADD COLUMN is_archived INTEGER NOT NULL DEFAULT 0;
ALTER TABLE vendor_profile ADD COLUMN supports_refill INTEGER NOT NULL DEFAULT 1;
ALTER TABLE subscriptions ADD COLUMN billing_cycle TEXT NOT NULL DEFAULT 'monthly';
ALTER TABLE subscriptions ADD COLUMN paid_through_date TEXT;
ALTER TABLE subscriptions ADD COLUMN paid_days_count INTEGER NOT NULL DEFAULT 0;
