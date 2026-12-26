import * as React from "react";

import { useParams } from "@tanstack/react-router";

import { Ban, Truck, Undo2 } from "lucide-react";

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
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Separator } from "@/components/ui/separator";
import { Skeleton } from "@/components/ui/skeleton";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { UserDetail as ApiUserDetail, UserRow as ApiUserRow } from "@/lib/admin-types";
import { dateTime, phoneMasked, rupees } from "@/lib/money";
import { adminPatchServer, adminPostServer } from "@/server/admin-api";

import { AssignVendorDialog } from "../../-components/assign-vendor-dialog";
import { statusMeta, type UserStatus } from "../../-components/data";

function confirmLabel(busy: boolean, blocked: boolean): string {
  if (busy) return "Working…";
  return blocked ? "Confirm unblock" : "Confirm block";
}

function toStatus(u: ApiUserDetail["user"]): UserStatus {
  if (u.suspended) return u.suspended_reason ? "Suspended" : "Restricted";
  return u.kyc_status === "pending" ? "Pending KYC" : "Active";
}

function originBadgeInfo(u: ApiUserDetail["user"]): { label: string; className: string } {
  if (u.created_via !== "vendor") {
    return { label: "App signup", className: "text-muted-foreground" };
  }
  const byVendor = u.created_by_vendor_name ? ` (${u.created_by_vendor_name})` : "";
  const isOffline = Number(u.is_offline_customer ?? 0) !== 0;
  return isOffline
    ? {
        label: `Vendor-entered · Offline${byVendor}`,
        className: "border-amber-500/30 bg-amber-500/10 text-amber-700 dark:text-amber-300",
      }
    : {
        label: `Vendor-entered · App claimed${byVendor}`,
        className: "border-sky-500/30 bg-sky-500/10 text-sky-700 dark:text-sky-300",
      };
}

export function UserDetail() {
  const { userId } = useParams({ strict: false }) as { userId: string };
  const invalidate = useInvalidateAdmin();
  const { data, isError, error } = useAdminQuery<ApiUserDetail>(`/v1/admin/users/${userId}/detail`);
  const { data: vendorsData } = useAdminQuery<{ data: ApiUserRow[] }>("/v1/admin/vendors");

  const [blockOpen, setBlockOpen] = React.useState(false);
  const [reason, setReason] = React.useState("");
  const [level, setLevel] = React.useState<"restrict" | "suspend">("suspend");
  const [busy, setBusy] = React.useState(false);

  const [vendorOpen, setVendorOpen] = React.useState(false);
  const [selectedVendor, setSelectedVendor] = React.useState<string>("none");
  const [assignBusy, setAssignBusy] = React.useState(false);
  const [marginOpen, setMarginOpen] = React.useState(false);
  const [marginMode, setMarginMode] = React.useState<"inherit" | "custom">("inherit");
  const [marginRs, setMarginRs] = React.useState("0");
  const [marginBusy, setMarginBusy] = React.useState(false);
  const [limitsOpen, setLimitsOpen] = React.useState(false);
  const [officeFlag, setOfficeFlag] = React.useState(false);
  const [dailyLimitInput, setDailyLimitInput] = React.useState("10");
  const [limitsBusy, setLimitsBusy] = React.useState(false);

  if (isError) {
    return (
      <Card className="border-destructive/20 bg-destructive/5">
        <CardContent className="flex flex-col items-center justify-center gap-4 py-16 text-center">
          <p className="max-w-md font-medium text-destructive text-sm">{errorMessage(error)}</p>
          <div className="flex flex-wrap items-center justify-center gap-3">
            <Button variant="outline" size="sm" onClick={() => invalidate(`/v1/admin/users/${userId}/detail`)}>
              Dobara koshish karein (Retry)
            </Button>
            <Button
              variant="default"
              size="sm"
              onClick={() =>
                window.open(
                  "https://wa.me/917828442476?text=Namaste%20Admin%2C%20user%20detail%20load%20karne%20me%20problem%20aa%20rahi%20hai",
                  "_blank",
                )
              }
            >
              Admin WhatsApp: +91 7828442476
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

  const u = data.user;
  const status = toStatus(u);
  const blocked = u.suspended === 1;

  async function submit() {
    setBusy(true);
    try {
      const res = (await adminPostServer({
        data: {
          path: `/v1/admin/users/${userId}/${blocked ? "unsuspend" : "suspend"}`,
          body: blocked ? {} : { reason: reason.trim(), level },
        },
      })) as { revoked_sessions?: number };
      toast.add({
        title: blocked ? "Unblocked" : "Blocked",
        description: blocked
          ? `${u.name ?? u.id} is active again`
          : `${level === "suspend" ? "Suspended" : "Restricted"} · ${res.revoked_sessions ?? 0} sessions revoked`,
      });
      setBlockOpen(false);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Action failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function submitTempPassword() {
    try {
      const res = (await adminPostServer({
        data: { path: `/v1/admin/users/${userId}/temp-password`, body: {} },
      })) as { temp_password?: string };
      const pw = res?.temp_password ?? "";
      if (pw && typeof navigator !== "undefined" && navigator.clipboard) {
        navigator.clipboard.writeText(pw).catch(() => {});
      }
      toast.add({
        title: pw ? `Temp password: ${pw}` : "Temp password issued",
        description: "Valid 24h (copied if allowed). Customer must change password on sign-in.",
      });
    } catch (err) {
      toast.add({ title: "Reset failed", description: errorMessage(err), type: "error" });
    }
  }

  async function submitAssignVendor() {
    setAssignBusy(true);
    try {
      await adminPostServer({
        data: {
          path: `/v1/admin/users/${userId}/assign-vendor`,
          body: { vendor_id: selectedVendor === "none" ? null : selectedVendor },
        },
      });
      toast.add({
        title: "Vendor Assigned",
        description: selectedVendor === "none" ? "Unassigned vendor" : "Assigned customer to vendor partner",
      });
      setVendorOpen(false);
      invalidate(`/v1/admin/users/${userId}/detail`);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Assignment failed", description: errorMessage(err), type: "error" });
    } finally {
      setAssignBusy(false);
    }
  }

  async function submitMarginOverride() {
    const adminMarginPaise =
      marginMode === "inherit" ? null : Math.round(Number(marginRs || "0") * 100);
    if (
      adminMarginPaise !== null &&
      (Number.isNaN(adminMarginPaise) || adminMarginPaise < 0 || adminMarginPaise > (data?.pricing?.sell_paise ?? 10000))
    ) {
      toast.add({
        title: "Invalid margin",
        description: "Margin must be between ₹0 and customer's jar rate.",
        type: "error",
      });
      return;
    }
    setMarginBusy(true);
    try {
      await adminPatchServer({
        data: {
          path: `/v1/admin/users/${userId}/margin`,
          body: { admin_margin_paise: adminMarginPaise },
        },
      });
      toast.add({
        title: "Margin updated",
        description:
          adminMarginPaise === null
            ? "Inherited vendor default margin"
            : `Admin margin set to ₹${Math.round(adminMarginPaise / 100)} / jar`,
      });
      setMarginOpen(false);
      invalidate(`/v1/admin/users/${userId}/detail`);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Margin update failed", description: errorMessage(err), type: "error" });
    } finally {
      setMarginBusy(false);
    }
  }

  async function submitOfficeAndLimits() {
    const limitNum = Number(dailyLimitInput.trim());
    if (!Number.isInteger(limitNum) || limitNum < 1 || limitNum > 100) {
      toast.add({
        title: "Invalid daily limit",
        description: "Daily jar limit must be an integer between 1 and 100.",
        type: "error",
      });
      return;
    }
    setLimitsBusy(true);
    try {
      await adminPatchServer({
        data: {
          path: `/v1/admin/users/${userId}/office`,
          body: { is_office: officeFlag, daily_limit: limitNum },
        },
      });
      toast.add({
        title: "Limits updated",
        description: `${officeFlag ? "Office account" : "Household account"} · daily limit ${limitNum} jars`,
      });
      setLimitsOpen(false);
      invalidate(`/v1/admin/users/${userId}/detail`);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    } finally {
      setLimitsBusy(false);
    }
  }

  const meta = statusMeta[status];

  return (
    <div className="flex flex-col gap-4">
      <Card>
        <CardHeader>
          <CardTitle className="flex flex-wrap items-center gap-3 text-xl">
            {u.name ?? u.id}
            <Badge variant="outline" className={`gap-1.5 ${meta.badgeClass}`}>
              <span className={`size-1.5 rounded-full ${meta.dotClass}`} />
              {status}
            </Badge>
            <Badge variant="outline">{u.role}</Badge>
            {u.role === "user"
              ? (() => {
                  const ob = originBadgeInfo(u);
                  return (
                    <>
                      <Badge variant="outline" className={ob.className}>
                        {ob.label}
                      </Badge>
                      {Number(u.is_office ?? 0) !== 0 ? (
                        <Badge
                          variant="outline"
                          className="border-emerald-500/30 bg-emerald-500/10 text-emerald-700 dark:text-emerald-300"
                        >
                          {`Office · ${u.daily_jar_limit ?? 10}/day`}
                        </Badge>
                      ) : null}
                    </>
                  );
                })()
              : null}
          </CardTitle>
          <CardDescription>
            {`${phoneMasked(u.phone)} · joined ${dateTime(u.created_at)}${u.suspended_reason ? ` · ${u.suspended_reason}` : ""}`}
          </CardDescription>
          <CardAction className="flex items-center gap-2">
            {u.role === "user" ? (
              <Button
                variant="outline"
                size="sm"
                onClick={submitTempPassword}
              >
                Reset password
              </Button>
            ) : null}
            {u.role === "user" ? (
              <Button
                variant="outline"
                size="sm"
                onClick={() => {
                  setOfficeFlag(Number(u.is_office ?? 0) !== 0);
                  setDailyLimitInput(String(u.daily_jar_limit ?? 10));
                  setLimitsOpen(true);
                }}
              >
                {Number(u.is_office ?? 0) !== 0 ? `Office (${u.daily_jar_limit ?? 10})` : "Office / Limit"}
              </Button>
            ) : null}
            <Button
              variant="outline"
              size="sm"
              onClick={() => {
                setSelectedVendor(u.assigned_vendor_id ?? "none");
                setVendorOpen(true);
              }}
            >
              <Truck className="size-4" />
              {u.assigned_vendor_name ? `Vendor: ${u.assigned_vendor_name}` : "Assign Vendor"}
            </Button>
            <Button
              variant={blocked ? "outline" : "destructive"}
              size="sm"
              onClick={() => {
                setReason("");
                setLevel("suspend");
                setBlockOpen(true);
              }}
            >
              {blocked ? <Undo2 /> : <Ban />}
              {blocked ? "Unblock" : "Block"}
            </Button>
          </CardAction>
        </CardHeader>
        <CardContent>
          <div className="grid gap-4 sm:grid-cols-4">
            <div>
              <p className="text-muted-foreground text-xs">Orders</p>
              <p className="font-medium text-xl tabular-nums">{data.orders_count}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Lifetime spend</p>
              <p className="font-medium text-xl tabular-nums">{rupees(data.spend_paise)}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Last order</p>
              <p className="font-medium text-sm">{data.last_order_at ? dateTime(data.last_order_at) : "—"}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Sessions · devices</p>
              <p className="font-medium text-sm tabular-nums">{`${data.active_sessions} · ${data.devices}`}</p>
            </div>
          </div>
          <Separator className="my-4" />
          <div className="grid gap-4 sm:grid-cols-4">
            <div>
              <p className="text-muted-foreground text-xs">Jars held</p>
              <p className="font-medium text-sm tabular-nums">{data.ledger.held}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Deposit paid</p>
              <p className="font-medium text-sm tabular-nums">{rupees(data.ledger.deposit_paid)}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Deposit refunded</p>
              <p className="font-medium text-sm tabular-nums">{rupees(data.ledger.deposit_refunded)}</p>
            </div>
            <div>
              <p className="text-muted-foreground text-xs">Dues</p>
              <p className="font-medium text-sm tabular-nums">
                {data.ledger.dues > 0 ? rupees(data.ledger.dues) : "—"}
              </p>
            </div>
          </div>
          {data.pricing ? (
            <>
              <Separator className="my-4" />
              <div className="flex flex-wrap items-center justify-between gap-3">
                <div className="flex flex-wrap gap-6">
                  <div>
                    <p className="text-muted-foreground text-xs">Jar rate (Customer pays)</p>
                    <p className="font-medium text-sm tabular-nums">{rupees(data.pricing.sell_paise)}</p>
                  </div>
                  <div>
                    <p className="text-muted-foreground text-xs">Admin margin / jar</p>
                    <p className="font-medium text-sm tabular-nums">
                      {rupees(data.pricing.margin_paise)}
                      {data.pricing.is_vendor_created && data.pricing.admin_margin_paise === null
                        ? " (Vendor default)"
                        : ""}
                    </p>
                  </div>
                  <div>
                    <p className="text-muted-foreground text-xs">Vendor net / jar</p>
                    <p className="font-medium text-sm tabular-nums">
                      {rupees(Math.max(0, data.pricing.sell_paise - data.pricing.margin_paise))}
                    </p>
                  </div>
                </div>
                {data.pricing.is_vendor_created ? (
                  <Button
                    variant="outline"
                    size="sm"
                    onClick={() => {
                      const adm = data.pricing?.admin_margin_paise;
                      setMarginMode(adm === null || adm === undefined ? "inherit" : "custom");
                      setMarginRs(String(Math.round((adm ?? data.pricing?.margin_paise ?? 0) / 100)));
                      setMarginOpen(true);
                    }}
                  >
                    Edit margin override
                  </Button>
                ) : null}
              </div>
            </>
          ) : null}
        </CardContent>
      </Card>

      {data.household && (data.household.role !== "head" || (data.household.members?.length ?? 0) > 0) ? (
        <Card>
          <CardHeader>
            <CardTitle>Household RBAC</CardTitle>
            <CardDescription>
              {data.household.role === "head"
                ? `Head of household (${(data.household.members?.length ?? 0) + 1} / 5 phones)`
                : `Role: ${data.household.role} · Billing entity: ${data.household.head_name ?? data.household.entity_user_id}`}
            </CardDescription>
          </CardHeader>
          {data.household.members && data.household.members.length > 0 ? (
            <CardContent className="px-0 pb-2">
              <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
                <TableHeader className="[&_tr]:border-t">
                  <TableRow>
                    <TableHead className="py-3">Member</TableHead>
                    <TableHead className="py-3">Phone</TableHead>
                    <TableHead className="py-3">Role</TableHead>
                    <TableHead className="py-3">Status</TableHead>
                  </TableRow>
                </TableHeader>
                <TableBody>
                  {data.household.members.map((m) => (
                    <TableRow key={m.id} className="border-border/60">
                      <TableCell className="px-3 py-3 font-medium text-sm">{m.name || "Pending"}</TableCell>
                      <TableCell className="px-3 py-3 text-sm tabular-nums">{phoneMasked(m.phone)}</TableCell>
                      <TableCell className="px-3 py-3 text-sm">{m.role}</TableCell>
                      <TableCell className="px-3 py-3 text-sm">{m.status}</TableCell>
                    </TableRow>
                  ))}
                </TableBody>
              </Table>
            </CardContent>
          ) : null}
        </Card>
      ) : null}

      <Card>
        <CardHeader>
          <CardTitle>Recent orders</CardTitle>
          <CardDescription>Latest activity for this account</CardDescription>
        </CardHeader>
        <CardContent className="px-0 pb-2">
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Order</TableHead>
                <TableHead className="py-3">Total</TableHead>
                <TableHead className="py-3">State</TableHead>
                <TableHead className="py-3">Payment</TableHead>
                <TableHead className="py-3">Placed by</TableHead>
                <TableHead className="py-3">Placed</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {data.recent_orders.length ? (
                data.recent_orders.map((o) => (
                  <TableRow key={o.id} className="border-border/60 hover:bg-white/2.5">
                    <TableCell className="px-3 py-3 font-medium text-sm">{o.id}</TableCell>
                    <TableCell className="px-3 py-3 text-sm tabular-nums">{rupees(o.total)}</TableCell>
                    <TableCell className="px-3 py-3 text-sm">{o.state}</TableCell>
                    <TableCell className="px-3 py-3 text-sm">{o.payment_status}</TableCell>
                    <TableCell className="px-3 py-3 text-muted-foreground text-sm">
                      {o.actor_name ?? o.actor_user_id ?? "Head"}
                    </TableCell>
                    <TableCell className="px-3 py-3 text-muted-foreground text-sm">{dateTime(o.created_at)}</TableCell>
                  </TableRow>
                ))
              ) : (
                <TableRow>
                  <TableCell colSpan={6} className="h-20 text-center text-muted-foreground">
                    No orders yet.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>

      <Dialog open={blockOpen} onOpenChange={setBlockOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>{blocked ? `Unblock ${u.name ?? u.id}` : `Block ${u.name ?? u.id}`}</DialogTitle>
            <DialogDescription>
              {blocked
                ? "Restores access. The action is audited."
                : "Blocking revokes live sessions immediately. The reason is stored and audited."}
            </DialogDescription>
          </DialogHeader>
          {!blocked ? (
            <div className="flex flex-col gap-3">
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="ud-reason">Reason (min 3 chars)</Label>
                <Input
                  id="ud-reason"
                  value={reason}
                  onChange={(e) => setReason(e.target.value)}
                  placeholder="e.g. Cash not handed over at day-close"
                />
              </div>
              <div className="flex flex-col gap-1.5">
                <Label>Level</Label>
                <Select value={level} onValueChange={(v) => setLevel((v ?? "suspend") as "restrict" | "suspend")}>
                  <SelectTrigger className="w-full">
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="restrict">restrict — login stays, writes blocked</SelectItem>
                    <SelectItem value="suspend">suspend — sessions revoked</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>
          ) : null}
          <DialogFooter>
            <Button variant="outline" onClick={() => setBlockOpen(false)}>
              Cancel
            </Button>
            <Button
              variant={blocked ? "default" : "destructive"}
              disabled={busy || (!blocked && reason.trim().length < 3)}
              onClick={() => void submit()}
            >
              {confirmLabel(busy, blocked)}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <AssignVendorDialog
        open={vendorOpen}
        userLabel={u.name ?? u.phone ?? u.id}
        selectedVendor={selectedVendor}
        vendors={vendorsData?.data ?? []}
        busy={assignBusy}
        onOpenChange={(open) => (!open ? setVendorOpen(false) : undefined)}
        onSelectVendor={setSelectedVendor}
        onSubmit={() => void submitAssignVendor()}
      />

      <Dialog open={limitsOpen} onOpenChange={setLimitsOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Office & Daily Limit — {u.name ?? u.id}</DialogTitle>
            <DialogDescription>
              Office accounts can create bulk subscriptions above 10 jars (up to their daily limit) and accrue monthly COD dues above ₹2,000.
            </DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3">
            <div className="flex flex-col gap-1.5">
              <Label>Account type</Label>
              <Select
                value={officeFlag ? "office" : "household"}
                onValueChange={(v) => setOfficeFlag(v === "office")}
              >
                <SelectTrigger className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="household">Household (plan max 10, ₹2,000 COD cap)</SelectItem>
                  <SelectItem value="office">Office (bulk limit 1–100, monthly COD dues)</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="flex flex-col gap-1.5">
              <Label htmlFor="ud-daily-limit">Daily jar limit (1–100)</Label>
              <Input
                id="ud-daily-limit"
                type="number"
                min={1}
                max={100}
                value={dailyLimitInput}
                onChange={(e) => setDailyLimitInput(e.target.value)}
              />
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setLimitsOpen(false)}>
              Cancel
            </Button>
            <Button disabled={limitsBusy} onClick={() => void submitOfficeAndLimits()}>
              {limitsBusy ? "Saving…" : "Save limits"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>

      <Dialog open={marginOpen} onOpenChange={setMarginOpen}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Admin Margin Override — {u.name ?? u.id}</DialogTitle>
            <DialogDescription>
              Customer pays {rupees(data.pricing?.sell_paise ?? 0)} / jar. By default vendor-added customers carry ₹0 Admin margin unless overridden per vendor or here.
            </DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3">
            <div className="flex flex-col gap-1.5">
              <Label>Mode</Label>
              <Select value={marginMode} onValueChange={(v) => setMarginMode((v ?? "inherit") as "inherit" | "custom")}>
                <SelectTrigger className="w-full">
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="inherit">
                    Inherit vendor default ({rupees(data.pricing?.vendor_customer_margin_paise ?? 0)}/jar)
                  </SelectItem>
                  <SelectItem value="custom">Custom ₹/jar override for this customer</SelectItem>
                </SelectContent>
              </Select>
            </div>
            {marginMode === "custom" ? (
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="ud-margin-rs">Admin margin (₹/jar)</Label>
                <Input
                  id="ud-margin-rs"
                  type="number"
                  min={0}
                  max={Math.round((data.pricing?.sell_paise ?? 10000) / 100)}
                  value={marginRs}
                  onChange={(e) => setMarginRs(e.target.value)}
                />
              </div>
            ) : null}
          </div>
          <DialogFooter>
            <Button variant="outline" onClick={() => setMarginOpen(false)}>
              Cancel
            </Button>
            <Button disabled={marginBusy} onClick={() => void submitMarginOverride()}>
              {marginBusy ? "Saving…" : "Save margin"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
