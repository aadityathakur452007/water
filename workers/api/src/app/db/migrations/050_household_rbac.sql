-- 050_household_rbac.sql: Customer Household RBAC (5 phones total = 1 Head + <= 4 members).
-- Strictly uses household_id / households / household_members (never family_id, which belongs to sessions.family_id).

CREATE TABLE IF NOT EXISTS households (
    id TEXT PRIMARY KEY,
    head_user_id TEXT NOT NULL UNIQUE REFERENCES users(id),
    status TEXT NOT NULL DEFAULT 'active' CHECK (status IN ('active', 'suspended')),
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);
CREATE INDEX IF NOT EXISTS idx_households_head ON households(head_user_id);

CREATE TABLE IF NOT EXISTS household_members (
    id TEXT PRIMARY KEY,
    household_id TEXT NOT NULL REFERENCES households(id),
    head_user_id TEXT NOT NULL REFERENCES users(id),
    member_user_id TEXT REFERENCES users(id),
    invited_phone TEXT NOT NULL,
    role TEXT NOT NULL DEFAULT 'receiver' CHECK (role IN ('manager', 'receiver')),
    status TEXT NOT NULL DEFAULT 'pending_invite'
        CHECK (status IN ('pending_invite', 'active', 'declined', 'expired', 'removed', 'left')),
    invited_by_user_id TEXT NOT NULL REFERENCES users(id),
    invite_expires_at TEXT NOT NULL,
    accepted_at TEXT,
    removed_at TEXT,
    removed_by_user_id TEXT,
    cooldown_until TEXT,
    created_at TEXT NOT NULL,
    updated_at TEXT NOT NULL
);

CREATE INDEX IF NOT EXISTS idx_hm_member_status
    ON household_members(member_user_id, status);

CREATE INDEX IF NOT EXISTS idx_hm_phone_status
    ON household_members(invited_phone, status);

CREATE INDEX IF NOT EXISTS idx_hm_household_status_created
    ON household_members(household_id, status, created_at);

CREATE INDEX IF NOT EXISTS idx_hm_created_at
    ON household_members(created_at);

CREATE INDEX IF NOT EXISTS idx_hm_pending_expires
    ON household_members(status, invite_expires_at);

CREATE UNIQUE INDEX IF NOT EXISTS idx_hm_unique_live_phone
    ON household_members(invited_phone)
    WHERE status IN ('pending_invite', 'active');

CREATE UNIQUE INDEX IF NOT EXISTS idx_hm_unique_active_user
    ON household_members(member_user_id)
    WHERE member_user_id IS NOT NULL AND status = 'active';

ALTER TABLE orders ADD COLUMN actor_user_id TEXT;

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('household_max_non_head_members', '4', datetime('now'), 'migration_050', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('household_invite_ttl_hours', '48', datetime('now'), 'migration_050', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('household_daily_invite_limit', '5', datetime('now'), 'migration_050', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('household_monthly_churn_limit', '8', datetime('now'), 'migration_050', datetime('now'));

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('household_rejoin_cooldown_days', '7', datetime('now'), 'migration_050', datetime('now'));
