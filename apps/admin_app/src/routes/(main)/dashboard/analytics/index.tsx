import * as React from "react";

import { createFileRoute } from "@tanstack/react-router";

import { Skeleton } from "@/components/ui/skeleton";

import { KpiMatrix } from "./-components/kpi-matrix";
import { Leaderboards } from "./-components/leaderboards";

const OrdersChart = React.lazy(() =>
  import("../default/-components/orders-chart").then((m) => ({ default: m.OrdersChart })),
);
const OnTimeTrend = React.lazy(() =>
  import("../default/-components/state-mix").then((m) => ({ default: m.OnTimeTrend })),
);
const PaymentMixTrend = React.lazy(() =>
  import("./-components/payment-mix-trend").then((m) => ({ default: m.PaymentMixTrend })),
);

export const Route = createFileRoute("/(main)/dashboard/analytics/")({
  component: Page,
});

function Page() {
  return (
    <div className="@container/main flex flex-col gap-4 md:gap-6">
      <KpiMatrix />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-2">
        <React.Suspense fallback={<Skeleton className="h-72 w-full rounded-xl" />}>
          <OrdersChart />
        </React.Suspense>
        <React.Suspense fallback={<Skeleton className="h-72 w-full rounded-xl" />}>
          <PaymentMixTrend />
        </React.Suspense>
      </div>
      <React.Suspense fallback={<Skeleton className="h-64 w-full rounded-xl" />}>
        <OnTimeTrend />
      </React.Suspense>
      <Leaderboards />
    </div>
  );
}
