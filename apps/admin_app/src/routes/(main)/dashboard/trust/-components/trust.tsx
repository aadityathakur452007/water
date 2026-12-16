import * as React from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Tabs, TabsContent, TabsList, TabsTrigger } from "@/components/ui/tabs";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { ComplaintRow, Page, QualityRow, StrikeRow } from "@/lib/admin-types";
import { dateTime } from "@/lib/money";
import { adminPostServer } from "@/server/admin-api";

/** FR-29 wire shape of GET /v1/admin/returns (10-working-day pickup SLA). */
type ReturnRow = {
  id: string;
  user_id: string;
  qty: number;
  address_id: string | null;
  status: string;
  sla_due: string | null;
  created_at: string;
};

export function Trust() {
  const {
    data: quality,
    isLoading: qLoading,
    isError: qErr,
    error: qError,
    refetch: refetchQ,
  } = useAdminQuery<Page<QualityRow>>("/v1/admin/quality");
  const { data: strikes } = useAdminQuery<Page<StrikeRow>>("/v1/admin/strikes");
  const { data: complaints } = useAdminQuery<Page<ComplaintRow>>("/v1/admin/complaints");
  const { data: returns } = useAdminQuery<Page<ReturnRow>>("/v1/admin/returns");
  const invalidate = useInvalidateAdmin();

  const [busyId, setBusyId] = React.useState<string | null>(null);
  const [resolveTarget, setResolveTarget] = React.useState<ComplaintRow | null>(null);
  const [resolveAction, setResolveAction] = React.useState<"note" | "refund" | "redelivery">("note");
  const [resolveNote, setResolveNote] = React.useState("");
  const [confirmAct, setConfirmAct] = React.useState<{
    title: string;
    description: string;
    confirmLabel: string;
    destructive?: boolean;
    rowId: string;
    path: string;
    toastLabel: string;
  } | null>(null);

  // Badge counts come from the server (dedicated count queries), never from
  // filtering page 1 — page filters would under-report past the first page.
  const openQuality = quality?.counts?.open ?? 0;
  const openStrikes = strikes?.counts?.open ?? 0;
  const openComplaints = Object.entries(complaints?.counts ?? {})
    .filter(([status]) => status !== "resolved")
    .reduce((a, [, n]) => a + (n as number), 0);
  const openReturns = Object.entries(returns?.counts ?? {})
    .filter(([status]) => status !== "refunded")
    .reduce((a, [, n]) => a + (n as number), 0);

  async function act(rowId: string, path: string, description: string, body: Record<string, unknown> = {}) {
    if (busyId) return;
    setBusyId(rowId);
    try {
      await adminPostServer({ data: { path, body } });
      toast.add({ title: "Done", description });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusyId(null);
    }
  }

  async function submitResolve() {
    if (!resolveTarget || busyId) return;
    const id = resolveTarget.id;
    setBusyId(id);
    try {
      await adminPostServer({
        data: {
          path: `/v1/admin/complaints/${id}/resolve`,
          body: { action: resolveAction, note: resolveNote.trim() || undefined },
        },
      });
      toast.add({ title: "Done", description: `Complaint resolved (${resolveAction})` });
      setResolveTarget(null);
      setResolveNote("");
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusyId(null);
    }
  }

  return (
    <Card>
      <CardHeader className="border-b">
        <CardTitle className="text-xl leading-none">Trust</CardTitle>
        <CardDescription>
          Quality incidents, strikes and complaints — every resolve is audited server-side.
        </CardDescription>
      </CardHeader>
      <CardContent className="px-0">
        {qErr ? (
          <div className="flex items-center justify-between px-4 py-3 text-destructive text-sm">
            <span>{errorMessage(qError)}</span>
            <Button size="sm" variant="outline" onClick={() => void refetchQ()}>
              Retry
            </Button>
          </div>
        ) : null}
        <Tabs defaultValue="quality">
          <div className="flex items-center justify-between px-4">
            <TabsList>
              <TabsTrigger value="quality">{`Quality (${openQuality})`}</TabsTrigger>
              <TabsTrigger value="strikes">{`Strikes (${openStrikes})`}</TabsTrigger>
              <TabsTrigger value="complaints">{`Complaints (${openComplaints})`}</TabsTrigger>
              <TabsTrigger value="returns">{`Returns (${openReturns})`}</TabsTrigger>
            </TabsList>
          </div>
          <TabsContent value="quality">
            <TrustTable
              loading={qLoading}
              busyId={busyId}
              rows={(quality?.data ?? []).map((q) => ({
                id: q.id,
                line1: `${q.order_id} — ${q.reason_code}`,
                line2: q.description,
                badge: q.status,
                at: dateTime(q.created_at),
                actions:
                  q.status === "open"
                    ? [
                        {
                          label: "Confirm",
                          fn: () =>
                            setConfirmAct({
                              title: "Confirm quality incident?",
                              description: `Confirm ${q.order_id} (${q.reason_code}). This updates the incident and impacts vendor quality records.`,
                              confirmLabel: "Confirm incident",
                              destructive: true,
                              rowId: q.id,
                              path: `/v1/admin/quality/${q.id}/confirm`,
                              toastLabel: "Incident confirmed",
                            }),
                        },
                        {
                          label: "Reject",
                          fn: () =>
                            setConfirmAct({
                              title: "Reject quality incident?",
                              description: `Dismiss incident on ${q.order_id} (${q.reason_code}) as rejected.`,
                              confirmLabel: "Reject incident",
                              rowId: q.id,
                              path: `/v1/admin/quality/${q.id}/reject`,
                              toastLabel: "Incident rejected",
                            }),
                        },
                      ]
                    : [],
              }))}
            />
          </TabsContent>
          <TabsContent value="strikes">
            <TrustTable
              busyId={busyId}
              rows={(strikes?.data ?? []).map((s) => ({
                id: s.id,
                line1: `${s.subject_id} — ${s.kind} (severity ${s.severity})`,
                line2: s.note,
                badge: s.cleared_at ? "cleared" : "open",
                at: dateTime(s.created_at),
                actions: s.cleared_at
                  ? []
                  : [
                      {
                        label: "Clear strike",
                        fn: () => act(s.id, `/v1/admin/strikes/${s.id}/clear`, "Strike cleared"),
                      },
                    ],
              }))}
            />
          </TabsContent>
          <TabsContent value="complaints">
            <TrustTable
              busyId={busyId}
              rows={(complaints?.data ?? []).map((c) => ({
                id: c.id,
                line1: `${c.order_id} — ${c.reason_code}`,
                line2: c.text,
                badge: c.status,
                at: dateTime(c.created_at),
                actions:
                  c.status !== "resolved"
                    ? [
                        {
                          label: "Resolve",
                          fn: () => {
                            setResolveAction("note");
                            setResolveNote("");
                            setResolveTarget(c);
                          },
                        },
                      ]
                    : [],
              }))}
            />
          </TabsContent>
          <TabsContent value="returns">
            <TrustTable
              busyId={busyId}
              rows={(returns?.data ?? []).map((r) => ({
                id: r.id,
                line1: `${r.user_id} — ${r.qty} jar${r.qty === 1 ? "" : "s"} return (FR-29, 10-day SLA)`,
                line2: r.sla_due ? `Pickup due by ${dateTime(r.sla_due)}` : "No SLA date set",
                badge: r.status,
                at: dateTime(r.created_at),
                actions:
                  r.status === "picked"
                    ? [
                        {
                          label: "Mark refunded",
                          fn: () =>
                            setConfirmAct({
                              title: "Mark return refunded?",
                              description: `Record deposit refund for user ${r.user_id} (${r.qty} jar${r.qty === 1 ? "" : "s"}).`,
                              confirmLabel: "Mark refunded",
                              destructive: true,
                              rowId: r.id,
                              path: `/v1/admin/returns/${r.id}/refund`,
                              toastLabel: "Return marked refunded",
                            }),
                        },
                      ]
                    : [],
              }))}
            />
          </TabsContent>
        </Tabs>
      </CardContent>

      <Dialog open={resolveTarget !== null} onOpenChange={(open) => !open && !busyId && setResolveTarget(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{`Resolve ${resolveTarget?.reason_code ?? "complaint"}`}</DialogTitle>
            <DialogDescription>Select resolution action and add an optional audit note.</DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3">
            <div className="flex flex-col gap-1.5">
              <Label>Resolution action</Label>
              <Select
                value={resolveAction}
                onValueChange={(v) => setResolveAction((v ?? "note") as "note" | "refund" | "redelivery")}
              >
                <SelectTrigger className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="note">Note only (close complaint)</SelectItem>
                  <SelectItem value="refund">Issue refund</SelectItem>
                  <SelectItem value="redelivery">Schedule redelivery</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="trust-resolve-note">Audit note (optional)</Label>
              <Input
                id="trust-resolve-note"
                value={resolveNote}
                onChange={(e) => setResolveNote(e.target.value)}
                placeholder="Resolution details"
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" disabled={busyId !== null} onClick={() => setResolveTarget(null)}>
              Cancel
            </Button>
            <Button disabled={busyId !== null} onClick={() => void submitResolve()}>
              {busyId ? "Saving..." : "Confirm resolve"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <ConfirmDialog
        open={confirmAct !== null}
        title={confirmAct?.title ?? "Confirm action"}
        description={confirmAct?.description ?? ""}
        confirmLabel={confirmAct?.confirmLabel ?? "Confirm"}
        destructive={confirmAct?.destructive}
        busy={confirmAct !== null && busyId === confirmAct.rowId}
        onOpenChange={(open) => {
          if (!open) setConfirmAct(null);
        }}
        onConfirm={() => {
          if (!confirmAct) return;
          const next = confirmAct;
          setConfirmAct(null);
          void act(next.rowId, next.path, next.toastLabel);
        }}
      />
    </Card>
  );
}

type TrustEntry = {
  id: string;
  line1: string;
  line2: string;
  badge: string;
  at: string;
  actions: Array<{ label: string; fn: () => Promise<void> | void }>;
};

function TrustTable({
  rows,
  busyId,
  loading = false,
}: {
  rows: TrustEntry[];
  busyId: string | null;
  loading?: boolean;
}) {
  if (loading) {
    return <p className="py-8 text-center text-muted-foreground text-sm">Loading queue...</p>;
  }
  return (
    <div className="flex flex-col gap-2 px-4 py-3">
      {rows.length ? (
        rows.map((r) => (
          <div key={r.id} className="flex flex-wrap items-center justify-between gap-3 rounded-lg border px-3 py-2.5">
            <div className="min-w-0 flex-1">
              <div className="flex items-center gap-2 font-medium text-sm">
                <Badge variant="outline">{r.badge}</Badge>
                {r.line1}
              </div>
              <p className="mt-0.5 truncate text-muted-foreground text-sm">{r.line2}</p>
              <p className="text-muted-foreground text-xs">{r.at}</p>
            </div>
            <div className="flex gap-2">
              {r.actions.map((a) => (
                <Button
                  key={a.label}
                  size="sm"
                  variant="outline"
                  disabled={busyId === r.id}
                  onClick={() => void a.fn()}
                >
                  {busyId === r.id ? "Working..." : a.label}
                </Button>
              ))}
            </div>
          </div>
        ))
      ) : (
        <p className="py-8 text-center text-muted-foreground text-sm">Nothing in this queue.</p>
      )}
    </div>
  );
}
