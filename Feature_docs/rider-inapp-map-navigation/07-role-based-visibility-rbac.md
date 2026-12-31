# 07 — Role-based visibility: who sees which rider, stops and locations

Security-audit skill used in **guidance mode** (focused review, source-first).
Rule for everything below: **the server derives scope from the authenticated
session, never from client-supplied ids.** A client may *request*; only the
token's role + owner/vendor/rider binding decides what it receives.

## Visibility matrix (target — matches owner requirement)

| Surface (role) | Rider live location | Stops visible | Other riders | Other vendors' data |
|---|---|---|---|---|
| **Rider** (`role=rider`) | Own only (sends it) | **Own route only** — own vendor's customers for today's assigned stops: name, address+landmark, qty, cash due, phone for call | None | None (no cross-vendor customers, no admin/config/money-system views) |
| **Vendor** (`role=vendor`) | **Own fleet only** (`assigned_vendor_id = vendor`) while eligible (on-duty, armed, ≥1 pending stop) | Own vendor's route: every stop in sequence, customer, next-stop, rider progress ("Stop 3 of 9") | Own riders only — never another vendor's rider dots | None; cannot read other vendors/customers, cannot impersonate admin |
| **Admin** (`role=admin`) | All riders (fleet view, filters by vendor/zone/status) | All stops, all vendors, tracking policy config | All | Everything — the only global view, separate surface worker + role gate |
| **Customer** (`role=user`, household head/manager/receiver) | **Only the rider assigned to their own order**, only while assigned/dispatched | **Only their own destination** + anonymized `stops_ahead` count ("rider comes after 3 more stops") + rider name/call | None | None — no other stops' names, addresses, coordinates, phones, or the rider's remaining route beyond their own stop |

Customer-critical minimization (new in this spec): when P1 road routing lands,
the customer receives **only the route segment ending at their own stop** —
never the full multi-stop polyline, which would leak intermediate stop
locations by geometry. `stops_ahead` stays an integer count with no identities
attached (current server shape, `order_service.py:452-478`, kept).

## What already enforces this (verified in source)

- Separate role gates per surface: `_rider/_vendor/_admin` =
  `require_role(...)`, customer = household scope
  (`api/v1/tracking.py:39-42`); suspended/head-suspended sessions rejected at
  the WS edge (`api/ws_edge.py:43`).
- Vendor WS edge derives `vendor_id` from the verified ticket/session and
  rewrites the DO target server-side — the client cannot choose another
  vendor's shard scope (`ws_edge.py:119-133`). Vendor HTTP snapshot is
  `get_live_snapshot(vendor_id=<from token>)` (`tracking.py:253-266`).
- Customer context is owner-scoped in SQL: `WHERE o.id = ? AND o.user_id = ?`
  (`tracking_repo.py:408-411`, entity/household head id), and the WS edge
  re-verifies it before forwarding (`ws_edge.py:169-180`); tickets bind
  role+uid+order_id with 60 s TTL (`tracking.py:426-440`).
- DO snapshot filtering: admin = all, vendor = own `vendor_id`, user = single
  rider matched by their order (`tracking_shard.py:385-434`).
- Rider ingest identity comes from the session/ticket, never the payload;
  seq/session/anti-jump validation already exists (ADR-287/351).
- Admin live endpoint is role-gated and surface-separated
  (`tracking.py:310-334`); admin app talks via its own binding.

## Gaps found in this pass (fix in build phase — spec only now)

- **G1 (confirmed by source, medium-low): rider-supplied fan-out orders are
  merged without intersecting server truth.** HTTP ingest merges
  `policy_order_ids ∪ ping.active_order_ids` (cap 50)
  (`tracking_service.py:528-532`); the WS path does the same
  (`tracking.py:215-221`). A rider client could add a foreign `order_id` and
  cause that order's customer to receive this rider's location. *Fix:*
  fan-out set = server policy list only; drop client-supplied ids (or
  intersect), regression test with foreign order id rejected.
- **G2 (low): viewer attach mutates rider state.** A customer DO attach
  appends its `order_id` to the rider's stored fan-out list
  (`tracking_shard.py:404-408`). Replace with read-only lookup + server-built
  fan-out at ingest; viewers must never write ingest state.
- **G3 (hardening, low): DO vendor snapshot fails open on empty vendor_id**
  (`tracking_shard.py:388`: `or not vendor_id` returns all riders). Current
  edge always sets it, so not shown exploitable today — but fail closed:
  vendor role + empty vendor_id ⇒ empty snapshot.
- **G4 (info/low): customer snapshot leaks internals.** The HTTP customer
  payload includes `vendor_id` and `shard_id` (`tracking_service.py:787-788`).
  Strip internal ids from the customer serializer; keep them server-side.
- **Watch W1 — resolved by owner 2026-12-31:** household `receiver` keeps
  today-only tracking of the own household order (`tracking.py:42`), nothing
  beyond that. Build must keep the receiver view redacted to today's delivery
  per ADR-316.

## Vendor "radar" view (design, not decoration)

The vendor fleet map is the ops radar: own riders as heading pucks with
accuracy halos (existing), freshness shown by colour + age chip only, and —
new in P1 — selecting a rider draws their numbered remaining stops + road
line with a "Stop k of n · next: name · dist" chip. No radar sweep animation:
the `animate` skill frequency gate (seen 10s–100s/day) bans decorative loops;
the puck *gliding* between fixes is spatial-consistency motion (transform/
opacity, repo ease-out `Cubic(0.23,1,0.32,1)`, ≤300 ms, reduced-motion fade).
Moving-update path: rider isolate GPS → WS → DO (coalesced ≥30 s to D1) →
vendor/admin/customer sockets get deltas with per-surface filtering above —
vendor sees movement within one ping cadence (adaptive 10 s moving), customer
sees the same rider puck but only until their stop, admin sees all shards.

## Invariants to test when built

1. Vendor A token + vendor B rider id ⇒ empty/403, zero coordinates returned.
2. Customer token + foreign order id ⇒ 404 (existing), and no WS fan-out.
3. Rider ping with foreign `active_order_ids` ⇒ ignored (G1 regression).
4. Customer payload contains no other-stop fields and no segment beyond own stop.
5. Suspended rider/vendor/admin sessions ⇒ WS 4401, HTTP 401/403.
6. Admin is the only role whose snapshot can contain >1 vendor's riders.
