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
import type { ComplaintRow, Page, QualityRow, StrikeRow, UserRow, VendorLeaveRow } from "@/lib/admin-types";
import { dateTime } from "@/lib/money";
import { adminPostServer } from "@/server/admin-api";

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
  const { data: leavesData } = useAdminQuery<{ data: VendorLeaveRow[] }>("/v1/admin/vendor-leaves");
  const { data: vendorsData } = useAdminQuery<{ data: UserRow[] }>("/v1/admin/vendors");
  const invalidate = useInvalidateAdmin();

  const [busyId, setBusyId] = React.useState<string | null>(null);
  const [resolveTarget, setResolveTarget] = React.useState<ComplaintRow | null>(null);
  const [resolveAction, setResolveAction] = React.useState<"note" | "refund" | "redelivery">("note");
  const [resolveNote, setResolveNote] = React.useState("");
  const [leaveTarget, setLeaveTarget] = React.useState<{ row: VendorLeaveRow; action: "approved" | "rejected" } | null>(
    null,
  );
  const [leaveCoverId, setLeaveCoverId] = React.useState("auto");
  const [leaveNote, setLeaveNote] = React.useState("");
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
  const leaves = leavesData?.data ?? [];
  const pendingLeaves = leaves.filter((l) => l.status === "pending").length;

  async function submitLeaveReview() {
    if (!leaveTarget || busyId) return;
    const { row, action } = leaveTarget;
    setBusyId(row.id);
    try {
      await adminPostServer({
        data: {
          path: `/v1/admin/vendor-leaves/${row.id}/review`,
          body: {
            action,
            cover_vendor_id: action === "approved" && leaveCoverId !== "auto" ? leaveCoverId : null,
            note: leaveNote.trim(),
          },
        },
      });
      toast.add({
        title: action === "approved" ? "Leave approved" : "Leave rejected",
        description: `${row.vendor_name ?? row.vendor_id} (${row.start_date} – ${row.end_date})`,
      });
      setLeaveTarget(null);
      setLeaveCoverId("auto");
      setLeaveNote("");
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusyId(null);
    }
  }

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
              <TabsTrigger value="leaves">{`Leaves (${pendingLeaves})`}</TabsTrigger>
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
          <TabsContent value="leaves">
            <TrustTable
              busyId={busyId}
              rows={leaves.map((lv) => ({
                id: lv.id,
                line1: `${lv.vendor_name ?? lv.vendor_id} · ${lv.start_date} to ${lv.end_date}`,
                line2: [
                  lv.reason || "Planned leave",
                  lv.cover_vendor_id ? `Cover: ${lv.cover_name ?? lv.cover_vendor_id}` : "Cover: Zone auto-cover",
                ].join(" · "),
                badge: lv.status,
                at: dateTime(lv.created_at),
                actions:
                  lv.status === "pending"
                    ? [
                        {
                          label: "Approve",
                          fn: () => {
                            setLeaveCoverId(lv.cover_vendor_id || "auto");
                            setLeaveNote("");
                            setLeaveTarget({ row: lv, action: "approved" });
                          },
                        },
                        {
                          label: "Reject",
                          fn: () => {
                            setLeaveCoverId("auto");
                            setLeaveNote("");
                            setLeaveTarget({ row: lv, action: "rejected" });
                          },
                        },
                      ]
                    : [],
              }))}
            />
          </TabsContent>
        </Tabs>
      </CardContent>

      <Dialog open={leaveTarget !== null} onOpenChange={(open) => !open && !busyId && setLeaveTarget(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>
              {leaveTarget?.action === "approved"
                ? `Approve leave for ${leaveTarget.row.vendor_name ?? leaveTarget.row.vendor_id}`
                : `Reject leave for ${leaveTarget?.row.vendor_name ?? leaveTarget?.row.vendor_id ?? ""}`}
            </DialogTitle>
            <DialogDescription>
              {leaveTarget?.action === "approved"
                ? `${leaveTarget.row.start_date} to ${leaveTarget.row.end_date}. Leave cover on "Auto" to seamlessly route deliveries to another active vendor in the same zone (or skip with resume date if none is free).`
                : "Rejecting leaves the vendor's normal schedule active."}
            </DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3">
            {leaveTarget?.action === "approved" ? (
              <div className="flex flex-col gap-1.5">
                <Label>Cover vendor</Label>
                <Select value={leaveCoverId} onValueChange={(v) => setLeaveCoverId(v ?? "auto")}>
                  <SelectTrigger className="w-full">
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="auto">Auto (another active vendor in the same zone)</SelectItem>
                    {(vendorsData?.data ?? [])
                      .filter((v) => v.id !== leaveTarget.row.vendor_id && v.suspended === 0 && !v.deleted_at)
                      .map((v) => (
                        <SelectItem key={v.id} value={v.id}>
                          {v.name ?? v.phone ?? v.id}
                        </SelectItem>
                      ))}
                  </SelectContent>
                </Select>
              </div>
            ) : null}
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="trust-leave-note">Note (optional)</Label>
              <Input
                id="trust-leave-note"
                value={leaveNote}
                onChange={(e) => setLeaveNote(e.target.value)}
                placeholder="Review reason or handover note"
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" disabled={busyId !== null} onClick={() => setLeaveTarget(null)}>
              Cancel
            </Button>
            <Button
              variant={leaveTarget?.action === "rejected" ? "destructive" : "default"}
              disabled={busyId !== null}
              onClick={() => void submitLeaveReview()}
            >
              {busyId ? "Saving..." : leaveTarget?.action === "approved" ? "Approve leave" : "Reject leave"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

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
