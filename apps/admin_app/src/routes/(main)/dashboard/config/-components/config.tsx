import * as React from "react";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Table, TableBody, TableCell, TableHead, TableHeader, TableRow } from "@/components/ui/table";
import { toast } from "@/components/ui/toast";
import { errorMessage, useAdminQuery, useInvalidateAdmin } from "@/hooks/use-admin-api";
import type { ConfigRow, Page } from "@/lib/admin-types";
import { dateTime } from "@/lib/money";
import { adminPostServer } from "@/server/admin-api";

/** Per-key unit labels (the old "paise unless noted" header hid money-traps). */
function unitFor(key: string): string {
  if (
    key === "refill" ||
    key === "container" ||
    key === "deposit" ||
    key === "cap" ||
    key === "damage" ||
    key === "cod_max" ||
    key === "cod_cap" ||
    key === "rate_min" ||
    key === "rate_max" ||
    key.endsWith("_paise")
  ) {
    return "paise (₹ = ÷100)";
  }
  if (key.endsWith("_enabled") || key.startsWith("access_code_")) return "flag (0/1)";
  if (key === "hold_block_limit" || key === "daily_jar_limit") return "jars";
  if (key.includes("ttl") || key.includes("minutes")) return "minutes";
  return "text";
}

const INT_CONFIG_BOUNDS: Record<string, [number, number]> = {
  refill: [2500, 10000],
  container: [2500, 10000],
  deposit: [0, 100000],
  cap: [0, 5000],
  damage: [0, 200000],
  cod_max: [10000, 1000000],
  cod_cap: [10000, 1000000],
  hold_block_limit: [1, 50],
  rate_min: [2500, 10000],
  rate_max: [2500, 10000],
  daily_jar_limit: [1, 100],
  custody_watch_paise: [0, 10000000],
};

function validateConfigDraft(key: string, raw: string | undefined): string | null {
  if (raw == null) return null;
  const trimmed = raw.trim();
  if (key.endsWith("_enabled") || key.startsWith("access_code_")) {
    return trimmed === "0" || trimmed === "1" ? null : "Must be 0 or 1";
  }
  const bounds = INT_CONFIG_BOUNDS[key];
  if (bounds) {
    if (!/^\d+$/.test(trimmed)) return `Integer ${bounds[0]}–${bounds[1]}`;
    const n = Number(trimmed);
    if (n < bounds[0] || n > bounds[1]) return `Must be ${bounds[0]}–${bounds[1]}`;
  }
  return trimmed.length === 0 ? "Value required" : null;
}

export function Config() {
  const { data } = useAdminQuery<Page<ConfigRow>>("/v1/admin/config");
  const rows = data?.data ?? [];
  const [drafts, setDrafts] = React.useState<Record<string, string>>({});
  const invalidate = useInvalidateAdmin();

  async function save(row: ConfigRow) {
    const value = drafts[row.key]?.trim();
    if (value == null || value === row.value) return;
    const err = validateConfigDraft(row.key, value);
    if (err) {
      toast.add({ title: "Invalid config value", description: `${row.key}: ${err}`, type: "error" });
      return;
    }
    try {
      await adminPostServer({ data: { path: "/v1/admin/config", body: { key: row.key, value } } });
      toast.add({ title: "Config updated", description: `${row.key} → ${value} (audited)` });
      invalidate("/v1/admin");
    } catch (err) {
      toast.add({ title: "Update failed", description: errorMessage(err), type: "error" });
    }
  }

  return (
    <Card>
      <CardHeader className="border-b">
        <CardTitle className="text-xl leading-none">Config</CardTitle>
        <CardDescription>
          Rates (₹25–₹100 = 2500–10000 paise), deposit and caps — every change is audit-logged server-side.
        </CardDescription>
      </CardHeader>
      <CardContent className="px-0 pb-4">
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
            {rows.map((r) => {
              const draft = drafts[r.key];
              const validationErr = validateConfigDraft(r.key, draft);
              return (
                <TableRow key={r.key} className="border-border/60">
                  <TableCell className="px-3 py-3 font-medium text-sm">{r.key}</TableCell>
                  <TableCell className="px-3 py-3">
                    <div className="flex flex-col gap-1">
                      <Input
                        className="h-8 w-40 tabular-nums"
                        defaultValue={r.value}
                        aria-invalid={Boolean(validationErr)}
                        onChange={(e) => setDrafts((d) => ({ ...d, [r.key]: e.target.value }))}
                      />
                      {validationErr ? <span className="text-destructive text-xs">{validationErr}</span> : null}
                    </div>
                  </TableCell>
                  <TableCell className="px-3 py-3 text-muted-foreground text-xs">{unitFor(r.key)}</TableCell>
                  <TableCell className="px-3 py-3 text-muted-foreground text-sm">{r.effective_from ?? "—"}</TableCell>
                  <TableCell className="px-3 py-3 text-muted-foreground text-sm">
                    {r.updated_at ? dateTime(r.updated_at) : "—"}
                  </TableCell>
                  <TableCell className="px-3 py-3 text-right">
                    <Button
                      size="sm"
                      variant="outline"
                      disabled={Boolean(validationErr) || draft == null || draft.trim() === r.value}
                      onClick={() => void save(r)}
                    >
                      Save
                    </Button>
                  </TableCell>
                </TableRow>
              );
            })}
            {rows.length === 0 ? (
              <TableRow>
                <TableCell colSpan={5} className="h-24 text-center text-muted-foreground">
                  No config keys.
                </TableCell>
              </TableRow>
            ) : null}
          </TableBody>
        </Table>
      </CardContent>
    </Card>
  );
}
