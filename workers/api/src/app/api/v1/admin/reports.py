"""Admin self-serve business CSV reports (`/v1/admin/reports/{report_key}/export`)."""

from __future__ import annotations

import csv
import datetime as _dt
import io

from fastapi import APIRouter, Depends, Query
from fastapi.responses import PlainTextResponse

from app.api.deps import get_db_conn
from app.core.errors import ValidationError
from app.core.time_utils import ist_today_iso
from app.db_schema import order_columns, user_columns
from app.api.v1.admin._common import AdminPerm

router = APIRouter(tags=["admin"])

_VALID_REPORTS = frozenset({
    "orders",
    "payments",
    "revenue_commission",
    "custody_dues",
    "vendor_settlement",
})


def _csv_safe(v: object) -> object:
    """Neutralize spreadsheet formula-injection prefixes (ADR-355)."""
    if isinstance(v, str) and v and v[0] in ("=", "+", "-", "@", "\t", "\r"):
        return "'" + v
    return v


def _parse_date_range(from_date: str | None, to_date: str | None) -> tuple[str, str]:
    today = ist_today_iso()
    start = (from_date or "").strip() or (
        _dt.date.fromisoformat(today) - _dt.timedelta(days=29)
    ).isoformat()
    end = (to_date or "").strip() or today
    try:
        s_d = _dt.date.fromisoformat(start)
        e_d = _dt.date.fromisoformat(end)
    except ValueError as exc:
        raise ValidationError(message="Dates must use YYYY-MM-DD format.") from exc
    if s_d > e_d:
        raise ValidationError(message="Start date must be on or before end date.")
    return start, end


@router.get("/admin/reports/{report_key}/export")
async def export_business_report(
    report_key: str,
    from_date: str | None = Query(default=None, alias="from"),
    to_date: str | None = Query(default=None, alias="to"),
    conn=Depends(get_db_conn),
    user=AdminPerm("reports.export"),
):
    if report_key not in _VALID_REPORTS:
        raise ValidationError(
            message=f"Unknown report {report_key!r}.",
            details={"allowed": sorted(_VALID_REPORTS)},
        )
    start, end = _parse_date_range(from_date, to_date)
    buf = io.StringIO()
    writer = csv.writer(buf)

    if report_key == "orders":
        o_cols = await order_columns(conn)
        has_margin = "platform_margin_paise" in o_cols
        vendor_col_name = "vendor_id" if "vendor_id" in o_cols else ("vendor" if "vendor" in o_cols else None)
        margin_col = "COALESCE(o.platform_margin_paise, 0)" if has_margin else "0"
        vendor_join = f"LEFT JOIN users vu ON vu.id = o.{vendor_col_name}" if vendor_col_name else ""
        vendor_col = "COALESCE(vu.name, '')" if vendor_col_name else "''"
        rows = (await conn.execute(
            f"SELECT o.id, substr(o.created_at, 1, 10) AS day, COALESCE(cu.name, '') AS customer_name,"
            f" COALESCE(cu.phone, '') AS customer_phone, {vendor_col} AS vendor_name,"
            f" o.n, o.payment_mode, o.payment_status, o.state, o.water_bill, {margin_col} AS margin_paise, o.total"
            f" FROM orders o"
            f" LEFT JOIN users cu ON cu.id = o.user_id"
            f" {vendor_join}"
            f" WHERE substr(o.created_at, 1, 10) >= ? AND substr(o.created_at, 1, 10) <= ?"
            f" ORDER BY o.created_at DESC LIMIT 5000",  # noqa: S608
            (start, end),
        )).fetchall()
        writer.writerow([
            "order_id", "date", "customer_name", "customer_phone", "vendor_name",
            "jars", "payment_mode", "payment_status", "state",
            "water_bill_inr", "platform_margin_inr", "total_inr",
        ])
        for r in rows:
            writer.writerow([
                _csv_safe(r["id"]),
                _csv_safe(r["day"]),
                _csv_safe(r["customer_name"]),
                _csv_safe(r["customer_phone"]),
                _csv_safe(r["vendor_name"]),
                int(r["n"] or 0),
                _csv_safe(r["payment_mode"]),
                _csv_safe(r["payment_status"]),
                _csv_safe(r["state"]),
                f"{int(r['water_bill'] or 0) / 100:.2f}",
                f"{int(r['margin_paise'] or 0) / 100:.2f}",
                f"{int(r['total'] or 0) / 100:.2f}",
            ])

    elif report_key == "payments":
        rows = (await conn.execute(
            "SELECT p.id, p.order_id, p.method, p.status, p.amount, p.provider_ref,"
            " COALESCE(u.name, '') AS customer_name, COALESCE(u.phone, '') AS customer_phone,"
            " p.created_at"
            " FROM payments p"
            " LEFT JOIN orders o ON o.id = p.order_id"
            " LEFT JOIN users u ON u.id = o.user_id"
            " WHERE substr(p.created_at, 1, 10) >= ? AND substr(p.created_at, 1, 10) <= ?"
            " ORDER BY p.created_at DESC LIMIT 5000",
            (start, end),
        )).fetchall()
        writer.writerow([
            "payment_id", "order_id", "method", "status", "amount_inr",
            "provider_ref", "customer_name", "customer_phone", "created_at",
        ])
        for r in rows:
            writer.writerow([
                _csv_safe(r["id"]),
                _csv_safe(r["order_id"]),
                _csv_safe(r["method"]),
                _csv_safe(r["status"]),
                f"{int(r['amount'] or 0) / 100:.2f}",
                _csv_safe(r["provider_ref"] or ""),
                _csv_safe(r["customer_name"]),
                _csv_safe(r["customer_phone"]),
                _csv_safe(r["created_at"]),
            ])

    elif report_key == "revenue_commission":
        o_cols = await order_columns(conn)
        m_expr = "COALESCE(SUM(platform_margin_paise), 0)" if "platform_margin_paise" in o_cols else "0"
        vb_expr = "COALESCE(SUM(vendor_buy_paise), 0)" if "vendor_buy_paise" in o_cols else "0"
        rows = (await conn.execute(
            f"SELECT substr(created_at, 1, 10) AS day,"
            f" COUNT(*) AS delivered_orders,"
            f" COALESCE(SUM(n), 0) AS jars_delivered,"
            f" COALESCE(SUM(total), 0) AS gross_paise,"
            f" {vb_expr} AS vendor_buy_paise,"
            f" {m_expr} AS commission_paise,"
            f" COALESCE(SUM(CASE WHEN payment_mode = 'cod' THEN total ELSE 0 END), 0) AS cod_paise,"
            f" COALESCE(SUM(CASE WHEN payment_mode = 'upi' THEN total ELSE 0 END), 0) AS upi_paise"
            f" FROM orders"
            f" WHERE state = 'delivered' AND substr(created_at, 1, 10) >= ? AND substr(created_at, 1, 10) <= ?"
            f" GROUP BY substr(created_at, 1, 10)"
            f" ORDER BY day DESC",  # noqa: S608
            (start, end),
        )).fetchall()
        writer.writerow([
            "date", "delivered_orders", "jars_delivered", "gross_inr",
            "vendor_share_inr", "platform_commission_inr", "cod_inr", "upi_inr",
        ])
        for r in rows:
            writer.writerow([
                _csv_safe(r["day"]),
                int(r["delivered_orders"] or 0),
                int(r["jars_delivered"] or 0),
                f"{int(r['gross_paise'] or 0) / 100:.2f}",
                f"{int(r['vendor_buy_paise'] or 0) / 100:.2f}",
                f"{int(r['commission_paise'] or 0) / 100:.2f}",
                f"{int(r['cod_paise'] or 0) / 100:.2f}",
                f"{int(r['upi_paise'] or 0) / 100:.2f}",
            ])

    elif report_key == "custody_dues":
        u_cols = await user_columns(conn)
        office_sel = "COALESCE(u.is_office, 0)" if "is_office" in u_cols else "0"
        vendor_sel = "COALESCE(vu.name, '')" if "assigned_vendor_id" in u_cols else "''"
        vendor_join = "LEFT JOIN users vu ON vu.id = u.assigned_vendor_id" if "assigned_vendor_id" in u_cols else ""
        rows = (await conn.execute(
            f"SELECT u.id, COALESCE(u.name, '') AS name, COALESCE(u.phone, '') AS phone,"
            f" {vendor_sel} AS vendor_name, {office_sel} AS is_office,"
            f" COALESCE(l.held, 0) AS held, COALESCE(l.deposit_paid, 0) AS dep_paid,"
            f" COALESCE(l.deposit_refunded, 0) AS dep_ref, COALESCE(l.dues, 0) AS dues"
            f" FROM users u"
            f" JOIN ledger l ON l.customer_id = u.id"
            f" {vendor_join}"
            f" WHERE u.role = 'user' AND (l.held > 0 OR l.dues > 0 OR l.deposit_paid > l.deposit_refunded)"
            f" ORDER BY l.dues DESC, l.held DESC LIMIT 5000",  # noqa: S608
        )).fetchall()
        writer.writerow([
            "customer_id", "name", "phone", "assigned_vendor", "is_office",
            "jars_held", "net_deposit_held_inr", "outstanding_dues_inr",
        ])
        for r in rows:
            net_dep = max(0, int(r["dep_paid"] or 0) - int(r["dep_ref"] or 0))
            writer.writerow([
                _csv_safe(r["id"]),
                _csv_safe(r["name"]),
                _csv_safe(r["phone"]),
                _csv_safe(r["vendor_name"]),
                "Yes" if bool(r["is_office"]) else "No",
                int(r["held"] or 0),
                f"{net_dep / 100:.2f}",
                f"{int(r['dues'] or 0) / 100:.2f}",
            ])

    elif report_key == "vendor_settlement":
        o_cols = await order_columns(conn)
        o_vendor_col = "vendor_id" if "vendor_id" in o_cols else ("vendor" if "vendor" in o_cols else None)
        has_o_margin = "platform_margin_paise" in o_cols and o_vendor_col is not None
        cod_margin_sub = (
            f"(SELECT COALESCE(SUM(o.platform_margin_paise), 0) FROM orders o"
            f" WHERE o.{o_vendor_col} = u.id AND o.state = 'delivered' AND o.payment_mode = 'cod'"
            f" AND substr(o.created_at, 1, 10) >= ? AND substr(o.created_at, 1, 10) <= ?)"
            if has_o_margin
            else "0"
        )
        params = (start, end, start, end) if has_o_margin else (start, end)
        rows = (await conn.execute(
            f"SELECT u.id, COALESCE(u.name, '') AS name, COALESCE(u.phone, '') AS phone,"
            f" COALESCE(vp.active, 0) AS active, COALESCE(vp.in_hand, 0) AS in_hand,"
            f" (SELECT COUNT(*) FROM routes r JOIN stops s ON s.route_id = r.id"
            f"  WHERE r.vendor_id = u.id AND s.status = 'done'"
            f"    AND r.date >= ? AND r.date <= ?) AS delivered_stops,"
            f" {cod_margin_sub} AS cod_margin_paise"
            f" FROM users u LEFT JOIN vendor_profile vp ON vp.user_id = u.id"
            f" WHERE u.role = 'vendor' ORDER BY u.name",  # noqa: S608
            params,
        )).fetchall()
        writer.writerow([
            "vendor_id", "vendor_name", "phone", "active",
            "delivered_stops", "cash_in_hand_inr", "cod_commission_owed_inr",
        ])
        for r in rows:
            writer.writerow([
                _csv_safe(r["id"]),
                _csv_safe(r["name"]),
                _csv_safe(r["phone"]),
                "Yes" if bool(r["active"]) else "No",
                int(r["delivered_stops"] or 0),
                f"{int(r['in_hand'] or 0) / 100:.2f}",
                f"{int(r['cod_margin_paise'] or 0) / 100:.2f}",
            ])

    return PlainTextResponse(
        buf.getvalue(),
        media_type="text/csv; charset=utf-8",
        headers={
            "Content-Disposition": f'attachment; filename="shodasha-{report_key}-{start}-to-{end}.csv"',
        },
    )
