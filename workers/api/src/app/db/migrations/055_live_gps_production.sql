-- Live GPS production (ADR-330/331/332): event-primary tracking lifecycle.
-- Widens the IST guardrail window and freshness thresholds ONLY where rows
-- still carry the migration-040 defaults (admin-customized values untouched).
UPDATE config SET value = '05:00', updated_at = datetime('now')
  WHERE key = 'tracking_window_start_ist' AND value = '07:45';
UPDATE config SET value = '22:00', updated_at = datetime('now')
  WHERE key = 'tracking_window_end_ist' AND value = '12:30';
UPDATE config SET value = '120', updated_at = datetime('now')
  WHERE key = 'tracking_stale_after_s' AND value = '45';
UPDATE config SET value = '300', updated_at = datetime('now')
  WHERE key = 'tracking_offline_after_s' AND value = '180';
UPDATE config SET value = '30', updated_at = datetime('now')
  WHERE key = 'tracking_d1_flush_s' AND value = '120';
