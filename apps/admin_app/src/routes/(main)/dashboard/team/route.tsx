import { createFileRoute } from "@tanstack/react-router";

import { Team } from "./-components/team";

export const Route = createFileRoute("/(main)/dashboard/team")({
  component: Page,
});

function Page() {
  return <Team />;
}
