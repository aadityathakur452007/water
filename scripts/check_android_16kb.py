#!/usr/bin/env python3
"""Fail if any 64-bit .so in an APK/AAB is not 16 KB page-size compliant.

Checks per Google Play's 16 KB requirement (targetSdk 35+):
  1. Every PT_LOAD segment has p_align >= 0x4000 (16 KB ELF alignment).
  2. GNU_RELRO: absent, or its end (VirtAddr + MemSiz) is 16 KB aligned,
     or it fills the tail of its PT_LOAD segment (no writable data shares
     the RELRO tail page).
  3. Stored (uncompressed) .so entries start at a 16 KB-aligned offset in
     the ZIP (data offset after the local file header).

32-bit ABIs (armeabi-v7a, x86) are exempt. Exit 1 on any failure.
Usage: python3 scripts/check_android_16kb.py <apk-or-aab> [...]
"""
import re
import struct
import sys
import zipfile

PAGE = 0x4000
PT_LOAD = 1
PT_GNU_RELRO = 0x6474E552
SO_RE = re.compile(r"(arm64-v8a|x86_64)/[^/]+\.so$")


def elf_failures(data: bytes) -> list[str]:
    """Return 16 KB ELF violations for a 64-bit ELF image (bounds-checked)."""
    if len(data) < 64 or data[:4] != b"\x7fELF":
        return ["not an ELF file"]
    if data[4] != 2 or data[5] != 1:  # ELFCLASS64, little-endian only
        return ["not a 64-bit little-endian ELF"]
    (e_phoff,) = struct.unpack_from("<Q", data, 32)
    (e_phentsize,) = struct.unpack_from("<H", data, 54)
    (e_phnum,) = struct.unpack_from("<H", data, 56)
    if e_phentsize < 56 or e_phoff + e_phentsize * e_phnum > len(data):
        return ["program header table out of bounds"]
    loads: list[tuple[int, int, int]] = []  # (vaddr, memsz, align)
    relro: tuple[int, int] | None = None
    for i in range(e_phnum):
        p_type, _flags, _off, vaddr, _paddr, _fsz, memsz, align = struct.unpack_from(
            "<IIQQQQQQ", data, e_phoff + i * e_phentsize
        )
        if p_type == PT_LOAD:
            loads.append((vaddr, memsz, align))
        elif p_type == PT_GNU_RELRO:
            relro = (vaddr, memsz)
    failures = [
        f"LOAD p_align {align:#x} < 0x4000" for _v, _m, align in loads if align < PAGE
    ]
    if relro is not None:
        end = relro[0] + relro[1]
        fills_tail = any(v + m == end for v, m, _a in loads)
        if end % PAGE != 0 and not fills_tail:
            failures.append(
                f"GNU_RELRO end {end:#x} not 16 KB aligned and does not "
                "fill its LOAD segment tail"
            )
    return failures


def zip_align_failures(path: str, info: zipfile.ZipInfo) -> list[str]:
    if info.compress_type != zipfile.ZIP_STORED:
        return []  # compressed libs are extracted at install; ELF check still applies
    with open(path, "rb") as fh:
        fh.seek(info.header_offset)
        header = fh.read(30)
    if len(header) < 30 or header[:4] != b"PK\x03\x04":
        return ["bad local file header"]
    fn_len, extra_len = struct.unpack_from("<HH", header, 26)
    data_offset = info.header_offset + 30 + fn_len + extra_len
    if data_offset % PAGE != 0:
        return [f"ZIP data offset {data_offset} not 16 KB aligned"]
    return []


def check_archive(path: str) -> list[str]:
    failures: list[str] = []
    seen = 0
    with zipfile.ZipFile(path) as archive:
        for info in archive.infolist():
            if not SO_RE.search(info.filename):
                continue
            seen += 1
            for failure in elf_failures(archive.read(info.filename)):
                failures.append(f"{info.filename}: {failure}")
            for failure in zip_align_failures(path, info):
                failures.append(f"{info.filename}: {failure}")
    if seen == 0:
        failures.append("no 64-bit .so entries found")
    return failures


def main(argv: list[str]) -> int:
    if not argv:
        print(__doc__.strip().splitlines()[-1], file=sys.stderr)
        return 2
    failed = False
    for path in argv:
        failures = check_archive(path)
        if failures:
            failed = True
            print(f"FAIL {path}")
            for failure in failures:
                print(f"  - {failure}")
        else:
            print(f"OK   {path} (16 KB compliant)")
    return 1 if failed else 0


if __name__ == "__main__":
    raise SystemExit(main(sys.argv[1:]))
