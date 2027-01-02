import type { LiveRider, RiderFreshness } from "../model/types";

export const DEFAULT_CENTER: [number, number] = [77.4126, 23.2599]; // [lng, lat] Bhopal
export const DEFAULT_ZOOM = 12;

export const FALLBACK_STYLE_URL = "https://tiles.openfreemap.org/styles/liberty";

export const FRESHNESS_META: Record<
  RiderFreshness,
  { label: string; colorHex: string; badgeVariant: "default" | "secondary" | "destructive" | "outline" }
> = {
  live: { label: "Live", colorHex: "#15803d", badgeVariant: "default" },
  stale: { label: "Low signal", colorHex: "#b45309", badgeVariant: "secondary" },
  offline: { label: "Low signal", colorHex: "#64748b", badgeVariant: "outline" },
  stopped: { label: "Off duty", colorHex: "#475569", badgeVariant: "outline" },
  idle: { label: "Waiting", colorHex: "#0369a1", badgeVariant: "secondary" },
};

export const TRACKING_REASON_LABELS: Record<string, string> = {
  outside_shift_window: "Outside shift hours",
  waiting_for_gps: "Finding location",
  rider_not_armed: "Off duty",
  shift_not_started: "Off duty",
  no_active_stops: "Route complete",
  rider_off_duty: "Off duty",
  tracking_disabled_by_admin: "Paused by admin",
};

function formatRiderAge(age: number | null): string {
  if (age == null) return "Waiting";
  if (age < 60) return `${age}s ago`;
  return `${Math.floor(age / 60)}m ago`;
}

export function riderActivityLabel(rider: LiveRider): string {
  const ageStr = formatRiderAge(rider.age_seconds);
  if (rider.freshness === "live") {
    if ((rider.speed_mps ?? 0) >= 0.8) return "On the way";
    return rider.pending_stops > 0 ? "Delivering nearby" : "Ready";
  }
  if (rider.freshness === "stale" || rider.freshness === "offline") {
    return rider.age_seconds == null ? "Low signal" : `Low signal · ${ageStr}`;
  }
  if (rider.freshness === "stopped") return "Off duty";
  return "Waiting";
}

export const STATUS_FILTER_OPTIONS: Array<{ value: string; label: string }> = [
  { value: "all", label: "All riders" },
  { value: "active", label: "Active (On the way + Low signal)" },
  { value: "live", label: "Live only" },
  { value: "stale", label: "Low signal" },
  { value: "offline", label: "Offline" },
  { value: "idle", label: "Waiting" },
];
