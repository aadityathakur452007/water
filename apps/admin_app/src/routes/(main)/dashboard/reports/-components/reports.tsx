import * as React from "react";

import { Download, FileSpreadsheet } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";
import { toast } from "@/components/ui/toast";
import { errorMessage } from "@/hooks/use-admin-api";
import { adminDownloadCsvServer } from "@/server/admin-api";

type ReportSpec = {
  key: string;
  title: string;
  description: string;
  columns: string;
};

const REPORTS: ReportSpec[] = [
  {
    key: "orders",
    title: "Orders & Margins Report",
    description: "Order-level water bill, platform margin, payment mode/status, and delivery state.",
    columns: "order_id, date, customer, vendor, jars, mode, status, total_inr, margin_inr",
  },
  {
    key: "payments",
    title: "Payments & Transactions Report",
    description: "Every UPI and cash payment record with provider references and verified status.",
    columns: "payment_id, order_id, method, status, amount_inr, provider_ref, customer",
  },
  {
    key: "revenue_commission",
    title: "Daily Revenue & Commission",
    description: "Daily delivered gross revenue split by vendor share, platform commission, COD & UPI.",
    columns: "date, delivered_orders, jars_delivered, gross_inr, vendor_share_inr, commission_inr",
  },
  {
    key: "custody_dues",
    title: "Jar Custody & Outstanding Dues",
    description: "Customer jar holdings, net refundable deposit held, and unpaid dues balance.",
    columns: "customer_id, name, phone, assigned_vendor, is_office, jars_held, deposit_held_inr, dues_inr",
  },
  {
    key: "vendor_settlement",
    title: "Vendor Cash & Settlement",
    description: "Vendor delivered stops, cash in hand, and COD platform commission owed in range.",
    columns: "vendor_id, vendor_name, phone, active, delivered_stops, cash_in_hand_inr, cod_commission_owed_inr",
  },
];

function todayIstIso(offsetDays = 0): string {
  const now = new Date(Date.now() + 5.5 * 3600 * 1000 + offsetDays * 86_400 * 1000);
  return now.toISOString().slice(0, 10);
}

export function Reports() {
  const [fromDate, setFromDate] = React.useState(() => todayIstIso(-30));
  const [toDate, setToDate] = React.useState(() => todayIstIso(0));
  const [busyKey, setBusyKey] = React.useState<string | null>(null);

  async function download(reportKey: string) {
    setBusyKey(reportKey);
    try {
      const qs = new URLSearchParams({ from: fromDate, to: toDate }).toString();
      const csv = await adminDownloadCsvServer({ data: { path: `/v1/admin/reports/${reportKey}/export?${qs}` } });
      const blob = new Blob([csv], { type: "text/csv;charset=utf-8;" });
      const url = URL.createObjectURL(blob);
      const a = document.createElement("a");
      a.href = url;
      a.download = `shodasha-${reportKey}-${fromDate}-to-${toDate}.csv`;
      document.body.appendChild(a);
      a.click();
      a.remove();
      URL.revokeObjectURL(url);
      toast.add({ title: "Report exported", description: `Downloaded ${reportKey} CSV (${fromDate} to ${toDate}).` });
    } catch (err) {
      toast.add({ title: "Export failed", description: errorMessage(err), type: "error" });
    } finally {
      setBusyKey(null);
    }
  }

  return (
    <div className="flex flex-col gap-6">
      <Card>
        <CardHeader className="border-b">
          <CardTitle className="flex items-center gap-2 text-xl leading-none">
            <FileSpreadsheet className="size-5 text-primary" /> Business Reports & Exports
          </CardTitle>
          <CardDescription>
            Generate audit-safe CSV spreadsheets on demand without waiting for engineering or ops teams.
          </CardDescription>
        </CardHeader>
        <CardContent className="flex flex-wrap items-end gap-4 pt-4">
          <div className="grid gap-1.5">
            <Label htmlFor="rep-from">From date</Label>
            <Input id="rep-from" type="date" value={fromDate} onChange={(e) => setFromDate(e.target.value)} className="w-44" />
          </div>
          <div className="grid gap-1.5">
            <Label htmlFor="rep-to">To date</Label>
            <Input id="rep-to" type="date" value={toDate} onChange={(e) => setToDate(e.target.value)} className="w-44" />
          </div>
          <div className="flex flex-wrap gap-2">
            <Button
              type="button"
              size="sm"
              variant="outline"
              onClick={() => {
                setFromDate(todayIstIso(-7));
                setToDate(todayIstIso(0));
              }}
            >
              Last 7 days
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              onClick={() => {
                setFromDate(todayIstIso(-30));
                setToDate(todayIstIso(0));
              }}
            >
              Last 30 days
            </Button>
            <Button
              type="button"
              size="sm"
              variant="outline"
              onClick={() => {
                const today = todayIstIso(0);
                setFromDate(`${today.slice(0, 8)}01`);
                setToDate(today);
              }}
            >
              This month
            </Button>
          </div>
        </CardContent>
      </Card>

      <div className="grid gap-4 md:grid-cols-2 xl:grid-cols-3">
        {REPORTS.map((r) => (
          <Card key={r.key} className="flex flex-col justify-between">
            <CardHeader>
              <CardTitle className="text-base">{r.title}</CardTitle>
              <CardDescription>{r.description}</CardDescription>
            </CardHeader>
            <CardContent className="flex flex-col gap-4">
              <div className="rounded-md bg-muted px-3 py-2 text-xs text-muted-foreground">
                Columns: {r.columns}
              </div>
              <Button
                onClick={() => void download(r.key)}
                disabled={busyKey !== null}
                variant="default"
                className="w-full"
              >
                <Download className="size-4" />
                {busyKey === r.key ? "Preparing CSV..." : "Download CSV"}
              </Button>
            </CardContent>
          </Card>
        ))}
      </div>
    </div>
  );
}
