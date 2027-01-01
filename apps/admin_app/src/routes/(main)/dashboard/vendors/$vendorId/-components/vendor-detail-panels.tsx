import * as React from "react";

import { Link } from "@tanstack/react-router";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Skeleton } from "@/components/ui/skeleton";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import type { VendorDetail } from "@/lib/admin-types";
import { dateTime, num, phoneMasked, rupees } from "@/lib/money";

const VendorCharts = React.lazy(() => import("./vendor-charts").then((m) => ({ default: m.VendorCharts })));

type VendorDetailPanelsProps = {
  vendorId: string;
  payouts: VendorDetail["payouts"];
  strikes: VendorDetail["strikes"];
  customers?: VendorDetail["customers"];
  customerSummary?: VendorDetail["customer_summary"];
  dailySeries?: VendorDetail["daily_series"];
  period: string;
  busy: boolean;
  onPeriodChange: (v: string) => void;
  onMutate: (path: string, body: Record<string, unknown>, label: string) => void;
};

export function VendorDetailPanels({
  vendorId,
  payouts,
  strikes,
  customers = [],
  customerSummary,
  dailySeries,
  period,
  busy,
  onPeriodChange,
  onMutate,
}: VendorDetailPanelsProps) {
  const [customerFilter, setCustomerFilter] = React.useState<"all" | "vendor" | "app">("all");
  const [confirmMutate, setConfirmMutate] = React.useState<{
    title: string;
    description: string;
    confirmLabel: string;
    path: string;
    body: Record<string, unknown>;
    label: string;
  } | null>(null);
  const filteredCustomers = React.useMemo(() => {
    if (customerFilter === "vendor") return customers.filter((c) => c.created_via === "vendor" || c.is_vendor_created);
    if (customerFilter === "app") return customers.filter((c) => c.created_via !== "vendor" && !c.is_vendor_created);
    return customers;
  }, [customers, customerFilter]);

  const summary = customerSummary ?? {
    total: customers.length,
    vendor_entered: customers.filter((c) => c.created_via === "vendor" || c.is_vendor_created).length,
    vendor_offline: customers.filter(
      (c) => (c.created_via === "vendor" || c.is_vendor_created) && Number(c.is_offline_customer ?? 0) !== 0,
    ).length,
    vendor_claimed: customers.filter(
      (c) => (c.created_via === "vendor" || c.is_vendor_created) && Number(c.is_offline_customer ?? 0) === 0,
    ).length,
    app_assigned: customers.filter((c) => c.created_via !== "vendor" && !c.is_vendor_created).length,
  };

  return (
    <div className="flex flex-col gap-4">
      <React.Suspense fallback={<Skeleton className="h-64 w-full rounded-xl" />}>
        <VendorCharts dailySeries={dailySeries} customerSummary={customerSummary} />
      </React.Suspense>

      <Card>
        <CardHeader>
          <CardTitle>Customers ({num(summary.total)})</CardTitle>
          <CardDescription>
            {`${num(summary.vendor_entered)} vendor-entered (${num(summary.vendor_offline)} offline · ${num(summary.vendor_claimed)} claimed app) · ${num(summary.app_assigned)} app-assigned`}
          </CardDescription>
          <CardAction>
            <div className="flex flex-wrap items-center gap-1.5">
              {(
                [
                  ["all", `All (${summary.total})`],
                  ["vendor", `Vendor-entered (${summary.vendor_entered})`],
                  ["app", `App signup (${summary.app_assigned})`],
                ] as const
              ).map(([key, label]) => (
                <Button
                  key={key}
                  size="sm"
                  variant={customerFilter === key ? "default" : "outline"}
                  className="h-7 px-2.5 text-xs"
                  onClick={() => setCustomerFilter(key)}
                >
                  {label}
                </Button>
              ))}
            </div>
          </CardAction>
        </CardHeader>
        <CardContent className="px-0 pb-2">
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Customer</TableHead>
                <TableHead className="py-3">Origin</TableHead>
                <TableHead className="py-3">Rates</TableHead>
                <TableHead className="py-3">Jars held</TableHead>
                <TableHead className="py-3">Dues</TableHead>
                <TableHead className="py-3">Added</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {filteredCustomers.length ? (
                filteredCustomers.map((c) => {
                  const isVendor = c.created_via === "vendor" || c.is_vendor_created;
                  const isOffline = Number(c.is_offline_customer ?? 0) !== 0;
                  return (
                    <TableRow key={c.id} className="border-border/60">
                      <TableCell className="py-3 text-sm">
                        <Link
                          to="/dashboard/users/$userId"
                          params={{ userId: c.id }}
                          className="font-medium text-foreground hover:underline"
                        >
                          {c.name ?? phoneMasked(c.phone)}
                        </Link>
                        <div className="text-muted-foreground text-xs">{phoneMasked(c.phone)}</div>
                      </TableCell>
                      <TableCell className="py-3 text-sm">
                        {isVendor ? (
                          <Badge
                            variant="outline"
                            className={
                              isOffline
                                ? "border-amber-500/30 bg-amber-500/10 font-normal text-amber-700 text-xs dark:text-amber-300"
                                : "border-sky-500/30 bg-sky-500/10 font-normal text-sky-700 text-xs dark:text-sky-300"
                            }
                          >
                            {isOffline ? "Vendor · Offline" : "Vendor · App"}
                          </Badge>
                        ) : (
                          <Badge variant="outline" className="font-normal text-muted-foreground text-xs">
                            App signup
                          </Badge>
                        )}
                      </TableCell>
                      <TableCell className="py-3 text-sm tabular-nums">
                        {c.effective_sell_paise != null ? (
                          <span>
                            ₹{Math.round(c.effective_sell_paise / 100)} / jar
                            {typeof c.effective_margin_paise === "number" && c.effective_margin_paise > 0
                              ? ` (Margin ₹${Math.round(c.effective_margin_paise / 100)})`
                              : ""}
                          </span>
                        ) : c.custom_container_paise != null ? (
                          `₹${Math.round(c.custom_container_paise / 100)} / jar`
                        ) : (
                          "Default"
                        )}
                      </TableCell>
                      <TableCell className="py-3 text-sm tabular-nums">{num(c.held)}</TableCell>
                      <TableCell className="py-3 text-sm tabular-nums">{rupees(c.dues)}</TableCell>
                      <TableCell className="py-3 text-muted-foreground text-xs">{dateTime(c.created_at)}</TableCell>
                    </TableRow>
                  );
                })
              ) : (
                <TableRow>
                  <TableCell colSpan={6} className="h-20 text-center text-muted-foreground">
                    No matching customers for this vendor.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <div className="grid gap-4 lg:grid-cols-2">
        <Card>
          <CardHeader>
            <CardTitle>Payouts</CardTitle>
            <CardDescription>Weekly settlements (net of deductions)</CardDescription>
            <CardAction>
              <div className="flex items-center gap-2">
                <Input
                  aria-label="Payout period YYYY-MM"
                  className="h-8 w-28"
                  value={period}
                  onChange={(e) => onPeriodChange(e.target.value)}
                  placeholder="YYYY-MM"
                />
                <Button
                  variant="outline"
                  size="sm"
                  disabled={busy || !/^\d{4}-\d{2}$/.test(period)}
                  onClick={() =>
                    setConfirmMutate({
                      title: `Generate payout for ${period}?`,
                      description: `Compute weekly payout settlement for period ${period} based on completed stops and deductions.`,
                      confirmLabel: "Generate payout",
                      path: "/v1/admin/payouts/generate",
                      body: { vendor_id: vendorId, period },
                      label: "Payout generated",
                    })
                  }
                >
                  Generate
                </Button>
              </div>
            </CardAction>
          </CardHeader>
          <CardContent className="px-0 pb-2">
            <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
              <TableHeader className="[&_tr]:border-t">
                <TableRow>
                  <TableHead className="py-3">Period</TableHead>
                  <TableHead className="py-3">Stops</TableHead>
                  <TableHead className="py-3">Gross</TableHead>
                  <TableHead className="py-3">Net</TableHead>
                  <TableHead className="py-3">Status</TableHead>
                  <TableHead className="py-3">Action</TableHead>
                </TableRow>
              </TableHeader>
              <TableBody>
                {payouts.length ? (
                  payouts.map((o) => (
                    <TableRow key={o.id} className="border-border/60">
                      <TableCell className="px-3 py-3 font-medium text-sm">{o.period}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{num(o.stops_done)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(o.gross_fee)}</TableCell>
                      <TableCell className="px-3 py-3 font-medium text-sm tabular-nums">{rupees(o.net)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm">
                        <Badge variant="outline">{o.status}</Badge>
                      </TableCell>
                      <TableCell className="px-3 py-3 text-sm">
                        {o.status === "pending" ? (
                          <Button
                            variant="outline"
                            size="sm"
                            className="h-7"
                            disabled={busy}
                            onClick={() =>
                              setConfirmMutate({
                                title: `Approve payout for ${o.period}?`,
                                description: `Approve net payout of ${rupees(o.net)} across ${num(o.stops_done)} stops. This action is audited.`,
                                confirmLabel: "Approve payout",
                                path: `/v1/admin/payouts/${o.id}/approve`,
                                body: {},
                                label: "Payout approved",
                              })
                            }
                          >
                            Approve
                          </Button>
                        ) : null}
                      </TableCell>
                    </TableRow>
                  ))
                ) : (
                  <TableRow>
                    <TableCell colSpan={6} className="h-20 text-center text-muted-foreground">
                      No payouts yet.
                    </TableCell>
                  </TableRow>
                )}
              </TableBody>
            </Table>
          </CardContent>
        </Card>

        <Card>
          <CardHeader>
            <CardTitle>Strikes</CardTitle>
            <CardDescription>Service-severity record for this vendor</CardDescription>
          </CardHeader>
          <CardContent className="flex flex-col gap-2 pb-2">
            {strikes.length ? (
              strikes.map((s) => (
                <div key={s.id} className="flex items-center gap-3 rounded-lg border px-3 py-2 text-sm">
                  <Badge variant="outline">{`sev ${s.severity}`}</Badge>
                  <span className="font-medium">{s.kind}</span>
                  <span className="min-w-0 flex-1 truncate text-muted-foreground">{s.note}</span>
                  <span className="text-muted-foreground text-xs">{dateTime(s.created_at)}</span>
                </div>
              ))
            ) : (
              <p className="text-muted-foreground text-sm">Clean record — no strikes.</p>
            )}
          </CardContent>
        </Card>
      </div>
      <ConfirmDialog
        open={confirmMutate !== null}
        title={confirmMutate?.title ?? "Confirm action"}
        description={confirmMutate?.description ?? ""}
        confirmLabel={confirmMutate?.confirmLabel ?? "Confirm"}
        busy={busy}
        onOpenChange={(open) => {
          if (!open) setConfirmMutate(null);
        }}
        onConfirm={() => {
          if (!confirmMutate) return;
          const m = confirmMutate;
          setConfirmMutate(null);
          onMutate(m.path, m.body, m.label);
        }}
      />
    </div>
  );
}
