"""Seed a complete, properly linked QA User + Vendor + Rider trio (idempotent).

Creates:
- Dummy Vendor  : +919000000102 / code 222222 (Vendor App access-code login)
- Dummy User    : +919000000101 / Water@123 (User App phone+password login), assigned to Dummy Vendor
- Dummy Rider   : +919000000103 / code 333333 (Rider App access-code login), assigned to Dummy Vendor

Usage:
    python workers/api/scripts/seed_qa_trio.py [--db ./data/shodasha.db]
    wrangler d1 execute shodasha --remote --file=./qa_trio_seed.sql
"""

from __future__ import annotations

import argparse
import asyncio
import datetime as _dt
import hashlib
import json
import os
import sys
from pathlib import Path

API_ROOT = Path(__file__).resolve().parents[1]
SRC_ROOT = API_ROOT / "src"
if str(SRC_ROOT) not in sys.path:
    sys.path.insert(0, str(SRC_ROOT))

from app.core.passwords import hash_password  # noqa: E402
from app.db import get_connection, init_schema  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.services.auth_service import AuthService  # noqa: E402

VENDOR_ID = "qa-vendor-1"
VENDOR_PHONE = "+919000000102"
VENDOR_CODE = "222222"

USER_ID = "qa-user-1"
USER_PHONE = "+919000000101"
USER_PASS = "Water@123"

RIDER_ID = "qa-rider-1"
RIDER_PHONE = "+919000000103"
RIDER_CODE = "333333"

ZONE_ID = "zone_bhopal"


def _migrations() -> list[Path]:
    return sorted((SRC_ROOT / "app" / "db" / "migrations").glob("*.sql"))


def _sha256(text: str) -> str:
    return hashlib.sha256(text.encode("utf-8")).hexdigest()


def build_sql(user_password_hash: str) -> str:
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    exp = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(days=180)).isoformat()
    vendor_hash = _sha256(VENDOR_CODE)
    rider_hash = _sha256(RIDER_CODE)

    return f"""-- qa_trio_seed.sql — QA User + Vendor + Rider trio with assignments (idempotent)
INSERT OR IGNORE INTO zones (id, name, pincodes, active)
VALUES ('{ZONE_ID}', 'Bhopal Core', '462001,462011,462016', 1);

INSERT OR REPLACE INTO config (key, value, effective_from, updated_by, updated_at)
VALUES ('access_code_login_enabled', '1', '{now}', 'seed_qa_trio', '{now}');

-- 1. Dummy Vendor (+919000000102 / code 222222)
INSERT OR REPLACE INTO users (
    id, phone, name, role, language, kyc_status, suspended, created_at
) VALUES (
    '{VENDOR_ID}', '{VENDOR_PHONE}', 'QA Water Vendor', 'vendor', 'hi', 'verified', 0, '{now}'
);

INSERT OR REPLACE INTO vendor_profile (
    user_id, max_stops_per_shift, max_jars_per_shift,
    per_stop_fee, active, on_duty, in_hand, kyc_note, review_hold, updated_at
) VALUES (
    '{VENDOR_ID}', 50, 100, 0, 1, 1, 0, 'qa trio seed', 0, '{now}'
);

INSERT OR IGNORE INTO vendor_zones (vendor_id, zone_id, priority)
VALUES ('{VENDOR_ID}', '{ZONE_ID}', 0);

INSERT OR REPLACE INTO access_codes (
    id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at
) VALUES (
    'qa-code-vendor-1', '{VENDOR_ID}', '{vendor_hash}', '••22', 'vendor', '{exp}', NULL, 'seed_qa_trio', '{now}'
);

-- 2. Dummy User (+919000000101 / Water@123) assigned to Dummy Vendor
INSERT OR REPLACE INTO users (
    id, phone, name, email, password_hash, password_updated_at, role, language,
    kyc_status, suspended, assigned_vendor_id, is_offline_customer, created_via, created_at
) VALUES (
    '{USER_ID}', '{USER_PHONE}', 'QA Customer', 'qa.customer@shodasha.test',
    '{user_password_hash}', '{now}', 'user', 'en',
    'unverified', 0, '{VENDOR_ID}', 0, 'app', '{now}'
);

INSERT OR REPLACE INTO addresses (
    id, user_id, type, label, lat, lng, formatted, landmark, pincode, lift_flag, serviceable, created_at
) VALUES (
    'qa-addr-1', '{USER_ID}', 'home', 'Home', 23.2332, 77.4343,
    '12 MP Nagar Zone 1, Bhopal 462011', 'Near DB Mall', '462011', 1, 1, '{now}'
);

INSERT OR REPLACE INTO ledger (
    customer_id, held, deposit_paid, deposit_refunded, dues, wallet_balance, rate_override
) VALUES ('{USER_ID}', 0, 0, 0, 0, 0, NULL);

-- 3. Dummy Rider (+919000000103 / code 333333) assigned to Dummy Vendor
INSERT OR REPLACE INTO users (
    id, phone, name, role, language, kyc_status, suspended, assigned_vendor_id, created_at
) VALUES (
    '{RIDER_ID}', '{RIDER_PHONE}', 'QA Rider', 'rider', 'hi', 'verified', 0, '{VENDOR_ID}', '{now}'
);

INSERT OR REPLACE INTO rider_profile (
    user_id, duty_status, duty_on, tracking_armed, updated_at
) VALUES ('{RIDER_ID}', 'on_duty', '{now}', 1, '{now}');

INSERT OR REPLACE INTO access_codes (
    id, user_id, code_hash, masked_hint, expected_role, expires_at, revoked_at, created_by, created_at
) VALUES (
    'qa-code-rider-1', '{RIDER_ID}', '{rider_hash}', '••33', 'rider', '{exp}', NULL, '{VENDOR_ID}', '{now}'
);
"""


async def _run(db_path: str, write_sql: bool) -> dict:
    if db_path != ":memory:":
        Path(db_path).parent.mkdir(parents=True, exist_ok=True)
    conn = get_connection(db_path)
    init_schema(conn)
    for path in _migrations():
        sql = path.read_text(encoding="utf-8")
        try:
            conn.executescript(sql)
        except Exception as exc:
            if "duplicate column" not in str(exc).lower():
                raise
            import sqlite3 as _sqlite3

            buf = ""
            for line in sql.splitlines(keepends=True):
                buf += line
                if _sqlite3.complete_statement(buf):
                    stmt = buf.strip()
                    buf = ""
                    if stmt:
                        try:
                            conn.execute(stmt)
                        except Exception as exc2:
                            if "duplicate column" not in str(exc2).lower():
                                raise

    pwd_hash = await hash_password(USER_PASS)
    sql_text = build_sql(pwd_hash)
    if write_sql:
        (API_ROOT / "qa_trio_seed.sql").write_text(sql_text, encoding="utf-8")

    conn.executescript(sql_text)
    conn.commit()

    # Verify all 3 logins work end-to-end against AuthService
    aconn = AsyncSqliteConn(conn)
    auth = AuthService(aconn)
    u_sess = await auth.user_login(USER_PHONE, USER_PASS, "qa-dev-user")
    v_sess = await auth.code_login(VENDOR_PHONE, VENDOR_CODE, "qa-dev-vendor", expected_role="vendor")
    r_sess = await auth.rider_login(RIDER_PHONE, "QA Rider", RIDER_CODE, "qa-dev-rider")

    u_row = conn.execute(
        "SELECT id, phone, role, assigned_vendor_id, is_offline_customer FROM users WHERE id = ?",
        (USER_ID,),
    ).fetchone()
    r_row = conn.execute(
        "SELECT id, phone, role, assigned_vendor_id FROM users WHERE id = ?",
        (RIDER_ID,),
    ).fetchone()
    return {
        "db": db_path,
        "vendor": {"id": VENDOR_ID, "phone": VENDOR_PHONE, "code": VENDOR_CODE, "login_ok": bool(v_sess.get("access_token"))},
        "user": {
            "id": USER_ID,
            "phone": USER_PHONE,
            "password": USER_PASS,
            "assigned_vendor_id": u_row["assigned_vendor_id"],
            "login_ok": bool(u_sess.get("access_token")),
        },
        "rider": {
            "id": RIDER_ID,
            "phone": RIDER_PHONE,
            "code": RIDER_CODE,
            "assigned_vendor_id": r_row["assigned_vendor_id"],
            "login_ok": bool(r_sess.get("access_token")),
        },
    }


def main() -> int:
    ap = argparse.ArgumentParser(description="Seed QA User + Vendor + Rider trio.")
    ap.add_argument("--db", default=os.environ.get("SHODASHA_DB_PATH", "./data/shodasha.db"))
    ap.add_argument("--no-sql", action="store_true")
    args = ap.parse_args()
    out = asyncio.run(_run(args.db, write_sql=not args.no_sql))
    print(json.dumps(out, indent=2))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
