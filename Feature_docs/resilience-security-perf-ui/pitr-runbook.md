# Cloudflare D1 Point-in-Time Recovery (PITR) Runbook

Shodasha uses **Cloudflare D1 (`shodasha`)**, which includes **D1 Time Travel** (7-day retention on Workers Free, 30-day retention on Workers Paid) with zero extra dependencies or infrastructure.

---

## 1. Before Restoring (Inspect Bookmarks)

1. Check the latest healthy timestamp or bookmark **before** the accidental deletion/corruption:
   ```bash
   npx wrangler d1 time-travel info shodasha --timestamp="2026-12-31T10:30:00Z"
   ```
2. Record the current head bookmark first so you can undo the restore if needed:
   ```bash
   npx wrangler d1 time-travel info shodasha
   ```

---

## 2. Restore Procedure (Staging First, Then Prod)

1. **Test on staging first (if applicable):**
   ```bash
   npx wrangler d1 time-travel restore shodasha-staging --timestamp="2026-12-31T10:30:00Z"
   ```
2. **Restore production `shodasha` to a specific ISO timestamp or bookmark:**
   ```bash
   npx wrangler d1 time-travel restore shodasha --timestamp="2026-12-31T10:30:00Z"
   # OR by bookmark:
   npx wrangler d1 time-travel restore shodasha --bookmark="<BOOKMARK_ID>"
   ```

---

## 3. Post-Restore Verification

1. Verify row counts and recent migrations:
   ```bash
   npx wrangler d1 execute shodasha --remote --command="SELECT COUNT(*) AS users FROM users; SELECT COUNT(*) AS orders FROM orders;"
   npx wrangler d1 migrations list shodasha --remote
   ```
2. Invalidate cached catalog/pricing epochs if pricing or CMS config changed:
   - Hit `PATCH /v1/admin/content` or `POST /v1/admin/zones` (or purge `PRICING_CACHE` KV `epoch:*` keys).
3. Smoke-test `/health` and `/v1/catalog` via `water-gateway`.
