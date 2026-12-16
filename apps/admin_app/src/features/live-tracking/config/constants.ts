import type { RiderFreshness } from "../model/types";

export const DEFAULT_CENTER: [number, number] = [77.4126, 23.2599]; // [lng, lat] Bhopal
export const DEFAULT_ZOOM = 12;

export const FALLBACK_STYLE_URL = "https://tiles.openfreemap.org/styles/liberty";

export const FRESHNESS_META: Record<
  RiderFreshness,
  { label: string; colorHex: string; badgeVariant: "default" | "secondary" | "destructive" | "outline" }
> = {
  live: { label: "Live", colorHex: "#15803d", badgeVariant: "default" },
  stale: { label: "Stale", colorHex: "#b45309", badgeVariant: "secondary" },
  offline: { label: "Offline", colorHex: "#64748b", badgeVariant: "outline" },
  stopped: { label: "Stopped", colorHex: "#475569", badgeVariant: "outline" },
  idle: { label: "On duty · No GPS", colorHex: "#0369a1", badgeVariant: "secondary" },
};

export const STATUS_FILTER_OPTIONS: Array<{ value: string; label: string }> = [
  { value: "all", label: "All riders" },
  { value: "active", label: "Active (Live + Stale)" },
  { value: "live", label: "Live only" },
  { value: "stale", label: "Stale" },
  { value: "offline", label: "Offline" },
  { value: "idle", label: "No GPS yet" },
];
