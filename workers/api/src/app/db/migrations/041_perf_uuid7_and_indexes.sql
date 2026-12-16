-- 041_perf_uuid7_and_indexes.sql
-- Additive covering and composite indexes verified with SQLite EXPLAIN QUERY PLAN
-- to eliminate full table scans (SCAN e, SCAN u) and temporary B-tree sorts.

CREATE INDEX IF NOT EXISTS idx_order_events_to_state_created
  ON order_events(to_state, created_at, order_id);

CREATE INDEX IF NOT EXISTS idx_users_role_active
  ON users(role, suspended);

CREATE INDEX IF NOT EXISTS idx_routes_date
  ON routes(date, id);

CREATE INDEX IF NOT EXISTS idx_stops_route_rider_status
  ON stops(route_id, rider_id, status);

CREATE INDEX IF NOT EXISTS idx_stops_rider_route_seq
  ON stops(rider_id, route_id, seq);

CREATE INDEX IF NOT EXISTS idx_payments_status_created
  ON payments(status, created_at, method, amount);
