import * as React from "react";

import { createFileRoute } from "@tanstack/react-router";

import { Skeleton } from "@/components/ui/skeleton";

import { AlertsFeed } from "./-components/alerts-feed";
import { MetricCards } from "./-components/metric-cards";

const OrdersChart = React.lazy(() => import("./-components/orders-chart").then((m) => ({ default: m.OrdersChart })));
const PaymentSplit = React.lazy(() => import("./-components/payment-split").then((m) => ({ default: m.PaymentSplit })));
const OnTimeTrend = React.lazy(() => import("./-components/state-mix").then((m) => ({ default: m.OnTimeTrend })));

export const Route = createFileRoute("/(main)/dashboard/default")({
  component: Page,
});

function Page() {
  return (
    <div className="@container/main flex flex-col gap-4 md:gap-6">
      <MetricCards />
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <div className="lg:col-span-2">
          <React.Suspense fallback={<Skeleton className="h-72 w-full rounded-xl" />}>
            <OrdersChart />
          </React.Suspense>
        </div>
        <React.Suspense fallback={<Skeleton className="h-72 w-full rounded-xl" />}>
          <PaymentSplit />
        </React.Suspense>
      </div>
      <div className="grid grid-cols-1 gap-4 lg:grid-cols-3">
        <div className="lg:col-span-2">
          <React.Suspense fallback={<Skeleton className="h-64 w-full rounded-xl" />}>
            <OnTimeTrend />
          </React.Suspense>
        </div>
        <AlertsFeed />
      </div>
    </div>
  );
}
