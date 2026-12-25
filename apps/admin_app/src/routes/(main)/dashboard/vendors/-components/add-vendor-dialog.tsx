import * as React from "react";

import { Loader2, Plus, UserPlus } from "lucide-react";

import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
  DialogTrigger,
} from "@/components/ui/dialog";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { NativeSelect, NativeSelectOption } from "@/components/ui/native-select";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { ConfigRow, Page, ZoneRow } from "@/lib/admin-types";
import { adminPostServer } from "@/server/admin-api";

import { AddZoneDialog } from "../../zones/-components/add-zone-dialog";
import { AddVendorSuccess } from "./add-vendor-success";

type CreatedResult = {
  vendorId: string;
  name: string;
  phone: string;
  code: string;
  expiresAt: string;
};

export function AddVendorDialog() {
  const [open, setOpen] = React.useState(false);
  const [submitting, setSubmitting] = React.useState(false);
  const [createdResult, setCreatedResult] = React.useState<CreatedResult | null>(null);
  const [copied, setCopied] = React.useState(false);

  // Form states
  const [name, setName] = React.useState("");
  const [phone, setPhone] = React.useState("");
  const [zoneId, setZoneId] = React.useState("");
  const [maxStops, setMaxStops] = React.useState("50");
  const [maxJars, setMaxJars] = React.useState("250");
  const [buyRs, setBuyRs] = React.useState("");
  const [sellRs, setSellRs] = React.useState("");
  const [pricingTouched, setPricingTouched] = React.useState(false);
  const [kycNote, setKycNote] = React.useState("Verified by Admin");

  const invalidate = useInvalidateAdmin();

  // Load active zones & default vendor pricing config from DB (zero hardcoded rates)
  const { data: zonesData } = useAdminQuery<Page<ZoneRow>>("/v1/admin/zones");
  const { data: cfgData } = useAdminQuery<Page<ConfigRow>>("/v1/admin/config");
  const zones = React.useMemo(() => zonesData?.data ?? [], [zonesData]);
  const defaultBuyRs = React.useMemo(() => {
    const raw = cfgData?.data?.find((r) => r.key === "default_vendor_buy_paise")?.value;
    if (!raw) return "";
    const p = Number.parseInt(raw, 10);
    return Number.isFinite(p) && p >= 2000 ? String(Math.round(p / 100)) : "";
  }, [cfgData]);
  const defaultSellRs = React.useMemo(() => {
    const raw = cfgData?.data?.find((r) => r.key === "default_customer_sell_paise")?.value;
    if (!raw) return "";
    const p = Number.parseInt(raw, 10);
    return Number.isFinite(p) && p >= 2000 ? String(Math.round(p / 100)) : "";
  }, [cfgData]);

  // Set default zone if available
  React.useEffect(() => {
    if (zones.length > 0 && !zoneId) {
      setZoneId(zones[0].id);
    }
  }, [zones, zoneId]);

  React.useEffect(() => {
    if (!pricingTouched) {
      setBuyRs(defaultBuyRs);
      setSellRs(defaultSellRs);
    }
  }, [defaultBuyRs, defaultSellRs, pricingTouched]);

  function resetForm() {
    setName("");
    setPhone("");
    if (zones.length > 0) setZoneId(zones[0].id);
    setMaxStops("50");
    setMaxJars("250");
    setPricingTouched(false);
    setBuyRs(defaultBuyRs);
    setSellRs(defaultSellRs);
    setKycNote("Verified by Admin");
    setCreatedResult(null);
    setCopied(false);
    setSubmitting(false);
  }

  function handleOpenChange(nextOpen: boolean) {
    if (!nextOpen) {
      resetForm();
    }
    setOpen(nextOpen);
  }

  async function handleSubmit(e: React.FormEvent) {
    e.preventDefault();
    const cleanPhone = phone.trim().replace(/\D/g, "");
    const cleanName = name.trim();

    if (!cleanName || cleanName.length < 2) {
      toast.add({ title: "Name required", description: "Please enter the partner's full name.", type: "error" });
      return;
    }

    if (!/^[6-9]\d{9}$/.test(cleanPhone)) {
      toast.add({
        title: "Invalid phone number",
        description: "Please enter a valid 10-digit Indian mobile number (e.g. 9826123456).",
        type: "error",
      });
      return;
    }

    if (!zoneId) {
      toast.add({ title: "Zone required", description: "Please select an operating zone.", type: "error" });
      return;
    }

    const buyPaise = Math.round(Number(buyRs) * 100);
    const sellPaise = Math.round(Number(sellRs) * 100);
    if (
      Number.isNaN(buyPaise) ||
      Number.isNaN(sellPaise) ||
      buyPaise < 2000 ||
      sellPaise > 10000 ||
      buyPaise > sellPaise
    ) {
      toast.add({
        title: "Invalid pricing",
        description: "Prices must be ₹20–₹100 and Customer Sell price cannot be below Vendor Buy price.",
        type: "error",
      });
      return;
    }

    setSubmitting(true);
    try {
      const stopsNum = Number.parseInt(maxStops, 10);
      const jarsNum = Number.parseInt(maxJars, 10);
      // Create vendor, set capacity, verify KYC, and generate access code atomically
      const createRes = (await adminPostServer({
        data: {
          path: "/v1/admin/vendors",
          body: {
            name: cleanName,
            phone: cleanPhone,
            zone_id: zoneId,
            kyc_note: kycNote.trim() || "Verified by Admin",
            max_stops: !Number.isNaN(stopsNum) && stopsNum > 0 ? stopsNum : 50,
            max_jars: !Number.isNaN(jarsNum) && jarsNum > 0 ? jarsNum : 250,
            vendor_buy_paise: buyPaise,
            customer_sell_paise: sellPaise,
            auto_verify: true,
          },
        },
      })) as { id?: string; code?: string; expires_at?: string };

      const vendorId = createRes?.id;
      if (!vendorId) {
        throw new Error("Vendor registration did not return an identifier.");
      }

      let code = createRes?.code ?? "";
      let expiresAt = createRes?.expires_at ?? "";

      // Fallback in case of an older backend that doesn't return code on vendor_create
      if (!code) {
        try {
          await adminPostServer({
            data: { path: `/v1/admin/vendors/${vendorId}/verify`, body: {} },
          });
        } catch {
          // ignore if already verified
        }
        const accessRes = (await adminPostServer({
          data: { path: `/v1/admin/vendors/${vendorId}/access-codes`, body: {} },
        })) as { code?: string; expires_at?: string };
        code = accessRes?.code ?? "";
        expiresAt = accessRes?.expires_at ?? "";
      }

      setCreatedResult({
        vendorId,
        name: cleanName,
        phone: cleanPhone,
        code,
        expiresAt,
      });

      invalidate("/v1/admin");
      toast.add({ title: "Vendor Onboarded", description: `${cleanName} registered and access code generated.` });
    } catch (err) {
      toast.add({ title: "Onboarding failed", description: errorMessage(err), type: "error" });
    } finally {
      setSubmitting(false);
    }
  }

  function handleCopy() {
    if (!createdResult?.code) return;
    navigator.clipboard.writeText(createdResult.code);
    setCopied(true);
    toast.add({ title: "Code Copied", description: "Access code copied to clipboard." });
    setTimeout(() => setCopied(false), 2500);
  }

  function getWhatsAppUrl(): string {
    if (!createdResult) return "#";
    const text = [
      `Hello ${createdResult.name},`,
      "Your Shodasha Water Vendor Partner account is now active.",
      `Access Code: ${createdResult.code}`,
      "Vendor Portal: https://shodasha-admin.adityathakur452007.workers.dev/vendor/login",
      "Please enter your registered phone number and the access code to sign in.",
    ].join("\n");
    return `https://wa.me/91${createdResult.phone}?text=${encodeURIComponent(text)}`;
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogTrigger render={<Button size="sm" className="gap-2" />}>
        <UserPlus className="size-4" />
        Add Vendor
      </DialogTrigger>

      <DialogContent className="sm:max-w-md">
        {!createdResult ? (
          <form onSubmit={handleSubmit} className="flex flex-col gap-4">
            <DialogHeader>
              <DialogTitle className="flex items-center gap-2">
                <UserPlus className="size-5 text-primary" />
                Onboard Delivery Partner
              </DialogTitle>
              <DialogDescription>
                Register a new vendor agency partner, assign their operating zone, verify KYC, and generate a login
                code.
              </DialogDescription>
            </DialogHeader>

            <div className="grid gap-3 py-2">
              <div className="grid gap-1.5">
                <Label htmlFor="vendor-name">Agency / Partner Name</Label>
                <Input
                  id="vendor-name"
                  placeholder="e.g. Ramesh Water Hub"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  disabled={submitting}
                  required
                />
              </div>

              <div className="grid gap-1.5">
                <Label htmlFor="vendor-phone">Mobile Phone (10 digits)</Label>
                <Input
                  id="vendor-phone"
                  type="tel"
                  placeholder="e.g. 9826123456"
                  maxLength={10}
                  value={phone}
                  onChange={(e) => setPhone(e.target.value.replace(/\D/g, ""))}
                  disabled={submitting}
                  required
                />
              </div>

              <div className="grid gap-1.5">
                <div className="flex items-center justify-between">
                  <Label htmlFor="vendor-zone">Operating Zone</Label>
                  <AddZoneDialog
                    trigger={
                      <Button
                        type="button"
                        variant="link"
                        size="sm"
                        className="h-auto p-0 text-xs text-primary hover:underline gap-1 font-medium"
                      >
                        <Plus className="size-3" />
                        New Zone
                      </Button>
                    }
                    onCreated={(newZone) => {
                      setZoneId(newZone.id);
                    }}
                  />
                </div>
                <NativeSelect
                  id="vendor-zone"
                  value={zoneId}
                  onChange={(e) => setZoneId(e.target.value)}
                  disabled={submitting}
                  className="w-full"
                >
                  {zones.length === 0 && (
                    <NativeSelectOption value="">
                      No zones configured (Click &quot;New Zone&quot; above)
                    </NativeSelectOption>
                  )}
                  {zones.map((z) => (
                    <NativeSelectOption key={z.id} value={z.id}>
                      {z.name} ({z.pincodes || "All Area"})
                    </NativeSelectOption>
                  ))}
                </NativeSelect>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div className="grid gap-1.5">
                  <Label htmlFor="vendor-capacity">Shift Stops</Label>
                  <Input
                    id="vendor-capacity"
                    type="number"
                    min={1}
                    max={500}
                    value={maxStops}
                    onChange={(e) => setMaxStops(e.target.value)}
                    disabled={submitting}
                  />
                </div>
                <div className="grid gap-1.5">
                  <Label htmlFor="vendor-jars">Shift Jars</Label>
                  <Input
                    id="vendor-jars"
                    type="number"
                    min={1}
                    max={5000}
                    value={maxJars}
                    onChange={(e) => setMaxJars(e.target.value)}
                    disabled={submitting}
                  />
                </div>
              </div>

              <div className="grid grid-cols-2 gap-3">
                <div className="grid gap-1.5">
                  <Label htmlFor="vendor-buy">Buy from Vendor (₹/jar)</Label>
                  <Input
                    id="vendor-buy"
                    type="number"
                    min={20}
                    max={100}
                    value={buyRs}
                    onChange={(e) => {
                      setPricingTouched(true);
                      setBuyRs(e.target.value);
                    }}
                    disabled={submitting}
                  />
                </div>
                <div className="grid gap-1.5">
                  <Label htmlFor="vendor-sell">Sell to User (₹/jar)</Label>
                  <Input
                    id="vendor-sell"
                    type="number"
                    min={20}
                    max={100}
                    value={sellRs}
                    onChange={(e) => {
                      setPricingTouched(true);
                      setSellRs(e.target.value);
                    }}
                    disabled={submitting}
                  />
                </div>
              </div>
              <p className="text-muted-foreground text-xs tabular-nums">
                {(() => {
                  const b = Math.round(Number(buyRs) * 100);
                  const s = Math.round(Number(sellRs) * 100);
                  if (Number.isNaN(b) || Number.isNaN(s) || b > s) {
                    return "Sell price must be ≥ Buy price (₹20–₹100).";
                  }
                  return `Admin margin: ₹${Math.round((s - b) / 100)} / jar (Shodasha customers pay ₹${Math.round(s / 100)})`;
                })()}
              </p>

              <div className="grid gap-1.5">
                <Label htmlFor="vendor-kyc">KYC & Verification Notes</Label>
                <Input
                  id="vendor-kyc"
                  placeholder="e.g. Aadhaar & Commercial Auto verified"
                  value={kycNote}
                  onChange={(e) => setKycNote(e.target.value)}
                  disabled={submitting}
                />
              </div>
            </div>

            <DialogFooter className="gap-2 sm:gap-0">
              <Button type="button" variant="outline" onClick={() => setOpen(false)} disabled={submitting}>
                Cancel
              </Button>
              <Button type="submit" disabled={submitting} className="gap-2">
                {submitting ? (
                  <>
                    <Loader2 className="size-4 animate-spin" />
                    Registering...
                  </>
                ) : (
                  <>
                    <Plus className="size-4" />
                    Create & Generate Code
                  </>
                )}
              </Button>
            </DialogFooter>
          </form>
        ) : (
          <AddVendorSuccess
            name={createdResult.name}
            phone={createdResult.phone}
            code={createdResult.code}
            copied={copied}
            whatsAppUrl={getWhatsAppUrl()}
            onCopy={handleCopy}
            onDone={() => setOpen(false)}
          />
        )}
      </DialogContent>
    </Dialog>
  );
}
