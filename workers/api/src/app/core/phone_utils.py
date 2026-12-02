"""Strict Indian mobile phone validation (rejects dummy repeating/sequential numbers)."""

from __future__ import annotations

import re

_DIGITS10_RE = re.compile(r"^[6-9]\d{9}$")
_DUMMY_SEQUENCES = frozenset({
    "9876543210",
    "6789012345",
    "9999900000",
    "9000000000",
    "8000000000",
    "7000000000",
    "6000000000",
})


def normalize_indian_phone(raw: str) -> str:
    """Normalize 10-digit or +91 Indian mobile to '+91XXXXXXXXXX', or raise ValueError."""
    digits = re.sub(r"\D", "", (raw or "").strip())
    if len(digits) == 12 and digits.startswith("91"):
        digits = digits[2:]
    elif len(digits) == 11 and digits.startswith("0"):
        digits = digits[1:]
    if not _DIGITS10_RE.match(digits):
        raise ValueError("Enter a valid 10-digit Indian mobile number starting with 6-9.")
    if len(set(digits)) == 1 or digits in _DUMMY_SEQUENCES:
        raise ValueError("Enter a real Indian mobile number (repeating or dummy numbers are not allowed).")
    return f"+91{digits}"
