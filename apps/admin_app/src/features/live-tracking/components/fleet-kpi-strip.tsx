import { Activity, AlertTriangle, Clock, RefreshCw, Users, WifiOff } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent } from "@/components/ui/card";

import type { LiveCounts, StreamHealth } from "../model/types";

type FleetKpiStripProps = {
  counts: LiveCounts;
  totalRiders: number;
  streamHealth: StreamHealth;
  lastSyncedAt: string | null;
  onRefresh: () => void;
};

const HEALTH_BADGES: Record<
  StreamHealth,
  { label: string; variant: "default" | "secondary" | "outline" | "destructive" }
> = {
  live: { label: "Live stream", variant: "default" },
  polling: { label: "Polling fallback (20s)", variant: "secondary" },
  connecting: { label: "Connecting…", variant: "outline" },
  error: { label: "Stream error", variant: "destructive" },
};

export function FleetKpiStrip({ counts, totalRiders, streamHealth, lastSyncedAt, onRefresh }: FleetKpiStripProps) {
  const healthBadge = HEALTH_BADGES[streamHealth];

  return (
    <div className="flex flex-col gap-3">
      <div className="flex flex-wrap items-center justify-between gap-2">
        <div>
          <h1 className="font-semibold text-2xl tracking-tight">Live Fleet</h1>
          <p className="text-muted-foreground text-sm">Morning shift tracking across all vendors and operating zones</p>
        </div>
        <div className="flex items-center gap-2">
          <Badge variant={healthBadge.variant}>{healthBadge.label}</Badge>
          {lastSyncedAt ? (
            <span className="hidden text-muted-foreground text-xs tabular-nums sm:inline">
              Synced {new Date(lastSyncedAt).toLocaleTimeString()}
            </span>
          ) : null}
          <Button size="sm" variant="outline" onClick={onRefresh}>
            <RefreshCw className="mr-1.5 size-3.5" />
            Refresh
          </Button>
        </div>
      </div>

      <div className="grid grid-cols-2 gap-3 sm:grid-cols-5">
        <KpiCard icon={Activity} label="Live (<45s)" value={counts.live} tone="text-emerald-600" />
        <KpiCard icon={AlertTriangle} label="Stale (45s–3m)" value={counts.stale} tone="text-amber-600" />
        <KpiCard icon={WifiOff} label="Offline (>3m)" value={counts.offline} tone="text-muted-foreground" />
        <KpiCard icon={Clock} label="On duty · No GPS" value={counts.idle} tone="text-sky-600" />
        <KpiCard icon={Users} label="Total fleet" value={totalRiders} tone="text-foreground" />
      </div>
    </div>
  );
}

function KpiCard({
  icon: Icon,
  label,
  value,
  tone,
}: {
  icon: typeof Activity;
  label: string;
  value: number;
  tone: string;
}) {
  return (
    <Card className="shadow-xs">
      <CardContent className="flex items-center justify-between p-4">
        <div>
          <p className="text-muted-foreground text-xs">{label}</p>
          <p className={`mt-1 font-semibold text-2xl tabular-nums ${tone}`}>{value}</p>
        </div>
        <Icon className={`size-4 ${tone}`} />
      </CardContent>
    </Card>
  );
}
