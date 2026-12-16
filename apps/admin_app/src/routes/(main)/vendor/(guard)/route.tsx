import { useQueryClient } from "@tanstack/react-query";
import { createFileRoute, Link, Outlet, redirect, useRouter, useRouterState } from "@tanstack/react-router";

import { cn } from "cn";
import { LogOut, MessageCircle } from "lucide-react";

import { Button } from "@/components/ui/button";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { vendorMeServer } from "@/server/vendor-api";
import { hasVendorSessionServer, logoutVendorServer, refreshVendorSessionServer } from "@/server/vendor-session";

const NAV = [
  { to: "/vendor", label: "Overview" },
  { to: "/vendor/route", label: "Route" },
  { to: "/vendor/collections", label: "Collections" },
  { to: "/vendor/payouts", label: "Payouts" },
  { to: "/vendor/deposits", label: "Deposits" },
  { to: "/vendor/support", label: "Support" },
  { to: "/vendor/profile", label: "Profile" },
] as const;

function VendorNotFound() {
  return (
    <Card>
      <CardHeader>
        <CardTitle>Page not found</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-3 text-sm">
        <p className="text-muted-foreground">That vendor section does not exist.</p>
        <div>
          <Link to="/vendor" className="underline">
            Back to Vendor Overview
          </Link>
        </div>
      </CardContent>
    </Card>
  );
}

function VendorRouteError({ error }: { error: unknown }) {
  return (
    <Card>
      <CardHeader>
        <CardTitle>Could not load vendor page</CardTitle>
      </CardHeader>
      <CardContent className="flex flex-col gap-3 text-sm">
        <p className="text-destructive">{error instanceof Error ? error.message : "Unexpected error"}</p>
        <div>
          <Link to="/vendor" className="underline">
            Back to Vendor Overview
          </Link>
        </div>
      </CardContent>
    </Card>
  );
}

/**
 * Vendor guard shell — server-side session & role gate + isolated vendor cache.
 */
export const Route = createFileRoute("/(main)/vendor/(guard)")({
  loader: async () => {
    const { authed } = await hasVendorSessionServer();
    if (!authed) {
      const pair = await refreshVendorSessionServer();
      if (!pair) {
        throw redirect({ to: "/vendor/login", replace: true });
      }
    }
    const me = await vendorMeServer();
    if ("error" in me) {
      if (me.error === "unauth") {
        throw redirect({ to: "/vendor/login", replace: true });
      }
      return { networkWarning: true };
    }
    if (me.role !== "vendor") {
      throw redirect({ to: "/vendor/login", search: { reason: "denied" } as never, replace: true });
    }
    return { networkWarning: false };
  },
  notFoundComponent: VendorNotFound,
  errorComponent: VendorRouteError,
  component: VendorLayout,
});

function VendorLayout() {
  const pathname = useRouterState({ select: (s) => s.location.pathname });
  const router = useRouter();
  const qc = useQueryClient();

  async function handleLogout() {
    await logoutVendorServer();
    qc.clear();
    await router.navigate({ to: "/vendor/login", replace: true });
  }

  return (
    <div className="mx-auto flex w-full max-w-screen-lg flex-col gap-4 p-4 md:p-6">
      <header className="flex flex-col gap-2">
        <div className="flex flex-wrap items-center justify-between gap-2">
          <p className="font-semibold text-lg leading-none">Shodasha Vendor</p>
          <div className="flex items-center gap-2">
            <a
              href="https://wa.me/917828442476"
              target="_blank"
              rel="noreferrer"
              className="inline-flex min-h-11 items-center gap-1.5 rounded-md border border-emerald-500/30 bg-emerald-50 px-3 py-1.5 font-medium text-emerald-700 text-xs hover:opacity-85 focus-visible:outline-2 focus-visible:outline-ring focus-visible:outline-offset-2 md:min-h-8 dark:bg-emerald-950/40 dark:text-emerald-400"
            >
              <MessageCircle className="size-3.5" />
              <span>Admin WhatsApp</span>
            </a>
            <Button
              variant="ghost"
              size="sm"
              onClick={() => void handleLogout()}
              className="min-h-11 px-3 text-muted-foreground text-xs hover:text-destructive md:min-h-8"
            >
              <LogOut className="mr-1 size-3.5" />
              Logout
            </Button>
          </div>
        </div>
        <nav aria-label="Vendor sections" className="flex gap-1 overflow-x-auto border-b pb-1">
          {NAV.map((item) => {
            const active =
              item.to === "/vendor" ? pathname === "/vendor" || pathname === "/vendor/" : pathname.startsWith(item.to);
            return (
              <Link
                key={item.to}
                to={item.to}
                className={cn(
                  "inline-flex min-h-11 shrink-0 items-center rounded-md px-3 py-2 text-sm md:min-h-9",
                  "focus-visible:outline-2 focus-visible:outline-ring focus-visible:outline-offset-2",
                  active ? "bg-muted font-medium text-foreground" : "text-muted-foreground hover:text-foreground",
                )}
                aria-current={active ? "page" : undefined}
              >
                {item.label}
              </Link>
            );
          })}
        </nav>
      </header>
      <Outlet />
    </div>
  );
}
