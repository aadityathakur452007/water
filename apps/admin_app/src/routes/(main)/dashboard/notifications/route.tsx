import { createFileRoute } from "@tanstack/react-router";

import { NotificationsCenter } from "./-components/notifications";

export const Route = createFileRoute("/(main)/dashboard/notifications")({
  component: Page,
});

function Page() {
  return <NotificationsCenter />;
}
