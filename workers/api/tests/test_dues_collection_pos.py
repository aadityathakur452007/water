from __future__ import annotations

import datetime as _dt
import sys
from pathlib import Path

from starlette.testclient import TestClient

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.api.auth_deps import get_current_user  # noqa: E402
from app.api.deps import get_db_conn  # noqa: E402
from app.api.v1 import payments as pay_mod, rider as rider_mod  # noqa: E402
from app.api.v1.admin import _common as admin_common  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.db_schema import reset_schema_cache  # noqa: E402
from app.main import create_app  # noqa: E402

NOW_ISO = _dt.datetime.now(_dt.timezone.utc).isoformat()


def _seed():
    reset_schema_cache()
    c = get_connection(":memory:")
    base = API_ROOT / "src" / "app" / "db" / "migrations"
    for p in sorted(base.glob("*.sql")):
        if p.name in ("009_demo.sql", "011_port.sql"):
            continue
        c.executescript(p.read_text())

    c.execute(
        "INSERT INTO users(id, phone, name, role, created_at) VALUES"
        " ('v1', '+919800000001', 'Vendor One', 'vendor', ?),"
        " ('v2', '+919800000002', 'Vendor Two', 'vendor', ?)",
        (NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO vendor_profile(user_id, on_duty, in_hand, per_stop_fee)"
        " VALUES ('v1', 1, 10000, 1000), ('v2', 1, 0, 1000)",
    )
    c.execute(
        "INSERT INTO users(id, phone, name, role, assigned_vendor_id, created_at) VALUES"
        " ('r1', '+919800000010', 'Raju Rider', 'rider', 'v1', ?),"
        " ('u1', '+919800000020', 'Priya Sharma', 'user', 'v1', ?),"
        " ('u2', '+919800000021', 'Amit Verma', 'user', 'v1', ?),"
        " ('u3', '+919800000022', 'Other Vendor', 'user', 'v2', ?),"
        " ('adm1', '+919800000099', 'Super Admin', 'admin', NULL, ?)",
        (NOW_ISO, NOW_ISO, NOW_ISO, NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO rider_profile(user_id, duty_status, duty_on, updated_at)"
        " VALUES ('r1', 'on_duty', ?, ?)",
        (NOW_ISO, NOW_ISO),
    )
    c.execute(
        "INSERT INTO addresses(id, user_id, formatted, landmark, pincode, lift_flag)"
        " VALUES ('a1', 'u1', 'Flat 402, Sector 14', 'Near Park', '110001', 1),"
        " ('a2', 'u2', 'House 12, Sector 9', '', '110002', 0)",
    )
    c.execute(
        "INSERT INTO ledger(customer_id, held, deposit_paid, deposit_refunded, dues)"
        " VALUES ('u1', 2, 30000, 0, 36000),"
        " ('u2', 1, 15000, 0, 48000),"
        " ('u3', 1, 15000, 0, 20000)",
    )
    c.commit()
    return c


def _client_for(c, actor: dict) -> TestClient:
    app = create_app()
    app.dependency_overrides[get_db_conn] = lambda: AsyncSqliteConn(c)
    app.dependency_overrides[get_current_user] = lambda: actor
    app.dependency_overrides[pay_mod._user] = lambda: actor
    app.dependency_overrides[rider_mod._rider] = lambda: actor
    app.dependency_overrides[admin_common.Admin] = lambda: actor
    return TestClient(app)


def test_customer_pickup_request_and_rider_money_pos_flow():
    c = _seed()
    cust = _client_for(c, {"id": "u1", "role": "user"})
    rider = _client_for(c, {"id": "r1", "role": "rider"})
    admin = _client_for(c, {"id": "adm1", "role": "admin"})

    # 1. Over-dues request rejected cleanly
    bad_req = cust.post(
        "/v1/billing/dues/request",
        headers={"Idempotency-Key": "req-over"},
        json={"amount_paise": 999900},
    )
    assert bad_req.status_code == 400

    # 2. Valid request creates open pickup with 4-digit settlement code
    ok_req = cust.post(
        "/v1/billing/dues/request",
        headers={"Idempotency-Key": "req-1"},
        json={"note": "Morning slot please"},
    )
    assert ok_req.status_code == 201
    body = ok_req.json()
    code = body["request"]["verification_code"]
    assert len(code) == 4 and code.isdigit()
    assert body["request"]["requested_amount_paise"] == 36000

    # Idempotent replay returns exact same request/code
    replay = cust.post(
        "/v1/billing/dues/request",
        headers={"Idempotency-Key": "req-1"},
        json={"note": "Morning slot please"},
    )
    assert replay.status_code == 201
    assert replay.json()["request"]["id"] == body["request"]["id"]
    assert replay.json()["request"]["verification_code"] == code

    # 2b. Notification persisted for BOTH vendor and rider with dues & requested amount (no verification code)
    import json as _json

    vendor_client = _client_for(c, {"id": "v1", "role": "vendor"})
    v_notifs = [
        dict(r)
        for r in c.execute(
            "SELECT type, entity_id, payload_json FROM notifications WHERE user_id = 'v1' AND type = 'dues_pickup_requested'"
        ).fetchall()
    ]
    r_notifs = [
        dict(r)
        for r in c.execute(
            "SELECT type, entity_id, payload_json FROM notifications WHERE user_id = 'r1' AND type = 'dues_pickup_requested'"
        ).fetchall()
    ]
    assert len(v_notifs) == 1 and len(r_notifs) == 1
    vp_payload = _json.loads(v_notifs[0]["payload_json"])
    assert vp_payload["customer_id"] == "u1"
    assert vp_payload["dues_paise"] == 36000
    assert vp_payload["requested_amount_paise"] == 36000
    assert "verification_code" not in vp_payload
    assert vp_payload == _json.loads(r_notifs[0]["payload_json"])

    # Vendor customer view shows pending pickup while dues remain 36000 until collection is submitted
    vcusts = vendor_client.get("/v1/vendor/customers").json()["customers"]
    u1_v = next(x for x in vcusts if x["customer_id"] == "u1")
    assert u1_v["dues"] == 36000
    assert u1_v["pending_dues_pickup"]["requested_amount_paise"] == 36000
    assert "verification_code" not in u1_v["pending_dues_pickup"]

    # 3. Rider Money POS sees request & unpaid customers, NEVER exposes verification_code
    pos_r = rider.get("/v1/rider/money")
    assert pos_r.status_code == 200
    pos = pos_r.json()
    assert pos["summary"]["total_pending_dues_paise"] == 84000
    assert pos["summary"]["requested_count"] == 1
    assert pos["summary"]["unpaid_count"] == 2
    assert len(pos["requests"]) == 1
    assert pos["requests"][0]["customer_id"] == "u1"
    assert "verification_code" not in pos["requests"][0]
    u1_row = next(x for x in pos["customers"] if x["customer_id"] == "u1")
    assert u1_row["payment_state"] == "pickup_requested"
    assert "verification_code" not in u1_row["active_request"]

    # 4. Security: absurd over-cap amount blocked
    over_collect = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "col-over"},
        json={"customer_id": "u1", "amount_paise": 999900, "verification_code": code},
    )
    assert over_collect.status_code == 400
    assert over_collect.json()["error"]["details"]["code"] == "DUES_EXCEEDED"

    # 5. Security: wrong/missing verification code blocked for open pickup request
    wrong_code = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "col-badcode"},
        json={"customer_id": "u1", "amount_paise": 36000, "verification_code": "0000"},
    )
    assert wrong_code.status_code == 400
    assert wrong_code.json()["error"]["details"]["code"] == "INVALID_VERIFICATION_CODE"

    # 6. Security: cross-vendor customer isolated
    other_vendor = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "col-other"},
        json={"customer_id": "u3", "amount_paise": 10000},
    )
    assert other_vendor.status_code == 404

    # 7. Valid collection clears customer dues, credits vendor_profile.in_hand, syncs everywhere
    good = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "col-1"},
        json={
            "customer_id": "u1",
            "amount_paise": 36000,
            "request_id": body["request"]["id"],
            "verification_code": code,
        },
    )
    assert good.status_code == 200
    g = good.json()
    assert g["collected_paise"] == 36000
    assert g["remaining_dues_paise"] == 0
    assert g["verified_with_code"] is True

    # Customer ledger & dues reflect 0 dues + recent receipt
    led_me = cust.get("/v1/ledger/me").json()
    assert led_me["dues"] == 0
    assert led_me["active_request"] is None
    assert led_me["recent_receipt"]["amount_paise"] == 36000

    # Vendor custody (in_hand) increased from 10000 -> 46000
    vp = c.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    assert int(vp["in_hand"]) == 46000

    # Rider Money POS shows u1 moved to paid_today, totals updated
    pos_after = rider.get("/v1/rider/money").json()
    assert pos_after["summary"]["dues_collected_today_paise"] == 36000
    assert pos_after["summary"]["total_pending_dues_paise"] == 48000
    assert pos_after["summary"]["paid_today_count"] == 1
    assert pos_after["summary"]["requested_count"] == 0
    u1_after = next(x for x in pos_after["customers"] if x["customer_id"] == "u1")
    assert u1_after["payment_state"] == "paid_today"

    # Admin reconciliation shows today's dues cash collection and reduced receivable
    reco = admin.get("/v1/admin/reconciliation").json()
    assert reco["dues_cash_collected_today"] == 36000
    assert len(reco["dues_collections"]) == 1
    assert reco["dues_collections"][0]["customer_id"] == "u1"
    assert reco["dues_collections"][0]["verified_with_code"] is True


def test_walkup_partial_collection_and_cod_counter_sale_rejects_upi():
    c = _seed()
    rider = _client_for(c, {"id": "r1", "role": "rider"})

    # Rejects UPI mode on Rider Quick Deliver / Counter Sale
    upi_sale = rider.post(
        "/v1/rider/counter-sale",
        json={"sale_kind": "extra_jars", "customer_id": "u2", "qty": 1, "payment_mode": "upi"},
    )
    assert upi_sale.status_code == 400

    # Walk-up partial dues collection (no open pickup request needed for unrequested customer)
    partial = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "walk-1"},
        json={"customer_id": "u2", "amount_paise": 20000, "note": "Partial cash at gate"},
    )
    assert partial.status_code == 200
    assert partial.json()["remaining_dues_paise"] == 28000

    # Off-duty rider cannot collect cash
    c.execute("UPDATE rider_profile SET duty_status = 'off_duty' WHERE user_id = 'r1'")
    c.commit()
    off_duty = rider.post(
        "/v1/rider/money/collect",
        headers={"Idempotency-Key": "walk-2"},
        json={"customer_id": "u2", "amount_paise": 10000},
    )
    assert off_duty.status_code == 400
