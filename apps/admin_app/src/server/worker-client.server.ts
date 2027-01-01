import { getCookie } from "@tanstack/react-start/server";

import { WorkerApiError, type WorkerEnvelope } from "./worker-errors";

export type WorkerBindingName = "WATER_API" | "WATER_API_STANDBY" | "OPS_API" | "OPS_API_STANDBY";

const _STANDBY_BINDING: Partial<Record<WorkerBindingName, WorkerBindingName>> = {
  WATER_API: "WATER_API_STANDBY",
  OPS_API: "OPS_API_STANDBY",
};

export async function analyticsToken(): Promise<string> {
  try {
    // @vite-ignore keeps the client bundle from resolving cloudflare:workers.
    const { env } = await import(/* @vite-ignore */ "cloudflare:workers");
    const envRecord = env as Record<string, unknown>;
    const raw = envRecord.CF_ANALYTICS_TOKEN;
    if (typeof raw === "string" && raw.trim()) return raw.trim();
  } catch {
    // Local Node/Vite fallback when not executing inside a Worker isolate.
  }
  const proc = (process.env.CF_ANALYTICS_TOKEN ?? process.env.VITE_CF_ANALYTICS_TOKEN ?? "").trim();
  return proc;
}

export function apiFailoverUrls(): string[] {
  const primary = apiUrl();
  const extra = (process.env.API_FAILOVER_URLS ?? "")
    .split(",")
    .map((s) => normalizeOrigin(s))
    .filter(Boolean);
  return [primary, ...extra.filter((u) => u !== primary)];
}

/**
 * Direct Worker-to-Worker call via Cloudflare service binding with standby failover.
 * Returns null in local `vite dev` so callers fall back to HTTP URLs.
 */
export async function bindingFetch(
  path: string,
  init: RequestInit,
  bindingName: WorkerBindingName = "WATER_API",
): Promise<Response | null> {
  try {
    // @vite-ignore keeps the client bundle from resolving cloudflare:workers.
    const { env } = await import(/* @vite-ignore */ "cloudflare:workers");
    const envRecord = env as Record<string, unknown>;
    const primary = envRecord[bindingName] as { fetch: typeof fetch } | undefined;
    const standbyName = _STANDBY_BINDING[bindingName];
    const standby = standbyName ? (envRecord[standbyName] as { fetch: typeof fetch } | undefined) : undefined;
    if (!primary && !standby) return null;
    if (primary) {
      try {
        const res = await primary.fetch(`https://worker.internal${path}`, init);
        if (res.status < 502 || !standby) return res;
      } catch (err) {
        if (!standby) throw err;
      }
    }
    if (standby) {
      return await standby.fetch(`https://worker.internal${path}`, init);
    }
    return null;
  } catch {
    return null;
  }
}

export type WorkerErrorShape = {
  error?: { code?: string; message?: string; trace_id?: string };
};

export function normalizeOrigin(rawValue: string): string {
  return rawValue.trim().replace(/\/+$/, "").replace(/\/v1$/, "");
}

let loggedApiHost = false;

export function apiUrl(): string {
  const raw = (process.env.API_URL ?? "http://127.0.0.1:8000").trim();
  const url = normalizeOrigin(raw);
  if (!loggedApiHost) {
    loggedApiHost = true;
    if (url !== raw) console.error(`[admin-auth] normalized API_URL ${raw} → ${url}`);
    else console.log(`[admin-auth] API_URL ${url}`);
  }
  return url;
}

export function opsApiUrl(): string {
  return normalizeOrigin(process.env.OPS_API_URL ?? process.env.API_URL ?? "http://127.0.0.1:8000");
}

export function apiMode(): "live" | "mock" {
  return process.env.API_MODE === "mock" ? "mock" : "live";
}

export function parseEnvelope<T>(raw: string, fallback: T): T | WorkerErrorShape {
  if (!raw) return fallback;
  try {
    return JSON.parse(raw) as T | WorkerErrorShape;
  } catch {
    return fallback;
  }
}

export async function callPublicEndpoint(
  path: string,
  body: unknown,
  headers: Record<string, string> | undefined,
  bindingName: WorkerBindingName,
  baseUrl: string,
  logTag = "worker-api",
): Promise<Response> {
  const init: RequestInit = {
    method: "POST",
    headers: { "content-type": "application/json", ...headers },
    body: JSON.stringify(body ?? {}),
    cache: "no-store",
    signal: AbortSignal.timeout(15_000),
  };
  const viaBinding = await bindingFetch(path, init, bindingName);
  if (viaBinding) {
    console.log(`[${logTag}] POST ${path} via ${bindingName} binding`);
    return viaBinding;
  }
  return fetch(`${baseUrl}${path}`, init);
}

const _d1BookmarkByToken = new Map<string, string>();

function _tokenBookmarkKey(token: string): string {
  return token.length <= 24 ? token : token.slice(-24);
}

function _rememberBookmark(token: string, res: Response): void {
  const bm = res.headers.get("x-d1-bookmark")?.trim();
  if (!bm || !token) return;
  if (_d1BookmarkByToken.size >= 1024) _d1BookmarkByToken.clear();
  _d1BookmarkByToken.set(_tokenBookmarkKey(token), bm);
}

export async function executeAuthedFetch(opts: {
  path: string;
  method: "GET" | "POST" | "PATCH" | "PUT";
  body?: unknown;
  extraHeaders?: Record<string, string>;
  bindingName: WorkerBindingName;
  baseUrl: string;
  cookieNames: string[];
  tokenOverride?: string;
  logTag: string;
  retry5xx?: boolean;
}): Promise<Response> {
  const token = opts.tokenOverride ?? opts.cookieNames.map((n) => getCookie(n)).find(Boolean) ?? "";
  const buildInit = (): RequestInit => {
    const bm = token ? _d1BookmarkByToken.get(_tokenBookmarkKey(token)) : undefined;
    const init: RequestInit = {
      method: opts.method,
      headers: {
        "content-type": "application/json",
        authorization: `Bearer ${token}`,
        ...(bm ? { "X-D1-Bookmark": bm } : {}),
        ...opts.extraHeaders,
      },
      cache: "no-store",
      signal: AbortSignal.timeout(15_000),
    };
    if (opts.method !== "GET") init.body = JSON.stringify(opts.body ?? {});
    return init;
  };

  const urls = apiFailoverUrls();
  const baseIdxFallback = Math.max(0, urls.indexOf(opts.baseUrl));
  const orderedUrls = [opts.baseUrl, ...urls.filter((u) => u !== opts.baseUrl)];
  void baseIdxFallback;
  const maxAttempts = opts.retry5xx && opts.method === "GET" ? Math.max(3, orderedUrls.length) : 1;
  for (let attempt = 1; attempt <= maxAttempts; attempt++) {
    const targetUrl = orderedUrls[(attempt - 1) % orderedUrls.length] ?? opts.baseUrl;
    try {
      const init = buildInit();
      const viaBinding = await bindingFetch(opts.path, init, opts.bindingName);
      const res = viaBinding ?? (await fetch(`${targetUrl}${opts.path}`, init));
      if (viaBinding) {
        console.log(`[${opts.logTag}] ${opts.method} ${opts.path} via ${opts.bindingName} binding`);
      }
      _rememberBookmark(token, res);
      if (res.status >= 500 && attempt < maxAttempts) {
        await new Promise((r) => setTimeout(r, attempt * 200));
        continue;
      }
      return res;
    } catch (err) {
      if (attempt >= maxAttempts) throw err;
      await new Promise((r) => setTimeout(r, attempt * 200));
    }
  }
  throw new WorkerApiError(502, "SERVER", `${opts.method} ${opts.path} failed`);
}

export async function fetchEnvelopeWithRefresh(opts: {
  path: string;
  method: "GET" | "POST" | "PATCH" | "PUT";
  body?: unknown;
  extraHeaders?: Record<string, string>;
  bindingName: WorkerBindingName;
  baseUrl: string;
  cookieNames: string[];
  logTag: string;
  retry5xx?: boolean;
  refresh: () => Promise<{ access: string; refresh: string } | null>;
  storeRotated?: (pair: { access: string; refresh: string }) => Promise<void>;
  makeError: (status: number, code: string, message: string, traceId: string) => Error;
}): Promise<WorkerEnvelope> {
  let res = await executeAuthedFetch(opts);
  if (res.status === 401) {
    const pair = await opts.refresh();
    if (pair) {
      if (opts.storeRotated) await opts.storeRotated(pair);
      res = await executeAuthedFetch({ ...opts, tokenOverride: pair.access });
    }
  }
  const text = await res.text().catch(() => "");
  if (!res.ok) {
    const err = parseEnvelope<WorkerErrorShape>(text, {}) as WorkerErrorShape;
    console.error(`[${opts.logTag}] ${opts.method} ${opts.path} → ${res.status} ${err.error?.code ?? "SERVER"}`);
    throw opts.makeError(
      res.status,
      err.error?.code ?? "SERVER",
      err.error?.message ?? `${opts.method} ${opts.path} failed`,
      err.error?.trace_id ?? "",
    );
  }
  return parseEnvelope(text, {}) as unknown as WorkerEnvelope;
}
