import { createFileRoute } from "@tanstack/react-router";

import { ContentCms } from "./-components/content";

export const Route = createFileRoute("/(main)/dashboard/content")({
  component: Page,
});

function Page() {
  return <ContentCms />;
}
