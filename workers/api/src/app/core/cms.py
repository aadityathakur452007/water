"""Shared live CMS defaults and loader backed by the config table."""

from __future__ import annotations

import sqlite3

CMS_KEYS = (
    "home_banner_enabled",
    "home_banner_title",
    "home_banner_subtitle",
    "home_banner_tone",
    "home_offer_badge",
    "catalog_container_title",
    "catalog_container_subtitle",
    "support_hours_user",
)

CMS_DEFAULTS: dict[str, str] = {
    "home_banner_enabled": "0",
    "home_banner_title": "",
    "home_banner_subtitle": "",
    "home_banner_tone": "info",
    "home_offer_badge": "",
    "catalog_container_title": "20L Water Container",
    "catalog_container_subtitle": "Pure RO + UV water · Food-grade 20L container",
    "support_hours_user": "7 AM – 9 PM",
}


async def load_cms_content(conn) -> dict:
    """Return typed CMS values with safe defaults if the config table is absent or incomplete."""
    values = dict(CMS_DEFAULTS)
    ph = ",".join("?" for _ in CMS_KEYS)
    if conn is not None and hasattr(conn, "execute"):
        try:
            rows = (await conn.execute(
                f"SELECT key, value FROM config WHERE key IN ({ph})",  # noqa: S608
                CMS_KEYS,
            )).fetchall()
            for r in rows:
                k = str(r["key"])
                if k in values and r["value"] is not None:
                    values[k] = str(r["value"])
        except sqlite3.OperationalError:
            pass
    return {
        "home_banner_enabled": values["home_banner_enabled"] in ("1", "true", "True"),
        "home_banner_title": values["home_banner_title"],
        "home_banner_subtitle": values["home_banner_subtitle"],
        "home_banner_tone": values["home_banner_tone"] or "info",
        "home_offer_badge": values["home_offer_badge"],
        "catalog_container_title": values["catalog_container_title"] or CMS_DEFAULTS["catalog_container_title"],
        "catalog_container_subtitle": values["catalog_container_subtitle"],
        "support_hours_user": values["support_hours_user"] or CMS_DEFAULTS["support_hours_user"],
    }


def catalog_cms_fields(cms: dict) -> dict:
    """Extract optional catalog CMS payload fields from load_cms_content output."""
    banner = (
        {
            "title": cms["home_banner_title"],
            "subtitle": cms["home_banner_subtitle"],
            "tone": cms["home_banner_tone"],
        }
        if cms["home_banner_enabled"] and cms["home_banner_title"]
        else None
    )
    return {
        "container_title": cms["catalog_container_title"],
        "container_subtitle": cms["catalog_container_subtitle"],
        "offer_badge": cms["home_offer_badge"],
        "banner": banner,
    }
