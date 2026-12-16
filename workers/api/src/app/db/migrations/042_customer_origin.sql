-- 042_customer_origin.sql — Permanent provenance for vendor-entered vs app-signup customers.
-- Additive columns on `users` preserve all foreign keys (orders, addresses, ledger,
-- subscriptions) and keep `UserRepo.claim_precreated_user()` seamless while ensuring
-- vendor-entered origin is never lost after app signup or vendor reassignment.

ALTER TABLE users ADD COLUMN created_via TEXT NOT NULL DEFAULT 'app';
ALTER TABLE users ADD COLUMN created_by_vendor_id TEXT;

UPDATE users
   SET created_via = 'vendor',
       created_by_vendor_id = COALESCE(
           assigned_vendor_id,
           (SELECT al.actor
              FROM audit_log al
             WHERE al.entity = 'users'
               AND al.entity_id = users.id
               AND al.action = 'vendor.customer.onboard'
             ORDER BY al.created_at ASC
             LIMIT 1),
           (SELECT substr(le.ref_id, 16)
              FROM ledger_events le
             WHERE le.customer_id = users.id
               AND le.ref_id LIKE 'vendor_onboard:%'
             ORDER BY le.created_at ASC
             LIMIT 1)
       )
 WHERE role = 'user'
   AND (
     is_offline_customer = 1
     OR (
       (password_hash IS NULL OR TRIM(password_hash) = '')
       AND assigned_vendor_id IS NOT NULL
     )
     OR EXISTS (
       SELECT 1 FROM audit_log al
        WHERE al.entity = 'users'
          AND al.entity_id = users.id
          AND al.action = 'vendor.customer.onboard'
     )
     OR EXISTS (
       SELECT 1 FROM ledger_events le
        WHERE le.customer_id = users.id
          AND le.ref_id LIKE 'vendor_onboard:%'
     )
   );

CREATE INDEX IF NOT EXISTS idx_users_created_via ON users(created_via, created_by_vendor_id);
