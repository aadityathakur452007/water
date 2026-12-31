# Feature Spec: Launch Resilience, Security, Scalability, Speed & Premium UI Polish

**Branch:** `067-resilience-security-perf-ui`  
**Status:** Owner-approved (`allright do it`, 2026-12-31)  
**Scope:** High-ROI 7-item vertical slice across `packages/shodasha_core`, `apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app`, `workers/api`, and `apps/admin_app`. Excluded per Ponytail/YAGNI decision: PKCE login (no OAuth2 flow), ZIP upload guard (no ZIP endpoints), Queue paid-tier `max_concurrency` scaling (D1 single-writer constraint), and automated R2 PITR pipelines (7-day D1 Time Travel already active free).

---

## 1. Requirements & Acceptance Criteria

### R1. Flutter Captive Portal / Non-JSON `2xx` Guard
- `packages/shodasha_core`: add shared `decodeJsonResponseBody(List<int> bodyBytes, {String? contentType})` helper that parses JSON safely and maps non-JSON `2xx` payloads (e.g., Hotel/captive-portal HTML `200 OK`) into `ApiException(code: 'NETWORK', statusCode: 0, message: 'Network blocked by Wi-Fi login or proxy. Switch to mobile data and retry.')`.
- Wire into `apps/user_app_donor`, `apps/vendor_app`, and `apps/rider_app` `ApiClient` response parsers (`0` new packages).

### R2. Flutter Deleted / `404` Order Handling + Lazy Notifications
- `apps/user_app_donor`:
  - `OrdersController`: expose `detailNotFound` (`e is ApiException && e.statusCode == 404`) and reset it on successful `refreshOrder`.
  - `TrackingScreen`: when `order == null && controller.detailNotFound`, render an explicit terminal state (`"Order no longer available"` + `"Back to Orders"` CTA) instead of a misleading generic retry error.
  - `DonorNotificationsScreen`: convert eager `ListView(children: [for ...])` to lazy `ListView.builder` for smooth scroll performance.
  - `main.dart`: schedule non-critical image precaching via `SchedulerBinding.instance.scheduleTask(..., Priority.idle)` so first-frame startup/scroll stays jank-free.

### R3. Backend Field-Level Permission Hardening (`ssdlc`)
- Enforce `ConfigDict(extra="forbid")` on trust-boundary write DTOs (`MePatchIn`, `UserRegisterIn`, `UserLoginIn`, `VendorLoginIn`, `AdminLoginIn`, `RiderLoginIn`, `AddressIn`, `AddressPatch`, `OrderIn`, `QuoteIn`, `SubCreateIn`, `PauseIn`, `ResumeIn`, `SkipIn`, `AdminCreateTeamIn`/`AdminUpdateTeamIn`, `CmsContentPatchIn`) so unexpected privilege/role/pricing fields (`role`, `admin_role`, `admin_permissions_json`, `is_office`, `assigned_vendor_id`, `price_paise`) are rejected at the Pydantic boundary with `400 VALIDATION`.
- Add negative security tests confirming privilege-escalation field injection fails with `400`.

### R4. Server Request Deadlines (`workers/api`)
- Add `request_deadline_middleware` in `workers/api/src/app/api/middleware.py` (configurable via `Settings.request_deadline_ms`, default `15_000 ms`, bounded `X-Request-Deadline-Ms` client hint `1_000..25_000 ms`, bypassed for WebSockets and non-standard routes).
- Check `await request.is_disconnected()` before running handler work and enforce `asyncio.wait_for` on `GET/HEAD` and pre-commit safe endpoints (and generous `25_000 ms` ceiling on mutating endpoints), returning `504 REQUEST_DEADLINE_EXCEEDED` in the standard `{error: {code, message, details, trace_id}}` envelope.

### R5. Read-Your-Writes (RYW) Cross-Isolate Consistency
- Keep `X-D1-Bookmark` propagation as the zero-KV-cost RYW path for user/admin sessions (`deps.py` + `worker-client.server.ts`).
- Upgrade `trace_middleware` (`deps.py`) to call KV-backed `mark_write_fence` selectively on low-volume **Admin/CMS/Zone/Vendor-pricing** mutations (`path.startswith("/v1/admin/")` or `"/v1/vendor/customers"` / `"/v1/addresses"`), while keeping high-volume customer mutations on L1 `mark_local_write_fence` + `X-D1-Bookmark` so Workers Free's 1,000 KV writes/day limit is never exhausted.

### R6. Optimistic Locking (`version` Column, Expand-Only)
- Migration `061_optimistic_version_columns.sql` (passes `check_migration_safety.py`): add `version INTEGER NOT NULL DEFAULT 1` to `orders` and `subscriptions`.
- Surface `version` in order/subscription responses and support optional `expected_version: int | None` on `CancelIn`, `RescheduleIn`, `PauseIn`, `ResumeIn`, `SkipIn`, and admin order/subscription mutations:
  - When `expected_version` is supplied, execute `UPDATE ... SET ..., version = version + 1 WHERE id = ? AND version = ?`; 0 affected rows -> `409 STALE_CONFLICT`.
  - When `expected_version` is omitted (backward compatibility for existing APKs), execute `UPDATE ... SET ..., version = version + 1 WHERE id = ?`.

### R7. Web Admin Premium UI & Speed (`apps/admin_app`)
- **Container Queries (`@container`):** Wrap dashboard card grids/panels in `@container` scopes and apply `@sm:`/`@md:` adaptive layouts on cards and headers (`src/components/ui/card.tsx`, metric/finance/analytics/orders cards) so every card fits its container width cleanly.
- **`content-visibility: auto`:** Add `[content-visibility:auto] [contain-intrinsic-size:auto_3.25rem]` on table rows (`TableRow`) and `[contain-intrinsic-size:auto_18rem]` on dashboard cards so off-screen DOM painting is skipped.
- **Idle-Time Scheduling (`requestIdleCallback`):** Add `src/lib/idle.ts` (`scheduleIdleTask`) and defer non-critical dashboard/analytics background warmups/prefetch work to browser idle time.
- **400% Zoom Reflow (`320px` CSS width, WCAG 1.4.10):** Fix header, toolbar, search dialog trigger, filter bars, and table container wrapping in `apps/admin_app` (`dashboard/route.tsx`, `table.tsx`, `styles.css`, filter toolbars) so zero horizontal page overflow or clipped buttons occur down to `320px` width.

### R8. PITR Runbook (`Feature_docs/resilience-security-perf-ui/pitr-runbook.md`)
- Concise operational runbook documenting Cloudflare D1 Time Travel (`wrangler d1 time-travel info` / `restore`) and safe post-restore verification.

---

## 2. Security & Design-Patterns Check

| Threat / Concern | Mitigation |
|---|---|
| Mass assignment (`role`, `admin_role`, `is_office` tampering) | `ConfigDict(extra="forbid")` on write DTOs + server-derived actor identity |
| DoS / CPU exhaustion from abandoned slow requests | Bounded `X-Request-Deadline-Ms` + `asyncio.wait_for` + `is_disconnected()` abort |
| Concurrent edit lost updates | `version` column + atomic `WHERE id = ? AND version = ?` returning `409 STALE_CONFLICT` |
| Stale reads across Worker isolates after mutation | `X-D1-Bookmark` propagation + selective KV write-fence on Admin/CMS mutations |
| Captive portal HTML `200 OK` crashing mobile JSON decoder | Shared `decodeJsonResponseBody` checking `Content-Type` + `FormatException` |

---

## 3. Verification Plan
- `packages/shodasha_core`: `dart analyze` + `dart test`
- `apps/user_app_donor`, `apps/vendor_app`, `apps/rider_app`: `flutter analyze` + `flutter test`
- `workers/api`: `python scripts/check_migration_safety.py src/app/db/migrations/061_optimistic_version_columns.sql` + `uv run pytest -q`
- `apps/admin_app`: `pnpm check` (Biome) + `npx tsc --noEmit` + `NITRO_PRESET=cloudflare_module pnpm build`
