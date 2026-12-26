"""Suggest pincode-to-zone mappings from saved customer addresses (read-only).

Usage:
    cd workers/api
    uv run python scripts/suggest_zone_pincodes.py --db data/shodasha.db
"""

from __future__ import annotations

import argparse
import json
import sqlite3
from pathlib import Path


def collect_pincode_suggestions(conn: sqlite3.Connection) -> dict:
    zones_rows = conn.execute(
        "SELECT id, name, pincodes, active FROM zones ORDER BY name"
    ).fetchall()
    mapped: dict[str, list[str]] = {}
    for z in zones_rows:
        zid = str(z["id"])
        for raw_pin in str(z["pincodes"] or "").split(","):
            pin = raw_pin.strip()
            if pin:
                mapped.setdefault(pin, []).append(zid)

    addr_rows = conn.execute(
        "SELECT a.pincode,"
        " COUNT(*) AS address_count,"
        " COUNT(DISTINCT a.user_id) AS user_count,"
        " SUM(CASE WHEN u.assigned_vendor_id IS NULL OR u.assigned_vendor_id = '' THEN 1 ELSE 0 END) AS unassigned_addresses"
        " FROM addresses a"
        " LEFT JOIN users u ON u.id = a.user_id"
        " WHERE a.pincode IS NOT NULL AND trim(a.pincode) != ''"
        " GROUP BY a.pincode"
        " ORDER BY unassigned_addresses DESC, user_count DESC, a.pincode ASC"
    ).fetchall()

    unmapped: list[dict] = []
    mapped_stats: list[dict] = []
    for r in addr_rows:
        pin = str(r["pincode"]).strip()
        entry = {
            "pincode": pin,
            "address_count": int(r["address_count"] or 0),
            "user_count": int(r["user_count"] or 0),
            "unassigned_addresses": int(r["unassigned_addresses"] or 0),
            "zone_ids": mapped.get(pin, []),
        }
        if pin in mapped:
            mapped_stats.append(entry)
        else:
            unmapped.append(entry)

    return {
        "zones": [dict(z) for z in zones_rows],
        "unmapped_pincodes": unmapped,
        "mapped_pincodes": mapped_stats,
    }


def main() -> None:
    parser = argparse.ArgumentParser(description="Suggest pincode->zone mappings from saved addresses.")
    parser.add_argument("--db", default="data/shodasha.db", help="Path to local SQLite database")
    args = parser.parse_args()
    db_path = Path(args.db)
    if not db_path.exists():
        raise SystemExit(f"Database not found: {db_path}")
    conn = sqlite3.connect(str(db_path))
    conn.row_factory = sqlite3.Row
    try:
        report = collect_pincode_suggestions(conn)
    finally:
        conn.close()
    print(json.dumps(report, indent=2))


if __name__ == "__main__":
    main()
