import * as React from "react";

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
import { Select, SelectContent, SelectItem, SelectTrigger, SelectValue } from "@/components/ui/select";
import { Switch } from "@/components/ui/switch";
import { toast } from "@/components/ui/toast";
import { errorMessage } from "@/hooks/use-admin-api";
import type { UserRow } from "@/lib/admin-types";
import { adminPostServer } from "@/server/admin-api";

type AddCustomerDialogProps = {
  open: boolean;
  vendors: UserRow[];
  onOpenChange: (open: boolean) => void;
  onCreated: () => void;
};

export function AddCustomerDialog({ open, vendors, onOpenChange, onCreated }: AddCustomerDialogProps) {
  const [name, setName] = React.useState("");
  const [phone, setPhone] = React.useState("");
  const [address, setAddress] = React.useState("");
  const [pincode, setPincode] = React.useState("462001");
  const [createdVia, setCreatedVia] = React.useState<"vendor" | "app">("vendor");
  const [vendorId, setVendorId] = React.useState<string>("none");
  const [refillRs, setRefillRs] = React.useState("28");
  const [containerRs, setContainerRs] = React.useState("30");
  const [openingHeld, setOpeningHeld] = React.useState("0");
  const [openingDuesRs, setOpeningDuesRs] = React.useState("0");
  const [startSub, setStartSub] = React.useState(false);
  const [subQty, setSubQty] = React.useState("1");
  const [scheduleType, setScheduleType] = React.useState("daily");
  const [billingCycle, setBillingCycle] = React.useState("monthly");
  const [busy, setBusy] = React.useState(false);

  const resetForm = React.useCallback(() => {
    setName("");
    setPhone("");
    setAddress("");
    setPincode("462001");
    setCreatedVia("vendor");
    setVendorId("none");
    setRefillRs("28");
    setContainerRs("30");
    setOpeningHeld("0");
    setOpeningDuesRs("0");
    setStartSub(false);
    setSubQty("1");
    setScheduleType("daily");
    setBillingCycle("monthly");
  }, []);

  React.useEffect(() => {
    if (!open) {
      resetForm();
      setBusy(false);
    }
  }, [open, resetForm]);

  async function handleSubmit() {
    if (busy) return;
    if (name.trim().length < 2) {
      toast.add({ title: "Name must be at least 2 characters.", type: "error" });
      return;
    }
    if (phone.replace(/\D/g, "").length < 10) {
      toast.add({ title: "Enter a valid 10-digit Indian phone number.", type: "error" });
      return;
    }
    if (createdVia === "vendor" && vendorId === "none") {
      toast.add({ title: "Select the vendor partner for a Vendor-Entered customer.", type: "error" });
      return;
    }
    const refillPaise = Math.round(Number(refillRs) * 100);
    const containerPaise = Math.round(Number(containerRs) * 100);
    if (
      Number.isNaN(refillPaise) ||
      refillPaise < 2000 ||
      refillPaise > 10000 ||
      Number.isNaN(containerPaise) ||
      containerPaise < 2000 ||
      containerPaise > 10000
    ) {
      toast.add({ title: "Rates must be between ₹20 and ₹100.", type: "error" });
      return;
    }

    setBusy(true);
    try {
      await adminPostServer({
        data: {
          path: "/v1/admin/users",
          body: {
            name: name.trim(),
            phone: phone.trim(),
            address: address.trim(),
            pincode: pincode.trim(),
            created_via: createdVia,
            vendor_id: vendorId === "none" ? null : vendorId,
            refill_paise: refillPaise,
            container_paise: containerPaise,
            opening_held: Math.max(0, Math.min(50, Number.parseInt(openingHeld || "0", 10) || 0)),
            opening_dues_paise: Math.max(0, Math.min(500000, (Number.parseInt(openingDuesRs || "0", 10) || 0) * 100)),
            start_subscription: startSub,
            schedule_type: scheduleType,
            sub_qty: Math.max(1, Math.min(20, Number.parseInt(subQty || "1", 10) || 1)),
            sub_sku_mix: "refill",
            billing_cycle: billingCycle,
          },
        },
      });
      toast.add({
        title: `Customer ${name.trim()} added (${createdVia === "vendor" ? "Vendor" : "Shodasha App"})`,
        type: "success",
      });
      resetForm();
      onOpenChange(false);
      onCreated();
    } catch (err) {
      toast.add({ title: "Could not create customer", description: errorMessage(err), type: "error" });
    } finally {
      setBusy(false);
    }
  }

  return (
    <Dialog open={open} onOpenChange={(next) => !busy && onOpenChange(next)}>
      <DialogContent className="max-h-[90vh] max-w-lg overflow-y-auto">
        <DialogHeader>
          <DialogTitle>Add Customer</DialogTitle>
          <DialogDescription>
            Register a customer cleanly as either Vendor-Entered (OTP-less offline register) or Shodasha App.
          </DialogDescription>
        </DialogHeader>

        <div className="grid gap-3 py-2">
          <div className="grid gap-1.5 sm:grid-cols-2">
            <div className="grid gap-1.5">
              <Label htmlFor="adm-cust-name">Full name</Label>
              <Input
                id="adm-cust-name"
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="e.g. Ramesh Gupta"
              />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="adm-cust-phone">Mobile number</Label>
              <Input
                id="adm-cust-phone"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder="9826012345"
              />
            </div>
          </div>

          <div className="grid gap-1.5 sm:grid-cols-2">
            <div className="grid gap-1.5">
              <Label>Customer Origin</Label>
              <Select value={createdVia} onValueChange={(v) => setCreatedVia((v ?? "vendor") as "vendor" | "app")}>
                <SelectTrigger>
                  <SelectValue />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="vendor">Vendor-Entered (No OTP)</SelectItem>
                  <SelectItem value="app">Shodasha App Customer</SelectItem>
                </SelectContent>
              </Select>
            </div>
            <div className="grid gap-1.5">
              <Label>Assigned Vendor {createdVia === "vendor" ? "(Required)" : "(Optional)"}</Label>
              <Select value={vendorId} onValueChange={(v) => setVendorId(v ?? "none")}>
                <SelectTrigger>
                  <SelectValue placeholder="Choose vendor" />
                </SelectTrigger>
                <SelectContent>
                  <SelectItem value="none">Unassigned</SelectItem>
                  {vendors.map((v) => (
                    <SelectItem key={v.id} value={v.id}>
                      {v.name ?? v.phone ?? v.id}
                    </SelectItem>
                  ))}
                </SelectContent>
              </Select>
            </div>
          </div>

          <div className="grid gap-1.5 sm:grid-cols-3">
            <div className="grid gap-1.5 sm:col-span-2">
              <Label htmlFor="adm-cust-addr">Address</Label>
              <Input
                id="adm-cust-addr"
                value={address}
                onChange={(e) => setAddress(e.target.value)}
                placeholder="House, lane, colony"
              />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="adm-cust-pin">Pincode</Label>
              <Input
                id="adm-cust-pin"
                value={pincode}
                onChange={(e) => setPincode(e.target.value)}
                placeholder="462001"
              />
            </div>
          </div>

          <div className="grid gap-1.5 sm:grid-cols-4">
            <div className="grid gap-1.5">
              <Label htmlFor="adm-refill">Refill ₹</Label>
              <Input id="adm-refill" type="number" value={refillRs} onChange={(e) => setRefillRs(e.target.value)} />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="adm-cont">Container ₹</Label>
              <Input id="adm-cont" type="number" value={containerRs} onChange={(e) => setContainerRs(e.target.value)} />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="adm-held">Held Jars</Label>
              <Input id="adm-held" type="number" value={openingHeld} onChange={(e) => setOpeningHeld(e.target.value)} />
            </div>
            <div className="grid gap-1.5">
              <Label htmlFor="adm-dues">Opening Dues ₹</Label>
              <Input
                id="adm-dues"
                type="number"
                value={openingDuesRs}
                onChange={(e) => setOpeningDuesRs(e.target.value)}
              />
            </div>
          </div>

          <div className="flex items-center justify-between rounded-lg border px-3 py-2">
            <div>
              <p className="font-medium text-sm">Start monthly jar subscription</p>
              <p className="text-muted-foreground text-xs">Automatically schedule recurring daily/alternate stops.</p>
            </div>
            <Switch checked={startSub} onCheckedChange={setStartSub} />
          </div>

          {startSub ? (
            <div className="grid gap-1.5 sm:grid-cols-3">
              <div className="grid gap-1.5">
                <Label htmlFor="adm-sub-qty">Jars / drop</Label>
                <Input id="adm-sub-qty" type="number" value={subQty} onChange={(e) => setSubQty(e.target.value)} />
              </div>
              <div className="grid gap-1.5">
                <Label>Schedule</Label>
                <Select value={scheduleType} onValueChange={(v) => setScheduleType(v ?? "daily")}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="daily">Daily</SelectItem>
                    <SelectItem value="alternate">Alternate</SelectItem>
                    <SelectItem value="weekly">Weekly</SelectItem>
                  </SelectContent>
                </Select>
              </div>
              <div className="grid gap-1.5">
                <Label>Billing Cycle</Label>
                <Select value={billingCycle} onValueChange={(v) => setBillingCycle(v ?? "monthly")}>
                  <SelectTrigger>
                    <SelectValue />
                  </SelectTrigger>
                  <SelectContent>
                    <SelectItem value="monthly">Monthly</SelectItem>
                    <SelectItem value="15_days">15 Days</SelectItem>
                    <SelectItem value="weekly">Weekly</SelectItem>
                  </SelectContent>
                </Select>
              </div>
            </div>
          ) : null}
        </div>

        <DialogFooter>
          <Button variant="outline" onClick={() => onOpenChange(false)} disabled={busy}>
            Cancel
          </Button>
          <Button onClick={() => void handleSubmit()} disabled={busy}>
            {busy ? "Creating…" : "Create Customer"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
