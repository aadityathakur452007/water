import * as React from "react";

import { ConfirmDialog } from "@/components/confirm-dialog";
import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/components/ui/toast";
import { TrackingPolicyCard } from "@/features/live-tracking";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { ConfigRow, Page } from "@/lib/admin-types";
import { dateTime } from "@/lib/money";
import { adminPatchServer } from "@/server/admin-api";

/** Per-key unit labels (the old "paise unless noted" header hid money-traps). */
function unitFor(key: string): string {
  if (key.endsWith("_paise")) return "paise";
  if (key.endsWith("_enabled") || key.startsWith("access_code_")) return "flag (0/1)";
  if (key.includes("ttl") || key.includes("minutes")) return "minutes";
  return "text";
}

export function Config() {
  const { data, isLoading, isError, error, refetch } = useAdminQuery<Page<ConfigRow>>("/v1/admin/config");
  const rows = data?.data ?? [];
  const [drafts, setDrafts] = React.useState<Record<string, string>>({});
  const [busyKey, setBusyKey] = React.useState<string | null>(null);
  const marginRow = rows.find((r) => r.key === "platform_margin_paise");
  const defBuyRow = rows.find((r) => r.key === "default_vendor_buy_paise");
  const defSellRow = rows.find((r) => r.key === "default_customer_sell_paise");
  const [buyDraft, setBuyDraft] = React.useState<string | null>(null);
  const [sellDraft, setSellDraft] = React.useState<string | null>(null);
  const [defaultsBusy, setDefaultsBusy] = React.useState(false);
  const buyValue = buyDraft ?? defBuyRow?.value ?? "2300";
  const sellValue = sellDraft ?? defSellRow?.value ?? "3000";
  const buyNum = Number(buyValue);
  const sellNum = Number(sellValue);
  const defaultsValid =
    /^\d+$/.test(buyValue) &&
    /^\d+$/.test(sellValue) &&
    buyNum >= 2000 &&
    sellNum <= 10000 &&
    buyNum <= sellNum;
  const defaultsDirty =
    buyValue !== (defBuyRow?.value ?? "2300") || sellValue !== (defSellRow?.value ?? "3000");

  async function saveDefaults() {
    if (!defaultsValid) return;
    setDefaultsBusy(true);
    try {
      await adminPatchServer({
        data: { path: "/v1/admin/config", body: { key: "default_vendor_buy_paise", value: String(buyNum) } },
      });
      await adminPatchServer({
        data: { path: "/v1/admin/config", body: { key: "default_customer_sell_paise", value: String(sellNum) } },
      });
      toast.add({
        title: "Default container pricing updated",
        description: `Buy ₹${(buyNum / 100).toFixed(0)} · Sell ₹${(sellNum / 100).toFixed(0)} · Margin ₹${((sellNum - buyNum) / 100).toFixed(0)}`,
      });
      setBuyDraft(null);
      setSellDraft(null);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    } finally {
      setDefaultsBusy(false);
    }
  }

  const [marginDraft, setMarginDraft] = React.useState<string | null>(null);
  const [marginBusy, setMarginBusy] = React.useState(false);
  const [marginConfirm, setMarginConfirm] = React.useState(false);
  const marginValue = marginDraft ?? marginRow?.value ?? "0";
  const marginNum = Number(marginValue);
  const marginValid = /^\d+$/.test(marginValue) && marginNum >= 0 && marginNum <= 2000;
  const marginDirty = marginValue !== (marginRow?.value ?? "0");

  async function saveMargin() {
    setMarginBusy(true);
    try {
      await adminPatchServer({
        data: { path: "/v1/admin/config", body: { key: "platform_margin_paise", value: String(marginNum) } },
      });
      toast.add({
        title: "Platform margin updated",
        description: `₹${(marginNum / 100).toFixed(2)} per jar (audited)`,
      });
      setMarginDraft(null);
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    } finally {
      setMarginBusy(false);
    }
  }
  const [pendingSave, setPendingSave] = React.useState<ConfigRow | null>(null);
  const invalidate = useInvalidateAdmin();

  async function save(row: ConfigRow) {
    const value = drafts[row.key];
    if (value == null || value === row.value) return;
    setBusyKey(row.key);
    try {
      await adminPatchServer({ data: { path: "/v1/admin/config", body: { key: row.key, value } } });
      toast.add({ title: "Config updated", description: `${row.key} → ${value} (audited)` });
      setDrafts((d) => {
        const next = { ...d };
        delete next[row.key];
        return next;
      });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusyKey(null);
    }
  }

  return (
    <div className="flex flex-col gap-4">
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="text-xl leading-none">Default vendor container pricing</CardTitle>
          <CardDescription>
            Default Buy from Vendor and Sell to User rates (paise) prefilled when onboarding a new vendor. Admin margin
            is Sell − Buy for Shodasha-acquired customers.
          </CardDescription>
        </CardHeader>
        <CardContent className="flex flex-wrap items-end gap-3 py-4">
          <div className="flex flex-col gap-1">
            <span className="text-muted-foreground text-xs">Default Vendor Buy (paise)</span>
            <Input
              aria-label="Default vendor buy paise"
              className="h-9 w-40 tabular-nums"
              value={buyValue}
              disabled={defaultsBusy}
              onChange={(e) => setBuyDraft(e.target.value)}
            />
          </div>
          <div className="flex flex-col gap-1">
            <span className="text-muted-foreground text-xs">Default Customer Sell (paise)</span>
            <Input
              aria-label="Default customer sell paise"
              className="h-9 w-40 tabular-nums"
              value={sellValue}
              disabled={defaultsBusy}
              onChange={(e) => setSellDraft(e.target.value)}
            />
          </div>
          <span className="pb-2 text-muted-foreground text-sm tabular-nums">
            {defaultsValid
              ? `Buy ₹${(buyNum / 100).toFixed(0)} · Sell ₹${(sellNum / 100).toFixed(0)} · Margin ₹${((sellNum - buyNum) / 100).toFixed(0)}/jar`
              : "2000–10000 paise, Sell ≥ Buy"}
          </span>
          <Button
            size="sm"
            variant="outline"
            disabled={!defaultsDirty || !defaultsValid || defaultsBusy}
            onClick={() => void saveDefaults()}
          >
            {defaultsBusy ? "Saving..." : "Save defaults"}
          </Button>
        </CardContent>
      </Card>
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="text-xl leading-none">Platform margin (legacy fallback)</CardTitle>
          <CardDescription>
            Flat ₹ per jar added to the base rate only for Shodasha-acquired customers. Vendor-entered customers keep
            their vendor rates with no margin. 0 = off (max ₹20/jar). Every change is audit-logged.
          </CardDescription>
        </CardHeader>
        <CardContent className="flex flex-wrap items-end gap-3 py-4">
          <div className="flex flex-col gap-1">
            <span className="text-muted-foreground text-xs">Margin (paise per jar)</span>
            <Input
              aria-label="Platform margin paise per jar"
              className="h-9 w-40 tabular-nums"
              value={marginValue}
              disabled={marginBusy}
              onChange={(e) => setMarginDraft(e.target.value)}
            />
          </div>
          <span className="pb-2 text-muted-foreground text-sm tabular-nums">
            {marginValid ? `= ₹${(marginNum / 100).toFixed(2)} per jar` : "Enter 0–2000 paise"}
          </span>
          <Button
            size="sm"
            variant="outline"
            disabled={!marginDirty || !marginValid || marginBusy}
            onClick={() => setMarginConfirm(true)}
          >
            {marginBusy ? "Saving..." : "Save margin"}
          </Button>
        </CardContent>
      </Card>
      <TrackingPolicyCard />
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="text-xl leading-none">Config</CardTitle>
          <CardDescription>Rates, deposit and caps — every change is audit-logged server-side.</CardDescription>
        </CardHeader>
        <CardContent className="px-0 pb-4">
          {isError ? (
            <div className="flex items-center justify-between px-4 py-3 text-destructive text-sm">
              <span>{errorMessage(error)}</span>
              <Button size="sm" variant="outline" onClick={() => void refetch()}>
                Retry
              </Button>
            </div>
          ) : null}
          <Table className="**:data-[slot='table-cell']:px-4 **:data-[slot='table-head']:px-4">
            <TableHeader className="[&_tr]:border-t">
              <TableRow>
                <TableHead className="py-3">Key</TableHead>
                <TableHead className="py-3">Value</TableHead>
                <TableHead className="py-3">Unit</TableHead>
                <TableHead className="py-3">Effective</TableHead>
                <TableHead className="py-3">Updated</TableHead>
                <TableHead className="py-3 text-right">Save</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {isLoading ? (
                <TableRow>
                  <TableCell colSpan={6} className="h-24 text-center text-muted-foreground">
                    Loading configuration...
                  </TableCell>
                </TableRow>
              ) : rows.length > 0 ? (
                rows.map((r) => {
                  const val = drafts[r.key] ?? r.value;
                  const dirty = val !== r.value;
                  const isBusy = busyKey === r.key;
                  return (
                    <TableRow key={r.key} className="border-border/60">
                      <TableCell className="px-3 py-3 font-medium text-sm">{r.key}</TableCell>
                      <TableCell className="px-3 py-3">
                        <Input
                          className="h-8 w-40 tabular-nums"
                          value={val}
                          disabled={isBusy}
                          onChange={(e) => setDrafts((d) => ({ ...d, [r.key]: e.target.value }))}
                        />
                      </TableCell>
                      <TableCell className="px-3 py-3 text-muted-foreground text-xs">{unitFor(r.key)}</TableCell>
                      <TableCell className="px-3 py-3 text-muted-foreground text-sm">
                        {r.effective_from ?? "—"}
                      </TableCell>
                      <TableCell className="px-3 py-3 text-muted-foreground text-sm">
                        {r.updated_at ? dateTime(r.updated_at) : "—"}
                      </TableCell>
                      <TableCell className="px-3 py-3 text-right">
                        <Button
                          size="sm"
                          variant="outline"
                          disabled={!dirty || isBusy}
                          onClick={() => setPendingSave(r)}
                        >
                          {isBusy ? "Saving..." : "Save"}
                        </Button>
                      </TableCell>
                    </TableRow>
                  );
                })
              ) : (
                <TableRow>
                  <TableCell colSpan={6} className="h-24 text-center text-muted-foreground">
                    No config keys.
                  </TableCell>
                </TableRow>
              )}
            </TableBody>
          </Table>
        </CardContent>
      </Card>
      <ConfirmDialog
        open={marginConfirm}
        title="Save platform margin?"
        description={`Update platform margin to ₹${(marginNum / 100).toFixed(2)} per jar for Shodasha-acquired customers. Every config update is audit-logged.`}
        confirmLabel="Save margin"
        busy={marginBusy}
        onOpenChange={(open) => {
          if (!open) setMarginConfirm(false);
        }}
        onConfirm={() => {
          setMarginConfirm(false);
          void saveMargin();
        }}
      />
      <ConfirmDialog
        open={pendingSave !== null}
        title={pendingSave ? `Save config "${pendingSave.key}"?` : "Save config?"}
        description={
          pendingSave
            ? `Update "${pendingSave.key}" from "${pendingSave.value}" to "${drafts[pendingSave.key] ?? pendingSave.value}". Every config update is audit-logged.`
            : ""
        }
        confirmLabel="Save config"
        busy={pendingSave !== null && busyKey === pendingSave.key}
        onOpenChange={(open) => {
          if (!open) setPendingSave(null);
        }}
        onConfirm={() => {
          if (!pendingSave) return;
          const target = pendingSave;
          setPendingSave(null);
          void save(target);
        }}
      />
    </div>
  );
}
