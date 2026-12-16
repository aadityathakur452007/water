import { adminGetServer, adminPatchServer, adminPostServer } from "@/server/admin-api";

import type { LiveTrackingSnapshot, TrackingPolicyConfig, WsTicketResponse } from "../model/types";

export async function fetchLiveFleet(params?: {
  vendorId?: string;
  zoneId?: string;
  status?: string;
  q?: string;
}): Promise<LiveTrackingSnapshot> {
  const sp = new URLSearchParams();
  if (params?.vendorId) sp.set("vendor_id", params.vendorId);
  if (params?.zoneId) sp.set("zone_id", params.zoneId);
  if (params?.status && params.status !== "all") sp.set("status", params.status);
  if (params?.q?.trim()) sp.set("q", params.q.trim());
  const qs = sp.toString();
  const path = `/v1/admin/tracking/live${qs ? `?${qs}` : ""}`;
  return (await adminGetServer({ data: { path } })) as unknown as LiveTrackingSnapshot;
}

export async function requestAdminWsTicket(): Promise<WsTicketResponse> {
  return (await adminPostServer({
    data: { path: "/v1/admin/tracking/ws-ticket", body: {} },
  })) as unknown as WsTicketResponse;
}

export async function fetchTrackingConfig(): Promise<{ config: TrackingPolicyConfig }> {
  return (await adminGetServer({
    data: { path: "/v1/admin/config/tracking" },
  })) as unknown as { config: TrackingPolicyConfig };
}

export async function updateTrackingConfig(
  patch: Partial<Record<keyof TrackingPolicyConfig, string | number | boolean>>,
): Promise<{ config: TrackingPolicyConfig }> {
  return (await adminPatchServer({
    data: { path: "/v1/admin/config/tracking", body: patch },
  })) as unknown as { config: TrackingPolicyConfig };
}

export function buildAdminWsUrl(wsOrigin: string | undefined, ticket: string, shardId: number): string | null {
  const origin = (wsOrigin ?? "").trim();
  if (!origin) return null;
  const wsBase = origin
    .replace(/^https:/i, "wss:")
    .replace(/^http:/i, "ws:")
    .replace(/\/+$/, "");
  const sp = new URLSearchParams({ ticket, shard: String(shardId) });
  return `${wsBase}/v1/admin/tracking/ws?${sp.toString()}`;
}
