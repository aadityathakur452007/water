"""Admin team preset roles & granular permission resolver (single source of truth)."""

from __future__ import annotations

import json

ALL_ADMIN_PERMISSIONS: tuple[str, ...] = (
    "users.view",
    "users.manage",
    "vendors.manage",
    "ops.dispatch",
    "finance.view",
    "refunds.act",
    "reports.export",
    "notifications.send",
    "content.edit",
    "config.edit",
    "audit.view",
    "team.manage",
)

_ALL_SET = frozenset(ALL_ADMIN_PERMISSIONS)

ROLE_PRESETS: dict[str, tuple[str, ...]] = {
    "super_admin": ALL_ADMIN_PERMISSIONS,
    "ops": (
        "users.view",
        "users.manage",
        "vendors.manage",
        "ops.dispatch",
        "notifications.send",
        "reports.export",
        "audit.view",
    ),
    "finance": (
        "users.view",
        "finance.view",
        "refunds.act",
        "reports.export",
        "audit.view",
    ),
    "viewer": (
        "users.view",
        "finance.view",
        "reports.export",
        "audit.view",
    ),
}

ROLE_LABELS: dict[str, str] = {
    "super_admin": "Super Admin",
    "ops": "Operations & Support",
    "finance": "Finance & Payouts",
    "viewer": "Read-Only Viewer",
}


def normalize_admin_role(raw: str | None) -> str:
    r = (raw or "super_admin").strip().lower()
    return r if r in ROLE_PRESETS else "super_admin"


def parse_overrides_json(raw: object) -> tuple[list[str], list[str]]:
    if isinstance(raw, dict):
        data = raw
    elif isinstance(raw, str) and raw.strip():
        try:
            loaded = json.loads(raw)
            data = loaded if isinstance(loaded, dict) else {}
        except Exception:  # noqa: BLE001
            data = {}
    else:
        data = {}
    grant = [str(p) for p in (data.get("grant") or []) if str(p) in _ALL_SET]
    revoke = [str(p) for p in (data.get("revoke") or []) if str(p) in _ALL_SET]
    return list(dict.fromkeys(grant)), list(dict.fromkeys(revoke))


def resolve_admin_permissions(
    admin_role: str | None,
    overrides_json: object = None,
) -> tuple[str, ...]:
    role = normalize_admin_role(admin_role)
    base = set(ROLE_PRESETS[role])
    grant, revoke = parse_overrides_json(overrides_json)
    base.update(grant)
    base.difference_update(revoke)
    return tuple(p for p in ALL_ADMIN_PERMISSIONS if p in base)
