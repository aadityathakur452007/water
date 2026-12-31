import { createFileRoute } from "@tanstack/react-router";

import { Reports } from "./-components/reports";

export const Route = createFileRoute("/(main)/dashboard/reports")({
  component: Page,
});

function Page() {
  return <Reports />;
}
