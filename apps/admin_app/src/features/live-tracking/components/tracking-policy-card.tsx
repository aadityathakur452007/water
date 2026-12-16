import * as React from "react";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Switch } from "@/components/ui/switch";
import { toast } from "@/components/ui/toast";

import type { TrackingPolicyConfig } from "../model/types";
import { fetchTrackingConfig, updateTrackingConfig } from "../service/tracking-api";

export function TrackingPolicyCard() {
  const [cfg, setCfg] = React.useState<TrackingPolicyConfig | null>(null);
  const [loading, setLoading] = React.useState(true);
  const [loadError, setLoadError] = React.useState<string | null>(null);
  const [saving, setSaving] = React.useState(false);

  const loadConfig = React.useCallback(async () => {
    setLoading(true);
    setLoadError(null);
    try {
      const res = await fetchTrackingConfig();
      setCfg(res.config);
    } catch (err) {
      setLoadError(err instanceof Error ? err.message : "Could not load tracking policy.");
    } finally {
      setLoading(false);
    }
  }, []);

  React.useEffect(() => {
    void loadConfig();
  }, [loadConfig]);

  if (loading) {
    return (
      <Card className="mb-4">
        <CardContent className="py-6 text-muted-foreground text-sm">Loading tracking policy…</CardContent>
      </Card>
    );
  }
  if (loadError) {
    return (
      <Card className="mb-4 border-destructive/30">
        <CardContent className="flex items-center justify-between py-4 text-sm">
          <span className="text-destructive">{loadError}</span>
          <Button size="sm" variant="outline" onClick={() => void loadConfig()}>
            Retry
          </Button>
        </CardContent>
      </Card>
    );
  }
  if (!cfg) return null;

  async function save() {
    if (!cfg || saving) return;
    const grace = Number(cfg.tracking_post_window_grace_min);
    const moving = Number(cfg.tracking_moving_interval_s);
    const stationary = Number(cfg.tracking_stationary_interval_s);
    const stale = Number(cfg.tracking_stale_after_s);
    const offline = Number(cfg.tracking_offline_after_s);
    const shards = Number(cfg.tracking_shard_count);
    const nums = [grace, moving, stationary, stale, offline, shards];
    if (nums.some((n) => !Number.isFinite(n) || n < 0) || moving < 1 || stationary < 1 || shards < 1) {
      toast.add({
        title: "Invalid numeric value",
        description: "Intervals and shard count must be positive numbers.",
        type: "error",
      });
      return;
    }
    setSaving(true);
    try {
      const res = await updateTrackingConfig({
        tracking_enabled: cfg.tracking_enabled === "1",
        tracking_window_start_ist: cfg.tracking_window_start_ist,
        tracking_window_end_ist: cfg.tracking_window_end_ist,
        tracking_post_window_grace_min: grace,
        tracking_moving_interval_s: moving,
        tracking_stationary_interval_s: stationary,
        tracking_stale_after_s: stale,
        tracking_offline_after_s: offline,
        tracking_shard_count: shards,
        map_tile_style_url: cfg.map_tile_style_url,
      });
      setCfg(res.config);
      toast.add({ title: "Tracking policy saved", description: "Updated live schedule & shard settings." });
    } catch (err) {
      toast.add({
        title: "Save failed",
        description: err instanceof Error ? err.message : "Could not update tracking policy.",
        type: "error",
      });
    } finally {
      setSaving(false);
    }
  }

  return (
    <Card className="mb-4">
      <CardHeader className="border-b">
        <div className="flex items-center justify-between">
          <div>
            <CardTitle className="text-lg">Live Rider Tracking Policy</CardTitle>
            <CardDescription>Morning IST window, adaptive GPS cadence, and shard routing</CardDescription>
          </div>
          <div className="flex items-center gap-2">
            <Label htmlFor="tracking-enabled">Enabled</Label>
            <Switch
              id="tracking-enabled"
              checked={cfg.tracking_enabled === "1"}
              onCheckedChange={(v) => setCfg({ ...cfg, tracking_enabled: v ? "1" : "0" })}
            />
          </div>
        </div>
      </CardHeader>
      <CardContent className="grid gap-4 pt-4 sm:grid-cols-3">
        <Field
          label="Window start (IST)"
          value={cfg.tracking_window_start_ist}
          onChange={(v) => setCfg({ ...cfg, tracking_window_start_ist: v })}
        />
        <Field
          label="Window end (IST)"
          value={cfg.tracking_window_end_ist}
          onChange={(v) => setCfg({ ...cfg, tracking_window_end_ist: v })}
        />
        <Field
          label="Post-window grace (min)"
          value={cfg.tracking_post_window_grace_min}
          onChange={(v) => setCfg({ ...cfg, tracking_post_window_grace_min: v })}
        />
        <Field
          label="Moving interval (s)"
          value={cfg.tracking_moving_interval_s}
          onChange={(v) => setCfg({ ...cfg, tracking_moving_interval_s: v })}
        />
        <Field
          label="Stationary interval (s)"
          value={cfg.tracking_stationary_interval_s}
          onChange={(v) => setCfg({ ...cfg, tracking_stationary_interval_s: v })}
        />
        <Field
          label="DO shards (count)"
          value={cfg.tracking_shard_count}
          onChange={(v) => setCfg({ ...cfg, tracking_shard_count: v })}
        />
        <div className="sm:col-span-2">
          <Field
            label="MapLibre Style URL"
            value={cfg.map_tile_style_url}
            onChange={(v) => setCfg({ ...cfg, map_tile_style_url: v })}
          />
        </div>
        <div className="flex items-end justify-end">
          <Button onClick={() => void save()} disabled={saving}>
            {saving ? "Saving…" : "Save tracking policy"}
          </Button>
        </div>
      </CardContent>
    </Card>
  );
}

function Field({ label, value, onChange }: { label: string; value: string; onChange: (v: string) => void }) {
  return (
    <div className="flex flex-col gap-1.5">
      <Label className="text-xs">{label}</Label>
      <Input value={value} onChange={(e) => onChange(e.target.value)} className="h-9 tabular-nums" />
    </div>
  );
}
