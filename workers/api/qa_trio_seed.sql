-- qa_trio_seed.sql — QA User + Vendor + Rider trio with assignments (idempotent)
INSERT OR IGNORE INTO zones (id, name, pincodes, active)
VALUES ('zone_bhopal', 'Bhopal Core', '462001,462011,462016', 1);

INSERT OR REPLACE INTO config (key, value, effective_from, updated_by, updated_at)
VALUES ('access_code_login_enabled', '1', '2026-12-18T05:53:11.219955+00:00', 'seed_qa_trio', '2026-12-18T05:53:11.219955+00:00');

-- 1. Dummy Vendor (+919000000102 / code 222222)
INSERT OR REPLACE INTO users (
    id, phone, name, role, language, kyc_status, suspended, created_at
) VALUES (
    'qa-vendor-1', '+919000000102', 'QA Water Vendor', 'vendor', 'hi', 'verified', 0, '2026-12-18T05:53:11.219955+00:00'
);

INSERT OR REPLACE INTO vendor_profile (
    user_id, max_stops_per_shift, max_jars_per_shift,
    per_stop_fee, active, on_duty, in_hand, kyc_note, review_hold, updated_at
) VALUES (
    'qa-vendor-1', 50, 100, 0, 1, 1, 0, 'qa trio seed', 0, '2026-12-18T05:53:11.219955+00:00'
);

INSERT OR IGNORE INTO vendor_zones (vendor_id, zone_id, priority)
VALUES ('qa-vendor-1', 'zone_bhopal', 0);

INSERT OR REPLACE INTO access_codes (
    id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at
) VALUES (
    'qa-code-vendor-1', 'qa-vendor-1', '4cc8f4d609b717356701c57a03e737e5ac8fe885da8c7163d3de47e01849c635', '••22', 'vendor', '2027-06-16T05:53:11.219968+00:00', NULL, 'seed_qa_trio', '2026-12-18T05:53:11.219955+00:00'
);

-- 2. Dummy User (+919000000101 / Water@123) assigned to Dummy Vendor
INSERT OR REPLACE INTO users (
    id, phone, name, email, password_hash, password_updated_at, role, language,
    kyc_status, suspended, assigned_vendor_id, is_offline_customer, created_via, created_at
) VALUES (
    'qa-user-1', '+919000000101', 'QA Customer', 'qa.customer@shodasha.test',
    'pbkdf2_sha256$100000$wGRnXiXiqZvpDNZBjuSHdQ$H23Ch4A0yY_j3ToSOEnlEp0DDS2pPSIOa90hli_bbro', '2026-12-18T05:53:11.219955+00:00', 'user', 'en',
    'unverified', 0, 'qa-vendor-1', 0, 'app', '2026-12-18T05:53:11.219955+00:00'
);

INSERT OR REPLACE INTO addresses (
    id, user_id, type, label, lat, lng, formatted, landmark, pincode, lift_flag, serviceable, created_at
) VALUES (
    'qa-addr-1', 'qa-user-1', 'home', 'Home', 23.2332, 77.4343,
    '12 MP Nagar Zone 1, Bhopal 462011', 'Near DB Mall', '462011', 1, 1, '2026-12-18T05:53:11.219955+00:00'
);

INSERT OR REPLACE INTO ledger (
    customer_id, held, deposit_paid, deposit_refunded, dues, wallet_balance, rate_override
) VALUES ('qa-user-1', 0, 0, 0, 0, 0, NULL);

-- 3. Dummy Rider (+919000000103 / code 333333) assigned to Dummy Vendor
INSERT OR REPLACE INTO users (
    id, phone, name, role, language, kyc_status, suspended, assigned_vendor_id, created_at
) VALUES (
    'qa-rider-1', '+919000000103', 'QA Rider', 'rider', 'hi', 'verified', 0, 'qa-vendor-1', '2026-12-18T05:53:11.219955+00:00'
);

INSERT OR REPLACE INTO rider_profile (
    user_id, duty_status, duty_on, tracking_armed, updated_at
) VALUES ('qa-rider-1', 'on_duty', '2026-12-18T05:53:11.219955+00:00', 1, '2026-12-18T05:53:11.219955+00:00');

INSERT OR REPLACE INTO access_codes (
    id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at
) VALUES (
    'qa-code-rider-1', 'qa-rider-1', '68487dc295052aa79c530e283ce698b8c6bb1b42ff0944252e1910dbecdc5425', '••33', 'rider', '2027-06-16T05:53:11.219968+00:00', NULL, 'qa-vendor-1', '2026-12-18T05:53:11.219955+00:00'
);
