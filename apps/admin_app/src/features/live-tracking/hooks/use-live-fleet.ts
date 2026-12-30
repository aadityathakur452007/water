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
    stale_after_s: 120,
    offline_after_s: 300,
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
      setStreamHealth((prev) => (prev === "live" ? "live" : "polling"));
      return snap;
    } catch (err) {
      const msg = err instanceof Error ? err.message : "Unable to load live fleet.";
      setError(msg);
      setLoading(false);
      setStreamHealth((prev) => (prev === "live" ? "live" : "error"));
      return null;
    }
  }, [applySnapshot]);

  // Connect WebSockets across shards with a single ticket + snapshot sync + bounded fallback poll
  React.useEffect(() => {
    let cancelled = false;
    const sockets: WebSocket[] = [];
    let pollTimer: number | undefined;
    let reconnectTimer: number | undefined;
    let freshnessTimer: number | undefined;
    let uiThrottleTimer: number | undefined;
    let heartbeatTimer: number | undefined;
    let pongDeadlineTimer: number | undefined;
    let retryDelayMs = 5_000;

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

    const connectSockets = async (shards: number) => {
      try {
        // Single HMAC ticket works across shards without burning the 30/min rate limit.
        const { ticket, ws_origin } = await requestAdminWsTicket();
        if (cancelled) return;
        let openedAny = false;
        for (let shard = 0; shard < shards; shard++) {
          const wsUrl = buildAdminWsUrl(ws_origin, ticket, shard);
          if (!wsUrl) continue;

          const ws = new WebSocket(wsUrl);
          sockets.push(ws);

          ws.onopen = () => {
            if (cancelled) return;
            openedAny = true;
            retryDelayMs = 5_000;
            setStreamHealth("live");
            if (pollTimer !== undefined) {
              window.clearInterval(pollTimer);
              pollTimer = undefined;
            }
            if (heartbeatTimer === undefined) {
              heartbeatTimer = window.setInterval(() => {
                if (cancelled) return;
                const liveSockets = sockets.filter((s) => s.readyState === WebSocket.OPEN);
                if (liveSockets.length === 0) return;
                for (const s of liveSockets) {
                  try {
                    s.send('{"type":"ping"}');
                  } catch {
                    // ignore
                  }
                }
                if (pongDeadlineTimer === undefined) {
                  pongDeadlineTimer = window.setTimeout(() => {
                    pongDeadlineTimer = undefined;
                    for (const s of liveSockets) {
                      try {
                        s.close(4000, "Heartbeat timeout");
                      } catch {
                        // ignore
                      }
                    }
                  }, 10_000);
                }
              }, 25_000);
            }
          };

          ws.onmessage = (evt) => {
            if (cancelled) return;
            try {
              const msg = JSON.parse(String(evt.data)) as {
                type?: string;
                rider?: Partial<LiveRider>;
                rider_id?: string;
                riders?: LiveRider[];
                counts?: LiveCounts;
                map_config?: MapConfig;
                generated_at?: string;
              };
              if (msg.type === "pong") {
                if (pongDeadlineTimer !== undefined) {
                  window.clearTimeout(pongDeadlineTimer);
                  pongDeadlineTimer = undefined;
                }
                return;
              }
              if (msg.type === "snapshot" && Array.isArray(msg.riders) && msg.counts && msg.map_config) {
                applySnapshot({
                  riders: msg.riders,
                  counts: msg.counts,
                  map_config: msg.map_config,
                  shard_count: shards,
                  generated_at: msg.generated_at ?? new Date().toISOString(),
                });
              } else if (msg.type === "rider_location" && msg.rider?.rider_id) {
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
              } else if (msg.type === "sync") {
                window.dispatchEvent(new CustomEvent("shodasha:sync", { detail: msg }));
                void refresh();
              }
            } catch {
              // Ignore malformed frames
            }
          };

          ws.onerror = () => {
            if (!cancelled && !openedAny) startFallbackPoll("polling");
          };
          ws.onclose = () => {
            if (cancelled) return;
            const anyOpen = sockets.some((s) => s.readyState === WebSocket.OPEN);
            if (!anyOpen) {
              startFallbackPoll("polling");
              if (reconnectTimer === undefined) {
                const delay = retryDelayMs;
                retryDelayMs = Math.min(30_000, retryDelayMs * 2);
                reconnectTimer = window.setTimeout(() => {
                  reconnectTimer = undefined;
                  if (!cancelled) void connectSockets(shards);
                }, delay);
              }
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

    const connect = async () => {
      const snap = await refresh();
      if (cancelled || !snap) {
        if (!cancelled) startFallbackPoll("polling");
        return;
      }
      const shards = Math.max(1, snap.shard_count || 1);
      await connectSockets(shards);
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
      if (reconnectTimer !== undefined) window.clearTimeout(reconnectTimer);
      if (freshnessTimer !== undefined) window.clearInterval(freshnessTimer);
      if (uiThrottleTimer !== undefined) window.clearTimeout(uiThrottleTimer);
      if (heartbeatTimer !== undefined) window.clearInterval(heartbeatTimer);
      if (pongDeadlineTimer !== undefined) window.clearTimeout(pongDeadlineTimer);
    };
  }, [applySnapshot, notifySubscribers, refresh]);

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
