# Security Pentest Report — ZAP + MobSF + SafeLine→Cloudflare (`065-security-pentest-zap-mobsf-safeline`, 2026-12-31)

Spec: `Feature_docs/security-pentest-zap-mobsf-safeline/spec.md` (ADR-353).
Skills: `security-audit`, `ssdlc`, `investigate-first`, `find-skills`.
Owner decisions: prod scanning authorized (no users today, throttled + destructive
paths excluded), **Cloudflare (not SafeLine) as the production firewall**,
fix-and-rescan-clean in-branch, fresh release APKs for MobSF.

**Status: fixes implemented + locally verified in this branch. NOT deployed.**
Production takes effect only after merge → gradual deploy (existing
`deploy-gradual.yml` pipeline) + next release APKs. Re-run the ZAP baseline after
deploy to prove prod headers (script retained in scratch, see Evidence).

## What actually ran (senior-standard paths, not hand-rolled guesses)

| Track | Documented path used | Result |
|---|---|---|
| ZAP passive baseline (prod gateway + admin) | ZAP 2.17.1 native daemon (loopback, JBR JDK; Docker image blocked by corrupted containerd store), zapv2 client, contexts per host, GET seeds from **locally generated** OpenAPI (224 paths), spider + passive scan | Gateway: 109 alerts (2 unique). Admin: 101 (7 unique). See `baseline-summary.txt` |
| ZAP active scan (prod gateway) | Same daemon; context exclusions for payouts/refunds/config/access-codes/temp-password/reviews; 150 ms delay, 2 threads/host, max-duration caps; unauthenticated | **100% complete: 86 alerts, 0 Medium+, 0 injection/XSS.** Only HSTS (fixed below) + cache-control informational |
| MobSF | Upstream flow is Docker server `upload→scan→report_json`; host Docker is corrupted, and pip `mobsfscan 1.2.0` is source-only (returns `{}` on APKs — proven). Substituted documented fallback: `aapt2` badging/manifest + `libapp.so` strings audit on the 3 fresh arm64 release APKs | No scanner-confirmed findings; manual-audit findings F-C1…F-S4 (agent report in scratch `mobsf-agent\mobsf-findings.md`) |
| SafeLine | Upstream catalogue extracted from README/compose/docs (owner pivoted prod to Cloudflare mid-run; stack was torn down, nothing deployed) | Translation table → gateway WAF (implemented) + ready CF zone ruleset (§Cloudflare below) |

Authenticated ZAP active scanning (admin/vendor/rider contexts) did **not** run:
no staging dummy credentials were provisioned. Unauthenticated active surface is
clean; authenticated authz remains covered by the existing pytest authz suites +
the Nov-2026 harness (`security-audit/pentest/`). Recorded as needs-validation.

## Confirmed findings → fixed in this branch

### F1 — Backend responses lacked HSTS/nosniff (ZAP Low ×105, gateway)
Source trace: `_secure()` in `api/middleware.py` set some headers but no HSTS, and
the middleware sat *inside* CORS, so preflight short-circuits (and gateway-generated
413/429/503s in `entry_gateway.py`) carried no security headers at all.
Fix: HSTS in `_secure()`; security-headers middleware moved outermost in
`factory.py`; `_SECURITY_HEADERS` applied in the gateway (proxied + generated
responses). Tests: `tests/test_security_headers.py` (3, incl. preflight + 401).

### F2 — Admin web lacked browser security headers (ZAP Medium ×15)
No CSP, HSTS, XCTO, or anti-clickjacking on `shodasha-admin` HTML responses.
Fix: Nitro `routeRules` headers in `apps/admin_app/vite.config.ts` (SSR responses —
Cloudflare `_headers` alone does not cover worker-generated HTML) + `public/_headers`
for static assets. CSP allows `'unsafe-inline'` scripts because the SSR theme-init
script requires it (nonce plumbing is future hardening, needs-validation below);
`frame-ancestors 'none'`, `base-uri/form-action 'self'`, `object-src 'none'`.
Google-Fonts SRI: deliberately **not** added — Google serves UA-variant CSS and the
font URL is generated per-font from `src/lib/fonts/registry.ts`, so a static hash
would break rendering; CSP pins `style-src`/`font-src` to the Google origins instead.
Verified: `tsc --noEmit` 0 errors, `NITRO_PRESET=cloudflare_module pnpm build` 0,
generated `.output/public/_headers` carries the full set.

### F3 — Release APKs bypassed the gateway (MobSF F-C4/F-V1/F-R2 + source)
All three apps' code defaults point at `water-gateway…`, but `release.yml` defines
overrode every shipped APK to direct surface workers (`water.*` customer,
`water-ops.*` vendor/rider) — bypassing gateway rate limits, breaker, and the F5 WAF.
Donor also lost gateway fallbacks (added only for `water-gateway.` primaries).
Fix: `release.yml` defines for all 3 apps now use gateway primaries (rider stays
host-only — its paths carry `/v1`, per the CI comment; that part was by design).
Takes effect with the next release APKs; already-installed APKs keep calling the
surface workers directly (authz there is unaffected; edge protections apply once
clients update).

### F4 — Razorpay **test** key baked into release APK (MobSF F-C1, Medium)
`rzp_test_Thq4I47cEMIjbF` was a CI `--dart-define` in the donor release build.
Fix: define removed from `release.yml`. `booking_sheet.dart` already guards an empty
key (COD path; UPI is frozen). Test keys are publishable, not secrets — but a release
binary must never ship test-mode payment config.

### F5 — No payload firewall on the reachable edge (ADR-329 F9)
`*.workers.dev` cannot take Cloudflare zone WAF rules (see §Cloudflare), and the
gateway had rate limits/breaker but no attack-payload blocking.
Fix: `entry_gateway.py` WAF — high-confidence SQLi/XSS/RCE/traversal/XXE/SSRF/CRLF
regexes on query + path (double-decoded) and on cloned POST bodies (16 KB cap,
clone-or-skip so bodies are never consumed), `.php`/`.env`/`.git`/null-byte path
denials, scanner-UA denials (sqlmap/nikto/masscan/zgrab…). Blocked → `403
WAF_BLOCKED` with security headers. Tests: `tests/test_gateway_waf.py`
(legit corpus incl. O'Brien-style names/addresses passes). 31/31 gateway+header+
health+hardening tests green.

## Reviewed — not findings (with rationale)

- **Cache-Control informational (ZAP 10015 ×3):** `/health` (`no-store`, correct),
  `/v1/catalog` (public ETag/max-age by design, ADR-144), `/v1/app-config`
  (throttled allowlist). Intentional semantics; no change.
- **Rider `/v1`-less base URL (MobSF F-R2):** by design — rider paths carry `/v1`
  (documented in the CI matrix). Only the host needed the F3 gateway alignment.
- **Rider background-location + battery-opt-out permissions (MobSF F-R1):**
  justified by the live-GPS feature (ADR-287/351). Play Console declarations remain
  an owner paperwork task; no code change.
- **Exported Razorpay `DeeplinkActivity` (MobSF F-C2):** Razorpay SDK-standard
  callback; payment truth is server-side (webhook-verified, ADR-134/152). No
  client-trusted success path found.
- **Endpoints in `libapp.so` (MobSF F-S1):** public by nature (any client binary
  enumerates them). The boundary is server-side authz — proven this round by the
  clean unauthenticated active scan + existing authz suites.
- **Positive APK baseline:** targetSdk 36, `debuggable` absent, `allowBackup=false`,
  `usesCleartextTraffic=false`, no exported providers, **0** AWS-key/private-key/JWT
  string hits across all 3 APKs.

## Needs validation (exact unblockers)

1. **Authenticated ZAP active scan** — provision staging dummy admin/vendor/rider
   principals (or run against local seeded DB) and re-run contexts with users.
2. **True MobSF server report** — repair host Docker Desktop (its containerd
   snapshot store is corrupted; `docker pull` fails on snapshot `8379`) or run on a
   Linux host; then `upload→scan→report_json` per APK. Manual aapt audit stands in.
3. **CSP without `'unsafe-inline'`** — nonce/hash plumbing for the SSR theme script.
4. **Residual header gaps:** Starlette `ServerErrorMiddleware` 500s and `ws_edge.py`
   early WS-upgrade responses bypass the header middleware (Low; gateway covers
   proxied traffic after deploy).
5. **Post-deploy prod proof:** after gradual deploy, re-run ZAP baseline — HSTS/
   XCTO/CSP alerts must drop to zero; curl a SQLi probe at the gateway and expect
   `403 WAF_BLOCKED`.

## Cloudflare firewall — what is configured, what is ready

Verified live 2026-12-31: this account (`fc73d790…`) has **0 zones** — no custom
domain exists, and zone WAF/firewall rules cannot attach to `workers.dev`
hostnames. The wrangler OAuth token is also `zone (read)`-only (no firewall write).
Therefore production blocking today is enforced **in our gateway Worker** (F5 +
ADR-327 rate limits/breaker + F1/F2 headers), which is the closest deployable
equivalent on workers.dev.

When a custom domain zone is added (free plan), paste these five priority custom
rules (Security → WAF → Custom rules; free = 5) and enable the Cloudflare Managed
Ruleset + OWASP Core ruleset at Log/Block:

1. Scanner UA: `(http.user_agent contains "sqlmap") or (http.user_agent contains "nikto") or (http.user_agent contains "masscan") or (http.user_agent contains "zgrab")` → **Block**
2. Traversal: `(http.request.uri.path contains "../") or (http.request.uri.path contains "..\\")` → **Block**
3. SQLi backstop (log first): `(http.request.uri.query contains "union select") or (http.request.uri.query contains "<script")` → **Log**, then Block after 7 clean days
4. Auth brute-force: rate-limiting rule on `(http.request.uri.path contains "/v1/auth/")` — 5 req / 10 s / IP → **Block**
5. Sensitive paths: `(http.request.uri.path contains "/.env") or (http.request.uri.path contains "/.git/") or (http.request.uri.path contains ".php")` → **Block**

Point `api.<domain>` (proxied) at the gateway Worker via a Worker route
(`api.<domain>/*` → `water-gateway`) and switch release defines to it in a follow-up;
the `workers.dev` hostnames remain directly reachable regardless (accepted residual
— server-side authz/validation is the boundary, WAF is the seatbelt).

## Verification evidence (this branch)

- Backend: `uv run pytest tests/test_gateway_waf.py tests/test_gateway_routing.py
  tests/test_worker_auto_healing.py tests/test_security_headers.py
  tests/test_health.py tests/test_hardening.py -q` → **31 passed**
- Admin: `npx tsc --noEmit` → 0; `NITRO_PRESET=cloudflare_module pnpm build` → 0,
  `_headers` output verified to contain HSTS/XCTO/XFO/Referrer/Permissions/CSP
- APKs built for audit: customer 23,244,992 B / vendor 21,901,702 B / rider
  20,342,188 B (arm64 release, old defines — audit artifacts only, in scratch)
- Raw scanner JSON + MobSF strings dumps: scratch
  `C:\Users\Hp\AppData\Local\Temp\opencode\zap-mobsf-065\` (not committed; contains
  the ZAP API key env — never commit that directory)
- **Not deployed.** Next owner steps: review → merge → gradual deploy → prod
  header curl + ZAP baseline re-run → next release APKs carry F3/F4 fixes.

---

## Round 2 addendum — bypass hunt: limits, auth, load, input/DB (2026-12-31, ADR-355)

Owner asked for a second pass hunting limit/auth/load bypasses and input/DB
handling flaws. Four parallel hunter subagents were launched (auth / load /
order-money / input-DB) but all died on the free-model usage limit; the round
was completed main-thread with targeted source verification. Coverage below is
therefore **targeted verification, not an exhaustive re-audit** — money-path
coverage in particular leans on the prior rounds' fixes (ADR-301 qty caps,
WS-H2 custody, ADR-316 RBAC) spot-re-verified here rather than re-derived.

### Fixed this round

- **F6 — Body cap buffered the whole body before rejecting** (`api/middleware.py`):
  `len(await request.body())` ran before the size check, so a chunked body with no
  truthful `Content-Length` was fully buffered in memory first (isolate OOM vector,
  reachable directly on surface workers bypassing the gateway cap). Now streams
  with early reject at `body_max_bytes` (1 MB) and caches the reassembled body for
  downstream handlers. Regression test: chunked oversize without Content-Length → 413.
- **F7 — `POST /v1/quotes` had no app-layer throttle:** `_THROTTLED_PATHS` covered
  only catalog/windows/serviceability/app-config; quotes (public pricing compute +
  D1 reads) relied solely on the gateway's generic per-isolate bucket, which direct
  surface-worker hits bypass entirely. Added `/v1/quotes` to the throttled set
  (120/IP/min default). Test updated + new `test_throttle_covers_quotes`.
- **F8 — `items` lists unbounded:** `OrderIn.items`/`QuoteIn.items` had
  `min_length=1` but no max (only the 1 MB body cap bounded them). Now
  `max_length=20` (single-SKU API; legit clients send 1).
- **F9 — CSV formula injection (defense-in-depth):** admin orders CSV export
  `csvEscape` quoted commas/quotes but did not neutralize leading `= + - @ tab CR`.
  Exported fields are system-generated (UUIDs/enums/numbers), so risk was near-nil;
  escaper now prefixes dangerous leading chars with `'`. (Biome format error on
  that file is pre-existing CRLF formatting, untouched.)

### Verified clean (source-traced this round)

- **Write-gate coverage:** per-handler scan of every POST/PATCH/PUT/DELETE in
  `api/v1/**` — zero handlers without an auth dependency.
- **Cookie CSRF gate:** `auth_deps._same_origin` denies cookie writes with absent
  Origin+Referer (not just mismatched ones); Bearer requests unaffected by design.
- **Session revocation:** cache hits re-check `has_write_fence` (actor + household)
  before serving the cached user; admins never cached.
- **Auth throttles:** login/reset buckets are D1-backed (`rate_counters`,
  cross-isolate) — assisted-reset is capped 5/hr/phone + IP bucket, uniform 200.
- **Surface isolation:** `factory.create_app` mounts disjoint routers per surface;
  no customer-surface mount of admin/vendor/rider routers.
- **Rider sync ownership:** vendor match + unassigned-or-self + on-duty, then
  `complete_stop` re-checks (caps/OTP/idempotency).
- **Vendor temp-password:** role=`user` + assigned-vendor match (404 otherwise) +
  entity resolution + session revocation + audit.
- **Admin `next=` redirect:** `startsWith("/") && !startsWith("//")` guard present.
- **SQL sinks:** f-string interpolation is column-name/placeholder allowlists only,
  values always bound (`?`); params always bound. **List endpoints:** every
  `limit` is `le=`-capped (50–1000). **Money schemas:** all `ge/le`-bounded;
  `update_me` is an explicit field allowlist (no `assigned_vendor_id` client path).
- **WS tickets:** HMAC, role+order-bound, exp clamped ≤300 s, constant-time compare.
- **Poll costs:** vendor tracking poll is 60 s while WS-live (20 s fallback only);
  donor stretches to 180 s with WS (ADR-317). At ~70 always-idle vendor apps the
  60 s poll alone approaches the 100k/day Free wall — known scale trigger (ADR-343),
  recorded below, not changed (device-validated behavior).

### Residuals accepted / needs-validation

- **Per-isolate limiters (structural):** gateway `_allow_ip`, app anon throttle,
  and WS ticket `_used_tickets` burn set are per-isolate dicts — effective limits
  multiply by isolate/gateway count (3 gateways). Auth buckets are D1-backed and
  unaffected. Real fix = a Durable-Object-backed counter (persist-first per DO
  rules); proposed, not built this round (needs its own design + load test).
  Ticket replay across isolates within ≤300 s is same-principal only (Low).
- **Direct surface-worker reachability:** `*.workers.dev` surface hosts accept
  traffic bypassing gateway WAF/rate-limits. App-layer defenses (auth D1 buckets,
  body cap (now streaming), anon throttle (now incl. quotes), authz) still apply;
  only the gateway-only layers (WAF regexes, per-surface edge limits, breaker)
  are bypassed. Fully closing this needs a custom domain + zone (see §Cloudflare).
- **LIKE wildcards on admin-only searches** (`%`/`_` in `q` act as wildcards —
  admin principal only, bound parameters, Low), **vendor schema cash `le=10⁷`**
  vs tighter service caps (defense-in-depth note), **`e` schema has no `le`**
  (service enforces `e <= held_jars`), **`status` query filters** without pattern
  on two admin queues (bound-param equality, empty-result worst case).

### Verification (round 2)

- `uv run pytest tests/test_hardening.py tests/test_orders.py tests/test_quotes.py -q`
  → **48 passed** (includes new chunked-body + quotes-throttle tests).
- Admin `orders.tsx` CSV change: biome check shows only the pre-existing CRLF
  format diff for the whole file (unchanged by this edit).
