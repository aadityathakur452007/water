import * as React from "react";

import { List, Map as MapIcon, Search } from "lucide-react";

import { Button } from "@/components/ui/button";
import { InputGroup, InputGroupAddon, InputGroupInput } from "@/components/ui/input-group";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";

import { STATUS_FILTER_OPTIONS } from "../config/constants";
import type { FleetViewMode, LiveRider, LiveStatusFilter } from "../model/types";

type FleetFiltersProps = {
  riders: LiveRider[];
  search: string;
  onSearchChange: (v: string) => void;
  statusFilter: LiveStatusFilter;
  onStatusChange: (v: LiveStatusFilter) => void;
  vendorFilter: string;
  onVendorChange: (v: string) => void;
  zoneFilter: string;
  onZoneChange: (v: string) => void;
  viewMode: FleetViewMode;
  onViewModeChange: (v: FleetViewMode) => void;
};

export function FleetFilters({
  riders,
  search,
  onSearchChange,
  statusFilter,
  onStatusChange,
  vendorFilter,
  onVendorChange,
  zoneFilter,
  onZoneChange,
  viewMode,
  onViewModeChange,
}: FleetFiltersProps) {
  const vendors = React.useMemo(() => {
    const map = new Map<string, string>();
    for (const r of riders) {
      if (r.vendor_id) map.set(r.vendor_id, r.vendor_name ?? r.vendor_id);
    }
    return Array.from(map.entries()).sort((a, b) => a[1].localeCompare(b[1]));
  }, [riders]);

  const zones = React.useMemo(() => {
    const set = new Set<string>();
    for (const r of riders) {
      if (r.zone_id) set.add(r.zone_id);
    }
    return Array.from(set).sort();
  }, [riders]);

  return (
    <div className="flex flex-wrap items-center gap-2">
      <div className="w-full sm:w-72">
        <InputGroup>
          <InputGroupAddon>
            <Search className="size-4 text-muted-foreground" />
          </InputGroupAddon>
          <InputGroupInput
            placeholder="Search rider, order ID, or vendor…"
            value={search}
            onChange={(e) => onSearchChange(e.target.value)}
          />
        </InputGroup>
      </div>

      <Select value={statusFilter} onValueChange={(v) => onStatusChange((v ?? "all") as LiveStatusFilter)}>
        <SelectTrigger className="w-44">
          <SelectValue placeholder="Status" />
        </SelectTrigger>
        <SelectContent>
          {STATUS_FILTER_OPTIONS.map((opt) => (
            <SelectItem key={opt.value} value={opt.value}>
              {opt.label}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>

      <Select value={vendorFilter} onValueChange={(v) => onVendorChange(v ?? "all")}>
        <SelectTrigger className="w-44">
          <SelectValue placeholder="All vendors" />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value="all">All vendors</SelectItem>
          {vendors.map(([id, name]) => (
            <SelectItem key={id} value={id}>
              {name}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>

      <Select value={zoneFilter} onValueChange={(v) => onZoneChange(v ?? "all")}>
        <SelectTrigger className="w-40">
          <SelectValue placeholder="All zones" />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value="all">All zones</SelectItem>
          {zones.map((z) => (
            <SelectItem key={z} value={z}>
              {z}
            </SelectItem>
          ))}
        </SelectContent>
      </Select>

      <div className="ml-auto flex items-center gap-1 rounded-lg border bg-card p-0.5">
        <Button size="sm" variant={viewMode === "map" ? "default" : "ghost"} onClick={() => onViewModeChange("map")}>
          <MapIcon className="mr-1 size-3.5" />
          Map
        </Button>
        <Button
          size="sm"
          variant={viewMode === "table" ? "default" : "ghost"}
          onClick={() => onViewModeChange("table")}
        >
          <List className="mr-1 size-3.5" />
          List
        </Button>
      </div>
    </div>
  );
}
