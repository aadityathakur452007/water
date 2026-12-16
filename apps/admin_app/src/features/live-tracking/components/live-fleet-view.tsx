import * as React from "react";

import { AlertTriangle } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Skeleton } from "@/components/ui/skeleton";

import { useLiveFleet } from "../hooks/use-live-fleet";
import type { FleetViewMode, LiveStatusFilter } from "../model/types";
import { FleetFilters } from "./fleet-filters";
import { FleetKpiStrip } from "./fleet-kpi-strip";
import { FleetMap } from "./fleet-map";
import { FleetTable } from "./fleet-table";
import { RiderDetailPanel } from "./rider-detail-panel";

export function LiveFleetView() {
  const { riders, counts, mapConfig, loading, error, streamHealth, lastSyncedAt, refresh } = useLiveFleet();

  const [search, setSearch] = React.useState("");
  const [statusFilter, setStatusFilter] = React.useState<LiveStatusFilter>("all");
  const [vendorFilter, setVendorFilter] = React.useState("all");
  const [zoneFilter, setZoneFilter] = React.useState("all");
  const [viewMode, setViewMode] = React.useState<FleetViewMode>("map");
  const [mapError, setMapError] = React.useState<string | null>(null);
  const [selectedRiderId, setSelectedRiderId] = React.useState<string | null>(null);

  const filteredRiders = React.useMemo(() => {
    const q = search.trim().toLowerCase();
    return riders.filter((r) => {
      if (vendorFilter !== "all" && r.vendor_id !== vendorFilter) return false;
      if (zoneFilter !== "all" && r.zone_id !== zoneFilter) return false;
      if (statusFilter === "active" && r.freshness !== "live" && r.freshness !== "stale") return false;
      if (statusFilter !== "all" && statusFilter !== "active" && r.freshness !== statusFilter) return false;
      if (q) {
        const hay =
          `${r.rider_name ?? ""} ${r.rider_phone ?? ""} ${r.vendor_name ?? ""} ${r.active_order_id ?? ""}`.toLowerCase();
        if (!hay.includes(q)) return false;
      }
      return true;
    });
  }, [riders, search, vendorFilter, zoneFilter, statusFilter]);

  const selectedRider = React.useMemo(
    () => riders.find((r) => r.rider_id === selectedRiderId) ?? null,
    [riders, selectedRiderId],
  );

  const showTableFallback = viewMode === "table" || mapError !== null;

  return (
    <div className="flex flex-col gap-4">
      <FleetKpiStrip
        counts={counts}
        totalRiders={riders.length}
        streamHealth={streamHealth}
        lastSyncedAt={lastSyncedAt}
        onRefresh={() => void refresh()}
      />

      <FleetFilters
        riders={riders}
        search={search}
        onSearchChange={setSearch}
        statusFilter={statusFilter}
        onStatusChange={setStatusFilter}
        vendorFilter={vendorFilter}
        onVendorChange={setVendorFilter}
        zoneFilter={zoneFilter}
        onZoneChange={setZoneFilter}
        viewMode={viewMode}
        onViewModeChange={(mode) => {
          if (mode === "map") setMapError(null);
          setViewMode(mode);
        }}
      />

      {error ? (
        <div className="flex items-center justify-between rounded-lg border border-destructive/40 bg-destructive/10 p-3 text-destructive text-sm">
          <span>{error}</span>
          <Button size="sm" variant="outline" onClick={() => void refresh()}>
            Retry
          </Button>
        </div>
      ) : null}

      {mapError ? (
        <div className="flex items-center justify-between rounded-lg border border-amber-500/40 bg-amber-500/10 p-3 text-sm">
          <span className="flex items-center gap-2">
            <AlertTriangle className="size-4 text-amber-600" />
            {mapError} Showing live table fallback.
          </span>
          <Button size="sm" variant="outline" onClick={() => setMapError(null)}>
            Retry map
          </Button>
        </div>
      ) : null}

      {loading ? (
        <Skeleton className="h-[540px] w-full rounded-xl" />
      ) : (
        <div className="grid gap-4 lg:grid-cols-4">
          <div className="lg:col-span-3">
            {showTableFallback ? (
              <FleetTable
                riders={filteredRiders}
                selectedRiderId={selectedRiderId}
                onSelectRider={setSelectedRiderId}
              />
            ) : (
              <FleetMap
                styleUrl={mapConfig.tile_style_url}
                filteredRiders={filteredRiders}
                selectedRiderId={selectedRiderId}
                onSelectRider={setSelectedRiderId}
                onMapError={setMapError}
              />
            )}
          </div>
          <div className="lg:col-span-1">
            <RiderDetailPanel rider={selectedRider} />
          </div>
        </div>
      )}
    </div>
  );
}
