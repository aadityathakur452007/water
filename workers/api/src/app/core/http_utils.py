"""Shared HTTP route helpers for actor/entity ID extraction and idempotency headers."""

from __future__ import annotations

from app.core.errors import ValidationError


def user_id(user: object) -> str:
    """Extract actor user ID from a request user dict or object."""
    if isinstance(user, dict):
        return str(user.get("actor_user_id") or user.get("id"))
    return str(getattr(user, "actor_user_id", None) or getattr(user, "id"))


def actor_id(user: object) -> str:
    """Extract the logged-in human's users.id for audit/RBAC attribution."""
    return user_id(user)


def entity_id(user: object) -> str:
    """Extract the billing & quota entity_user_id (Head if household member, else actor)."""
    if isinstance(user, dict):
        return str(user.get("entity_user_id") or user.get("id"))
    return str(getattr(user, "entity_user_id", None) or getattr(user, "id"))


def household_role(user: object) -> str:
    """Extract resolved household role ('head' | 'manager' | 'receiver' | 'pending_invite')."""
    if isinstance(user, dict):
        return str(user.get("household_role") or "head")
    return str(getattr(user, "household_role", None) or "head")


def require_idempotency_key(idem: str | None) -> str:
    """Validate and return a non-empty Idempotency-Key header."""
    if not idem or not idem.strip():
        raise ValidationError(message="Idempotency-Key header required.", details={})
    return idem.strip()
