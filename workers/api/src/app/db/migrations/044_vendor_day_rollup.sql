-- 044_vendor_day_rollup.sql — ADR-293 read-model: per-vendor per-day rollup.
-- Maintained by delta upserts inside the POD/counter-sale/sheet write txs
-- (services/vendor/rollup.py); analytics reads this instead of scanning
-- stops/orders/counter sales. Backfilled below from historical rows.

CREATE TABLE IF NOT EXISTS vendor_day_rollup (
    vendor_id TEXT NOT NULL REFERENCES users(id),
    day TEXT NOT NULL,
    stops INTEGER NOT NULL DEFAULT 0,
    jars INTEGER NOT NULL DEFAULT 0,
    sub_jars INTEGER NOT NULL DEFAULT 0,
    app_jars INTEGER NOT NULL DEFAULT 0,
    sub_collected_paise INTEGER NOT NULL DEFAULT 0,
    app_collected_paise INTEGER NOT NULL DEFAULT 0,
    cash_paise INTEGER NOT NULL DEFAULT 0,
    upi_paise INTEGER NOT NULL DEFAULT 0,
    udhaar_paise INTEGER NOT NULL DEFAULT 0,
    rider_cash_paise INTEGER NOT NULL DEFAULT 0,
    vendor_cash_paise INTEGER NOT NULL DEFAULT 0,
    counter_cash_paise INTEGER NOT NULL DEFAULT 0,
    counter_upi_paise INTEGER NOT NULL DEFAULT 0,
    counter_jars INTEGER NOT NULL DEFAULT 0,
    guest_jars INTEGER NOT NULL DEFAULT 0,
    extra_jars INTEGER NOT NULL DEFAULT 0,
    version INTEGER NOT NULL DEFAULT 0,
    updated_at TEXT NOT NULL DEFAULT '',
    PRIMARY KEY (vendor_id, day)
);

CREATE INDEX IF NOT EXISTS idx_rollup_day ON vendor_day_rollup(day);

-- Backfill route deliveries (mirrors sheet_and_analytics._stop_cash_upi
-- or-semantics via NULLIF, and the sub:/:sub: idempotency split).
INSERT INTO vendor_day_rollup(
    vendor_id, day, stops, jars, sub_jars, app_jars,
    sub_collected_paise, app_collected_paise, cash_paise, upi_paise,
    rider_cash_paise, vendor_cash_paise, version, updated_at)
SELECT
    r.vendor_id,
    r.date,
    COUNT(*),
    COALESCE(SUM(COALESCE(NULLIF(json_extract(s.triple, '$.fulls_given'), 0), NULLIF(s.fulls_exp, 0), 1)), 0),
    COALESCE(SUM(CASE WHEN COALESCE(o.idempotency_key, '') LIKE 'sub:%' OR COALESCE(o.idempotency_key, '') LIKE '%:sub:%'
        THEN COALESCE(NULLIF(json_extract(s.triple, '$.fulls_given'), 0), NULLIF(s.fulls_exp, 0), 1) ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN COALESCE(o.idempotency_key, '') LIKE 'sub:%' OR COALESCE(o.idempotency_key, '') LIKE '%:sub:%'
        THEN 0 ELSE COALESCE(NULLIF(json_extract(s.triple, '$.fulls_given'), 0), NULLIF(s.fulls_exp, 0), 1) END), 0),
    COALESCE(SUM(CASE WHEN COALESCE(o.idempotency_key, '') LIKE 'sub:%' OR COALESCE(o.idempotency_key, '') LIKE '%:sub:%'
        THEN COALESCE(NULLIF(json_extract(s.triple, '$.pod.cash'), 0), NULLIF(json_extract(s.triple, '$.cash'), 0), 0)
           + COALESCE(NULLIF(json_extract(s.triple, '$.pod.upi'), 0), NULLIF(json_extract(s.triple, '$.upi'), 0), 0)
        ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN COALESCE(o.idempotency_key, '') LIKE 'sub:%' OR COALESCE(o.idempotency_key, '') LIKE '%:sub:%'
        THEN 0 ELSE COALESCE(NULLIF(json_extract(s.triple, '$.pod.cash'), 0), NULLIF(json_extract(s.triple, '$.cash'), 0), 0)
           + COALESCE(NULLIF(json_extract(s.triple, '$.pod.upi'), 0), NULLIF(json_extract(s.triple, '$.upi'), 0), 0) END), 0),
    COALESCE(SUM(COALESCE(NULLIF(json_extract(s.triple, '$.pod.cash'), 0), NULLIF(json_extract(s.triple, '$.cash'), 0), 0)), 0),
    COALESCE(SUM(COALESCE(NULLIF(json_extract(s.triple, '$.pod.upi'), 0), NULLIF(json_extract(s.triple, '$.upi'), 0), 0)), 0),
    COALESCE(SUM(CASE WHEN s.rider_id IS NOT NULL
        THEN COALESCE(NULLIF(json_extract(s.triple, '$.pod.cash'), 0), NULLIF(json_extract(s.triple, '$.cash'), 0), 0) ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN s.rider_id IS NULL
        THEN COALESCE(NULLIF(json_extract(s.triple, '$.pod.cash'), 0), NULLIF(json_extract(s.triple, '$.cash'), 0), 0) ELSE 0 END), 0),
    1,
    ''
FROM stops s
JOIN routes r ON r.id = s.route_id
LEFT JOIN orders o ON o.id = s.order_id
WHERE s.status = 'done'
GROUP BY r.vendor_id, r.date
ON CONFLICT(vendor_id, day) DO NOTHING;

-- Backfill counter/guest sales (adds onto route rows created above).
INSERT INTO vendor_day_rollup(
    vendor_id, day, cash_paise, upi_paise, udhaar_paise,
    rider_cash_paise, vendor_cash_paise, counter_cash_paise, counter_upi_paise,
    counter_jars, guest_jars, extra_jars, version, updated_at)
SELECT
    vendor_id,
    sale_date,
    COALESCE(SUM(cash_paise), 0),
    COALESCE(SUM(upi_paise), 0),
    COALESCE(SUM(udhaar_paise), 0),
    COALESCE(SUM(CASE WHEN recorded_by_role = 'rider' THEN cash_paise ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN recorded_by_role = 'rider' THEN 0 ELSE cash_paise END), 0),
    COALESCE(SUM(cash_paise), 0),
    COALESCE(SUM(upi_paise), 0),
    COALESCE(SUM(qty), 0),
    COALESCE(SUM(CASE WHEN sale_kind = 'guest_order' THEN qty ELSE 0 END), 0),
    COALESCE(SUM(CASE WHEN sale_kind = 'guest_order' THEN 0 ELSE qty END), 0),
    1,
    ''
FROM vendor_counter_sales
GROUP BY vendor_id, sale_date
ON CONFLICT(vendor_id, day) DO UPDATE SET
    cash_paise = vendor_day_rollup.cash_paise + excluded.cash_paise,
    upi_paise = vendor_day_rollup.upi_paise + excluded.upi_paise,
    udhaar_paise = vendor_day_rollup.udhaar_paise + excluded.udhaar_paise,
    rider_cash_paise = vendor_day_rollup.rider_cash_paise + excluded.rider_cash_paise,
    vendor_cash_paise = vendor_day_rollup.vendor_cash_paise + excluded.vendor_cash_paise,
    counter_cash_paise = vendor_day_rollup.counter_cash_paise + excluded.counter_cash_paise,
    counter_upi_paise = vendor_day_rollup.counter_upi_paise + excluded.counter_upi_paise,
    counter_jars = vendor_day_rollup.counter_jars + excluded.counter_jars,
    guest_jars = vendor_day_rollup.guest_jars + excluded.guest_jars,
    extra_jars = vendor_day_rollup.extra_jars + excluded.extra_jars,
    version = vendor_day_rollup.version + 1;
