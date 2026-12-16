import { createFileRoute, Link } from "@tanstack/react-router";

import { Button } from "@/components/ui/button";

export const Route = createFileRoute("/(main)/dashboard/$")({
  component: DashboardNotFound,
});

function DashboardNotFound() {
  return (
    <div className="flex h-full min-h-[50vh] flex-col items-center justify-center space-y-3 text-center">
      <h1 className="font-semibold text-2xl">Page not found</h1>
      <p className="max-w-md text-muted-foreground text-sm">This dashboard route does not exist or has moved.</p>
      <Button nativeButton={false} variant="outline" render={<Link to="/dashboard" replace />}>
        Return to dashboard
      </Button>
    </div>
  );
}
