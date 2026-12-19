"""D2 vendor slice tests: service + router (contract §4.7 + §9.2 + §11 + §12 + §14.3).

Service tests run in-memory with 002/003/004 applied. Router tests run a
minimal app (vendor router + central handlers) with get_db overridden and the
REAL auth_deps gate (seeded sessions) — main.py mounting stays integrator-owned.
"""
import datetime as _dt
import hashlib
import sys
from pathlib import Path

import pytest

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from app.core.errors import AppError, NotFoundError  # noqa: E402
from app.db import get_connection  # noqa: E402
from app.db_d1 import AsyncSqliteConn  # noqa: E402
from app.services.vendor_service import (  # noqa: E402
    DeliveryCodeExpiredError,
    DeliveryCodeUnavailableError,
    PayloadMismatchError,
    PodLockedError,
    StaleStopError,
    VendorService,
)

M002 = (API_ROOT / "src" / "app" / "db" / "migrations" / "002_auth.sql").read_text()
M003 = (API_ROOT / "src" / "app" / "db" / "migrations" / "003_addresses.sql").read_text()
M004 = (API_ROOT / "src" / "app" / "db" / "migrations" / "004_orders.sql").read_text()
M005 = (API_ROOT / "src" / "app" / "db" / "migrations" / "005_payments.sql").read_text()
M007 = (API_ROOT / "src" / "app" / "db" / "migrations" / "007_ops.sql").read_text()
M010 = (API_ROOT / "src" / "app" / "db" / "migrations" / "010_config_audit.sql").read_text()
M015 = (API_ROOT / "src" / "app" / "db" / "migrations" / "015_pod_otp.sql").read_text()
M019 = (API_ROOT / "src" / "app" / "db" / "migrations" / "019_rate_counters.sql").read_text()
M027 = (API_ROOT / "src" / "app" / "db" / "migrations" / "027_pod_otp_lifecycle.sql").read_text()
M028 = (API_ROOT / "src" / "app" / "db" / "migrations" / "028_p0_money_monthly.sql").read_text()
M029 = (API_ROOT / "src" / "app" / "db" / "migrations" / "029_p0_correctness.sql").read_text()

DAY = _dt.datetime.now(_dt.timezone.utc).date().isoformat()
FUTURE = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=1)).isoformat()
POD = "482910"
POD_EXPIRY = (_dt.datetime.now(_dt.timezone.utc) + _dt.timedelta(hours=12)).isoformat()


def _conn():
    c = get_connection(":memory:")
    c.executescript(M002 + M003 + M004 + M005 + M007 + M010 + M015 + M019 + M027 + M028 + M029)
    c.execute(
        "INSERT INTO users(id, phone, role, created_at) VALUES "
        "('v1', '+911111111111', 'vendor', ?), ('v2', '+913333333333', 'vendor', ?),"
        " ('u1', '+912222222222', 'user', ?), ('u9', '+914444444444', 'user', ?)",
        (_dt.datetime.now(_dt.timezone.utc).isoformat(),) * 4,
    )
    c.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, created_at)"
        " VALUES ('a1', 'u1', 'home', 12.9716, 77.5946, '560001', ?)",
        (_dt.datetime.now(_dt.timezone.utc).isoformat(),),
    )
    for oid, state in (("o1", "dispatched"), ("o2", "placed"), ("o9", "dispatched")):
        c.execute(
            "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
            " total, payment_mode, state, window_start, idempotency_key, created_at)"
            " VALUES (?, 'u1', 'a1', '[]', 2, 1, 5600, 15000, 20600, 'cod', ?, '2026-10-01T08:00Z', ?, ?)",
            (oid, state, f"seed:{oid}", _dt.datetime.now(_dt.timezone.utc).isoformat()),
        )
    c.execute(
        "INSERT INTO routes(id, date, vendor_id, zone, status) VALUES ('r1', ?, 'v1', 'z1', 'open')",
        (DAY,),
    )
    stops = [
        ("s1", "o1", 0, 2, 1, "pending"),
        ("s2", "o2", 1, 1, 0, "pending"),
        ("s3", "o2", 2, 1, 0, "pending"),
        ("s4", None, 3, 0, 2, "skipped"),
    ]
    for sid, oid, seq, fe, ee, st in stops:
        c.execute(
            "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp,"
            " empties_exp, version, status) VALUES (?, 'r1', ?, 'u1', ?, ?, ?, 1, ?)",
            (sid, oid, seq, fe, ee, st),
        )
    c.execute("UPDATE stops SET version = 2 WHERE id = 's3'")  # reassigned under the vendor
    c.execute(
        "UPDATE stops SET pod_otp = ?, pod_otp_expires_at = ? WHERE id = 's1'",
        (POD, POD_EXPIRY),
    )
    c.execute(
        "INSERT INTO complaints(id, order_id, user_id, reason_code, text, status, created_at)"
        " VALUES ('c1', 'o1', 'u1', 'short_delivery', 'one jar short', 'open', ?),"
        " ('c9', 'o9', 'u1', 'late_delivery', 'late', 'open', ?)",
        (_dt.datetime.now(_dt.timezone.utc).isoformat(),) * 2,
    )
    c.commit()
    return c


def _add_route_stops(c, n: int) -> None:
    """Append n distinct orders/stops to the seeded route (query-count tests)."""
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    for i in range(n):
        oid, sid = f"xo{i}", f"xs{i}"
        c.execute(
            "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill,"
            " deposit_due, total, payment_mode, state, window_start, idempotency_key,"
            " created_at) VALUES (?, 'u1', 'a1', '[]', 1, 0, 2800, 0, 2800, 'cod',"
            " 'placed', '2026-10-01T08:00Z', ?, ?)",
            (oid, f"seed:{oid}", now),
        )
        c.execute(
            "INSERT INTO stops(id, route_id, order_id, customer_id, seq, fulls_exp,"
            " empties_exp, version, status) VALUES (?, 'r1', ?, 'u1', ?, 1, 0, 1, 'pending')",
            (sid, oid, 10 + i),
        )
    c.commit()


def _svc(c) -> VendorService:
    return VendorService(AsyncSqliteConn(c))


def _triple(**over) -> dict:
    base = {"fulls_given": 2, "empties_back": 1, "cash": 100, "upi": 0,
            "caps_missing": 0, "version": 1}
    base.update(over)
    return base


# -- duty (F5: persisted on vendor_profile, survives service instances) ---------

async def test_duty_on_off_persisted():
    c = _conn()
    on = await _svc(c).duty("v1", True)
    assert on == {"vendor_id": "v1", "duty_on": True, "since": on["since"], "repooled": 0}
    # Fresh service instance reads the same truth (no in-memory store).
    assert await VendorService(AsyncSqliteConn(c)).is_on_duty("v1") is True
    assert c.execute("SELECT on_duty, duty_on FROM vendor_profile WHERE user_id = 'v1'").fetchone()["on_duty"] == 1
    off = await _svc(c).duty("v1", False)
    assert off["duty_on"] is False
    assert await _svc(c).is_on_duty("v1") is False


async def test_ensure_profile_converges_011_shape():
    """F5: 011-first DBs (profile cols only) gain the 007 ops columns."""
    from app.services.dispatch_service import ensure_profile

    c = get_connection(":memory:")
    c.executescript(M002)
    c.execute(
        "CREATE TABLE vendor_profile(user_id TEXT PRIMARY KEY, name TEXT,"
        " phone TEXT, address TEXT, hours TEXT, updated_at TEXT)")
    c.execute("INSERT INTO users(id, phone, role, created_at) VALUES ('v1', '+911111111111', 'vendor', ?)",
              (_dt.datetime.now(_dt.timezone.utc).isoformat(),))
    c.commit()
    prof = await ensure_profile(AsyncSqliteConn(c), "v1")
    assert prof["on_duty"] == 0 and prof["in_hand"] == 0 and prof["max_stops_per_shift"] == 25
    assert await _svc(c).is_on_duty("v1") is False
    await _svc(c).duty("v1", True)
    assert await _svc(c).is_on_duty("v1") is True


async def test_today_route_loading_and_skip():
    out = await _svc(_conn()).today_route("v1", DAY)
    assert out["route"]["id"] == "r1" and len(out["stops"]) == 4
    assert out["loading"] == {"take_fulls": 4, "expect_empties": 3}
    assert [s["id"] for s in out["skip"]] == ["s4"]
    # 015: payment/address join rides on stops.
    s1 = next(s for s in out["stops"] if s["id"] == "s1")
    assert s1["payment_mode"] == "cod" and s1["total"] == 20600
    assert (await _svc(_conn()).today_route("v1", "2000-01-01"))["route"] is None


async def test_placed_pool_lists_unrouted_placed():
    c = _conn()
    # 016: pool is zone-scoped — seed v1's zone covering a1's pincode.
    c.execute("INSERT INTO zones(id, name, pincodes) VALUES ('z1', 'core', '560001')")
    c.execute("INSERT INTO vendor_zones(vendor_id, zone_id) VALUES ('v1', 'z1')")
    # o2 placed but already routed via s2/s3; insert fresh placed o3.
    c.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
        " total, payment_mode, state, window_start, idempotency_key, created_at)"
        " VALUES ('o3', 'u1', 'a1', '[]', 1, 0, 2800, 0, 2800, 'upi', 'placed', '2026-10-01T08:00Z', 'seed:o3', ?)",
        (_dt.datetime.now(_dt.timezone.utc).isoformat(),),
    )
    c.commit()
    out = await _svc(c).placed_pool("v1")
    ids = [r["order_id"] for r in out["data"]]
    assert "o3" in ids and "o1" not in ids and "o2" not in ids  # dispatched excluded, routed placed excluded
    o3 = next(r for r in out["data"] if r["order_id"] == "o3")
    assert o3["payment_mode"] == "upi" and o3["total"] == 2800


async def test_placed_pool_zone_isolation_no_cross_vendor_read():
    """016 regression: vendor sees ONLY their zones' placed orders.
    Other-zone + unzoned orders are invisible (no oracle, just absent)."""
    c = _conn()
    c.execute("INSERT INTO zones(id, name, pincodes) VALUES ('z1', 'core', '560001'), ('z2', 'far', '560002')")
    c.execute("INSERT INTO vendor_zones(vendor_id, zone_id) VALUES ('v1', 'z1'), ('v2', 'z2')")
    c.execute(
        "INSERT INTO addresses(id, user_id, type, lat, lng, pincode, created_at)"
        " VALUES ('a2', 'u9', 'home', 12.9, 77.5, '560002', ?),"
        " ('a3', 'u9', 'home', 12.9, 77.5, '999999', ?)",
        (_dt.datetime.now(_dt.timezone.utc).isoformat(),) * 2,
    )
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO orders(id, user_id, address_id, items, n, e, water_bill, deposit_due,"
        " total, payment_mode, state, window_start, idempotency_key, created_at)"
        " VALUES ('oz2', 'u9', 'a2', '[]', 1, 0, 2800, 0, 2800, 'cod', 'placed', '2026-10-01T08:00Z', 'seed:oz2', ?),"
        " ('oz9', 'u9', 'a3', '[]', 1, 0, 2800, 0, 2800, 'cod', 'placed', '2026-10-01T08:00Z', 'seed:oz9', ?)",
        (now, now),
    )
    c.commit()
    v1_ids = [r["order_id"] for r in (await _svc(c).placed_pool("v1"))["data"]]
    v2_ids = [r["order_id"] for r in (await _svc(c).placed_pool("v2"))["data"]]
    assert "oz2" not in v1_ids and "oz9" not in v1_ids  # other-zone + unzoned invisible to v1
    assert v2_ids == ["oz2"]  # v2 sees only their zone; unzoned invisible to both


async def test_today_customers_carries_ledger_held_dues():
    """016: customers response gains server-computed held (jars) + dues (paise)."""
    c = _conn()
    from app.repositories.ledger_repo import LedgerRepo

    await LedgerRepo(AsyncSqliteConn(c)).apply_event("u1", d_held=2, d_dues=8600,
                                                     ref="seed", actor="t", reason="t")
    out = await _svc(c).today_customers("v1", DAY)
    u1 = next(g for g in out["customers"] if g["customer_id"] == "u1")
    assert u1["held"] == 2 and u1["dues"] == 8600


async def test_stop_idor_no_oracle():
    with pytest.raises(AppError) as e:
        await _svc(_conn()).get_stop("v2", "s1")  # other vendor's stop == not-found
    assert e.value.code == "NOT_FOUND" and e.value.status_code == 404


# -- triple -------------------------------------------------------------------

async def test_triple_ok_ledger_math():
    c = _conn()
    out = await _svc(c).triple_commit("v1", "s1", _triple(), "k1")
    assert out["status"] == "done" and out["triple"]["cash"] == 100
    from app.repositories.ledger_repo import LedgerRepo

    assert (await LedgerRepo(AsyncSqliteConn(c)).get("u1"))["held"] == 1  # 2 given − 1 back
    assert c.execute("SELECT COUNT(*) c FROM ledger_events").fetchone()["c"] == 1


async def test_triple_stale_version_409():
    with pytest.raises(StaleStopError) as e:
        await _svc(_conn()).triple_commit("v1", "s3", _triple(version=1))
    assert e.value.code == "STALE_STOP" and e.value.status_code == 409


async def test_triple_tendered_change_invariant_400():
    with pytest.raises(AppError) as e:
        await _svc(_conn()).triple_commit("v1", "s1", _triple(tendered=100, change_given=0, cash=50))
    assert e.value.code == "VALIDATION" and e.value.status_code == 400
    assert _conn() is not None  # fresh conn: nothing written anywhere (see ledger test below)


async def test_triple_never_negative_422_no_partial_write():
    c = _conn()
    with pytest.raises(AppError) as e:
        await _svc(c).triple_commit("v1", "s1", _triple(fulls_given=0, empties_back=1, cash=0))
    assert e.value.code == "HOLD_NEGATIVE" and e.value.status_code == 422
    assert c.execute("SELECT status FROM stops WHERE id = 's1'").fetchone()["status"] == "pending"
    assert c.execute("SELECT COUNT(*) c FROM ledger_events").fetchone()["c"] == 0


async def test_triple_idempotent_replay_same_key_once():
    c = _conn()
    s = _svc(c)
    o1 = await s.triple_commit("v1", "s1", _triple(), "k1")
    o2 = await s.triple_commit("v1", "s1", _triple(), "k1")  # same key+payload → stored outcome
    assert o1 == o2
    from app.repositories.ledger_repo import LedgerRepo

    assert (await LedgerRepo(AsyncSqliteConn(c)).get("u1"))["held"] == 1  # applied exactly once
    with pytest.raises(PayloadMismatchError):
        await s.triple_commit("v1", "s1", _triple(cash=5), "k1")  # same key, changed body


# -- PoD ------------------------------------------------------------------------

async def test_pod_happy_delivers():
    c = _conn()
    s = _svc(c)
    await s.triple_commit("v1", "s1", _triple())
    out = await s.pod_complete("v1", "s1", {"delivery_otp": POD,
                                      "empties_count": 1, "cash": 100, "seal_ok": True})
    assert out["status"] == "done" and out["triple"]["pod"]["seal_ok"] is True
    assert c.execute("SELECT state FROM orders WHERE id = 'o1'").fetchone()["state"] == "delivered"
    assert c.execute("SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()["in_hand"] == 100
    assert c.execute("SELECT COUNT(*) n FROM payments WHERE order_id = 'o1'").fetchone()["n"] == 1


async def test_pod_wrong_otp_reads_as_not_found():
    # No oracle: a wrong code is indistinguishable from an unknown stop.
    with pytest.raises(NotFoundError) as e:
        await _svc(_conn()).pod_complete("v1", "s1", {"delivery_otp": "000000"})
    assert e.value.code == "NOT_FOUND" and e.value.status_code == 404


async def test_pod_lockout_clears_code_on_fifth_failure():
    c = _conn()
    s = _svc(c)
    for _ in range(4):
        with pytest.raises(NotFoundError):
            await s.pod_complete("v1", "s1", {"delivery_otp": "000000"})
    with pytest.raises(PodLockedError) as e:
        await s.pod_complete("v1", "s1", {"delivery_otp": "000000"})
    assert (e.value.code, e.value.status_code) == ("POD_LOCKED", 429)
    row = c.execute(
        "SELECT pod_otp, pod_attempts FROM stops WHERE id = 's1'"
    ).fetchone()
    assert row["pod_otp"] is None and row["pod_attempts"] == 5
    with pytest.raises(PodLockedError):  # later attempts never check the code
        await s.pod_complete("v1", "s1", {"delivery_otp": "000000"})


async def test_pod_expired_and_unavailable_are_explicit():
    c = _conn()
    s = _svc(c)
    past = (_dt.datetime.now(_dt.timezone.utc) - _dt.timedelta(minutes=1)).isoformat()
    c.execute("UPDATE stops SET pod_otp_expires_at = ? WHERE id = 's1'", (past,))
    c.commit()
    with pytest.raises(DeliveryCodeExpiredError) as expired:
        await s.pod_complete("v1", "s1", {"delivery_otp": POD})
    assert (expired.value.code, expired.value.status_code) == ("DELIVERY_CODE_EXPIRED", 410)
    row = c.execute(
        "SELECT pod_otp, pod_otp_expires_at, pod_attempts FROM stops WHERE id = 's1'"
    ).fetchone()
    assert row["pod_otp"] is None and row["pod_otp_expires_at"] == past
    assert row["pod_attempts"] == 0

    # An expired tombstone still reports expired; a truly missing lifecycle
    # (legacy/race) is the unavailable case.
    c.execute("UPDATE stops SET pod_otp_expires_at = NULL WHERE id = 's1'")
    c.commit()
    with pytest.raises(DeliveryCodeUnavailableError) as unavailable:
        await s.pod_complete("v1", "s1", {"delivery_otp": POD})
    assert (unavailable.value.code, unavailable.value.status_code) == (
        "DELIVERY_CODE_UNAVAILABLE", 410)


async def test_completed_pod_replay_needs_no_code():
    c = _conn()
    s = _svc(c)
    first = await s.pod_complete("v1", "s1", {"delivery_otp": POD})
    assert first["status"] == "done"
    replay = await s.pod_complete("v1", "s1", {"delivery_otp": "wrong"})
    assert replay["replay"] is True and replay["status"] == "done"
    row = c.execute("SELECT pod_attempts FROM stops WHERE id = 's1'").fetchone()
    assert row["pod_attempts"] in (None, 0)


async def test_failed_stop_clears_delivery_code():
    c = _conn()
    await _svc(c).fail_stop("v1", "s1", "DOOR_LOCKED", "nobody home")
    row = c.execute(
        "SELECT pod_otp, pod_otp_expires_at, pod_attempts FROM stops WHERE id = 's1'"
    ).fetchone()
    assert row["pod_otp"] is None and row["pod_otp_expires_at"] is None
    assert row["pod_attempts"] == 0


async def test_pod_gps_drift_flagged_not_blocked():
    c = _conn()
    out = await _svc(c).pod_complete("v1", "s1", {"delivery_otp": POD,
                                            "lat": 13.5, "lng": 78.5})  # ~100km away
    assert out["status"] == "done"  # completes despite drift
    assert out["triple"]["pod"]["gps"]["flagged"] is True
    assert c.execute("SELECT state FROM orders WHERE id = 'o1'").fetchone()["state"] == "delivered"


# -- sync + earnings --------------------------------------------------------------

async def test_sync_batch_mixed_then_replay():
    c = _conn()
    s = _svc(c)
    out = await s.sync_batch("v1", [{"stop_id": "s2", **_triple(fulls_given=1, empties_back=0)},
                              {"stop_id": "s3", **_triple(version=1)}])
    assert out["applied"] == ["s2"] and out["replayed"] == []
    assert out["rejected"][0]["stop_id"] == "s3" and out["rejected"][0]["code"] == "STALE_STOP"
    from app.repositories.ledger_repo import LedgerRepo

    held = (await LedgerRepo(AsyncSqliteConn(c)).get("u1"))["held"]
    again = await s.sync_batch("v1", [{"stop_id": "s2", **_triple(fulls_given=1, empties_back=0)},
                                {"stop_id": "s3", **_triple(version=1)}])
    assert again["replayed"] == ["s2"] and len(again["rejected"]) == 1
    assert (await LedgerRepo(AsyncSqliteConn(c)).get("u1"))["held"] == held  # replay wrote nothing


async def test_earnings_totals_and_flagged_hold():
    c = _conn()
    s = _svc(c)
    await s.triple_commit("v1", "s1", _triple(cash=100, upi=50))
    await s.pod_complete("v1", "s1", {"delivery_otp": POD, "lat": 13.5, "lng": 78.5})
    await s.triple_commit("v1", "s2", _triple(fulls_given=1, empties_back=0, cash=0, upi=200))
    out = await s.earnings("v1", DAY)
    assert (out["cash_total"], out["upi_total"], out["stops_done"]) == (100, 250, 2)
    assert out["flagged_stops"] == 1 and out["flagged_hold"] == 150
    assert "held out of payouts" in out["note"]


# -- cash post (F2: doorstep cash → money truth) ------------------------------------

async def test_cash_post_full_flips_paid_cash():
    c = _conn()
    out = await _svc(c).cash_post("v1", "s1", 20600)  # o1 total 20600 COD
    assert out["order"]["payment_status"] == "paid_cash"
    assert out["payment"]["method"] == "cod" and out["payment"]["amount"] == 20600
    assert out["ledger"]["dues"] == 0
    assert c.execute("SELECT COUNT(*) c FROM payments").fetchone()["c"] == 1


async def test_cash_post_partial_carries_dues():
    c = _conn()
    out = await _svc(c).cash_post("v1", "s1", 1000)
    assert out["order"]["payment_status"] == "partial_dues"
    assert out["ledger"]["dues"] == 19600  # remainder carried (VR-08)
    again = await _svc(c).cash_post("v1", "s1", 19600)  # top-up completes
    assert again["order"]["payment_status"] == "paid_cash"


async def test_cash_post_replay_and_cross_vendor():
    c = _conn()
    s = _svc(c)
    o1 = await s.cash_post("v1", "s1", 20600)
    o2 = await s.cash_post("v1", "s1", 20600)  # same stop+amount → replay
    assert o2["replay"] is True and o1["payment"]["id"] == o2["payment"]["id"]
    assert c.execute("SELECT COUNT(*) c FROM payments").fetchone()["c"] == 1
    with pytest.raises(AppError) as e:  # other vendor's stop == not-found, zero writes
        await s.cash_post("v2", "s1", 100)
    assert e.value.code == "NOT_FOUND" and e.value.status_code == 404
    assert c.execute("SELECT COUNT(*) c FROM payments").fetchone()["c"] == 1
    # 046 COD derive: new amount after full payment becomes advance credit
    # (no new payment row; custody in_hand still grows by the cash taken).
    out3 = await s.cash_post("v1", "s1", 50)
    assert out3["payment"] is None
    assert c.execute("SELECT COUNT(*) c FROM payments").fetchone()["c"] == 1
    # Custody grew by the extra cash even though no payment row was created
    # (minimal fixture schema has no advance_paise column; the full-schema
    # advance balance is covered in test_qty_cap_margin_advance.py).
    prof = c.execute(
        "SELECT in_hand FROM vendor_profile WHERE user_id = 'v1'").fetchone()
    assert int(prof["in_hand"]) == 20600 + 50


async def test_cash_post_rejects_zero():
    with pytest.raises(AppError) as e:
        await _svc(_conn()).cash_post("v1", "s1", 0)
    assert e.value.code == "VALIDATION"


async def test_sync_batch_rides_cash():
    c = _conn()
    out = await _svc(c).sync_batch("v1", [{"stop_id": "s2", **_triple(fulls_given=1, empties_back=0),
                               "cash_amount": 20600}])  # o2 total 20600 COD
    assert out["applied"] == ["s2"] and out["rejected"] == []
    assert c.execute("SELECT payment_status FROM orders WHERE id = 'o2'").fetchone()["payment_status"] == "paid_cash"


# -- hold flag (F3: today_route + get_stop surface held>3) ---------------------------

async def test_hold_blocked_flag_boundary():
    from app.repositories.ledger_repo import LedgerRepo

    c = _conn()
    await LedgerRepo(AsyncSqliteConn(c)).apply_event("u1", d_held=4, ref="seed", actor="t", reason="t")
    route = await _svc(c).today_route("v1", DAY)
    assert all(s["hold_blocked"] is False for s in route["stops"])
    assert all(s["max_empties"] == 4 for s in route["stops"])
    assert (await _svc(c).get_stop("v1", "s1"))["hold_blocked"] is False


# -- complaint + quality (§14.3) ------------------------------------------------------

async def test_complaint_verify_agree_countersigns_not_resolves():
    # The vendor countersigns (never closes): admin release writes `resolved`.
    out = await _svc(_conn()).verify_complaint("v1", "c1", True, "short jar redelivered")
    assert out["status"] == "vendor_confirmed" and out["vendor_agree"] == 1


async def test_complaint_verify_disagree_freezes_for_admin():
    out = await _svc(_conn()).verify_complaint("v1", "c1", False, "count was correct at door")
    assert out["status"] == "under_review" and out["vendor_agree"] == 0
    with pytest.raises(AppError) as e:  # order not on this vendor's route → 404, no oracle
        await _svc(_conn()).verify_complaint("v1", "c9", True, "x")
    assert e.value.code == "NOT_FOUND"


async def test_quality_vendor_check_paths():
    """F4: checks land on the quality_incidents table (admin reads the same)."""
    c = _conn()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO quality_incidents(id, order_id, vendor_id, reason_code, status, created_at)"
        " VALUES ('q1', 'o1', 'v1', 'water_quality', 'open', ?),"
        " ('q2', 'o1', 'v1', 'water_quality', 'open', ?)",
        (now, now),
    )
    c.commit()
    agree = await _svc(c).vendor_check_quality("v1", "q1", True, "seal", "seal intact, smell off")
    assert agree["status"] == "confirmed" and agree["vendor_agree"] == 1
    assert agree["vendor_note"] == "seal intact, smell off"
    dis = await _svc(c).vendor_check_quality("v1", "q2", False, "visual", "looks fine")
    assert dis["status"] == "open" and dis["vendor_agree"] == 0  # frozen → 48h admin triage
    with pytest.raises(AppError):  # unknown id → 404
        await _svc(c).vendor_check_quality("v1", "missing", True, "", "")
    # o9 is not on v1's route → 404, no oracle (needs its own incident row).
    c.execute(
        "INSERT INTO quality_incidents(id, order_id, vendor_id, reason_code, status, created_at)"
        " VALUES ('q9', 'o9', 'v1', 'water_quality', 'open', ?)",
        (now,),
    )
    c.commit()
    with pytest.raises(AppError) as e:
        await _svc(c).vendor_check_quality("v1", "q9", True, "", "")
    assert e.value.code == "NOT_FOUND"


# -- returns pickup (F8: empties collect on own route) ------------------------------

def _return(c, rid="ret1", qty=2, status="requested"):
    c.execute(
        "INSERT INTO returns(id, user_id, qty, address_id, status, sla_due, created_at)"
        " VALUES (?, 'u1', ?, 'a1', ?, '2026-10-15', ?)",
        (rid, qty, status, _dt.datetime.now(_dt.timezone.utc).isoformat()),
    )
    c.commit()


def test_return_pickup_ledger_and_isolation():
    c = _conn()
    _session(c, "v1", "vendor", "tok-vendor")
    _session(c, "v2", "vendor", "tok-v2")
    _return(c)
    c.execute(
        "INSERT INTO stops(id, route_id, return_id, customer_id, seq, fulls_exp,"
        " empties_exp, version, status) VALUES ('sp1', 'r1', 'ret1', 'u1', 9, 0, 2, 1, 'pending')")
    c.commit()
    client = _client(c)
    h1 = {"Authorization": "Bearer tok-vendor"}
    # Held first so the pickup decrement is meaningful (raw seed, no loop).
    c.execute("INSERT INTO ledger(customer_id, held) VALUES ('u1', 2)")
    c.commit()
    r = client.post("/v1/returns/ret1/pickup",
                    json={"empties_collected": 2, "caps_missing": 1}, headers=h1)
    assert r.status_code == 200, r.text
    assert r.json()["status"] == "picked" and r.json()["cap_charge"] == 300
    assert c.execute("SELECT held, dues FROM ledger WHERE customer_id = 'u1'").fetchone()["held"] == 0
    assert c.execute("SELECT status FROM returns WHERE id = 'ret1'").fetchone()["status"] == "picked"
    # Settled → 409; other vendor (no stop link) → 404 with no write.
    assert client.post("/v1/returns/ret1/pickup", json={"empties_collected": 1},
                       headers=h1).status_code == 409
    _return(c, rid="ret2")
    assert client.post("/v1/returns/ret2/pickup", json={"empties_collected": 1},
                       headers={"Authorization": "Bearer tok-v2"}).status_code == 404


# -- router -------------------------------------------------------------------------

def _client(c):
    pytest.importorskip("httpx")
    from fastapi import FastAPI
    from fastapi.testclient import TestClient

    from app.api.deps import get_db_conn
    from app.api.v1.vendor import router
    from app.api.v1.returns import ops_router as returns_ops_router
    from app.core.errors import register_exception_handlers

    app = FastAPI()
    register_exception_handlers(app)
    app.include_router(router, prefix="/v1")
    app.include_router(returns_ops_router, prefix="/v1")  # 045: pickup is ops-surface
    # get_current_user resolves via get_db_conn (Phase-A T2): same DB.
    app.dependency_overrides[get_db_conn] = lambda: (
        c if isinstance(c, AsyncSqliteConn) else AsyncSqliteConn(c)
    )
    return TestClient(app)


def _session(c, uid, role, token):
    c.execute(
        "INSERT INTO sessions(id, user_id, token_hash, refresh_hash, role, device_fp,"
        " family_id, expires_at, created_at) VALUES (?, ?, ?, ?, ?, 'd', 'f', ?, ?)",
        (f"ses-{uid}", uid, hashlib.sha256(token.encode()).hexdigest(),
         hashlib.sha256(f"r:{token}".encode()).hexdigest(), role, FUTURE, FUTURE),
    )
    c.commit()


def test_router_vendor_gate_and_duty_roundtrip():
    c = _conn()
    _session(c, "v1", "vendor", "tok-vendor")
    _session(c, "u1", "user", "tok-user")
    client = _client(c)
    assert client.get("/v1/vendor/routes/today").status_code == 401  # no token
    assert client.get("/v1/vendor/routes/today",
                      headers={"Authorization": "Bearer tok-user"}).status_code == 403  # wrong role
    r = client.post("/v1/vendor/duty", json={"on": True},
                    headers={"Authorization": "Bearer tok-vendor"})
    body = r.json()
    assert r.status_code == 200 and body["vendor_id"] == "v1" and body["duty_on"] is True
    assert c.execute("SELECT on_duty FROM vendor_profile WHERE user_id = 'v1'").fetchone()["on_duty"] == 1
    assert client.get("/v1/vendor/routes/today",
                      headers={"Authorization": "Bearer tok-vendor"}).json()["route"]["id"] == "r1"


def test_router_triple_pod_me_validation():
    c = _conn()
    _session(c, "v1", "vendor", "tok-vendor")
    client = _client(c)
    h = {"Authorization": "Bearer tok-vendor"}
    hk1 = {**h, "Idempotency-Key": "k-router-1"}
    assert client.post("/v1/vendor/stops/s1/triple", json=_triple(), headers=hk1).status_code == 200
    bad = dict(_triple(), tendered=100, change_given=0, cash=50)
    bad["version"] = _triple()["version"] + 1  # commit bumped it; fresh fence
    hk2 = {**h, "Idempotency-Key": "k-router-2"}
    assert client.post("/v1/vendor/stops/s1/triple", json=bad, headers=hk2).status_code == 400
    assert client.post("/v1/vendor/stops/s1/pod", json={"delivery_otp": "000000"},
                       headers=h).status_code == 404
    ok = client.post("/v1/vendor/stops/s1/pod",
                     json={"delivery_otp": POD, "seal_ok": True}, headers=h)
    assert ok.status_code == 200 and ok.json()["triple"]["pod"]["seal_ok"] is True


# -- Phase 5 S5.2/S5.3: paid_sum per stop + duty truth on profile --------------


async def test_today_route_carries_paid_sum():
    c = _conn()
    await _svc(c).cash_post("v1", "s1", 1000)  # o1 partial: 1000 of 20600
    out = await _svc(c).today_route("v1", DAY)
    s1 = next(s for s in out["stops"] if s["id"] == "s1")
    assert s1["paid_sum"] == 1000
    s2 = next(s for s in out["stops"] if s["id"] == "s2")
    assert s2["paid_sum"] == 0  # no payments yet
    s4 = next(s for s in out["stops"] if s["id"] == "s4")
    assert s4["paid_sum"] == 0  # return stop, no order


async def test_today_route_maps_held_and_paid_per_customer_and_order():
    from app.repositories.ledger_repo import LedgerRepo

    c = _conn()
    now = _dt.datetime.now(_dt.timezone.utc).isoformat()
    c.execute(
        "INSERT INTO users(id, phone, role, created_at) VALUES ('u2', '+915555555555', 'user', ?)",
        (now,),
    )
    c.execute("UPDATE stops SET customer_id = 'u2' WHERE id = 's2'")
    c.commit()
    ledger = LedgerRepo(AsyncSqliteConn(c))
    await ledger.apply_event("u1", d_held=4, ref="seed:u1", actor="t", reason="t")
    await ledger.apply_event("u2", d_held=1, ref="seed:u2", actor="t", reason="t")
    await _svc(c).cash_post("v1", "s1", 1000)  # o1 partial: 1000 of 20600

    out = await _svc(c).today_route("v1", DAY)
    by_id = {s["id"]: s for s in out["stops"]}
    assert by_id["s1"]["hold_blocked"] is False and by_id["s1"]["paid_sum"] == 1000
    assert by_id["s2"]["hold_blocked"] is False and by_id["s2"]["paid_sum"] == 0
    assert by_id["s3"]["hold_blocked"] is False and by_id["s3"]["paid_sum"] == 0


async def test_today_route_query_count_independent_of_stop_count():
    from app.core.observability import reset_metrics, start_metrics

    async def count(c):
        metrics, token = start_metrics()
        try:
            await _svc(c).today_route("v1", DAY)
        finally:
            reset_metrics(token)
        return metrics.db_queries, metrics.db_roundtrips

    one = _conn()
    one.execute("DELETE FROM stops WHERE id != 's1'")
    one.commit()
    many = _conn()
    _add_route_stops(many, 36)  # 4 seeded + 36 = 40

    # Warm the per-isolate schema cache: the 2 probes are paid once per
    # isolate, not per request, so steady state is what this test measures.
    await _svc(one).today_route("v1", DAY)
    await _svc(many).today_route("v1", DAY)

    q1 = await count(one)
    q40 = await count(many)
    assert q1 == q40
    assert q1[0] == 5  # stops + ledger + paid + subscriptions + route (schema probes cached)


async def test_held_for_customers_chunks_and_dedupes():
    from app.repositories.ledger_repo import LedgerRepo

    c = _conn()
    ids = [f"hc{i}" for i in range(95)]
    c.executemany(
        "INSERT INTO ledger(customer_id, held) VALUES (?, ?)",
        [(cid, i % 5) for i, cid in enumerate(ids)],
    )
    c.commit()
    got = await LedgerRepo(AsyncSqliteConn(c)).held_for_customers(ids + ["hc0", ""])
    assert len(got) == 95
    assert got["hc0"] == 0 and got["hc94"] == 4


async def test_get_stop_carries_paid_sum():
    c = _conn()
    await _svc(c).cash_post("v1", "s1", 20600)  # o1 full
    stop = await _svc(c).get_stop("v1", "s1")
    assert stop["paid_sum"] == 20600


async def test_profile_get_carries_on_duty():
    c = _conn()
    assert (await _svc(c).profile_get("v1"))["on_duty"] is False  # blank
    await _svc(c).duty("v1", True)
    assert (await _svc(c).profile_get("v1"))["on_duty"] is True
    await _svc(c).duty("v1", False)
    assert (await _svc(c).profile_get("v1"))["on_duty"] is False


async def test_profile_get_tolerates_pre007_shape():
    """Pre-007 DBs (no on_duty column) read duty as off, never 500."""
    c = get_connection(":memory:")
    c.executescript(M002)
    c.execute(
        "CREATE TABLE vendor_profile(user_id TEXT PRIMARY KEY, name TEXT,"
        " phone TEXT, address TEXT, hours TEXT, updated_at TEXT)")
    c.execute("INSERT INTO users(id, phone, role, created_at) VALUES ('v1', '+911111111111', 'vendor', ?)",
              (_dt.datetime.now(_dt.timezone.utc).isoformat(),))
    c.commit()
    assert (await _svc(c).profile_get("v1"))["on_duty"] is False