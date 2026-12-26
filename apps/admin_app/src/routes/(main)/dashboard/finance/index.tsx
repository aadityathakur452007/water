import * as React from "react";

import { createFileRoute } from "@tanstack/react-router";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui/button";
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { CashDeclarationRow, ReconResponse } from "@/lib/admin-types";
import { num, rupees } from "@/lib/money";
import { adminPostServer } from "@/server/admin-api";

import { Dunning } from "./-components/dunning";
import { MoneyCards } from "./-components/money-cards";

function CloseCell({ leak, cash }: { leak: number; cash: number }) {
  if (cash === 0) return <span className="text-muted-foreground">—</span>;
  if (leak > 0) return <span className="font-medium text-amber-600">{`${leak} jars with vendor`}</span>;
  return <span className="font-medium text-emerald-600">balanced</span>;
}

/** FR-30/31/33 — money command center: cards, day-close board, dues follow-up. */
export const Route = createFileRoute("/(main)/dashboard/finance/")({
  component: FinancePage,
});

function istTodayIso(): string {
  const ist = new Date(Date.now() + 330 * 60 * 1000);
  return ist.toISOString().slice(0, 10);
}

function FinancePage() {
  const { data: reco } = useAdminQuery<ReconResponse>("/v1/admin/reconciliation");
  const { data: declarations } = useAdminQuery<{ data: CashDeclarationRow[] }>("/v1/admin/cash-declarations");
  const { data: damage } = useAdminQuery<{ total_damage_paise: number; orders_count: number }>("/v1/admin/damage-charges");
  const { data: ridersRes } = useAdminQuery<{
    data: Array<{
      id: string;
      name: string | null;
      phone: string | null;
      vendor_name: string | null;
      duty_status: string;
      active_stops: number;
      monthly_pay_paise: number | null;
      per_stop_fee_paise: number;
    }>;
  }>("/v1/admin/riders");
  const { data: subsRes } = useAdminQuery<{
    data: Array<{
      id: string;
      customer_name: string | null;
      vendor_name: string | null;
      status: string;
      qty: number;
      schedule_type: string;
    }>;
  }>("/v1/admin/subscriptions?status=all");
  const rows = reco?.routes ?? [];
  const declRows = declarations?.data ?? [];
  const riderRows = ridersRes?.data ?? [];
  const subRows = subsRes?.data ?? [];
  const totalDamagePaise = damage?.total_damage_paise ?? 0;
  const damageOrdersCount = damage?.orders_count ?? 0;
  const duesCollections = reco?.dues_collections ?? [];
  const duesCollectedToday = reco?.dues_cash_collected_today ?? 0;
  const platformMarginToday = reco?.platform_margin_today_paise ?? 0;
  const vendorBuyToday = reco?.vendor_buy_today_paise ?? 0;
  const marginOwedToday = reco?.margin_owed_today_paise ?? 0;
  const invalidate = useInvalidateAdmin();
  const [day, setDay] = React.useState(istTodayIso);
  const [busy, setBusy] = React.useState(false);
  const [reviewingId, setReviewingId] = React.useState<string | null>(null);
  const [confirmClose, setConfirmClose] = React.useState(false);
  const [closed, setClosed] = React.useState<Record<string, number | string | boolean> | null>(null);

  async function reviewDeclaration(id: string, action: "confirm" | "dispute") {
    setReviewingId(id);
    try {
      await adminPostServer({
        data: { path: `/v1/admin/cash-declarations/${id}/review`, body: { action } },
      });
      toast.add({ title: action === "confirm" ? "Declaration confirmed" : "Declaration disputed" });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Review failed", description: errorMessage(err), type: "error" });
    } finally {
      setReviewingId(null);
    }
  }

  async function closeDay() {
    setBusy(true);
    try {
      const res = (await adminPostServer({
        data: { path: "/v1/admin/reconciliation/close", body: { date: day } },
      })) as unknown as Record<string, number | string | boolean>;
      setClosed(res);
      toast.add({ title: "Day closed", description: `${String(res.date)} snapshot in audit` });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Close failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="@container/main flex flex-col gap-4 md:gap-6">
      <MoneyCards />

      <Card>
        <CardHeader>
          <CardTitle>Admin margin & vendor split today</CardTitle>
          <CardDescription className="tabular-nums">
            {`Admin margin: ${rupees(platformMarginToday)} · Vendor buy share: ${rupees(vendorBuyToday)} · COD margin owed by vendors: ${rupees(marginOwedToday)} (vendor-entered customers are exempt)`}
          </CardDescription>
        </CardHeader>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Damage charges (damage-only model)</CardTitle>
          <CardDescription className="tabular-nums">
            {`Total posted: ${rupees(totalDamagePaise)} across ${num(damageOrdersCount)} order${damageOrdersCount === 1 ? "" : "s"} (₹650/jar on damaged/contaminated/lost jars)`}
          </CardDescription>
        </CardHeader>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Close the day</CardTitle>
          <CardDescription>Snapshot books + collected cash/UPI + custody into the audit trail</CardDescription>
          <CardAction>
            <div className="flex items-center gap-2">
              <Input
                aria-label="Close date"
                className="h-8 w-36"
                value={day}
                onChange={(e) => setDay(e.target.value)}
                placeholder="YYYY-MM-DD"
              />
              <Button
                size="sm"
                disabled={busy || !/^\d{4}-\d{2}-\d{2}$/.test(day)}
                onClick={() => setConfirmClose(true)}
              >
                {busy ? "Closing…" : "Close day"}
              </Button>
            </div>
          </CardAction>
        </CardHeader>
        {closed ? (
          <CardContent>
            <p className="text-sm tabular-nums">{`Collected cash ${rupees(Number(closed.collected_cash ?? 0))} · UPI ${rupees(Number(closed.collected_upi ?? 0))} · custody ${rupees(Number(closed.custody_in_hand ?? 0))} · dues ${rupees(Number(closed.dues_receivable ?? 0))}`}</p>
            {closed.cash_mismatch === true || closed.upi_mismatch === true ? (
              <p className="mt-1 text-amber-600 text-xs">
                Declared vs posted money differs — see the route table cross-check before trusting this close.
              </p>
            ) : null}
          </CardContent>
        ) : null}
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Day-close reconciliation</CardTitle>
          <CardDescription>
            Cash + UPI vs pending and jars out-vs-back per route — close every evening, never a month-end surprise
            (FR-31)
          </CardDescription>
        </CardHeader>
        <CardContent className="px-0 pb-2">
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Route</TableHead>
                <TableHead className="py-3">Stops</TableHead>
                <TableHead className="py-3">Delivered</TableHead>
                <TableHead className="py-3">Cash</TableHead>
                <TableHead className="py-3">UPI</TableHead>
                <TableHead className="py-3">Jars out / empties (exp)</TableHead>
                <TableHead className="py-3">Close</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {rows.length ? (
                rows.map((r) => {
                  const leak = r.jars_out - r.empties_expected;
                  return (
                    <TableRow key={r.route_id} className="border-border/60">
                      <TableCell className="px-3 py-3 font-medium text-sm">
                        {r.route_id}
                        <span className="block font-normal text-muted-foreground text-xs">
                          {r.vendor_name || r.vendor_id}
                        </span>
                      </TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{num(r.stops)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{num(r.delivered)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(r.cash)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(r.upi)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{`${num(r.jars_out)} / ${num(r.empties_expected)}`}</TableCell>
                      <TableCell className="px-3 py-3 text-sm">
                        <CloseCell leak={leak} cash={r.cash} />
                      </TableCell>
                    </TableRow>
                  );
                })
              ) : (
                <TableRow>
                  <TableCell colSpan={7} className="h-20 text-center text-muted-foreground">
                    No reconciliation rows for today.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Cash dues collections today</CardTitle>
          <CardDescription>
            {`Rider & vendor cash dues cleared against customer ledgers · Total ${rupees(duesCollectedToday)}`}
          </CardDescription>
        </CardHeader>
        <CardContent className="px-0 pb-2">
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Customer</TableHead>
                <TableHead className="py-3">Vendor</TableHead>
                <TableHead className="py-3">Collected by</TableHead>
                <TableHead className="py-3">Cash collected</TableHead>
                <TableHead className="py-3">Remaining dues</TableHead>
                <TableHead className="py-3">Verification</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {duesCollections.length ? (
                duesCollections.map((d) => (
                  <TableRow key={d.id} className="border-border/60">
                    <TableCell className="px-3 py-3 font-medium text-sm">{d.customer_name || d.customer_id}</TableCell>
                    <TableCell className="px-3 py-3 text-sm text-muted-foreground">
                      {d.vendor_name || d.vendor_id}
                    </TableCell>
                    <TableCell className="px-3 py-3 text-sm">
                      {`${d.collector_name || d.actor_id} (${d.actor_role})`}
                    </TableCell>
                    <TableCell className="px-3 py-3 text-sm font-semibold text-emerald-700 tabular-nums">
                      {rupees(d.amount_paise)}
                    </TableCell>
                    <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(d.dues_after_paise)}</TableCell>
                    <TableCell className="px-3 py-3 text-sm">
                      {d.verified_with_code ? (
                        <span className="font-medium text-emerald-600">4-digit code</span>
                      ) : (
                        <span className="text-muted-foreground">Walk-up / desk</span>
                      )}
                    </TableCell>
                  </TableRow>
                ))
              ) : (
                <TableRow>
                  <TableCell colSpan={6} className="h-16 text-center text-muted-foreground">
                    No cash dues collected today.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Cash custody declarations</CardTitle>
          <CardDescription>
            Day-close &amp; shift cash variance watch (F8). Tally-only — physical handover still clears cash-in-hand on
            Dispatch Custody.
          </CardDescription>
        </CardHeader>
        <CardContent className="px-0 pb-2">
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Partner</TableHead>
                <TableHead className="py-3">Vendor</TableHead>
                <TableHead className="py-3">System</TableHead>
                <TableHead className="py-3">Declared</TableHead>
                <TableHead className="py-3">Variance</TableHead>
                <TableHead className="py-3">Status</TableHead>
                <TableHead className="py-3 text-right">Action</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {declRows.length ? (
                declRows.map((d) => {
                  const v = d.variance_paise;
                  const varText =
                    v === 0 ? "Exact" : v < 0 ? `Short ${rupees(Math.abs(v))}` : `Excess ${rupees(v)}`;
                  return (
                    <TableRow key={d.id} className="border-border/60">
                      <TableCell className="px-3 py-3 font-medium text-sm">
                        {d.actor_name || d.actor_id}
                        <span className="block font-normal text-muted-foreground text-xs">{d.actor_role}</span>
                      </TableCell>
                      <TableCell className="px-3 py-3 text-sm text-muted-foreground">
                        {d.vendor_name || d.vendor_id}
                      </TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(d.system_total_paise)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(d.declared_paise)}</TableCell>
                      <TableCell
                        className={`px-3 py-3 text-sm font-medium tabular-nums ${
                          v < 0 ? "text-rose-600" : v === 0 ? "text-emerald-600" : "text-sky-600"
                        }`}
                      >
                        {varText}
                        {d.note ? (
                          <span className="block font-normal text-muted-foreground text-xs">{d.note}</span>
                        ) : null}
                      </TableCell>
                      <TableCell className="px-3 py-3 text-sm capitalize">{d.status}</TableCell>
                      <TableCell className="px-3 py-3 text-right">
                        {d.status === "submitted" ? (
                          <div className="flex justify-end gap-2">
                            <Button
                              size="sm"
                              variant="outline"
                              disabled={reviewingId === d.id}
                              onClick={() => void reviewDeclaration(d.id, "confirm")}
                            >
                              Confirm
                            </Button>
                            <Button
                              size="sm"
                              variant="destructive"
                              disabled={reviewingId === d.id}
                              onClick={() => void reviewDeclaration(d.id, "dispute")}
                            >
                              Dispute
                            </Button>
                          </div>
                        ) : (
                          <span className="text-muted-foreground text-xs">{d.confirmer_name || "Reviewed"}</span>
                        )}
                      </TableCell>
                    </TableRow>
                  );
                })
              ) : (
                <TableRow>
                  <TableCell colSpan={7} className="h-16 text-center text-muted-foreground">
                    No cash declarations submitted yet.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Riders ({riderRows.length})</CardTitle>
          <CardDescription>Fleet duty status, active stop load, and configured pay basis</CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Rider</TableHead>
                <TableHead>Vendor</TableHead>
                <TableHead>Duty</TableHead>
                <TableHead>Active stops</TableHead>
                <TableHead>Pay basis</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {riderRows.length > 0 ? (
                riderRows.map((r) => (
                  <TableRow key={r.id}>
                    <TableCell>{r.name || r.phone || r.id}</TableCell>
                    <TableCell>{r.vendor_name || "—"}</TableCell>
                    <TableCell>{r.duty_status === "on_duty" ? "On duty" : "Off duty"}</TableCell>
                    <TableCell className="tabular-nums">{num(r.active_stops)}</TableCell>
                    <TableCell className="tabular-nums">
                      {r.monthly_pay_paise
                        ? `${rupees(r.monthly_pay_paise)}/mo`
                        : r.per_stop_fee_paise > 0
                          ? `${rupees(r.per_stop_fee_paise)}/stop`
                          : "—"}
                    </TableCell>
                  </TableRow>
                ))
              ) : (
                <TableRow>
                  <TableCell colSpan={5} className="h-14 text-center text-muted-foreground">
                    No riders registered yet.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Subscriptions ({subRows.length})</CardTitle>
          <CardDescription>All recurring Daily & Alternate customer delivery plans</CardDescription>
        </CardHeader>
        <CardContent>
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Customer</TableHead>
                <TableHead>Vendor</TableHead>
                <TableHead>Schedule</TableHead>
                <TableHead>Jars</TableHead>
                <TableHead>Status</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {subRows.length > 0 ? (
                subRows.map((s) => (
                  <TableRow key={s.id}>
                    <TableCell>{s.customer_name || s.id}</TableCell>
                    <TableCell>{s.vendor_name || "Unassigned"}</TableCell>
                    <TableCell className="capitalize">{s.schedule_type || "daily"}</TableCell>
                    <TableCell className="tabular-nums">{num(s.qty)}</TableCell>
                    <TableCell className="capitalize">{s.status}</TableCell>
                  </TableRow>
                ))
              ) : (
                <TableRow>
                  <TableCell colSpan={5} className="h-14 text-center text-muted-foreground">
                    No subscriptions found.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Dunning />
      <ConfirmDialog
        open={confirmClose}
        title={`Close books for ${day}?`}
        description="This writes a permanent daily reconciliation snapshot (cash, UPI, custody, and dues) to the audit trail."
        confirmLabel="Close day"
        destructive
        busy={busy}
        onOpenChange={setConfirmClose}
        onConfirm={() => {
          setConfirmClose(false);
          void closeDay();
        }}
      />
    </div>
  );
}
