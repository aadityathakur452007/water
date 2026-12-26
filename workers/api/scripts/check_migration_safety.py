"""Migration safety lint (ADR-328 Phase A): expand-only rules for prod migrations.

Fails (exit 1) on destructive or locking-risky SQL in the given migration
files: DROP, RENAME, ALTER COLUMN, ADD COLUMN ... NOT NULL without DEFAULT,
DELETE FROM without WHERE. Usage:
    python scripts/check_migration_safety.py <file.sql> [more.sql ...]
    python scripts/check_migration_safety.py --dir src/app/db/migrations
CI lints only files changed in the push.
"""

from __future__ import annotations

import re
import sys
from pathlib import Path

_RULES: list[tuple[str, re.Pattern[str]]] = [
    ("DROP statement forbidden in expand migrations (contract in a later release)", re.compile(r"\bDROP\s+(TABLE|COLUMN|INDEX|VIEW)\b", re.I)),
    ("RENAME forbidden in expand migrations (contract in a later release)", re.compile(r"\bRENAME\s+(TO|COLUMN)\b", re.I)),
    ("ALTER COLUMN forbidden in expand migrations", re.compile(r"\bALTER\s+TABLE\s+\w+\s+(?:ALTER|MODIFY)\s+COLUMN\b", re.I)),
    ("DELETE without WHERE forbidden (backfills are chunked jobs, not migrations)", re.compile(r"\bDELETE\s+FROM\s+\w+\s*;", re.I)),
]
_NOT_NULL_RE = re.compile(r"\bADD\s+COLUMN\s+\w+[^;]*\bNOT\s+NULL\b([^;]*)", re.I | re.S)


def check_text(text: str, filename: str = "<memory>") -> list[str]:
    violations: list[str] = []
    for label, pattern in _RULES:
        if pattern.search(text):
            violations.append(f"{filename}: {label}")
    for m in _NOT_NULL_RE.finditer(text):
        if "default" not in m.group(1).lower():
            violations.append(f"{filename}: ADD COLUMN ... NOT NULL without DEFAULT locks/fails on populated tables")
    return violations


def main(argv: list[str]) -> int:
    files: list[Path] = []
    args = list(argv)
    if "--dir" in args:
        i = args.index("--dir")
        directory = Path(args[i + 1])
        files.extend(sorted(directory.glob("*.sql")))
        del args[i : i + 2]
    files.extend(Path(a) for a in args)
    if not files:
        print("usage: check_migration_safety.py [--dir DIR] [FILE.sql ...]", file=sys.stderr)
        return 2
    violations: list[str] = []
    for f in files:
        violations.extend(check_text(f.read_text(encoding="utf-8"), f.name))
    for v in violations:
        print(f"FAIL {v}")
    if violations:
        return 1
    print(f"OK {len(files)} migration file(s) passed expand-only rules")
    return 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
