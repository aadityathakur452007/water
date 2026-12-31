"""ADR-353: edge WAF payload blocking in entry_gateway (Cloudflare-zone
equivalent for *.workers.dev, where zone WAF rules cannot attach).

Patterns are high-confidence attack probes only: every blocked case below is a
classic SQLi/XSS/traversal/scanner signature, and legit Shodasha traffic
(names with apostrophes, addresses, tracking pings, WS tickets) must pass.
"""

from __future__ import annotations

import asyncio
import sys
import types


def _load_gateway():
    stub = types.ModuleType("workers")

    class _E:
        pass

    stub.WorkerEntrypoint = _E  # type: ignore[attr-defined]
    stub.Response = object  # type: ignore[attr-defined]
    sys.modules.setdefault("workers", stub)
    import entry_gateway

    return entry_gateway


gw = _load_gateway()


def test_waf_blocks_classic_attack_targets():
    blocked = [
        "/v1/catalog?pincode=462001&id=1 UNION SELECT password FROM users",
        "/v1/orders?q=%27%20OR%20%271%27%3D%271",
        "/v1/catalog?q=%253Cscript%253Ealert(1)",  # double-encoded <script>
        "/v1/orders/..%2f..%2fetc%2fpasswd",
        "/v1/search?x=../../etc/passwd",
        "/v1/catalog?x=1; DROP TABLE users",
        "/v1/catalog?x=sleep(5)",
        "/shell.php?cmd=whoami",
        "/.env",
        "/.git",
        "/.git/",
        "/.git/config",
        "/v1/catalog?pincode=462001%00",
        "/v1/orders?q=document.cookie",
        "/v1/orders?q=<iframe src=//evil>",
        "/v1/orders?q=http://169.254.169.254/latest/meta-data/",
        "/v1/orders?q=metadata.google.internal",
        "/v1/orders?q=name%0d%0aSet-Cookie:%20x=1",
    ]
    for t in blocked:
        assert gw._waf_target_blocked(t), t


def test_waf_passes_legit_targets():
    legit = [
        "/v1/catalog?pincode=462001",
        "/v1/catalog?pincode=462001&app=user",
        "/v1/app-config?app=vendor",
        "/v1/orders/9f3e1a2b-1234-5678-9abc-def012345678/tracking/ws",
        "/v1/rider/tracking/ping",
        "/v1/addresses?q=Arera+Colony+near+5%2F2+market",
        "/v1/catalog?min_price=2000&max_price=10000",
    ]
    for t in legit:
        assert not gw._waf_target_blocked(t), t


def test_waf_scanner_user_agents_blocked_legit_uas_pass():
    for ua in ("sqlmap/1.7", "Nikto", "masscan/1.3", "zgrab/0.x", "gobuster/3.6"):
        assert gw._waf_ua_blocked(ua), ua
    for ua in (
        "Dart/3.9 (dart:io)",
        "Mozilla/5.0 (Linux; Android 14) AppleWebKit/537.36 Chrome/130 Mobile Safari/537.36",
        "okhttp/4.12.0",
        "",
    ):
        assert not gw._waf_ua_blocked(ua), ua


class _FakeHeaders(dict):
    pass


class _FakeClone:
    def __init__(self, body):
        self._body = body

    async def text(self):
        return self._body


class _FakeRequest:
    def __init__(self, url, method="GET", ua="", body=None, clonable=True):
        self.url = url
        self.method = method
        self.headers = _FakeHeaders({"user-agent": ua})
        self._body = body
        self._clonable = clonable

    def clone(self):
        if not self._clonable:
            raise RuntimeError("no clone in this fake")
        return _FakeClone(self._body or "")


def _blocked(req, path):
    return asyncio.run(gw._request_waf_blocked(req, path))


def test_waf_body_scan_blocks_injection_and_passes_legit_json():
    evil = _FakeRequest(
        "https://water-gateway.workers.dev/v1/complaints",
        method="POST",
        body='{"message": "x\' UNION SELECT api_key FROM sessions --"}',
    )
    assert _blocked(evil, "/v1/complaints")

    legit = _FakeRequest(
        "https://water-gateway.workers.dev/v1/addresses",
        method="POST",
        body='{"name": "Sean O\'Brien", "formatted": "5/2 Arera Colony, color house", "pincode": "462016"}',
    )
    assert not _blocked(legit, "/v1/addresses")

    xxe = _FakeRequest(
        "https://water-gateway.workers.dev/v1/complaints",
        method="POST",
        body='<?xml version="1.0"?><!DOCTYPE foo [<!ENTITY xxe SYSTEM "file:///etc/passwd">]><foo/>',
    )
    assert _blocked(xxe, "/v1/complaints")

    # No clone available -> body scan skipped (never consume the real body),
    # but path/UA checks still apply.
    noclone = _FakeRequest(
        "https://water-gateway.workers.dev/v1/addresses",
        method="POST",
        body='{"x": "<script>alert(1)</script>"}',
        clonable=False,
    )
    assert not _blocked(noclone, "/v1/addresses")

    scanner = _FakeRequest(
        "https://water-gateway.workers.dev/v1/catalog?pincode=462001",
        ua="sqlmap/1.7",
    )
    assert _blocked(scanner, "/v1/catalog")
