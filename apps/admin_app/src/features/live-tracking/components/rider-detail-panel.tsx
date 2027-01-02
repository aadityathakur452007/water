import { Link } from "@tanstack/react-router";

import { ArrowUpRight, ExternalLink, Gauge, MapPin, Navigation, Phone, ShieldAlert, Truck } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";

import { FRESHNESS_META, riderActivityLabel, TRACKING_REASON_LABELS } from "../config/constants";
import type { LiveRider } from "../model/types";

export function RiderDetailPanel({ rider }: { rider: LiveRider | null }) {
  if (!rider) {
    return (
      <Card className="h-full">
        <CardHeader>
          <CardTitle className="text-base">Rider inspector</CardTitle>
          <CardDescription>Select any rider marker or row to inspect telemetry and active stops.</CardDescription>
        </CardHeader>
      </Card>
    );
  }

  const meta = FRESHNESS_META[rider.freshness] ?? FRESHNESS_META.offline;
  const speedKmh = rider.speed_mps != null ? Math.round(rider.speed_mps * 3.6) : null;

  return (
    <Card className="h-full">
      <CardHeader className="border-b pb-3">
        <div className="flex items-start justify-between gap-2">
          <div>
            <CardTitle className="text-base">{rider.rider_name ?? "Rider"}</CardTitle>
            <CardDescription className="tabular-nums">{rider.rider_phone ?? rider.rider_id}</CardDescription>
          </div>
          <Badge variant={meta.badgeVariant}>{riderActivityLabel(rider)}</Badge>
        </div>
        {rider.tracking_reason ? (
          <CardDescription className="pt-2">
            {TRACKING_REASON_LABELS[rider.tracking_reason] ?? rider.tracking_reason}
          </CardDescription>
        ) : null}
      </CardHeader>
      <CardContent className="flex flex-col gap-3 pt-4 text-sm">
        <div className="flex items-start justify-between gap-2">
          <span className="flex items-center gap-1.5 text-muted-foreground">
            <Truck className="size-3.5" />
            Vendor
          </span>
          <Link
            to="/dashboard/vendors/$vendorId"
            params={{ vendorId: rider.vendor_id }}
            className="inline-flex items-center gap-1 text-right font-medium text-primary hover:underline"
          >
            {rider.vendor_name ?? rider.vendor_id}
            <ArrowUpRight className="size-3" />
          </Link>
        </div>
        <DetailRow
          icon={MapPin}
          label="Coordinates"
          value={
            rider.has_location && rider.lat != null && rider.lng != null
              ? `${rider.lat.toFixed(5)}, ${rider.lng.toFixed(5)}`
              : rider.tracking_reason
                ? (TRACKING_REASON_LABELS[rider.tracking_reason] ?? rider.tracking_reason)
                : "No GPS fix yet"
          }
          mono
        />
        <DetailRow
          icon={Navigation}
          label="Accuracy & age"
          value={`${rider.accuracy_m != null ? `±${Math.round(rider.accuracy_m)}m` : "—"} · ${
            rider.age_seconds != null ? `${rider.age_seconds}s ago` : "—"
          }`}
        />
        <DetailRow
          icon={Gauge}
          label="Speed & battery"
          value={`${speedKmh != null ? `${speedKmh} km/h` : "—"} · ${
            rider.battery_pct != null ? `${rider.battery_pct}%` : "—"
          }`}
        />
        <div className="rounded-lg border bg-muted/30 p-3">
          <div className="text-muted-foreground text-xs">Today&apos;s delivery progress</div>
          <div className="mt-1 font-medium tabular-nums">
            {rider.completed_stops} delivered · {rider.pending_stops} pending
          </div>
          {rider.active_order_id ? (
            <Link
              to="/dashboard/orders/$orderId"
              params={{ orderId: rider.active_order_id }}
              className="mt-1 inline-flex items-center gap-1 font-mono text-primary text-xs hover:underline"
            >
              Active order: #{rider.active_order_id.slice(0, 8)}
              <ArrowUpRight className="size-3" />
            </Link>
          ) : null}
        </div>
        {rider.is_mock ? (
          <div className="flex items-center gap-2 rounded-lg border border-destructive/40 bg-destructive/10 p-2.5 text-destructive text-xs">
            <ShieldAlert className="size-4 shrink-0" />
            Mock GPS provider flagged by device.
          </div>
        ) : null}
        <div className="flex flex-wrap gap-2">
          {rider.has_location && rider.lat != null && rider.lng != null ? (
            <a
              href={`https://www.google.com/maps/search/?api=1&query=${rider.lat},${rider.lng}`}
              target="_blank"
              rel="noreferrer"
              className="inline-flex h-9 flex-1 items-center justify-center gap-1.5 rounded-md border bg-background px-3 font-medium text-sm hover:bg-muted"
            >
              <ExternalLink className="size-3.5" />
              Google Maps
            </a>
          ) : null}
          {rider.rider_phone ? (
            <a
              href={`tel:${rider.rider_phone}`}
              className="inline-flex h-9 flex-1 items-center justify-center gap-1.5 rounded-md border bg-background px-3 font-medium text-sm hover:bg-muted"
            >
              <Phone className="size-3.5" />
              Call rider
            </a>
          ) : null}
        </div>
      </CardContent>
    </Card>
  );
}

function DetailRow({
  icon: Icon,
  label,
  value,
  mono,
}: {
  icon: typeof Truck;
  label: string;
  value: string;
  mono?: boolean;
}) {
  return (
    <div className="flex items-start justify-between gap-2">
      <span className="flex items-center gap-1.5 text-muted-foreground">
        <Icon className="size-3.5" />
        {label}
      </span>
      <span className={`text-right font-medium tabular-nums ${mono ? "font-mono text-xs" : ""}`}>{value}</span>
    </div>
  );
}
