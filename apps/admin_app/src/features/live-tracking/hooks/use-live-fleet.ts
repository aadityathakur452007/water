import * as React from "react";

import type { LiveCounts, LiveRider, LiveTrackingSnapshot, MapConfig, StreamHealth } from "../model/types";
import { buildAdminWsUrl, fetchLiveFleet, requestAdminWsTicket } from "../service/tracking-api";

function computeFreshness(
  serverTs: string | null,
  trackingState: string | null,
  hasLocation: boolean,
  dutyStatus: string,
  staleAfterS: number,
  offlineAfterS: number,
): { freshness: LiveRider["freshness"]; ageSeconds: number | null } {
  if (!hasLocation) {
    return { freshness: dutyStatus === "on_duty" ? "idle" : "offline", ageSeconds: null };
  }
  if (!serverTs) return { freshness: "offline", ageSeconds: null };
  const ms = Date.parse(serverTs);
  if (Number.isNaN(ms)) return { freshness: "offline", ageSeconds: null };
  const ageSeconds = Math.max(0, Math.floor((Date.now() - ms) / 1000));
  if (trackingState === "ended") return { freshness: "stopped", ageSeconds };
  if (ageSeconds > offlineAfterS) return { freshness: "offline", ageSeconds };
  if (ageSeconds > staleAfterS) return { freshness: "stale", ageSeconds };
  return { freshness: "live", ageSeconds };
}

function summarizeCounts(riders: LiveRider[]): LiveCounts {
  const counts: LiveCounts = { live: 0, stale: 0, offline: 0, stopped: 0, idle: 0 };
  for (const r of riders) {
    counts[r.freshness] = (counts[r.freshness] ?? 0) + 1;
  }
  return counts;
}

export function useLiveFleet() {
  const ridersMapRef = React.useRef<Map<string, LiveRider>>(new Map());
  const listenersRef = React.useRef<Set<(riders: LiveRider[]) => void>>(new Set());

  const [riders, setRiders] = React.useState<LiveRider[]>([]);
  const [counts, setCounts] = React.useState<LiveCounts>({ live: 0, stale: 0, offline: 0, stopped: 0, idle: 0 });
  const [mapConfig, setMapConfig] = React.useState<MapConfig>({
    tile_style_url: "https://tiles.openfreemap.org/styles/liberty",
    stale_after_s: 45,
    offline_after_s: 180,
  });
  const [loading, setLoading] = React.useState(true);
  const [error, setError] = React.useState<string | null>(null);
  const [streamHealth, setStreamHealth] = React.useState<StreamHealth>("connecting");
  const [lastSyncedAt, setLastSyncedAt] = React.useState<string | null>(null);

  const mapConfigRef = React.useRef(mapConfig);
  mapConfigRef.current = mapConfig;

  const notifySubscribers = React.useCallback((nextList: LiveRider[]) => {
    for (const cb of listenersRef.current) {
      cb(nextList);
    }
  }, []);

  const subscribePositions = React.useCallback((cb: (riders: LiveRider[]) => void) => {
    listenersRef.current.add(cb);
    cb(Array.from(ridersMapRef.current.values()));
    return () => {
      listenersRef.current.delete(cb);
    };
  }, []);

  const applySnapshot = React.useCallback(
    (snap: LiveTrackingSnapshot) => {
      const nextMap = new Map<string, LiveRider>();
      for (const r of snap.riders) {
        nextMap.set(r.rider_id, r);
      }
      ridersMapRef.current = nextMap;
      mapConfigRef.current = snap.map_config;
      const list = Array.from(nextMap.values());
      setMapConfig(snap.map_config);
      setRiders(list);
      setCounts(snap.counts);
      setLastSyncedAt(snap.generated_at);
      setLoading(false);
      setError(null);
      notifySubscribers(list);
    },
    [notifySubscribers],
  );

  const refresh = React.useCallback(async () => {
    try {
      const snap = await fetchLiveFleet();
      applySnapshot(snap);
      return snap;
    } catch (err) {
      const msg = err instanceof Error ? err.message : "Unable to load live fleet.";
      setError(msg);
      setLoading(false);
      setStreamHealth("error");
      return null;
    }
  }, [applySnapshot]);

  // Connect WebSockets across all shards with automatic controlled polling fallback
  React.useEffect(() => {
    let cancelled = false;
    const sockets: WebSocket[] = [];
    let pollTimer: number | undefined;
    let freshnessTimer: number | undefined;
    let uiThrottleTimer: number | undefined;

    const scheduleUiFlush = () => {
      const list = Array.from(ridersMapRef.current.values());
      notifySubscribers(list);
      if (uiThrottleTimer !== undefined) return;
      uiThrottleTimer = window.setTimeout(() => {
        uiThrottleTimer = undefined;
        if (cancelled) return;
        const latest = Array.from(ridersMapRef.current.values());
        setRiders(latest);
        setCounts(summarizeCounts(latest));
        setLastSyncedAt(new Date().toISOString());
      }, 600);
    };

    const startFallbackPoll = (reasonHealth: StreamHealth) => {
      setStreamHealth(reasonHealth);
      if (pollTimer !== undefined) return;
      pollTimer = window.setInterval(() => {
        if (!cancelled) void refresh();
      }, 20_000);
    };

    const connect = async () => {
      const snap = await refresh();
      if (cancelled || !snap) {
        if (!cancelled) startFallbackPoll("polling");
        return;
      }

      const shards = Math.max(1, snap.shard_count || 1);
      try {
        let openedAny = false;
        for (let shard = 0; shard < shards; shard++) {
          const { ticket, ws_origin } = await requestAdminWsTicket();
          if (cancelled) return;
          const wsUrl = buildAdminWsUrl(ws_origin, ticket, shard);
          if (!wsUrl) continue;

          const ws = new WebSocket(wsUrl);
          sockets.push(ws);

          ws.onopen = () => {
            if (cancelled) return;
            openedAny = true;
            setStreamHealth("live");
            if (pollTimer !== undefined) {
              window.clearInterval(pollTimer);
              pollTimer = undefined;
            }
          };

          ws.onmessage = (evt) => {
            if (cancelled) return;
            try {
              const msg = JSON.parse(String(evt.data)) as {
                type?: string;
                rider?: Partial<LiveRider>;
                rider_id?: string;
              };
              if (msg.type === "rider_location" && msg.rider?.rider_id) {
                const rid = msg.rider.rider_id;
                const prev = ridersMapRef.current.get(rid);
                const cfg = mapConfigRef.current;
                const serverTs = msg.rider.server_ts ?? new Date().toISOString();
                const trackingState = msg.rider.tracking_state ?? "transmitting";
                const hasLoc =
                  msg.rider.lat != null && msg.rider.lng != null && !(msg.rider.lat === 0 && msg.rider.lng === 0);
                const { freshness, ageSeconds } = computeFreshness(
                  serverTs,
                  trackingState,
                  hasLoc,
                  prev?.duty_status ?? "on_duty",
                  cfg.stale_after_s,
                  cfg.offline_after_s,
                );
                const merged: LiveRider = {
                  ...(prev ?? {
                    rider_id: rid,
                    rider_name: null,
                    rider_phone: null,
                    vendor_id: msg.rider.vendor_id ?? "",
                    vendor_name: null,
                    zone_id: null,
                    duty_status: "on_duty",
                    pending_stops: 0,
                    completed_stops: 0,
                  }),
                  ...msg.rider,
                  freshness,
                  age_seconds: ageSeconds,
                  has_location: hasLoc,
                } as LiveRider;
                ridersMapRef.current.set(rid, merged);
                scheduleUiFlush();
              } else if (msg.type === "rider_stopped" && msg.rider_id) {
                const prev = ridersMapRef.current.get(msg.rider_id);
                if (prev) {
                  ridersMapRef.current.set(msg.rider_id, {
                    ...prev,
                    tracking_state: "ended",
                    freshness: "stopped",
                  });
                  scheduleUiFlush();
                }
              }
            } catch {
              // Ignore malformed frames
            }
          };

          ws.onerror = () => {
            if (!cancelled && !openedAny) startFallbackPoll("polling");
          };
          ws.onclose = () => {
            if (!cancelled && sockets.every((s) => s.readyState === WebSocket.CLOSED)) {
              startFallbackPoll("polling");
            }
          };
        }

        if (!openedAny && sockets.length === 0) {
          startFallbackPoll("polling");
        }
      } catch {
        if (!cancelled) startFallbackPoll("polling");
      }
    };

    void connect();

    // Local freshness decay timer (transitions Live -> Stale -> Offline visually)
    freshnessTimer = window.setInterval(() => {
      if (cancelled || ridersMapRef.current.size === 0) return;
      const cfg = mapConfigRef.current;
      let changed = false;
      for (const [rid, r] of ridersMapRef.current.entries()) {
        const next = computeFreshness(
          r.server_ts,
          r.tracking_state,
          r.has_location,
          r.duty_status,
          cfg.stale_after_s,
          cfg.offline_after_s,
        );
        if (next.freshness !== r.freshness || next.ageSeconds !== r.age_seconds) {
          ridersMapRef.current.set(rid, { ...r, freshness: next.freshness, age_seconds: next.ageSeconds });
          changed = true;
        }
      }
      if (changed) scheduleUiFlush();
    }, 10_000);

    return () => {
      cancelled = true;
      for (const ws of sockets) {
        try {
          ws.close();
        } catch {
          // ignore
        }
      }
      if (pollTimer !== undefined) window.clearInterval(pollTimer);
      if (freshnessTimer !== undefined) window.clearInterval(freshnessTimer);
      if (uiThrottleTimer !== undefined) window.clearTimeout(uiThrottleTimer);
    };
  }, [notifySubscribers, refresh]);

  return {
    riders,
    counts,
    mapConfig,
    loading,
    error,
    streamHealth,
    lastSyncedAt,
    refresh,
    subscribePositions,
  };
}
