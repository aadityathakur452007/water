"""Tests for Task 6b (F8): cash custody declaration chain, duty gate & rider pay/earnings."""

from __future__ import annotations

import datetime as _dt
import json
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import rider as rider_mod  # noqa: E402
from app.api.v1 import vendor as vendor_mod  # noqa: E402
from app.api.v1.admin import _common as admin_common  # noqa: E402
from app.core.time_utils import ist_today_iso  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402


def _setup_f8_fixture():
    reset_schema_cache()
    raw = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        raw.executescript(p.read_text(encoding="utf-8"))

    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    today = ist_today_iso()
    exp = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=4)).isoformat()

    raw.executemany(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, password_hash, is_offline_customer, created_at)"
        " VALUES (?, ?, ?, ?, ?, 'hash', 0, ?)",
        [
            ("adm-1", "+919900000001", "Admin", "admin", None, now),
            ("v1", "+919900000010", "Vendor 1", "vendor", None, now),
            ("v2", "+919900000020", "Vendor 2", "vendor", None, now),
            ("r1", "+919900000011", "Rider 1", "rider", "v1", now),
            ("u1", "+919900000013", "Customer 1", "user", "v1", now),
        ],
    )
    raw.executemany(
        "INSERT INTO vendor_profile(user_id, active, on_duty, duty_on, in_hand, vendor_buy_paise, customer_sell_paise)"
        " VALUES (?, 1, 1, ?, 0, 2300, 3000)",
        [("v1", now), ("v2", now)],
    )
    raw.execute(
        "INSERT INTO rider_profile(user_id, duty_status, duty_on, monthly_pay_paise, per_stop_fee_paise)"
        " VALUES ('r1', 'on_duty', ?, 1200000, 1500)",
        (now,),
    )
    raw.execute(
        "INSERT INTO addresses(id, user_id, type, label, formatted, pincode, serviceable, created_at)"
        " VALUES ('a1', 'u1', 'home', 'Home', 'B-12 Bhopal', '462011', 1, ?)",
        (now,),
    )
    raw.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues, advance_paise)"
        " VALUES ('u1', 2, 0, 0, 0, 0)"
    )
    raw.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, m, water_bill, deposit_due, cap_charge,"
        " total, payment_mode, payment_status, state, window_start, window_end, idempotency_key,"
        " platform_margin_paise, vendor_buy_paise, created_at)"
        " VALUES ('ord-1', 'u1', 'a1', ?, 2, 0, 0, 6000, 0, 0, 6000, 'cod', 'unpaid', 'dispatched', ?, ?, 'k1', 1400, 4600, ?)",
        (
            json.dumps([{"sku": "container", "qty": 2}]),
            f"{today}T08:00:00+05:30",
            f"{today}T10:00:00+05:30",
            now,
        ),
    )
    raw.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('rt-1', ?, 'v1', 'z1', 'active')",
        (today,),
    )
    raw.execute(
        "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp, empties_exp,"
        " version, status, rider_id, pod_otp, pod_otp_expires_at, pod_attempts)"
        " VALUES ('stop-1', 'rt-1', 'ord-1', 'u1', 1, 2, 2, 1, 'pending', 'r1', '1234', ?, 0)",
        (exp,),
    )
    raw.commit()

    actor_state: dict[str, dict] = {
        "user": {
            "id": "r1",
            "sub": "r1",
            "role": "rider",
            "name": "Rider 1",
            "phone": "+919900000011",
            "suspended": 0,
            "deleted_at": None,
            "deletion_purge_after": None,
        }
    }

    app = create_app()
    ac = AsyncSqliteConn(raw)
    app.dependency_overrides[get_db_conn] = lambda: ac
    app.dependency_overrides[get_current_user] = lambda: actor_state["user"]
    app.dependency_overrides[rider_mod._rider] = lambda: actor_state["user"]
    app.dependency_overrides[vendor_mod._vendor] = lambda: actor_state["user"]
    app.dependency_overrides[admin_common.Admin] = lambda: actor_state["user"]
    return TestClient(app), raw, actor_state


def _switch_actor(actor_state: dict, uid: str, role: str, name: str, phone: str) -> None:
    actor_state["user"] = {
        "id": uid,
        "sub": uid,
        "role": role,
        "name": name,
        "phone": phone,
        "suspended": 0,
        "deleted_at": None,
        "deletion_purge_after": None,
    }


def test_rider_duty_gate_and_cash_declaration_chain_tally_only():
    client, raw, actor_state = _setup_f8_fixture()
    try:
        # 1. Zero-cash toggle off -> on passes cleanly without blocking
        r0_off = client.post("/v1/rider/duty", json={"status": "off_duty"})
        assert r0_off.status_code == 200, r0_off.text
        assert r0_off.json()["pending_cash_declaration"] is False
        r0_on = client.post("/v1/rider/duty", json={"status": "on_duty"})
        assert r0_on.status_code == 200, r0_on.text

        # 2. Deliver stop collecting ₹60 (6000p) -> in_hand becomes 6000
        pod = client.post(
            "/v1/rider/stops/stop-1/complete",
            json={
                "delivery_otp": "1234",
                "empties_count": 2,
                "fulls_given": 2,
                "cash": 6000,
                "idempotency_key": "idem-f8-1",
            },
        )
        assert pod.status_code == 200, pod.text
        in_hand_before = raw.execute(
            "SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'"
        ).fetchone()["in_hand"]
        assert in_hand_before == 6000

        # 3. Preview reports system_total_paise = 6000
        prev = client.get("/v1/rider/cash-declaration/preview")
        assert prev.status_code == 200, prev.text
        assert prev.json()["system_total_paise"] == 6000

        # 4. Bypassing declaration with off_duty sets pending gate and blocks next on_duty
        skip_off = client.post("/v1/rider/duty", json={"status": "off_duty"})
        assert skip_off.status_code == 200, skip_off.text
        assert skip_off.json()["pending_cash_declaration"] is True
        assert skip_off.json()["pending_system_total_paise"] == 6000

        blocked_on = client.post("/v1/rider/duty", json={"status": "on_duty"})
        assert blocked_on.status_code == 409, blocked_on.text
        assert blocked_on.json()["error"]["code"] == "DECLARATION_REQUIRED"

        # 5. Submitting missed declaration (short by ₹10) clears gate & preserves in_hand
        decl = client.post(
            "/v1/rider/cash-declaration",
            json={"declared_paise": 5000, "note": "₹10 short note", "duty_off": False},
        )
        assert decl.status_code == 201, decl.text
        drow = decl.json()["declaration"]
        assert drow["system_total_paise"] == 6000
        assert drow["declared_paise"] == 5000
        assert drow["variance_paise"] == -1000
        assert drow["status"] == "submitted"
        assert decl.json()["duty"]["pending_cash_declaration"] is False

        unlock_on = client.post("/v1/rider/duty", json={"status": "on_duty"})
        assert unlock_on.status_code == 200, unlock_on.text

        # in_hand NEVER modified by declaration
        assert (
            raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()["in_hand"]
            == 6000
        )

        # 6. Vendor confirms rider declaration; cannot confirm another vendor's or vendor own
        _switch_actor(actor_state, "v2", "vendor", "Vendor 2", "+919900000020")
        v2_res = client.post(
            f"/v1/vendor/cash-declarations/{drow['id']}/review",
            json={"action": "confirm"},
        )
        assert v2_res.status_code == 404

        _switch_actor(actor_state, "v1", "vendor", "Vendor 1", "+919900000010")
        v1_list = client.get("/v1/vendor/cash-declarations")
        assert v1_list.status_code == 200
        assert len(v1_list.json()["rider_declarations"]) == 1

        v1_confirm = client.post(
            f"/v1/vendor/cash-declarations/{drow['id']}/review",
            json={"action": "confirm", "note": "Counted"},
        )
        assert v1_confirm.status_code == 200, v1_confirm.text
        assert v1_confirm.json()["declaration"]["status"] == "confirmed"

        # 7. Vendor day-close declaration before duty-off + Admin Finance review (tally-only)
        v1_duty_off = client.post(
            "/v1/vendor/duty",
            json={"on": False, "declared_paise": 6000, "note": "Evening close"},
        )
        assert v1_duty_off.status_code == 200, v1_duty_off.text
        vdecl = v1_duty_off.json()["declaration"]
        assert vdecl["actor_role"] == "vendor"
        assert vdecl["system_total_paise"] == 6000
        assert vdecl["variance_paise"] == 0

        # Vendor cannot confirm their own vendor declaration
        self_rev = client.post(
            f"/v1/vendor/cash-declarations/{vdecl['id']}/review",
            json={"action": "confirm"},
        )
        assert self_rev.status_code == 400

        # Admin lists & confirms vendor declaration; in_hand still untouched until custody/confirm
        _switch_actor(actor_state, "adm-1", "admin", "Admin", "+919900000001")
        adm_list = client.get("/v1/admin/cash-declarations?actor_role=vendor")
        assert adm_list.status_code == 200
        assert len(adm_list.json()["data"]) == 1

        adm_rev = client.post(
            f"/v1/admin/cash-declarations/{vdecl['id']}/review",
            json={"action": "confirm"},
        )
        assert adm_rev.status_code == 200, adm_rev.text
        assert adm_rev.json()["declaration"]["status"] == "confirmed"
        assert (
            raw.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()["in_hand"]
            == 6000
        )
    finally:
        raw.close()


def test_vendor_rider_pay_crud_and_rider_earnings():
    client, raw, actor_state = _setup_f8_fixture()
    try:
        # Rider sees initial earnings (1 stop fee = 1500, monthly = 1200000)
        pod = client.post(
            "/v1/rider/stops/stop-1/complete",
            json={"delivery_otp": "1234", "empties_count": 1, "fulls_given": 1, "cash": 3000},
        )
        assert pod.status_code == 200, pod.text

        earn = client.get("/v1/rider/earnings")
        assert earn.status_code == 200, earn.text
        eb = earn.json()
        assert eb["stops_today"] == 1
        assert eb["stops_month"] == 1
        assert eb["monthly_pay_paise"] == 1200000
        assert eb["per_stop_fee_paise"] == 1500
        assert eb["estimated_today_paise"] == 1500
        assert eb["estimated_month_paise"] == 1500
        assert eb["is_estimate"] is True

        # Vendor lists riders with joined duty_status & pay rates + creates & updates a rider
        _switch_actor(actor_state, "v1", "vendor", "Vendor 1", "+919900000010")
        listed = client.get("/v1/vendor/riders")
        assert listed.status_code == 200, listed.text
        assert listed.json()["data"][0]["duty_status"] == "on_duty"
        assert listed.json()["data"][0]["per_stop_fee_paise"] == 1500

        created = client.post(
            "/v1/vendor/riders",
            json={
                "name": "Rider Two",
                "phone": "9876543219",
                "monthly_pay_paise": 1000000,
                "per_stop_fee_paise": 2000,
            },
        )
        assert created.status_code == 201, created.text
        r2_id = created.json()["id"]
        assert created.json()["monthly_pay_paise"] == 1000000
        assert created.json()["per_stop_fee_paise"] == 2000

        patched = client.patch(
            f"/v1/vendor/riders/{r2_id}",
            json={"name": "Rider Two Updated", "monthly_pay_paise": None, "per_stop_fee_paise": 2500},
        )
        assert patched.status_code == 200, patched.text
        pb = patched.json()
        assert pb["name"] == "Rider Two Updated"
        assert pb["monthly_pay_paise"] is None
        assert pb["per_stop_fee_paise"] == 2500
    finally:
        raw.close()
