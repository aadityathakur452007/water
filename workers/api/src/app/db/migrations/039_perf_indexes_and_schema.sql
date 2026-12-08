-- 039: Hot-path indexes for D1 query elimination across water, water-ops, and water-admin.

CREATE INDEX IF NOT EXISTS idx_orders_window_day ON orders (substr(window_start, 1, 10));
CREATE INDEX IF NOT EXISTS idx_orders_created_at ON orders (created_at);
CREATE INDEX IF NOT EXISTS idx_users_vendor_active ON users (assigned_vendor_id, role, suspended);
CREATE INDEX IF NOT EXISTS idx_subscriptions_user_status ON subscriptions (user_id, status);
CREATE INDEX IF NOT EXISTS idx_stops_route_rider ON stops (route_id, rider_id, seq);
