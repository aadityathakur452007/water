import { parseISO } from "date-fns";
import { Bar, BarChart, CartesianGrid, XAxis, YAxis } from "recharts";

import { Card, CardContent, CardDescription, CardHeader, CardTitle } from "@/components/ui/card";
import { type ChartConfig, ChartContainer, ChartTooltip, ChartTooltipContent } from "@/components/ui/chart";
import type { VendorDetail } from "@/lib/admin-types";
import { num } from "@/lib/money";

const jarsConfig = {
  jars: { label: "Route jars", color: "var(--chart-1)" },
  counter_jars: { label: "Guest/extra jars", color: "var(--chart-2)" },
} satisfies ChartConfig;

type VendorChartsProps = {
  dailySeries?: VendorDetail["daily_series"];
  customerSummary?: VendorDetail["customer_summary"];
};

export function VendorCharts({ dailySeries = [], customerSummary }: VendorChartsProps) {
  const origin = customerSummary ?? {
    total: 0,
    vendor_entered: 0,
    vendor_offline: 0,
    vendor_claimed: 0,
    app_assigned: 0,
  };
  const maxOrigin = Math.max(origin.vendor_offline, origin.vendor_claimed, origin.app_assigned, 1);
  const originRows = [
    { label: "Vendor-entered · offline", value: origin.vendor_offline },
    { label: "Vendor-entered · claimed app", value: origin.vendor_claimed },
    { label: "Shodasha app signup", value: origin.app_assigned },
  ];

  return (
    <div className="grid gap-4 lg:grid-cols-3">
      <Card className="lg:col-span-2">
        <CardHeader>
          <CardTitle>Jars delivered · last 30 days</CardTitle>
          <CardDescription>Route deliveries plus guest/extra counter sales, from D1 daily aggregates</CardDescription>
        </CardHeader>
        <CardContent>
          {dailySeries.length ? (
            <ChartContainer config={jarsConfig} className="aspect-auto h-64 w-full">
              <BarChart data={dailySeries} margin={{ top: 0 }}>
                <CartesianGrid vertical={false} strokeOpacity={0.5} />
                <XAxis
                  dataKey="date"
                  tickLine={false}
                  axisLine={false}
                  tickMargin={8}
                  minTickGap={48}
                  tickFormatter={(value) =>
                    parseISO(value).toLocaleDateString("en-US", { month: "short", day: "numeric" })
                  }
                />
                <YAxis tickLine={false} axisLine={false} width={32} />
                <ChartTooltip
                  cursor={false}
                  content={
                    <ChartTooltipContent
                      indicator="dot"
                      labelFormatter={(value) =>
                        parseISO(String(value)).toLocaleDateString("en-US", {
                          day: "numeric",
                          month: "long",
                          year: "numeric",
                        })
                      }
                    />
                  }
                />
                <Bar dataKey="jars" stackId="jars" fill="var(--color-jars)" radius={[0, 0, 0, 0]} />
                <Bar dataKey="counter_jars" stackId="jars" fill="var(--color-counter_jars)" radius={[4, 4, 0, 0]} />
              </BarChart>
            </ChartContainer>
          ) : (
            <p className="py-10 text-center text-muted-foreground text-sm">No deliveries in the last 30 days.</p>
          )}
        </CardContent>
      </Card>

      <Card>
        <CardHeader>
          <CardTitle>Customer origin</CardTitle>
          <CardDescription>{`${num(origin.total)} customers assigned to this vendor`}</CardDescription>
        </CardHeader>
        <CardContent className="flex flex-col gap-3">
          {originRows.map((row) => (
            <div key={row.label} className="flex flex-col gap-1.5">
              <div className="flex items-baseline justify-between text-sm">
                <span className="text-muted-foreground">{row.label}</span>
                <span className="font-medium tabular-nums">{num(row.value)}</span>
              </div>
              <div className="h-2 w-full rounded-full bg-muted">
                <div
                  className="h-2 rounded-full bg-primary"
                  style={{ width: `${Math.round((row.value / maxOrigin) * 100)}%` }}
                />
              </div>
            </div>
          ))}
        </CardContent>
      </Card>
    </div>
  );
}
