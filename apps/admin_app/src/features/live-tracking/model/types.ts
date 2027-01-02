export type RiderFreshness = "live" | "stale" | "offline" | "stopped" | "idle";

export type LiveRider = {
  rider_id: string;
  rider_name: string | null;
  rider_phone: string | null;
  vendor_id: string;
  vendor_name: string | null;
  zone_id: string | null;
  duty_status: string;
  pending_stops: number;
  completed_stops: number;
  active_order_id: string | null;
  active_stop_id: string | null;
  lat: number | null;
  lng: number | null;
  trail?: [number, number][] | null;
  accuracy_m: number | null;
  heading_deg: number | null;
  speed_mps: number | null;
  tracking_state: string | null;
  connectivity: string | null;
  is_mock: number | boolean | null;
  battery_pct: number | null;
  last_seq: number | null;
  device_ts: string | null;
  server_ts: string | null;
  freshness: RiderFreshness;
  age_seconds: number | null;
  has_location: boolean;
  tracking_reason: string | null;
};

export type LiveCounts = {
  live: number;
  stale: number;
  offline: number;
  stopped: number;
  idle: number;
};

export type MapConfig = {
  tile_style_url: string;
  raster_tile_url?: string;
  stale_after_s: number;
  offline_after_s: number;
};

export type LiveTrackingSnapshot = {
  riders: LiveRider[];
  counts: LiveCounts;
  shard_count: number;
  map_config: MapConfig;
  generated_at: string;
};

export type WsTicketResponse = {
  ticket: string;
  expires_in_s: number;
  ws_origin?: string;
};

export type TrackingPolicyConfig = {
  tracking_enabled: string;
  tracking_window_start_ist: string;
  tracking_window_end_ist: string;
  tracking_post_window_grace_min: string;
  tracking_moving_interval_s: string;
  tracking_stationary_interval_s: string;
  tracking_distance_filter_m: string;
  tracking_min_ping_interval_s: string;
  tracking_stale_after_s: string;
  tracking_offline_after_s: string;
  tracking_shard_count: string;
  tracking_d1_flush_s: string;
  map_tile_style_url: string;
  map_raster_tile_url: string;
};

export type LiveStatusFilter = "all" | "active" | "live" | "stale" | "offline" | "idle";
export type FleetViewMode = "map" | "table";
export type StreamHealth = "connecting" | "live" | "polling" | "error";
