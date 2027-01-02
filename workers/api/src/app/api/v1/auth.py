"""Auth routes: Pydantic boundary -> AuthService -> 2xx (contract §4.1).

Bare ``router`` (mounted under /v1 by the app factory/integrator — same pattern
as quotes.py/orders.py). DTOs live here (no schemas/auth.py: the 9-file slice
keeps the wire contract next to its only consumer). Pydantic failures -> 400
VALIDATION via B1's handler; service errors map via their code/status attrs.

Suspended GET /auth/me -> 200 + restrictions (contract §4.1 C1/C2); PATCH and
all other writes die in require_active_user (403 FORBIDDEN).
"""

from fastapi import APIRouter, Depends, Request
from pydantic import BaseModel, ConfigDict, Field

from app.adapters.firebase import get_verifier
from app.api.auth_deps import get_current_user, require_active_user
from app.api.deps import get_db_conn
from app.api.middleware import client_ip
from app.services.auth_service import AuthService, OtpRetiredError

# Surface routers (045): the app factory mounts only the routers its Worker
# serves. `router` below stays the aggregate so existing tests/imports keep
# working unchanged.
shared_router = APIRouter(tags=["auth"])
customer_router = APIRouter(tags=["auth"])
ops_router = APIRouter(tags=["auth"])
admin_router = APIRouter(tags=["auth"])


class DeviceIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    id: str = Field(min_length=1, max_length=128)
    integrity: str | None = Field(default=None, max_length=256)


class DemoLoginIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16)
    demo_code: str = Field(min_length=4, max_length=32)
    device: DeviceIn


class VendorLoginIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    code: str = Field(min_length=4, max_length=32)
    device: DeviceIn


class AdminLoginIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    code: str = Field(min_length=4, max_length=32)
    device: DeviceIn


class RiderLoginIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    name: str | None = Field(default=None, max_length=100)
    # Vendor-issued sign-in code (returned once by POST /v1/vendor/riders).
    code: str = Field(min_length=4, max_length=32)
    device: DeviceIn


class UserRegisterIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str = Field(min_length=1, max_length=100)
    email: str | None = Field(default=None, max_length=254)
    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    password: str = Field(min_length=8, max_length=128)
    referrer_phone: str | None = Field(default=None, max_length=16)
    device: DeviceIn


class UserLoginIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    password: str = Field(min_length=1, max_length=128)
    device: DeviceIn


class RefreshIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    refresh_token: str = Field(min_length=1)
    device: DeviceIn


class LogoutIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    revoke_all: bool = False
    device_id: str | None = Field(default=None, max_length=128)


class MePatchIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    name: str | None = Field(default=None, max_length=80)
    language: str | None = Field(default=None, pattern=r"^[a-z]{2}(-[A-Z]{2})?$")
    phone: str | None = Field(default=None, max_length=16)
    email: str | None = Field(default=None, max_length=254)
    require_delivery_otp: bool | None = None


def _service(conn=Depends(get_db_conn), verifier=Depends(get_verifier)) -> AuthService:
    return AuthService(conn, verifier)


class HouseholdInviteOtpStartIn(BaseModel):
    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")


class HouseholdInviteOtpVerifyIn(BaseModel):
    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")
    code: str = Field(min_length=4, max_length=12)
    name: str = Field(min_length=1, max_length=100)
    password: str = Field(min_length=8, max_length=128)
    device: DeviceIn


@customer_router.post("/auth/household-invite/otp/start")
async def household_invite_otp_start(
    payload: HouseholdInviteOtpStartIn,
    request: Request,
    svc: AuthService = Depends(_service),
):
    """Scoped household invite OTP start (anti-enumeration 200)."""
    return await svc.household_invite_otp_start(payload.phone, ip=client_ip(request))


@customer_router.post("/auth/household-invite/otp/verify")
async def household_invite_otp_verify(
    payload: HouseholdInviteOtpVerifyIn,
    request: Request,
    svc: AuthService = Depends(_service),
):
    """Verify household invite OTP + mandatory password setup."""
    return await svc.household_invite_otp_verify(
        phone=payload.phone,
        code=payload.code,
        name=payload.name,
        password=payload.password,
        device_id=payload.device.id,
        device=payload.device.model_dump(),
        ip=client_ip(request),
    )


@customer_router.post("/auth/otp/start")
async def otp_start():
    """Retired customer OTP door (034). Kept as an explicit 410, not a 404."""
    raise OtpRetiredError(
        "Customer sign-in no longer uses an OTP. Use your mobile number and password.",
        {"replacement": "/auth/user/login"},
    )


@customer_router.post("/auth/otp/verify")
async def otp_verify():
    """Retired customer OTP proof (034). Never mints a session."""
    raise OtpRetiredError(
        "Customer sign-in no longer uses an OTP. Use your mobile number and password.",
        {"replacement": "/auth/user/login"},
    )


@customer_router.post("/auth/demo")
async def demo_login(
    payload: DemoLoginIn, request: Request, svc: AuthService = Depends(_service)
):
    """QA demo login: seeded phone + demo code → normal session. The service
    enforces the config flag + demo_codes row; closed in prod by default."""
    return await svc.demo_login(
        payload.phone,
        payload.demo_code,
        payload.device.id,
        payload.device.model_dump(),
        ip=client_ip(request),
    )


@ops_router.post("/auth/vendor/login")
async def vendor_login(
    payload: VendorLoginIn, request: Request, svc: AuthService = Depends(_service)
):
    """Vendor access-code login: admin-issued code + vendor role → normal session.
    Generalized (028): ONE access_codes table; legacy 027 rows honored as
    read-only fallback so 027-seeded DBs keep working. Generic 401, no oracle."""
    return await svc.code_login(
        payload.phone,
        payload.code,
        payload.device.id,
        payload.device.model_dump(),
        expected_role="vendor",
        ip=client_ip(request),
    )


@admin_router.post("/auth/admin/login")
async def admin_login(
    payload: AdminLoginIn, request: Request, svc: AuthService = Depends(_service)
):
    """Admin access-code login: admin-issued code + admin role → normal session.
    Same generic 401 shape as the vendor door (no role oracle)."""
    return await svc.code_login(
        payload.phone,
        payload.code,
        payload.device.id,
        payload.device.model_dump(),
        expected_role="admin",
        ip=client_ip(request),
    )


@ops_router.post("/auth/rider/login")
async def rider_login(
    payload: RiderLoginIn, request: Request, svc: AuthService = Depends(_service)
):
    """Rider login: registered phone + vendor-issued code → rider session."""
    return await svc.rider_login(
        payload.phone,
        payload.name,
        payload.code,
        payload.device.id,
        payload.device.model_dump(),
        ip=client_ip(request),
    )


@customer_router.post("/auth/user/register")
async def user_register(
    payload: UserRegisterIn, request: Request, svc: AuthService = Depends(_service)
):
    """Create-only customer signup: name + optional email + phone + password.
    Existing phones → 409 ACCOUNT_EXISTS; staff numbers → 422 ROLE_RESERVED."""
    ip = client_ip(request)
    return await svc.user_register(
        payload.name,
        payload.phone,
        payload.email,
        payload.password,
        payload.device.id,
        payload.device.model_dump(),
        ip=ip,
        referrer_phone=payload.referrer_phone,
    )


@customer_router.post("/auth/user/login")
async def user_login(
    payload: UserLoginIn, request: Request, svc: AuthService = Depends(_service)
):
    """Customer phone + password login; one generic 401 for unknown/staff/wrong."""
    ip = client_ip(request)
    return await svc.user_login(
        payload.phone,
        payload.password,
        payload.device.id,
        payload.device.model_dump(),
        ip=ip,
    )


class AssistedResetRequestIn(BaseModel):
    phone: str = Field(min_length=10, max_length=16,
                       pattern=r"^(\+91|91|0)?[6-9]\d{9}$")


class ChangePasswordIn(BaseModel):
    model_config = ConfigDict(extra="forbid")

    new_password: str = Field(min_length=8, max_length=128)


@customer_router.post("/auth/assisted-reset-request")
async def assisted_reset_request(
    payload: AssistedResetRequestIn,
    request: Request,
    svc: AuthService = Depends(_service),
):
    """Public forgot-password request: uniform generic 200 (zero enumeration)."""
    return await svc.request_assisted_reset(payload.phone, ip=client_ip(request))


@shared_router.post("/auth/change-password")
async def change_own_password(
    payload: ChangePasswordIn,
    user=Depends(get_current_user),
    svc: AuthService = Depends(_service),
):
    """Change own password (works during forced temp-password change)."""
    return await svc.change_own_password(str(user["id"]), payload.new_password)


@shared_router.post("/auth/refresh")
async def refresh(payload: RefreshIn, svc: AuthService = Depends(_service)):
    return await svc.refresh(payload.refresh_token, payload.device.id)


@shared_router.post("/auth/logout")
async def logout(
    payload: LogoutIn,
    request: Request,
    user: dict = Depends(get_current_user),
    svc: AuthService = Depends(_service),
):
    result = await svc.logout(
        session_id=user["session_id"],
        family_id=user["family_id"],
        user_id=user["id"],
        device_id=payload.device_id or user["device_fp"],
        revoke_all=payload.revoke_all,
    )
    # 045: drop the per-isolate session memo so this isolate sees the revoke
    # immediately (other isolates converge within AUTH_SESSION_CACHE_TTL_S).
    from app.api.auth_deps import invalidate_request_session  # noqa: PLC0415

    invalidate_request_session(request)
    return result


@shared_router.get("/auth/me")
async def get_me(user: dict = Depends(get_current_user), svc: AuthService = Depends(_service)):
    return await svc.me(user["id"])


@shared_router.patch("/auth/me")
async def patch_me(
    payload: MePatchIn,
    user: dict = Depends(require_active_user),
    svc: AuthService = Depends(_service),
):
    return await svc.update_me(
        user["id"],
        name=payload.name,
        language=payload.language,
        phone=payload.phone,
        email=payload.email,
        require_delivery_otp=payload.require_delivery_otp,
    )


# Aggregate router kept for existing imports/tests (`from app.api.v1.auth
# import router`). The app factory mounts the surface routers directly, so a
# Worker never gets routes from a surface it does not serve.
router = APIRouter(tags=["auth"])
router.include_router(shared_router)
router.include_router(customer_router)
router.include_router(ops_router)
router.include_router(admin_router)
