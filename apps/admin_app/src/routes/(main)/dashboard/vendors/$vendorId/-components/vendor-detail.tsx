import * as React from "react";

import { useNavigate, useParams } from "@tanstack/react-router";

import { Ban, CirclePause, CirclePlay, Undo2 } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
import { Card, CardAction, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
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
import { Separator } from "@/components/ui/separator";
import { Skeleton } from "@/components/ui/skeleton";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { VendorDetail as ApiVendorDetail, Page, ZoneRow } from "@/lib/admin-types";
import { dateTime, num, phoneMasked, rupees } from "@/lib/money";
import { adminPatchServer, adminPostServer } from "@/server/admin-api";

import { VendorDetailPanels } from "./vendor-detail-panels";

function dialogDescription(
  dialog: "block" | "hold" | "capacity" | "pricing" | null,
  blocked: boolean,
  hold: number,
): string {
  if (dialog === "pricing")
    return "Set per-jar Vendor Buy and Customer Sell price (₹20–₹100). Reprices Shodasha pending COD orders.";
  if (dialog === "capacity") return "Per-vendor zone load caps + per-stop fee (paise). Audited.";
  if (dialog === "block")
    return blocked ? "Restores vendor access. Audited." : "Blocking revokes the vendor's sessions. Reason required.";
  return hold ? "Vendor resumes accepting dispatches." : "Hold stops new dispatch assignments until released.";
}

function dialogTitle(
  dialog: "block" | "hold" | "capacity" | "pricing" | null,
  blocked: boolean,
  hold: number,
): string {
  if (dialog === "pricing") return "Edit container pricing";
  if (dialog === "capacity") return "Edit capacity";
  if (dialog === "block") return blocked ? "Unblock vendor" : "Block vendor";
  return hold ? "Release review hold" : "Set review hold";
}

function blockLabel(busy: boolean, blocked: boolean): string {
  if (busy) return "Working…";
  return blocked ? "Unblock" : "Block";
}

export function VendorDetail() {
  const { vendorId } = useParams({ strict: false }) as { vendorId: string };
  const navigate = useNavigate();
  const invalidate = useInvalidateAdmin();
  const { data, isError, error } = useAdminQuery<ApiVendorDetail>(`/v1/admin/vendors/${vendorId}/detail`);
  const { data: zones } = useAdminQuery<Page<ZoneRow>>("/v1/admin/zones");

  const [dialog, setDialog] = React.useState<"block" | "hold" | "capacity" | "pricing" | null>(null);
  const [text, setText] = React.useState("");
  const [busy, setBusy] = React.useState(false);
  const [maxStops, setMaxStops] = React.useState("");
  const [maxJars, setMaxJars] = React.useState("");
  const [feePaise, setFeePaise] = React.useState("");
  const [buyRs, setBuyRs] = React.useState("");
  const [sellRs, setSellRs] = React.useState("");
  const [vcMarginRs, setVcMarginRs] = React.useState("");
  const [attachZone, setAttachZone] = React.useState("");
  const [period, setPeriod] = React.useState(() => new Date(Date.now() + 330 * 60 * 1000).toISOString().slice(0, 7));

  if (isError) {
    return (
      <Card className="border-destructive/20 bg-destructive/5">
        <CardContent className="flex flex-col items-center justify-center gap-4 py-16 text-center">
          <p className="max-w-md font-medium text-destructive text-sm">{errorMessage(error)}</p>
          <div className="flex flex-wrap items-center justify-center gap-3">
            <Button variant="outline" size="sm" onClick={() => invalidate(`/v1/admin/vendors/${vendorId}/detail`)}>
              Retry
            </Button>
          </div>
        </CardContent>
      </Card>
    );
  }
  if (!data) {
    // Phase 6 S6.4: skeleton while loading — never a blank page.
    return (
      <Card>
        <CardContent className="flex flex-col gap-3 py-6">
          {[0, 1, 2].map((i) => (
            <Skeleton key={i} className="h-10 w-full" />
          ))}
        </CardContent>
      </Card>
    );
  }

  const v = data.vendor;
  const blocked = v.suspended === 1;
  const hold = data.profile?.review_hold ?? 0;

  async function act(kind: "block" | "hold") {
    setBusy(true);
    try {
      if (kind === "block") {
        await adminPostServer({
          data: {
            path: `/v1/admin/users/${vendorId}/${blocked ? "unsuspend" : "suspend"}`,
            body: blocked ? {} : { reason: text.trim() || "Vendor blocked from vendor detail", level: "suspend" },
          },
        });
        toast.add({ title: blocked ? "Unblocked" : "Blocked", description: v.name ?? vendorId });
      } else {
        await adminPostServer({
          data: {
            path: `/v1/admin/vendors/${vendorId}/${hold ? "release" : "review-hold"}`,
            body: hold ? {} : { reason: text.trim() || "Review hold from vendor detail" },
          },
        });
        toast.add({ title: hold ? "Hold released" : "Review hold set", description: v.name ?? vendorId });
      }
      setDialog(null);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function savePricing() {
    const buyPaise = Math.round(Number(buyRs) * 100);
    const sellPaise = Math.round(Number(sellRs) * 100);
    const vcTrimmed = vcMarginRs.trim();
    const vcMarginPaise = vcTrimmed === "" ? 0 : Math.round(Number(vcTrimmed) * 100);
    if (
      Number.isNaN(buyPaise) ||
      Number.isNaN(sellPaise) ||
      Number.isNaN(vcMarginPaise) ||
      buyPaise < 2000 ||
      sellPaise > 10000 ||
      buyPaise > sellPaise ||
      vcMarginPaise < 0 ||
      vcMarginPaise > sellPaise
    ) {
      toast.add({
        title: "Invalid pricing",
        description: "Prices must be ₹20–₹100, Sell ≥ Buy, and vendor-customer margin within 0..Sell.",
        type: "error",
      });
      return;
    }
    setBusy(true);
    try {
      const res = (await adminPatchServer({
        data: {
          path: `/v1/admin/vendors/${vendorId}/pricing`,
          body: {
            vendor_buy_paise: buyPaise,
            customer_sell_paise: sellPaise,
            vendor_customer_margin_paise: vcMarginPaise,
          },
        },
      })) as { repriced_orders?: number };
      const repriced = Number(res?.repriced_orders ?? 0);
      toast.add({
        title: "Pricing updated",
        description: repriced > 0 ? `Updated rates & repriced ${repriced} pending COD order(s).` : (v.name ?? vendorId),
      });
      setDialog(null);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function saveCapacity() {
    const body: Record<string, number> = {};
    if (maxStops.trim()) body.max_stops = Number(maxStops);
    if (maxJars.trim()) body.max_jars = Number(maxJars);
    if (feePaise.trim()) body.per_stop_fee = Number(feePaise);
    if (!Object.keys(body).length) return;
    setBusy(true);
    try {
      await adminPatchServer({ data: { path: `/v1/admin/vendors/${vendorId}/capacity`, body } });
      toast.add({ title: "Capacity updated", description: v.name ?? vendorId });
      setDialog(null);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function mutate(path: string, body: unknown, okTitle: string) {
    setBusy(true);
    try {
      await adminPostServer({ data: { path, body } });
      toast.add({ title: okTitle, description: v.name ?? vendorId });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  const p = data.profile;

  return (
    <div className="flex flex-col gap-4">
      <Card>
        <CardHeader>
          <CardTitle className="flex flex-wrap items-center gap-3 text-xl">
            {v.name ?? vendorId}
            <Badge variant="outline">{blocked ? "Blocked" : "Active"}</Badge>
            {hold ? (
              <Badge variant="outline" className="border-amber-500/20 bg-amber-500/10 text-amber-600">
                review hold
              </Badge>
            ) : null}
          </CardTitle>
          <CardDescription>
            {`${phoneMasked(v.phone)} · KYC ${v.kyc_status} · joined ${dateTime(v.created_at)}`}
          </CardDescription>
          <CardAction className="flex gap-2">
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                setDialog("hold");
                setText("");
              }}
            >
              {hold ? <CirclePlay /> : <CirclePause />}
              {hold ? "Release hold" : "Review hold"}
            </Button>
            <Button
              variant={blocked ? "outline" : "destructive"}
              size="sm"
              onClick={() => {
                setDialog("block");
                setText("");
              }}
            >
              {blocked ? <Undo2 /> : <Ban />}
              {blockLabel(busy, blocked)}
            </Button>
          </CardAction>
        </CardHeader>
        <CardContent>
          <div className="mb-4 flex flex-wrap gap-2">
            <Button
              variant="outline"
              size="sm"
              onClick={() => navigate({ to: "/dashboard/vendors/$vendorId/preview", params: { vendorId } })}
            >
              View as vendor
            </Button>
            <Button
              variant="outline"
              size="sm"
              onClick={() => navigate({ to: "/dashboard/vendors/$vendorId/access", params: { vendorId } })}
            >
              Access codes
            </Button>
          </div>
          <div className="grid gap-4 sm:grid-cols-4">
            <div>
              <p className="text-muted-foreground text-xs">Stops done</p>
              <p className="font-medium text-xl tabular-nums">{num(data.stops_done)}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Jars delivered</p>
              <p className="font-medium text-xl tabular-nums">{num(data.jars_delivered)}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">On duty / Cash in hand</p>
              <p className="font-medium text-sm tabular-nums">{`${num(p?.on_duty ?? 0)} / ${rupees(p?.in_hand ?? 0)}`}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Per-stop fee &amp; jar pricing</p>
              <p className="font-medium text-sm tabular-nums">
                {p ? `${rupees(p.per_stop_fee)} / stop` : "—"}
              </p>
              <p className="text-muted-foreground text-xs tabular-nums">
                {p && p.vendor_buy_paise != null && p.customer_sell_paise != null
                  ? `Buy ${rupees(p.vendor_buy_paise)} · Sell ${rupees(p.customer_sell_paise)} · App margin ${rupees(p.margin_paise ?? Math.max(0, p.customer_sell_paise - p.vendor_buy_paise))} · Own cust. margin ${rupees(p.vendor_customer_margin_paise ?? 0)}`
                  : "Rate loading from DB…"}
              </p>
              <Button
                variant="outline"
                size="sm"
                className="mt-1"
                disabled={p?.vendor_buy_paise == null || p?.customer_sell_paise == null}
                onClick={() => {
                  if (p?.vendor_buy_paise == null || p?.customer_sell_paise == null) return;
                  setBuyRs(String(Math.round(p.vendor_buy_paise / 100)));
                  setSellRs(String(Math.round(p.customer_sell_paise / 100)));
                  setVcMarginRs(String(Math.round((p.vendor_customer_margin_paise ?? 0) / 100)));
                  setDialog("pricing");
                }}
              >
                Edit pricing
              </Button>
            </div>
          </div>
          <Separator className="my-4" />
          <div className="grid gap-4 sm:grid-cols-3">
            <div>
              <p className="text-muted-foreground text-xs">Capacity (stops / jars per shift)</p>
              <p className="font-medium text-sm tabular-nums">{`${num(p?.max_stops_per_shift ?? 0)} / ${num(p?.max_jars_per_shift ?? 0)}`}</p>
              <Button
                variant="outline"
                size="sm"
                className="mt-1"
                onClick={() => {
                  setMaxStops(String(p?.max_stops_per_shift ?? ""));
                  setMaxJars(String(p?.max_jars_per_shift ?? ""));
                  setFeePaise(String(p?.per_stop_fee ?? ""));
                  setDialog("capacity");
                }}
              >
                Edit capacity
              </Button>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Zones</p>
              {data.zones.length ? (
                <div className="flex flex-col gap-1">
                  {data.zones.map((z) => (
                    <div key={z.id} className="flex items-center gap-2 text-sm">
                      <span className="font-medium">{z.name}</span>
                      <Button
                        variant="ghost"
                        size="sm"
                        className="h-6 px-2 text-xs"
                        disabled={busy}
                        onClick={() =>
                          void mutate(
                            `/v1/admin/zones/${z.id}/vendors/${vendorId}/detach`,
                            { reason: "detach from vendor detail" },
                            "Zone detached",
                          )
                        }
                      >
                        Detach
                      </Button>
                    </div>
                  ))}
                </div>
              ) : (
                <p className="font-medium text-sm">—</p>
              )}
              <div className="mt-2 flex items-center gap-2">
                <select
                  aria-label="Attach zone"
                  className="h-8 rounded-md border bg-background px-2 text-xs"
                  value={attachZone}
                  onChange={(e) => setAttachZone(e.target.value)}
                >
                  <option value="">Attach zone…</option>
                  {(zones?.data ?? [])
                    .filter((z) => !data.zones.some((mine) => mine.id === z.id))
                    .map((z) => (
                      <option key={z.id} value={z.id}>
                        {z.name}
                      </option>
                    ))}
                </select>
                <Button
                  variant="outline"
                  size="sm"
                  className="h-8"
                  disabled={busy || !attachZone}
                  onClick={() =>
                    void mutate(
                      `/v1/admin/zones/${attachZone}/vendors/attach`,
                      { vendor_id: vendorId, priority: 0 },
                      "Zone attached",
                    )
                  }
                >
                  Attach
                </Button>
              </div>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">KYC note</p>
              <p className="font-medium text-sm">{p?.kyc_note || "—"}</p>
            </div>
          </div>
        </CardContent>
      </Card>

      <VendorDetailPanels
        vendorId={vendorId}
        payouts={data.payouts}
        strikes={data.strikes}
        customers={data.customers}
        customerSummary={data.customer_summary}
        dailySeries={data.daily_series}
        period={period}
        busy={busy}
        onPeriodChange={setPeriod}
        onMutate={(path, body, label) => void mutate(path, body, label)}
      />

      <Dialog open={dialog != null} onOpenChange={(open) => !open && setDialog(null)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{dialogTitle(dialog, blocked, hold)}</DialogTitle>
            <DialogDescription>{dialogDescription(dialog, blocked, hold)}</DialogDescription>
          </DialogHeader>
          {dialog === "pricing" ? (
            <div className="flex flex-col gap-3">
              <div className="grid grid-cols-2 gap-3">
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="vd-buy">Buy from Vendor (₹/jar)</Label>
                  <Input
                    id="vd-buy"
                    type="number"
                    min={20}
                    max={100}
                    value={buyRs}
                    onChange={(e) => setBuyRs(e.target.value)}
                  />
                </div>
                <div className="flex flex-col gap-1.5">
                  <Label htmlFor="vd-sell">Sell to User (₹/jar)</Label>
                  <Input
                    id="vd-sell"
                    type="number"
                    min={20}
                    max={100}
                    value={sellRs}
                    onChange={(e) => setSellRs(e.target.value)}
                  />
                </div>
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="vd-vcmargin">Vendor-added customer Admin margin (₹/jar, 0 = none)</Label>
                <Input
                  id="vd-vcmargin"
                  type="number"
                  min={0}
                  max={100}
                  value={vcMarginRs}
                  onChange={(e) => setVcMarginRs(e.target.value)}
                />
              </div>
              <p className="text-muted-foreground text-xs tabular-nums">
                {(() => {
                  const b = Math.round(Number(buyRs) * 100);
                  const s = Math.round(Number(sellRs) * 100);
                  const m = Math.round(Number(vcMarginRs || "0") * 100);
                  if (Number.isNaN(b) || Number.isNaN(s) || b > s) {
                    return "Sell price must be ≥ Buy price (₹20–₹100).";
                  }
                  return `App user margin: ₹${Math.round((s - b) / 100)} / jar · Vendor-added cust. margin: ₹${Math.round(Math.max(0, m) / 100)} / jar`;
                })()}
              </p>
            </div>
          ) : dialog === "capacity" ? (
            <div className="flex flex-col gap-3">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="vd-stops">Max stops / shift</Label>
                <Input
                  id="vd-stops"
                  inputMode="numeric"
                  value={maxStops}
                  onChange={(e) => setMaxStops(e.target.value)}
                  placeholder="25"
                />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="vd-jars">Max jars / shift</Label>
                <Input
                  id="vd-jars"
                  inputMode="numeric"
                  value={maxJars}
                  onChange={(e) => setMaxJars(e.target.value)}
                  placeholder="60"
                />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="vd-fee">Per-stop fee (paise)</Label>
                <Input
                  id="vd-fee"
                  inputMode="numeric"
                  value={feePaise}
                  onChange={(e) => setFeePaise(e.target.value)}
                  placeholder="0 = salary model"
                />
              </div>
            </div>
          ) : !(dialog === "block" && blocked) && !(dialog === "hold" && hold) ? (
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="vd-note">Note {dialog === "block" ? "(reason, min 3 chars)" : "(optional)"}</Label>
              <Input id="vd-note" value={text} onChange={(e) => setText(e.target.value)} placeholder="Reason" />
            </div>
          ) : null}
          <DialogFooter>
            <Button variant="outline" onClick={() => setDialog(null)}>
              Cancel
            </Button>
            <Button
              variant={dialog === "block" && !blocked ? "destructive" : "default"}
              disabled={busy || (dialog === "block" && !blocked && text.trim().length < 3)}
              onClick={() =>
                void (dialog === "pricing"
                  ? savePricing()
                  : dialog === "capacity"
                    ? saveCapacity()
                    : act(dialog === "block" ? "block" : "hold"))
              }
            >
              {busy ? "Working…" : "Confirm"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
