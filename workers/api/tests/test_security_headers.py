"""ZAP regression: HSTS + nosniff on success, error, and preflight responses."""

import sys
from pathlib import Path

API_ROOT = Path(__file__).resolve().parents[1]
if str(API_ROOT) not in sys.path:
    sys.path.insert(0, str(API_ROOT))

from fastapi.testclient import TestClient  # noqa: E402

from app.main import create_app  # noqa: E402

client = TestClient(create_app())


def _assert_security_headers(response) -> None:
    assert response.headers["Strict-Transport-Security"] == "max-age=31536000; includeSubDomains"
    assert response.headers["X-Content-Type-Options"] == "nosniff"


def test_security_headers_on_health():
    r = client.get("/health")
    assert r.status_code == 200
    _assert_security_headers(r)


def test_security_headers_on_401():
    r = client.get("/v1/auth/me")
    assert r.status_code == 401
    _assert_security_headers(r)


def test_security_headers_on_cors_preflight():
    # CORSMiddleware short-circuits preflight before inner middleware; the
    # outermost security-headers middleware must still stamp the response.
    r = client.options(
        "/v1/catalog",
        headers={"Origin": "https://evil.example", "Access-Control-Request-Method": "GET"},
    )
    _assert_security_headers(r)
