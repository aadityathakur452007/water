-- Tracking perf (ADR-348): vendor-zone priority lookup used by the live
-- snapshot scalar subquery (list_live_riders): zone per rider ordered by
-- priority. PK (vendor_id, zone_id) cannot serve the ORDER BY priority.
CREATE INDEX IF NOT EXISTS idx_vendor_zones_vendor_priority_zone
  ON vendor_zones(vendor_id, priority, zone_id);
