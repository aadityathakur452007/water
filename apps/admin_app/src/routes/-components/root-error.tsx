import { type ErrorComponentProps, Link, useRouterState } from "@tanstack/react-router";

import { Button } from "@/components/ui/button";

export function RootError({ reset }: ErrorComponentProps) {
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const isVendor = pathname.startsWith("/vendor");
  const homeTo = isVendor ? "/vendor" : "/";

  return (
    <main className="flex min-h-dvh flex-col items-center justify-center gap-4 px-4 text-center">
      <div className="flex max-w-md flex-col gap-2">
        <h1 className="font-semibold text-2xl">Something went wrong.</h1>
        <p className="text-muted-foreground">
          An unexpected error occurred while loading this page. Try again or return home.
        </p>
      </div>
      <div className="flex flex-wrap justify-center gap-2">
        <Button onClick={reset} className="min-h-11">
          Try again
        </Button>
        <Button nativeButton={false} variant="outline" className="min-h-11" render={<Link to={homeTo} replace />}>
          {isVendor ? "Go to vendor home" : "Go back home"}
        </Button>
      </div>
    </main>
  );
}
