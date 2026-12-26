import * as React from "react";

import { Minus, Plus } from "lucide-react";

import { Badge } from "@/components/ui/badge";
import { Button } from "@/components/ui/button";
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
import { toast, useInvalidateVendor, vendorErrorMessage } from "@/hooks/use-vendor-api";
import { num, rupees } from "@/lib/money";
import type { VendorStop } from "@/lib/vendor-types";
import { vendorPostServer } from "@/server/vendor-api";

function Stepper({
  id,
  label,
  value,
  onChange,
}: {
  id: string;
  label: string;
  value: number;
  onChange: (v: number) => void;
}) {
  return (
    <div className="flex flex-col gap-1.5">
      <Label htmlFor={id}>{label}</Label>
      <div className="flex items-center gap-2">
        <Button
          type="button"
          variant="outline"
          size="sm"
          aria-label={`${label} kam karein`}
          disabled={value <= 0}
          onClick={() => onChange(value - 1)}
        >
          <Minus aria-hidden />
        </Button>
        <Input
          id={id}
          className="w-20 text-center tabular-nums"
          inputMode="numeric"
          value={String(value)}
          onChange={(e) => {
            const v = Number(e.target.value.replace(/\D/g, ""));
            if (Number.isFinite(v)) onChange(v);
          }}
        />
        <Button
          type="button"
          variant="outline"
          size="sm"
          aria-label={`${label} badhayein`}
          onClick={() => onChange(value + 1)}
        >
          <Plus aria-hidden />
        </Button>
      </div>
    </div>
  );
}

function parsedTriple(raw: string | Record<string, unknown> | null | undefined): Record<string, number> {
  if (!raw) return {};
  try {
    const t = (typeof raw === "string" ? JSON.parse(raw) : raw) as Record<string, unknown>;
    if (!t || typeof t !== "object") return {};
    const pick = (k: string): number => (typeof t[k] === "number" ? (t[k] as number) : 0);
    return { fulls: pick("fulls_given"), empties: pick("empties_back"), cash: pick("cash"), upi: pick("upi") };
  } catch {
    return {};
  }
}

/**
 * Stop execution — triple steppers (idempotent via client key), COD cash
 * post (unpaid only; same-amount retry replays, never double-posts), and
 * the OTP-gated (or offline-bypassed) PoD dialog.
 */
export function StopActions({ stop, onDone }: { stop: VendorStop; onDone: () => void }) {
  const invalidate = useInvalidateVendor();
  const [busy, setBusy] = React.useState(false);
  const [idemKey, setIdemKey] = React.useState<string | null>(null);

  // Browser-only: crypto.randomUUID must never run during SSR.
  React.useEffect(() => {
    try {
      if (typeof crypto !== "undefined" && "randomUUID" in crypto) setIdemKey(crypto.randomUUID());
    } catch {
      setIdemKey(null);
    }
  }, []);

  const prev = React.useMemo(() => parsedTriple(stop.triple), [stop.triple]);
  const [fulls, setFulls] = React.useState(prev.fulls ?? stop.fulls_exp ?? 0);
  const [empties, setEmpties] = React.useState(prev.empties ?? stop.empties_exp ?? 0);
  // Wire money is integer paise (vendor_app triple_sheet: whole-Rs inputs × 100).
  const [cashRs, setCashRs] = React.useState(Math.round((prev.cash ?? 0) / 100));
  const [upiRs, setUpiRs] = React.useState(Math.round((prev.upi ?? 0) / 100));
  const [caps, setCaps] = React.useState(0);
  const [sealOk, setSealOk] = React.useState(true);
  const [cashAmount, setCashAmount] = React.useState("");
  const [podOpen, setPodOpen] = React.useState(false);
  const [damaged, setDamaged] = React.useState(0);
  const [otp, setOtp] = React.useState("");

  React.useEffect(() => {
    setFulls(prev.fulls ?? stop.fulls_exp ?? 0);
    setEmpties(prev.empties ?? stop.empties_exp ?? 0);
    setCashRs(Math.round((prev.cash ?? 0) / 100));
    setUpiRs(Math.round((prev.upi ?? 0) / 100));
    setDamaged(0);
    setCaps(0);
  }, [stop.fulls_exp, stop.empties_exp, prev.fulls, prev.empties, prev.cash, prev.upi]);

  const paidSum = stop.paid_sum ?? 0;
  const isPaid =
    stop.payment_status === "paid" || stop.payment_status === "paid_upi" || stop.payment_status === "paid_cash";
  const isPartial = stop.payment_status === "partial_dues" || stop.payment_status === "partial";
  const isLinkSent = stop.payment_status === "link_sent";
  const isOffline = Boolean(stop.is_offline_customer);
  const holdBlocked = Boolean(stop.hold_blocked);
  const remaining =
    typeof stop.amount_due === "number"
      ? Math.max(0, stop.amount_due)
      : stop.is_subscription || stop.is_advance_paid || stop.unpaid_today || isPaid || isLinkSent
        ? 0
        : Math.max(0, (stop.total ?? 0) - (isPartial ? paidSum : 0));
  const codUnpaid = stop.payment_mode !== "upi" && remaining > 0;

  async function submitTriple() {
    if (!idemKey || holdBlocked) return;
    if (caps > empties) {
      toast.add({
        title: "Invalid cap count",
        description: "Missing caps cannot exceed empty jars returned.",
        type: "error",
      });
      return;
    }
    setBusy(true);
    try {
      await vendorPostServer({
        data: {
          path: `/v1/vendor/stops/${stop.id}/triple`,
          body: {
            fulls_given: fulls,
            empties_back: empties,
            cash: cashRs * 100,
            upi: upiRs * 100,
            caps_missing: caps,
            seal_ok: sealOk,
            version: stop.version,
          },
          idempotencyKey: idemKey,
        },
      });
      toast.add({ title: "Handover saved", description: `${num(fulls)} full · ${num(empties)} empty` });
      try {
        setIdemKey(crypto.randomUUID());
      } catch {
        /* keep the old key — replay stays safe */
      }
      invalidate("/v1/vendor");
      onDone();
    } catch (err) {
      toast.add({ title: "Save failed", description: vendorErrorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function submitCash() {
    if (holdBlocked) return;
    const amountRs = Number(cashAmount);
    if (!Number.isFinite(amountRs) || amountRs <= 0) return;
    const amount = Math.round(amountRs * 100);
    if (remaining > 0 && amount > remaining) {
      toast.add({
        title: "Amount exceeds due",
        description: `Maximum collectible for this stop is ${rupees(remaining)}.`,
        type: "error",
      });
      return;
    }
    setBusy(true);
    try {
      await vendorPostServer({ data: { path: `/v1/vendor/stops/${stop.id}/cash`, body: { amount } } });
      toast.add({ title: "Cash recorded", description: rupees(amount) });
      setCashAmount("");
      invalidate("/v1/vendor");
      onDone();
    } catch (err) {
      const msg = vendorErrorMessage(err);
      const replay = /already|pehle se/i.test(msg);
      toast.add({ title: replay ? "Already recorded" : "Cash failed", description: msg, type: "error" });
    } finally {
      setBusy(false);
    }
  }

  async function submitPod() {
    if (holdBlocked) return;
    const usableEmpties = Math.max(0, empties - damaged);
    if (caps > usableEmpties) {
      toast.add({
        title: "Invalid missing caps",
        description: `Missing caps (${caps}) cannot exceed usable empties (${usableEmpties}).`,
        type: "error",
      });
      return;
    }
    if (!isOffline && !otp.trim()) return;
    setBusy(true);
    try {
      await vendorPostServer({
        data: {
          path: `/v1/vendor/stops/${stop.id}/pod`,
          body: {
            delivery_otp: isOffline ? "" : otp.trim(),
            fulls_given: fulls,
            empties_count: empties,
            damaged_empties: damaged,
            caps_missing: caps,
            cash: Math.max(0, Math.round(cashRs * 100)),
            seal_ok: sealOk,
            ...(idemKey ? { idempotency_key: idemKey } : {}),
          },
        },
      });
      toast.add({ title: "Delivery completed", description: "Proof of delivery recorded." });
      setPodOpen(false);
      setOtp("");
      invalidate("/v1/vendor");
      onDone();
    } catch (err) {
      toast.add({ title: "Completion failed", description: vendorErrorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <div className="flex flex-col gap-4">
      <div className="grid gap-4 sm:grid-cols-2">
        <Stepper id="sa-fulls" label="Jars delivered" value={fulls} onChange={setFulls} />
        <Stepper id="sa-empties" label="Empties returned" value={empties} onChange={setEmpties} />
        <Stepper id="sa-damaged" label="Damaged empties (₹650/jar)" value={damaged} onChange={setDamaged} />
        <Stepper id="sa-caps" label="Caps missing (₹3/cap)" value={caps} onChange={setCaps} />
        <Stepper id="sa-cash" label="Cash received (₹)" value={cashRs} onChange={setCashRs} />
        <div className="flex flex-col gap-1.5">
          <Label>Seal</Label>
          <Button
            type="button"
            variant={sealOk ? "outline" : "destructive"}
            aria-pressed={sealOk}
            onClick={() => setSealOk((v) => !v)}
          >
            {sealOk ? "Seal OK" : "Seal damaged"}
          </Button>
        </div>
      </div>
      <div className="flex flex-wrap gap-2">
        <Button disabled={busy || holdBlocked || stop.status === "done"} onClick={() => setPodOpen(true)}>
          {busy ? "Completing…" : "Complete delivery (PoD)"}
        </Button>
        <Button variant="outline" disabled={busy || !idemKey || holdBlocked} onClick={() => void submitTriple()}>
          {busy ? "Saving…" : "Save trip tally"}
        </Button>
      </div>

      {codUnpaid ? (
        <div className="flex flex-col gap-1.5 rounded-lg border p-3">
          <Label htmlFor="sa-cash-amount">{`Cash lo — baaki ${rupees(remaining)}${isPartial ? " (partial)" : ""}`}</Label>
          <div className="flex items-center gap-2">
            <Input
              id="sa-cash-amount"
              className="w-32 tabular-nums"
              inputMode="numeric"
              placeholder="Rupaye"
              value={cashAmount}
              onChange={(e) => setCashAmount(e.target.value.replace(/\D/g, ""))}
            />
            <Button variant="outline" size="sm" disabled={busy || !cashAmount} onClick={() => void submitCash()}>
              Cash jama
            </Button>
          </div>
          <p className="text-muted-foreground text-xs">
            Same amount dobara = pehle se recorded, double-post nahi hoga.
          </p>
        </div>
      ) : (
        <p className="text-muted-foreground text-xs">
          {isLinkSent
            ? "UPI link bheja — cash na lein, payment verify karein."
            : stop.payment_mode === "cod"
              ? "COD already paid hai."
              : "UPI/prepaid stop — cash lene ki zaroorat nahi."}
        </p>
      )}

      {stop.status === "done" ? (
        <p className="flex items-center gap-2 text-sm">
          <Badge variant="outline">Ho gaya</Badge>
        </p>
      ) : null}

      <Dialog open={podOpen} onOpenChange={(open) => !open && !busy && setPodOpen(false)}>
        <DialogContent>
          <DialogHeader>
            <DialogTitle>Complete delivery (PoD)</DialogTitle>
            <DialogDescription>
              {isOffline
                ? "Offline customer — no delivery OTP required."
                : "Enter the customer's delivery OTP to confirm handover."}
            </DialogDescription>
          </DialogHeader>
          <div className="flex flex-col gap-3">
            {!isOffline ? (
              <div className="flex flex-col gap-1.5">
                <Label htmlFor="sa-otp">Delivery OTP</Label>
                <Input
                  id="sa-otp"
                  value={otp}
                  onChange={(e) => setOtp(e.target.value.replace(/\D/g, "").slice(0, 6))}
                  inputMode="numeric"
                  autoComplete="one-time-code"
                  placeholder="4–6 digit OTP"
                  className="tabular-nums"
                />
              </div>
            ) : null}
            <div className="rounded-lg border bg-muted/40 p-3 text-sm tabular-nums">
              {`Delivering ${num(fulls)} · Empties ${num(empties)} · Damaged ${num(damaged)} · Caps missing ${num(caps)} · Cash ${rupees(Math.max(0, Math.round(cashRs * 100)))}`}
            </div>
          </div>
          <DialogFooter>
            <Button variant="outline" disabled={busy} onClick={() => setPodOpen(false)}>
              Cancel
            </Button>
            <Button disabled={busy || (!isOffline && !otp.trim()) || holdBlocked} onClick={() => void submitPod()}>
              {busy ? "Completing…" : "Confirm delivery"}
            </Button>
          </DialogFooter>
        </DialogContent>
      </Dialog>
    </div>
  );
}
