import { createServerFn } from "@tanstack/react-start";

import { refreshVendorSessionServer, VENDOR_REFRESH_COOKIE, VENDOR_SESSION_COOKIE } from "./vendor-session";
import { WorkerApiError, type WorkerEnvelope } from "./worker-errors";

export class VendorApiError extends WorkerApiError {}

export type VendorEnvelope = WorkerEnvelope;

const VENDOR_COOKIES = [VENDOR_SESSION_COOKIE];

export const vendorMeServer = createServerFn({ method: "GET" }).handler(
  async (): Promise<{ id: string; role: string } | { error: "unauth" | "network" }> => {
    const wc = await import("./worker-client.server");
    if (wc.apiMode() === "mock") return { id: "vendor-mock", role: "vendor" };
    try {
      let res = await wc.executeAuthedFetch({
        path: "/v1/auth/me",
        method: "GET",
        bindingName: "OPS_API",
        baseUrl: wc.opsApiUrl(),
        cookieNames: VENDOR_COOKIES,
        logTag: "vendor-api",
        retry5xx: true,
      });
      if (res.status === 401) {
        const pair = await refreshVendorSessionServer();
        if (pair) {
          res = await wc.executeAuthedFetch({
            path: "/v1/auth/me",
            method: "GET",
            bindingName: "OPS_API",
            baseUrl: wc.opsApiUrl(),
            cookieNames: VENDOR_COOKIES,
            tokenOverride: pair.access,
            logTag: "vendor-api",
            retry5xx: true,
          });
        }
      }
      if (res.status === 401 || res.status === 403) return { error: "unauth" };
      if (!res.ok) return { error: "network" };
      const body = (await res.json().catch(() => null)) as { user?: { id?: string; role?: string } } | null;
      if (!body?.user?.id || typeof body.user.role !== "string") return { error: "unauth" };
      return { id: body.user.id, role: body.user.role };
    } catch {
      return { error: "network" };
    }
  },
);

export const vendorGetServer = createServerFn({ method: "GET" })
  .validator((input: { path: string }) => input)
  .handler(async ({ data }): Promise<VendorEnvelope> => {
    const { path } = data;
    if (!path.startsWith("/v1/vendor/")) {
      throw new VendorApiError(400, "VALIDATION", "path must be a vendor /v1 path");
    }
    const wc = await import("./worker-client.server");
    if (wc.apiMode() === "mock") {
      const { resolveFixture } = await import("#/data/admin/mock-resolver");
      return resolveFixture(path, "GET") as unknown as VendorEnvelope;
    }
    return wc.fetchEnvelopeWithRefresh({
      path,
      method: "GET",
      bindingName: "OPS_API",
      baseUrl: wc.opsApiUrl(),
      cookieNames: VENDOR_COOKIES,
      logTag: "vendor-api",
      retry5xx: true,
      refresh: () => refreshVendorSessionServer(),
      storeRotated: async (pair) => {
        const sc = await import("./session-core.server");
        sc.setSessionCookies(VENDOR_SESSION_COOKIE, VENDOR_REFRESH_COOKIE, pair.access, pair.refresh);
      },
      makeError: (s, c, m, t) => new VendorApiError(s, c, m, t),
    });
  });

function vendorWriteAllowed(path: string): boolean {
  if (
    path.startsWith("/v1/vendor/stops/") &&
    (path.endsWith("/triple") ||
      path.endsWith("/pod") ||
      path.endsWith("/cash") ||
      path.endsWith("/fail") ||
      path.endsWith("/assign-rider") ||
      path.endsWith("/cancel-otp"))
  ) {
    return true;
  }
  if (path.startsWith("/v1/vendor/placed/") && path.endsWith("/accept")) {
    return true;
  }
  if (path.startsWith("/v1/vendor/extra-requests/") && path.endsWith("/decide")) {
    return true;
  }
  if (
    path === "/v1/vendor/sync" ||
    path === "/v1/vendor/duty" ||
    path === "/v1/vendor/profile" ||
    path === "/v1/vendor/slots" ||
    path === "/v1/vendor/leaves" ||
    path === "/v1/vendor/stockout" ||
    path === "/v1/vendor/daily-sheet/commit" ||
    path.startsWith("/v1/vendor/customers") ||
    path.startsWith("/v1/vendor/riders")
  ) {
    return true;
  }
  if (path.startsWith("/v1/complaints/") && path.endsWith("/verify")) return true;
  if (path.startsWith("/v1/quality/") && path.endsWith("/vendor-check")) return true;
  return false;
}

export const vendorPostServer = createServerFn({ method: "POST" })
  .validator(
    (input: { path: string; body?: unknown; method?: "POST" | "PATCH" | "PUT"; idempotencyKey?: string }) => input,
  )
  .handler(async ({ data }): Promise<VendorEnvelope> => {
    const { path, body, method = "POST", idempotencyKey } = data;
    if (!vendorWriteAllowed(path)) {
      throw new VendorApiError(400, "VALIDATION", "path is not a vendor-writable /v1 path");
    }
    const wc = await import("./worker-client.server");
    if (wc.apiMode() === "mock") {
      const { resolveFixture } = await import("#/data/admin/mock-resolver");
      return resolveFixture(path, method === "PUT" ? "POST" : method, body) as unknown as VendorEnvelope;
    }
    return wc.fetchEnvelopeWithRefresh({
      path,
      method,
      body,
      extraHeaders: idempotencyKey ? { "Idempotency-Key": idempotencyKey } : undefined,
      bindingName: "OPS_API",
      baseUrl: wc.opsApiUrl(),
      cookieNames: VENDOR_COOKIES,
      logTag: "vendor-api",
      refresh: () => refreshVendorSessionServer(),
      storeRotated: async (pair) => {
        const sc = await import("./session-core.server");
        sc.setSessionCookies(VENDOR_SESSION_COOKIE, VENDOR_REFRESH_COOKIE, pair.access, pair.refresh);
      },
      makeError: (s, c, m, t) => new VendorApiError(s, c, m, t),
    });
  });
