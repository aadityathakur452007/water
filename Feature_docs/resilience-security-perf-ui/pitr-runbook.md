# Cloudflare D1 Point-in-Time Recovery (PITR) & Code Rollback Runbook

Shodasha uses **Cloudflare D1 (`shodasha`)**, which includes **D1 Time Travel** (7-day retention on Workers Free, 30-day retention on Workers Paid) with zero extra dependencies or infrastructure.

- **Read Replication Status:** Verified via `npx wrangler d1 info shodasha`: `read_replication.mode` is currently **`disabled`** (single APAC primary in `SIN`). `workers/api/src/app/db_d1.py` and `deps.py` already wrap queries with D1 Sessions (`withSession` / `X-D1-Bookmark`) and write fences so if read replication is enabled later, read replicas stay session-consistent and automatically track primary Time Travel restores.

---

## 0. Code-Only Rollback (DO NOT Restore D1 for Bad Code!)

If a Worker code deploy causes bugs or errors, roll back ONLY the Worker version — **never** run `d1 time-travel restore`, or you will wipe orders/payments created after that timestamp:

```bash
cd workers/api
# 1. List previous uploaded Worker versions for the affected service:
uv run pywrangler deployments list --name water --config wrangler.jsonc

# 2. Immediately route 100% traffic back to the previous Version ID:
uv run pywrangler versions deploy --config wrangler.jsonc "<PREV_VERSION_ID>@100" -y
```

For `shodasha-admin`:
```bash
cd apps/admin_app
npx wrangler deployments list --name shodasha-admin
npx wrangler versions deploy --config wrangler.jsonc "<PREV_VERSION_ID>@100" -y
```

Always confirm expand-only D1 schema compatibility (`scripts/check_migration_safety.py`) so older Worker versions remain safe against the live schema.

---

## 1. Before Restoring D1 (Inspect Bookmarks)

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
