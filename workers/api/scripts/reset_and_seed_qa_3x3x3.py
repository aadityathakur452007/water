"""Wipe all non-admin data (preserving all admin rows) and seed a fresh,
edge-case-rich 3x3x3 QA dataset (3 Users, 3 Vendors, 3 Riders).

Credentials seeded:
- Vendor 1 (Shree Jal Depot)   : +919000000102 / code 222222 (zone_bhopal, ₹23 buy / ₹30 sell)
- Rider 1  (Rohan Verma)       : +919000000103 / code 333333 (assigned to Vendor 1)
- User 1   (Aarav Sharma)      : +919000000101 / Water@123 (assigned to Vendor 1, active daily plan, ₹60 advance)

- Vendor 2 (Narmada Pure)      : +919000000202 / code 444444 (zone_indore, ₹22 buy / ₹32 sell)
- Rider 2  (Vikram Chauhan)    : +919000000203 / code 555555 (assigned to Vendor 2)
- User 2   (Priya Patel)       : +919000000201 / Water@123 (assigned to Vendor 2, canceled plan ready for rebuild, ₹64 dues + pickup req 5678, 6 jars = ₹192 in 7D)

- Vendor 3 (Sagar Aqua Supply) : +919000000302 / code 666666 (zone_satna, ₹24 buy / ₹35 sell)
- Rider 3  (Deepak Tiwari)     : +919000000303 / code 777777 (assigned to Vendor 3)
- User 3   (Kabir Mehta)       : +919000000301 / Water@123 (vendor-created & app-claimed, custom rate ₹28/jar, active alternate plan, ₹28 dues)

Usage:
    python workers/api/scripts/reset_and_seed_qa_3x3x3.py --verify-local
    python workers/api/scripts/reset_and_seed_qa_3x3x3.py --apply-remote --token <CF_TOKEN>
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as _dt
import hashlib
import json
import os
import sys
import urllib.error
import urllib.request
from pathlib import Path

API_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = API_ROOT / "src"
if str(SRC_ROOT) not in sys.path:
    sys.path.insert(0, str(SRC_ROOT))

from app.core.passwords import hash_password  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection, init_schema  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.services.auth_service import AuthService  # noqa: E402

ACCOUNT_ID = "fc73d790fac8c0349ab6310682799ed2"
D1_DATABASE_ID = "da762aad-1d5c-46eb-992e-acc79505cc95"
USER_PASS = "Water@123"


def _sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def build_reset_and_seed_statements(user_password_hash: str) -> list[str]:
    today_iso = ist_today_iso()
    today_d = _dt.date.fromisoformat(today_iso)
    now_dt = _dt.datetime.now(_dt.timezone.utc)
    now = now_dt.isoformat()
    exp = (now_dt + _dt.timedelta(days=180)).isoformat()
    tomorrow = (today_d + _dt.timedelta(days=1)).isoformat()

    stmts: list[str] = [
        # 1. Wipe all non-admin data cleanly (children before parents for FK safety)
        "DELETE FROM subscription_credit_entries;",
        "DELETE FROM subscription_charges;",
        "DELETE FROM skips;",
        "DELETE FROM delivery_code_reissues;",
        "DELETE FROM order_events;",
        "DELETE FROM stops;",
        "DELETE FROM returns;",
        "DELETE FROM damaged_containers;",
        "DELETE FROM quality_incidents;",
        "DELETE FROM complaints;",
        "DELETE FROM ratings;",
        "DELETE FROM refunds;",
        "DELETE FROM payments;",
        "DELETE FROM dues_intents;",
        "DELETE FROM dues_cash_receipts;",
        "DELETE FROM dues_collection_requests;",
        "DELETE FROM extra_jar_requests;",
        "DELETE FROM ledger_events;",
        "DELETE FROM ledger;",
        "DELETE FROM payouts;",
        "DELETE FROM routes;",
        "DELETE FROM orders;",
        "DELETE FROM subscriptions;",
        "DELETE FROM addresses;",
        "DELETE FROM leads;",
        "DELETE FROM vendor_counter_sales;",
        "DELETE FROM vendor_day_rollup;",
        "DELETE FROM vendor_customer_rates;",
        "DELETE FROM vendor_access_codes;",
        "DELETE FROM vendor_leaves;",
        "DELETE FROM vendor_slots;",
        "DELETE FROM vendor_zones;",
        "DELETE FROM vendor_profile;",
        "DELETE FROM rider_live_status;",
        "DELETE FROM rider_profile;",
        "DELETE FROM otp_codes;",
        "DELETE FROM demo_codes;",
        "DELETE FROM rate_counters;",
        "DELETE FROM idempotency_keys;",
        "DELETE FROM burned_refresh_tokens;",
        "DELETE FROM strikes;",
        "DELETE FROM depot_stock;",
        "DELETE FROM audit_log;",
        "DELETE FROM device_tokens WHERE user_id NOT IN (SELECT id FROM users WHERE role = 'admin');",
        "DELETE FROM sessions WHERE user_id NOT IN (SELECT id FROM users WHERE role = 'admin');",
        "DELETE FROM access_codes WHERE user_id NOT IN (SELECT id FROM users WHERE role = 'admin');",
        "DELETE FROM users WHERE role != 'admin';",
        "DELETE FROM zones;",

        # 2. Config & Depot & 3 Clean Zones
        f"INSERT OR REPLACE INTO config(key, value, effective_from, updated_by, updated_at) VALUES ('access_code_login_enabled', '1', '{now}', 'seed_3x3x3', '{now}');",
        f"INSERT OR REPLACE INTO config(key, value, effective_from, updated_by, updated_at) VALUES ('default_vendor_buy_paise', '2300', '{now}', 'seed_3x3x3', '{now}');",
        f"INSERT OR REPLACE INTO config(key, value, effective_from, updated_by, updated_at) VALUES ('default_customer_sell_paise', '3000', '{now}', 'seed_3x3x3', '{now}');",
        f"INSERT OR REPLACE INTO depot_stock(depot_id, fulls, empties, updated_at) VALUES ('main', 300, 50, '{now}');",
        "INSERT INTO zones(id, name, pincodes, active) VALUES ('zone_bhopal', 'Bhopal Core', '462001,462011,462016', 1);",
        "INSERT INTO zones(id, name, pincodes, active) VALUES ('zone_indore', 'Indore Central', '452001,452010', 1);",
        "INSERT INTO zones(id, name, pincodes, active) VALUES ('zone_satna', 'Satna City', '485001,485002', 1);",
    ]

    vendors = [
        ("qa-vendor-1", "+919000000102", "Shree Jal Depot", "222222", "zone_bhopal", 2300, 3000, 6000),
        ("qa-vendor-2", "+919000000202", "Narmada Pure Waters", "444444", "zone_indore", 2200, 3200, 6400),
        ("qa-vendor-3", "+919000000302", "Sagar Aqua Supply", "666666", "zone_satna", 2400, 3500, 2800),
    ]
    for vid, vphone, vname, vcode, zid, buy_p, sell_p, in_hand in vendors:
        stmts.extend([
            f"INSERT INTO users(id, phone, name, role, language, kyc_status, suspended, created_at) VALUES ('{vid}', '{vphone}', '{vname}', 'vendor', 'hi', 'verified', 0, '{now}');",
            f"INSERT INTO vendor_profile(user_id, max_stops_per_shift, max_jars_per_shift, per_stop_fee, active, on_duty, in_hand, kyc_note, review_hold, supports_refill, vendor_buy_paise, customer_sell_paise, updated_at) VALUES ('{vid}', 60, 120, 0, 1, 1, {in_hand}, 'QA vendor seed', 0, 0, {buy_p}, {sell_p}, '{now}');",
            f"INSERT INTO vendor_zones(vendor_id, zone_id, priority) VALUES ('{vid}', '{zid}', 0);",
            f"INSERT INTO access_codes(id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at) VALUES ('qa-code-{vid}', '{vid}', '{_sha256(vcode)}', '••{vcode[-2:]}', 'vendor', '{exp}', NULL, 'seed_3x3x3', '{now}');",
        ])

    riders = [
        ("qa-rider-1", "+919000000103", "Rohan Verma", "333333", "qa-vendor-1"),
        ("qa-rider-2", "+919000000203", "Vikram Chauhan", "555555", "qa-vendor-2"),
        ("qa-rider-3", "+919000000303", "Deepak Tiwari", "777777", "qa-vendor-3"),
    ]
    for rid, rphone, rname, rcode, vid in riders:
        stmts.extend([
            f"INSERT INTO users(id, phone, name, role, language, kyc_status, suspended, assigned_vendor_id, created_at) VALUES ('{rid}', '{rphone}', '{rname}', 'rider', 'hi', 'verified', 0, '{vid}', '{now}');",
            f"INSERT INTO rider_profile(user_id, duty_status, duty_on, tracking_armed, updated_at) VALUES ('{rid}', 'on_duty', '{now}', 1, '{now}');",
            f"INSERT INTO access_codes(id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at) VALUES ('qa-code-{rid}', '{rid}', '{_sha256(rcode)}', '••{rcode[-2:]}', 'rider', '{exp}', NULL, '{vid}', '{now}');",
        ])

    # 3 Users (covering App Daily + Advance, App Canceled Sub + Dues + PickupReq, Vendor-Claimed Custom Rate + Alternate Sub)
    users_data = [
        ("qa-user-1", "+919000000101", "Aarav Sharma", "aarav@shodasha.test", "qa-vendor-1", "app", "NULL",
         "qa-addr-1", "12 MP Nagar Zone 1, Bhopal 462011", "Near DB Mall", "462011", 23.2332, 77.4343, 2, 0, 6000),
        ("qa-user-2", "+919000000201", "Priya Patel", "priya@shodasha.test", "qa-vendor-2", "app", "NULL",
         "qa-addr-2", "45 Vijay Nagar Square, Indore 452001", "Near C21 Mall", "452001", 22.7533, 75.8937, 2, 6400, 0),
        ("qa-user-3", "+919000000301", "Kabir Mehta", "kabir@shodasha.test", "qa-vendor-3", "vendor", "'qa-vendor-3'",
         "qa-addr-3", "18 Civil Lines, Satna 485001", "Opposite Circuit House", "485001", 24.5797, 80.8322, 1, 2800, 0),
    ]
    for uid, uphone, uname, uemail, vid, cvia, cbv, aid, afmt, aland, apin, lat, lng, held, dues, adv in users_data:
        stmts.extend([
            f"INSERT INTO users(id, phone, name, email, password_hash, password_updated_at, role, language, kyc_status, suspended, assigned_vendor_id, is_offline_customer, created_via, created_by_vendor_id, created_at) VALUES ('{uid}', '{uphone}', '{uname}', '{uemail}', '{user_password_hash}', '{now}', 'user', 'en', 'verified', 0, '{vid}', 0, '{cvia}', {cbv}, '{now}');",
            f"INSERT INTO addresses(id, user_id, type, label, lat, lng, formatted, landmark, pincode, lift_flag, serviceable, created_at) VALUES ('{aid}', '{uid}', 'home', 'Home', {lat}, {lng}, '{afmt}', '{aland}', '{apin}', 1, 1, '{now}');",
            f"INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, wallet_balance, advance_paise, rate_override) VALUES ('{uid}', {held}, 0, 0, {dues}, 0, {adv}, NULL);",
        ])

    # Custom rate ₹28/jar for Kabir Mehta (vendor-created)
    stmts.append(
        f"INSERT INTO vendor_customer_rates(vendor_id, customer_id, refill_paise, container_paise, updated_at)"
        f" VALUES ('qa-vendor-3', 'qa-user-3', 2800, 2800, '{now}');"
    )

    # Subscriptions:
    # - Aarav (qa-user-1): active daily 1 jar
    # - Priya (qa-user-2): canceled alternate 2 jars (status='paused', canceled_at set, billing_status='canceled') -> ready to test Rebuild!
    # - Kabir (qa-user-3): active alternate 2 jars
    stmts.extend([
        f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, status, canceled_at, cancel_reason, billing_mode, billing_status, credit_balance_paise, billing_cycle) VALUES ('qa-sub-1', 'qa-user-1', 'qa-addr-1', 1, 'container', '08:00-10:00', '{tomorrow}', 'daily', '', 'cod', 'active', NULL, '', 'monthly_postpaid', 'active', 0, 'monthly');",
        f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, status, canceled_at, cancel_reason, billing_mode, billing_status, credit_balance_paise, billing_cycle) VALUES ('qa-sub-2', 'qa-user-2', 'qa-addr-2', 2, 'container', '09:00-11:00', '{tomorrow}', 'alternate', '', 'cod', 'paused', '{now}', 'Paused temporarily — testing rebuild', 'monthly_postpaid', 'canceled', 0, 'monthly');",
        f"INSERT INTO subscriptions(id, user_id, address_id, qty, sku_mix, window, next_run, schedule_type, recurrence, payment_method, status, canceled_at, cancel_reason, billing_mode, billing_status, credit_balance_paise, billing_cycle) VALUES ('qa-sub-3', 'qa-user-3', 'qa-addr-3', 2, 'container', '07:30-09:30', '{tomorrow}', 'alternate', '', 'cod', 'active', NULL, '', 'monthly_postpaid', 'active', 0, 'monthly');",
    ])

    # Active dues collection request for Priya Patel (₹64, code 5678)
    stmts.append(
        f"INSERT INTO dues_collection_requests(id, customer_id, vendor_id, requested_amount_paise, collected_amount_paise, status, verification_code, note, created_at, updated_at)"
        f" VALUES ('qa-dreq-2', 'qa-user-2', 'qa-vendor-2', 6400, 0, 'requested', '5678', 'Collect ₹64 pending dues on next visit', '{now}', '{now}');"
    )

    # Historical & today orders + payments + today routes/stops
    # Priya (qa-user-2, ₹32/jar): 6 jars over last 7d -> 2 cash (₹64), 2 upi (₹64), 2 unpaid (₹64) = ₹192 billed (₹128 paid + ₹64 due)
    priya_hist = [
        ("qa-ord-u2-d5", 5, 2, 6400, "cod", "paid_cash"),
        ("qa-ord-u2-d3", 3, 2, 6400, "upi", "paid_upi"),
        ("qa-ord-u2-d2", 2, 2, 6400, "cod", "unpaid"),
    ]
    for oid, ago, qty, tot, pm, ps in priya_hist:
        d_iso = (today_d - _dt.timedelta(days=ago)).isoformat()
        ws = f"{d_iso}T08:30:00+05:30"
        ca = f"{d_iso}T03:00:00+00:00"
        items = json.dumps([{"sku": "container", "qty": qty}])
        stmts.append(
            f"INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, quote_hash, quote_rate_version, created_at, platform_margin_paise, vendor_buy_paise)"
            f" VALUES ('{oid}', 'qa-user-2', 'qa-addr-2', '{items}', {qty}, {qty}, 0, {tot}, 0, 0, {tot}, '{pm}', '{ps}', 'delivered', '{ws}', '', 'seed:{oid}', 'seed', 'v1', '{ca}', {qty * 1000}, {qty * 2200});"
        )
        if ps in ("paid_cash", "paid_upi"):
            method = "upi" if ps == "paid_upi" else "cod"
            pref = f"{'upi' if method == 'upi' else 'cash'}:{oid}"
            stmts.append(
                f"INSERT INTO payments(id, order_id, user_id, amount, method, provider_ref, status, created_at, verified_at)"
                f" VALUES ('pay-{oid}', '{oid}', 'qa-user-2', {tot}, '{method}', '{pref}', 'paid', '{ca}', '{ca}');"
            )

    # Aarav (qa-user-1, ₹30/jar): 5 days of delivered orders + 1 cancelled
    for ago, qty, pm, ps in [(6, 1, "cod", "paid_cash"), (4, 2, "upi", "paid_upi"), (2, 1, "cod", "paid_cash"), (1, 1, "upi", "paid_upi")]:
        oid = f"qa-ord-u1-d{ago}"
        d_iso = (today_d - _dt.timedelta(days=ago)).isoformat()
        ws = f"{d_iso}T08:00:00+05:30"
        ca = f"{d_iso}T02:30:00+00:00"
        tot = qty * 3000
        items = json.dumps([{"sku": "container", "qty": qty}])
        method = "upi" if ps == "paid_upi" else "cod"
        pref = f"{'upi' if method == 'upi' else 'cash'}:{oid}"
        stmts.extend([
            f"INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, quote_hash, quote_rate_version, created_at, platform_margin_paise, vendor_buy_paise) VALUES ('{oid}', 'qa-user-1', 'qa-addr-1', '{items}', {qty}, {qty}, 0, {tot}, 0, 0, {tot}, '{pm}', '{ps}', 'delivered', '{ws}', '', 'seed:{oid}', 'seed', 'v1', '{ca}', {qty * 700}, {qty * 2300});",
            f"INSERT INTO payments(id, order_id, user_id, amount, method, provider_ref, status, created_at, verified_at) VALUES ('pay-{oid}', '{oid}', 'qa-user-1', {tot}, '{method}', '{pref}', 'paid', '{ca}', '{ca}');",
        ])

    # Kabir (qa-user-3, custom rate ₹28/jar): 2 delivered orders (1 paid ₹56, 1 unpaid ₹28)
    for oid, ago, qty, ps in [("qa-ord-u3-d4", 4, 2, "paid_cash"), ("qa-ord-u3-d1", 1, 1, "unpaid")]:
        d_iso = (today_d - _dt.timedelta(days=ago)).isoformat()
        ws = f"{d_iso}T07:30:00+05:30"
        ca = f"{d_iso}T02:00:00+00:00"
        tot = qty * 2800
        items = json.dumps([{"sku": "container", "qty": qty}])
        stmts.append(
            f"INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, quote_hash, quote_rate_version, created_at, platform_margin_paise, vendor_buy_paise)"
            f" VALUES ('{oid}', 'qa-user-3', 'qa-addr-3', '{items}', {qty}, {qty}, 0, {tot}, 0, 0, {tot}, 'cod', '{ps}', 'delivered', '{ws}', '', 'seed:{oid}', 'seed', 'v1', '{ca}', 0, 0);"
        )
        if ps == "paid_cash":
            stmts.append(
                f"INSERT INTO payments(id, order_id, user_id, amount, method, provider_ref, status, created_at, verified_at)"
                f" VALUES ('pay-{oid}', '{oid}', 'qa-user-3', {tot}, 'cod', 'cash:{oid}', 'paid', '{ca}', '{ca}');"
            )

    # Today's routes + active OTP stops (one per vendor/rider/user)
    today_ws = f"{today_iso}T08:00:00+05:30"
    today_stops = [
        ("qa-route-1", "qa-vendor-1", "zone_bhopal", "qa-stop-1", "qa-ord-today-1", "qa-user-1", "qa-addr-1", "qa-rider-1", 1, 3000, "1234", 700, 2300),
        ("qa-route-2", "qa-vendor-2", "zone_indore", "qa-stop-2", "qa-ord-today-2", "qa-user-2", "qa-addr-2", "qa-rider-2", 2, 6400, "4321", 2000, 4400),
        ("qa-route-3", "qa-vendor-3", "zone_satna", "qa-stop-3", "qa-ord-today-3", "qa-user-3", "qa-addr-3", "qa-rider-3", 1, 2800, "8765", 0, 0),
    ]
    otp_exp = (now_dt + _dt.timedelta(hours=12)).isoformat()
    for rtid, vid, zid, sid, oid, uid, aid, rid, seq_qty, tot, otp, marg, vbuy in today_stops:
        items = json.dumps([{"sku": "container", "qty": seq_qty}])
        stmts.extend([
            f"INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('{rtid}', '{today_iso}', '{vid}', '{zid}', 'active');",
            f"INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge, total, payment_mode, payment_status, state, window_start, window_end, idempotency_key, quote_hash, quote_rate_version, created_at, delivery_otp, platform_margin_paise, vendor_buy_paise) VALUES ('{oid}', '{uid}', '{aid}', '{items}', {seq_qty}, 0, 0, {tot}, 0, 0, {tot}, 'cod', 'unpaid', 'dispatched', '{today_ws}', '', 'seed:{oid}', 'seed', 'v1', '{now}', '{otp}', {marg}, {vbuy});",
            f"INSERT INTO stops(id, route_id, order_id, customer_id, rider_id, seq, fulls_exp, empties_exp, version, status, pod_otp, pod_attempts, pod_otp_expires_at, items_json) VALUES ('{sid}', '{rtid}', '{oid}', '{uid}', '{rid}', 1, {seq_qty}, 0, 1, 'pending', '{otp}', 0, '{otp_exp}', '{items}');",
        ])

    return stmts


async def verify_local() -> dict:
    raw = get_connection(":memory:")
    init_schema(raw)
    migs = sorted((SRC_ROOT / "app" / "db" / "migrations").glob("*.sql"))
    for p in migs:
        try:
            raw.executescript(p.read_text(encoding="utf-8"))
        except Exception as exc:
            if "duplicate column" not in str(exc).lower():
                raise
    # Seed 2 dummy admin accounts to confirm admin preservation
    raw.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES ('adm1', '+917828442476', 'Admin 1', 'admin', '2026-10-01T00:00:00Z'), ('adm2', '+919302190067', 'Ayush', 'admin', '2026-10-01T00:00:00Z')"
    )
    raw.commit()

    pwd_hash = await hash_password(USER_PASS)
    stmts = build_reset_and_seed_statements(pwd_hash)
    for sql in stmts:
        raw.execute(sql)
    raw.commit()

    aconn = AsyncSqliteConn(raw)
    auth = AuthService(aconn)
    logins = {
        "user1": bool((await auth.user_login("+919000000101", USER_PASS, "dev-u1")).get("access_token")),
        "user2": bool((await auth.user_login("+919000000201", USER_PASS, "dev-u2")).get("access_token")),
        "user3": bool((await auth.user_login("+919000000301", USER_PASS, "dev-u3")).get("access_token")),
        "vendor1": bool((await auth.code_login("+919000000102", "222222", "dev-v1", expected_role="vendor")).get("access_token")),
        "vendor2": bool((await auth.code_login("+919000000202", "444444", "dev-v2", expected_role="vendor")).get("access_token")),
        "vendor3": bool((await auth.code_login("+919000000302", "666666", "dev-v3", expected_role="vendor")).get("access_token")),
        "rider1": bool((await auth.rider_login("+919000000103", "Rohan Verma", "333333", "dev-r1")).get("access_token")),
        "rider2": bool((await auth.rider_login("+919000000203", "Vikram Chauhan", "555555", "dev-r2")).get("access_token")),
        "rider3": bool((await auth.rider_login("+919000000303", "Deepak Tiwari", "777777", "dev-r3")).get("access_token")),
    }
    admins = [dict(r) for r in raw.execute("SELECT id, phone, role FROM users WHERE role = 'admin' ORDER BY phone").fetchall()]
    counts = {
        "admins": len(admins),
        "users": raw.execute("SELECT COUNT(*) FROM users WHERE role = 'user'").fetchone()[0],
        "vendors": raw.execute("SELECT COUNT(*) FROM users WHERE role = 'vendor'").fetchone()[0],
        "riders": raw.execute("SELECT COUNT(*) FROM users WHERE role = 'rider'").fetchone()[0],
        "orders": raw.execute("SELECT COUNT(*) FROM orders").fetchone()[0],
        "stops": raw.execute("SELECT COUNT(*) FROM stops").fetchone()[0],
        "subscriptions": raw.execute("SELECT COUNT(*) FROM subscriptions").fetchone()[0],
    }
    assert all(logins.values()), f"Login check failed: {logins}"
    assert counts["admins"] == 2 and counts["users"] == 3 and counts["vendors"] == 3 and counts["riders"] == 3
    return {"logins": logins, "counts": counts}


def _d1_post(url: str, headers: dict[str, str], sql: str) -> dict:
    req = urllib.request.Request(
        url,
        data=json.dumps({"sql": sql}).encode("utf-8"),
        headers=headers,
        method="POST",
    )
    try:
        with urllib.request.urlopen(req, timeout=30) as resp:
            body = json.loads(resp.read().decode("utf-8"))
            if not body.get("success"):
                raise RuntimeError(f"D1 query failed: {body}")
            return body
    except urllib.error.HTTPError as exc:
        err_body = exc.read().decode("utf-8", errors="replace")
        raise RuntimeError(f"D1 HTTP {exc.code}: {err_body} (sql preview: {sql[:160]!r})") from exc


def apply_remote(token: str, pwd_hash: str) -> dict:
    url = f"https://api.cloudflare.com/client/v4/accounts/{ACCOUNT_ID}/d1/database/{D1_DATABASE_ID}/query"
    headers = {"Authorization": f"Bearer {token}", "Content-Type": "application/json"}
    stmts = build_reset_and_seed_statements(pwd_hash)
    # Run each statement (or fallback past missing optional tables if needed, no — keep strict or check table existence)
    for idx, sql in enumerate(stmts):
        try:
            _d1_post(url, headers, sql)
        except RuntimeError as exc:
            if "no such table" in str(exc).lower() and sql.startswith("DELETE FROM "):
                continue
            raise RuntimeError(f"Statement #{idx} failed: {exc}") from exc

    verify_sql = "SELECT role, COUNT(*) AS n FROM users GROUP BY role ORDER BY role;"
    body = _d1_post(url, headers, verify_sql)
    admins_body = _d1_post(url, headers, "SELECT id, phone, name, role FROM users WHERE role = 'admin' ORDER BY phone;")
    return {
        "role_counts": body["result"][0]["results"],
        "admins": admins_body["result"][0]["results"],
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Wipe non-admin D1 data and seed fresh 3x3x3 QA data.")
    ap.add_argument("--verify-local", action="store_true")
    ap.add_argument("--apply-remote", action="store_true")
    ap.add_argument("--token", default=os.environ.get("CLOUDFLARE_API_TOKEN", ""))
    args = ap.parse_args()

    if args.verify_local:
        print(json.dumps(asyncio.run(verify_local()), indent=2))
    if args.apply_remote:
        if not args.token:
            print("Missing --token or CLOUDFLARE_API_TOKEN", file=sys.stderr)
            return 2
        pwd_hash = asyncio.run(hash_password(USER_PASS))
        print(json.dumps(apply_remote(args.token, pwd_hash), indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
