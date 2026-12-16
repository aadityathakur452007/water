import { createFileRoute } from "@tanstack/react-router";

import { LiveFleetView } from "@/features/live-tracking";

export const Route = createFileRoute("/(main)/dashboard/live/")({
  component: Page,
});

function Page() {
  return <LiveFleetView />;
}
