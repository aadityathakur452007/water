-- 051_p0_damage_charge.sql: Damage-only jar security charge column + configurable rate (REQ-A7b).

ALTER TABLE orders ADD COLUMN damage_charge_paise INTEGER NOT NULL DEFAULT 0;

INSERT OR IGNORE INTO config(key, value, effective_from, updated_by, updated_at)
VALUES ('damage_charge_per_jar_paise', '65000', datetime('now'), 'migration_051', datetime('now'));
