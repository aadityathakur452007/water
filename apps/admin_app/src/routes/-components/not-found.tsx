import { Link, useRouterState } from "@tanstack/react-router";

import { Button } from "@/components/ui/button";

export function NotFound() {
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const homeTo = pathname.startsWith("/vendor") ? "/vendor" : "/";

  return (
    <div className="flex h-dvh flex-col items-center justify-center space-y-3 px-4 text-center">
      <h1 className="font-semibold text-2xl">Page not found.</h1>
      <p className="text-muted-foreground">The page you are looking for could not be found.</p>
      <Button nativeButton={false} variant="outline" className="min-h-11" render={<Link to={homeTo} replace />}>
        Go back home
      </Button>
    </div>
  );
}
