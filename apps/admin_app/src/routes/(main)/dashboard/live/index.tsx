import * as React from "react";

import { createFileRoute } from "@tanstack/react-router";

import { Skeleton } from "@/components/ui/skeleton";

const LiveFleetView = React.lazy(() => import("@/features/live-tracking").then((m) => ({ default: m.LiveFleetView })));

export const Route = createFileRoute("/(main)/dashboard/live/")({
  component: Page,
});

function Page() {
  return (
    <React.Suspense fallback={<Skeleton className="h-[520px] w-full rounded-xl" />}>
      <LiveFleetView />
    </React.Suspense>
  );
}
