import { Badge } from "@/components/ui/badge";
import { Card, CardContent } from "@/components/ui/card";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";

import { FRESHNESS_META, riderActivityLabel, TRACKING_REASON_LABELS } from "../config/constants";
import type { LiveRider } from "../model/types";

type FleetTableProps = {
  riders: LiveRider[];
  selectedRiderId: string | null;
  onSelectRider: (riderId: string) => void;
};

function formatAge(age: number | null): string {
  if (age == null) return "—";
  if (age < 60) return `${age}s ago`;
  return `${Math.floor(age / 60)}m ago`;
}

export function FleetTable({ riders, selectedRiderId, onSelectRider }: FleetTableProps) {
  return (
    <Card>
      <CardContent className="px-0 pb-2">
        <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
          <TableHeader>
            <TableRow>
              <TableHead>Rider</TableHead>
              <TableHead>Vendor</TableHead>
              <TableHead>Status</TableHead>
              <TableHead>Active Order</TableHead>
              <TableHead>Stops</TableHead>
              <TableHead>Last Ping</TableHead>
              <TableHead>Accuracy</TableHead>
            </TableRow>
          </TableHeader>
          <TableBody>
            {riders.map((r) => {
              const meta = FRESHNESS_META[r.freshness] ?? FRESHNESS_META.offline;
              const selected = r.rider_id === selectedRiderId;
              return (
                <TableRow
                  key={r.rider_id}
                  tabIndex={0}
                  onClick={() => onSelectRider(r.rider_id)}
                  onKeyDown={(e) => {
                    if (e.key === "Enter" || e.key === " ") {
                      e.preventDefault();
                      onSelectRider(r.rider_id);
                    }
                  }}
                  className={`cursor-pointer focus-visible:outline-none focus-visible:ring-2 focus-visible:ring-ring ${selected ? "bg-muted/60" : ""}`}
                >
                  <TableCell className="font-medium">
                    <div>{r.rider_name ?? "Rider"}</div>
                    <div className="text-muted-foreground text-xs tabular-nums">{r.rider_phone ?? "—"}</div>
                  </TableCell>
                  <TableCell className="text-sm">{r.vendor_name ?? r.vendor_id}</TableCell>
                  <TableCell>
                    <div className="flex flex-col items-start gap-1">
                      <Badge variant={meta.badgeVariant}>{riderActivityLabel(r)}</Badge>
                      {r.tracking_reason ? (
                        <span className="text-muted-foreground text-xs">
                          {TRACKING_REASON_LABELS[r.tracking_reason] ?? r.tracking_reason}
                        </span>
                      ) : null}
                      {r.is_mock ? <Badge variant="outline">Mock GPS</Badge> : null}
                    </div>
                  </TableCell>
                  <TableCell className="font-mono text-xs">
                    {r.active_order_id ? `#${r.active_order_id.slice(0, 8)}` : "—"}
                  </TableCell>
                  <TableCell className="text-sm tabular-nums">
                    {r.completed_stops}/{r.completed_stops + r.pending_stops}
                  </TableCell>
                  <TableCell className="text-muted-foreground text-sm tabular-nums">
                    {formatAge(r.age_seconds)}
                  </TableCell>
                  <TableCell className="text-muted-foreground text-sm tabular-nums">
                    {r.accuracy_m != null ? `±${Math.round(r.accuracy_m)}m` : "—"}
                  </TableCell>
                </TableRow>
              );
            })}
            {riders.length === 0 ? (
              <TableRow>
                <TableCell colSpan={7} className="h-24 text-center text-muted-foreground">
                  No riders match the current filter.
                </TableCell>
              </TableRow>
            ) : null}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  );
}
