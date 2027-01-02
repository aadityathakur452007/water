"""Auth service: OTP/demo/customer auth + session lifecycle."""

from __future__ import annotations

import datetime as _dt
import hmac
import secrets

from app.adapters.firebase import UnauthError
from app.core.errors import NotFoundError, RateLimitedError, ValidationError
from app.core.ids import new_uuid7
from app.core.passwords import DUMMY_HASH, hash_password, verify_password
from app.core.time_utils import utc_now_iso
from app.db import WRITE_LOCK
from app.repositories.session_repo import SessionRepo
from app.repositories.user_repo import UserRepo
from app.services.auth_helpers import *  # noqa: F401, F403
from app.services.auth_helpers import (  # noqa: F401
    _LIMITER,
    _audit_access_use,
    _backfill_cap,
    _count,
    _delete_device_token,
    _expired,
    _ledger,
    _now,
    _public_user,
    _table_exists,
)
from app.services.auth_staff import AuthStaffMixin


class AuthService(AuthStaffMixin):
    def __init__(self, conn, verifier=None):
        self._conn = conn
        self._users = UserRepo(conn)
        self._sessions = SessionRepo(conn)
        self._verifier = verifier  # duck-typed verify_id_token(); None = only local ops

    async def _limit_check(self, key: str, limit: int, window_s: int) -> None:
        await self._limit_checks([(key, limit, window_s)])

    async def _limit_checks(self, checks: list[tuple[str, int, int]]) -> None:
        """Phase 8 §8.4 + Phase 2: L1 fast-deny + one D1 batch for N keys.

        L1 raises first (per-isolate, instant). D1 (rate_counters keyed by
        key:window-bucket) then denies abuse spread across isolates. One
        multi-row UPSERT plus one IN(...) SELECT makes every check one round
        trip. D1 outage or pre-019 table → debug-logged, L1 still enforced
        (fail-open on counting only — counter writes never fail the auth call
        itself). Keys are server-derived (normalized phone, socket IP, session
        device_fp) — never client-supplied identity (ssdlc).
        """
        for key, limit, window_s in checks:
            _LIMITER.check(key, limit, window_s)  # raises RateLimitedError when over
        try:
            now = time.time()
            dkeys: list[str] = []
            params: list[object] = []
            for key, _, window_s in checks:
                bucket = int(now // window_s) * window_s
                dkey = f"{key}:{bucket}"
                dkeys.append(dkey)
                params.extend([
                    dkey,
                    # Window start is the bucket start (NOT wall-clock now):
                    # every hit in the same window shares one row so the
                    # UPSERT increments instead of scattering count=1 rows.
                    _dt.datetime.fromtimestamp(
                        bucket, tz=_dt.timezone.utc).isoformat(),
                ])
            values = ", ".join("(?, ?, 1)" for _ in checks)
            marks = ", ".join("?" for _ in dkeys)
            results = await self._conn.batch([
                (
                    f"INSERT INTO rate_counters(key, window_start, count)"
                    f" VALUES {values}"
                    " ON CONFLICT(key, window_start) DO UPDATE SET count = count + 1",
                    tuple(params),
                ),
                (
                    f"SELECT key, count FROM rate_counters WHERE key IN ({marks})",
                    tuple(dkeys),
                ),
            ])
            self._conn.commit()
            counts = {r["key"]: int(r["count"]) for r in results[1].fetchall()}
            for (key, limit, window_s), dkey in zip(checks, dkeys):
                count = counts.get(dkey, 0)
                if count > limit:
                    retry = int(window_s - (now % window_s)) or 1
                    log.warning(
                        "rate_limit d1_hit key=%s count=%d limit=%d",
                        key, count, limit,
                    )
                    raise RateLimitedError(
                        "Too many requests.", {"retry_after_s": retry})
        except RateLimitedError:
            raise
        except Exception:  # pre-019 DBs / D1 hiccups: L1 already enforced above
            log.debug("rate_limit d1_unavailable keys=%d", len(checks))

    # -- OTP ---------------------------------------------------------------

    async def otp_start(self, phone: str, ip: str) -> dict:
        phone = normalize_phone(phone)
        await self._limit_check(f"otp-start:phone:{phone}", *OTP_START_PHONE_LIMIT)
        await self._limit_check(f"otp-start:ip:{ip or 'unknown'}", *OTP_START_IP_LIMIT)
        # firebase (default): Firebase sends the SMS client-side; the server
        # only gates abuse (SEC-A02). fast2sms/textbee: the server mints a
        # single-use code, stores only its hash, and sends it via the provider
        # (Fast2SMS DLT route, or the user's own phone over TextBee — no DLT).
        from app.adapters.sms import get_sms_provider, otp_provider  # noqa: PLC0415 (lazy seam)

        if otp_provider() in ("fast2sms", "textbee"):
            from app.repositories.otp_repo import OtpRepo  # noqa: PLC0415 (lazy seam)

            code = "".join(secrets.choice("0123456789") for _ in range(OTP_CODE_LEN))
            await OtpRepo(self._conn).issue(phone=phone, code_hash=hash_token(code), ttl_min=OTP_TTL_MIN)
            get_sms_provider().send_otp(phone, code)
            return {
                "sent_to_masked": mask_phone(phone),
                "resend_after_s": RESEND_AFTER_S,
                "channel": "sms",
            }
        return {
            "sent_to_masked": mask_phone(phone),
            "resend_after_s": RESEND_AFTER_S,
            "channel": "firebase",
        }

    async def otp_verify(
        self, id_token: str | None, device: dict, phone: str | None = None, code: str | None = None
    ) -> dict:
        device_id = (device or {}).get("id") or ""
        if not device_id.strip():
            raise ValidationError("Device id required.", {"device": "id"})
        await self._limit_check(f"otp-verify:device:{device_id}", *OTP_VERIFY_DEVICE_LIMIT)
        # Server-code path (fast2sms): phone + 6-digit code, no Firebase round-trip.
        if code:
            from app.repositories.otp_repo import OtpRepo  # noqa: PLC0415 (lazy seam)

            phone_n = normalize_phone(phone or "")
            outcome = await OtpRepo(self._conn).consume(
                phone=phone_n, code_hash=hash_token(code.strip()), max_attempts=OTP_MAX_ATTEMPTS
            )
            if outcome == "expired":
                raise ValidationError("Code expired. Please resend.", {"otp_code": "expired"})
            if outcome == "locked":
                raise RateLimitedError("Too many wrong attempts. Resend a new code.", {})
            if outcome != "ok":
                raise ValidationError("Wrong code. Try again.", {"otp_code": "mismatch"})
            user = await self._users.upsert_phone_user(phone=phone_n)
            return await self._issue_session(user, device_id, device)
        # DEV_AUTH=1 (local dev only): a raw code of `dev|<phone>|<any>` logs the
        # EXISTING account for that phone in, with no Firebase round-trip. The
        # admin web sends this format when its dev fallback is on. Never enable
        # in production: it bypasses the SMS OTP entirely.
        if (id_token or "").startswith("dev|") and DEV_AUTH_ENABLED():
            parts = (id_token or "").split("|", 2)  # "dev|<phone>|<any>"
            if len(parts) != 3:
                raise UnauthError("Invalid session.", {})
            phone = normalize_phone(parts[1])
            user = await self._users.find_by_phone(phone)
            if user is None:
                raise UnauthError("No account for this phone. Seed it first.", {})
            return await self._issue_session(user, device_id)
        if self._verifier is None or not id_token:
            raise UnauthError("Invalid session.", {})
        claims = self._verifier.verify_id_token(id_token)
        if not claims.get("uid"):
            raise UnauthError("Invalid session.", {})
        if not claims.get("phone_number"):
            # Google/email sign-ins carry no phone claim; v1 accounts are phone-keyed.
            # Phone-link flow ships in a later phase — fail loudly, never mint phoneless.
            raise ValidationError(
                "This login has no phone number. Please sign in with phone OTP.",
                {"id_token": "phone_number missing"},
            )
        phone = normalize_phone(claims.get("phone_number") or "")
        user = await self._users.upsert_firebase_user(phone=phone, firebase_uid=str(claims["uid"]))
        return await self._issue_session(user, device_id, device)

    # -- demo login (QA only) ------------------------------------------------
    # Config-gated OTP bypass for demo accounts: no SMS round-trip, the app
    # signs in with a seeded phone + demo code. The gate is the `config`
    # table (`demo_login_enabled` = 1) PLUS a matching row in `demo_codes`
    # (hash-only, revocable per phone). Prod stays closed by keeping the
    # flag 0 and the table empty; the seed script turns it on explicitly.
    DEMO_LOGIN_DEVICE_LIMIT = (10, 3600)  # same shape as OTP verify abuse cap

    async def demo_login(
        self,
        phone: str | None,
        code: str | None,
        device_id: str,
        device: dict | None = None,
        ip: str = "unknown",
    ) -> dict:
        from app.repositories.config_repo import ConfigRepo  # noqa: PLC0415 (lazy seam)

        if not (device_id or "").strip():
            raise ValidationError("Device id required.", {"device": "id"})
        try:
            flag = await ConfigRepo(self._conn).get("demo_login_enabled", "0")
        except Exception:  # ADR-054: D1 pre-migration — fail closed, not 500
            flag = None
        if (flag or "0").strip() != "1":
            raise UnauthError("Demo login is off.", {})
        phone_n = normalize_phone(phone or "")
        await self._limit_checks([
            (f"demo-login:phone:{phone_n}", *LOGIN_PHONE_LIMIT),
            (f"demo-login:ip:{ip or 'unknown'}", *LOGIN_IP_LIMIT),
            (f"demo-login:device:{device_id}", *self.DEMO_LOGIN_DEVICE_LIMIT),
        ])
        row = (
            await self._conn.execute(
                "SELECT code_hash FROM demo_codes WHERE phone = ?", (phone_n,)
            )
        ).fetchone()
        want = hash_token((code or "").strip())
        if row is None or not hmac.compare_digest(str(row["code_hash"]), want):
            raise UnauthError("Invalid demo credentials.", {})
        user = await self._users.find_by_phone(phone_n)
        if user is None:
            raise UnauthError("No account for this phone. Seed it first.", {})
        return await self._issue_session(user, device_id, device)

    async def user_register(
        self, name: str | None, phone: str | None, email: str | None,
        password: str | None, device_id: str, device: dict | None = None,
        ip: str = "unknown", referrer_phone: str | None = None,
    ) -> dict:
        """Create or claim a customer account from name + optional email + phone + password.

        If the phone already has a passworded account, returns 409 ACCOUNT_EXISTS.
        If the phone was pre-created by a vendor (no password_hash yet), claims
        that row and preserves its assigned_vendor_id, addresses, rates,
        subscriptions, and ledger.
        """
        clean_name = (name or "").strip()
        if not clean_name or len(clean_name) > 100:
            raise ValidationError("Enter your name (1–100 characters).", {"name": name})
        clean_email = normalize_email(email)
        clean_password = validate_password(password)
        if not (device_id or "").strip():
            raise ValidationError("Device id required.", {"device": "id"})
        phone_n = normalize_phone(phone or "")
        await self._limit_check(f"register:phone:{phone_n}", *REGISTER_PHONE_LIMIT)
        await self._limit_check(f"register:ip:{ip or 'unknown'}", *REGISTER_IP_LIMIT)
        referrer_id = await self._resolve_referrer_id(referrer_phone, own_phone=phone_n)
        existing = await self._users.find_for_login_by_phone(phone_n)
        if existing is not None:
            if existing.get("role") != "user":
                raise RoleReservedError(
                    "This number belongs to a staff account. Contact support.",
                    {"phone": mask_phone(phone_n)},
                )
            if (existing.get("password_hash") or "").strip():
                raise AccountExistsError(
                    "This number already has an account. Sign in instead.",
                    {"phone": mask_phone(phone_n)},
                )
            # Only attach a referrer on claim if no prior deliveries were already completed.
            if referrer_id is not None:
                try:
                    had_deliv = (await self._conn.execute(
                        "SELECT 1 FROM orders WHERE user_id = ? AND state = 'delivered' LIMIT 1",
                        (existing["id"],),
                    )).fetchone()
                    if had_deliv is not None:
                        referrer_id = None
                except Exception:
                    pass
            password_hash = await hash_password(clean_password)
            user = await self._users.claim_precreated_user(
                user_id=existing["id"],
                name=clean_name,
                email=clean_email,
                password_hash=password_hash,
                referred_by_user_id=referrer_id,
            )
            out = await self._issue_session(user, device_id, device)
            out["verified"] = False
            return out
        password_hash = await hash_password(clean_password)
        try:
            user = await self._users.create_register_user(
                user_id=new_uuid7(), phone=phone_n, name=clean_name,
                email=clean_email, password_hash=password_hash,
                referred_by_user_id=referrer_id,
            )
        except Exception as e:  # noqa: BLE001 — unique race between check and insert
            if "unique" in str(e).lower() or "constraint" in str(e).lower():
                raise AccountExistsError(
                    "This number already has an account. Sign in instead.",
                    {"phone": mask_phone(phone_n)},
                ) from e
            raise
        out = await self._issue_session(user, device_id, device)
        out["verified"] = False
        return out

    async def _resolve_referrer_id(
        self,
        raw_phone: str | None,
        *,
        own_phone: str,
    ) -> str | None:
        """Look up an active customer entity row for referrer_phone; invalid/missing returns None."""
        text = (raw_phone or "").strip()
        if not text:
            return None
        try:
            ref_phone = normalize_phone(text)
        except ValidationError:
            return None
        if ref_phone == own_phone:
            return None
        try:
            from app.db_schema import user_columns  # noqa: PLC0415
            from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415

            u_cols = await user_columns(self._conn)
            extra = ""
            if "deleted_at" in u_cols:
                extra += " AND (deleted_at IS NULL OR deleted_at = '')"
            if "deletion_requested_at" in u_cols:
                extra += " AND (deletion_requested_at IS NULL OR deletion_requested_at = '')"
            row = (await self._conn.execute(
                f"SELECT id FROM users WHERE phone = ? AND role = 'user'"
                f" AND COALESCE(suspended, 0) = 0{extra} LIMIT 1",  # noqa: S608
                (ref_phone,),
            )).fetchone()
            if row is None:
                return None
            head_id = await JarLimitRepo(self._conn)._entity_user_id(str(row["id"]))
            hrow = (await self._conn.execute(
                f"SELECT id FROM users WHERE id = ? AND role = 'user'"
                f" AND COALESCE(suspended, 0) = 0{extra} LIMIT 1",  # noqa: S608
                (head_id,),
            )).fetchone()
            return str(hrow["id"]) if hrow is not None else None
        except Exception:
            return None

    async def user_login(
        self, phone: str | None, password: str | None,
        device_id: str, device: dict | None = None, ip: str = "unknown",
    ) -> dict:
        """Phone + password login. Unknown/empty/staff credentials are one 401.

        A dummy PBKDF2 verification keeps the no-such-user path close to the
        real one in timing. Customer OTP is never a login proof.
        """
        if not (device_id or "").strip():
            raise ValidationError("Device id required.", {"device": "id"})
        phone_n = normalize_phone(phone or "")
        await self._limit_checks([
            (f"login:phone:{phone_n}", *LOGIN_PHONE_LIMIT),
            (f"login:ip:{ip or 'unknown'}", *LOGIN_IP_LIMIT),
        ])
        user = await self._users.find_for_login_by_phone(phone_n)
        encoded = (user or {}).get("password_hash") or ""
        if user is None or user.get("role") != "user" or not encoded:
            await verify_password(password or "", DUMMY_HASH)
            raise UnauthError("Invalid mobile number or password.", {})
        if not await verify_password(password or "", encoded):
            raise UnauthError("Invalid mobile number or password.", {})
        if bool(int(user.get("must_change_password") or 0)):
            exp = str(user.get("temp_password_expires_at") or "").strip()
            if exp and exp < utc_now_iso():
                raise UnauthError("Temporary password expired. Please request a new reset.", {})
        return await self._issue_session(user, device_id, device)

    async def request_assisted_reset(self, phone: str | None, ip: str = "unknown") -> dict:
        """Public forgot-password request (zero enumeration, auth rate-limit bucket)."""
        import uuid  # noqa: PLC0415

        phone_n = normalize_phone(phone or "")
        await self._limit_checks([
            (f"reset:phone:{phone_n}", 5, 3600),
            (f"login:ip:{ip or 'unknown'}", *LOGIN_IP_LIMIT),
        ])
        u_row = (await self._conn.execute(
            "SELECT id, role FROM users WHERE phone = ?",
            (phone_n,),
        )).fetchone()
        uid = str(u_row["id"]) if (u_row is not None and str(u_row["role"]) == "user") else None
        now = utc_now_iso()
        rid = uuid.uuid4().hex
        try:
            with WRITE_LOCK:
                await self._conn.execute(
                    "INSERT INTO assisted_reset_requests(id, user_id, phone, status, created_at)"
                    " VALUES (?, ?, ?, 'pending', ?)",
                    (rid, uid, phone_n, now),
                )
                self._conn.commit()
        except Exception:  # noqa: BLE001 — keep response uniform if pre-056 DB
            log.exception("assisted_reset_requests insert failed for %s", mask_phone(phone_n))
        return {
            "ok": True,
            "message": "If an account matches this number, your reset request has been sent to support and your vendor.",
        }

    async def issue_temp_password(
        self,
        user_id: str,
        *,
        actor_id: str,
        vendor_id: str | None = None,
    ) -> dict:
        """Generate a 24h CSPRNG temp password, revoke all sessions, require change on login.

        Allowed for ALL assigned customers (including Shodasha app customers) when called
        by their assigned vendor, or any customer when called by Admin.
        """
        import datetime as _dt  # noqa: PLC0415
        import secrets  # noqa: PLC0415

        from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415

        entity_uid = await JarLimitRepo(self._conn)._entity_user_id(user_id)
        target = await self._users.find_by_id(entity_uid)
        if target is None:
            raise NotFoundError("Customer not found.", {"id": user_id})
        if target.get("role") != "user":
            raise ValidationError(
                "Only customer accounts can have a password reset.",
                {"id": user_id},
            )
        if vendor_id is not None and str(target.get("assigned_vendor_id") or "") != vendor_id:
            raise NotFoundError("Customer not found.", {"id": user_id})

        alphabet = "ABCDEFGHJKLMNPQRSTUVWXYZabcdefghjkmnpqrstuvwxyz23456789"
        temp_pw = "".join(secrets.choice(alphabet) for _ in range(8))
        password_hash = await hash_password(temp_pw)
        now_dt = _dt.datetime.now(_dt.timezone.utc)
        now_iso = now_dt.replace(microsecond=0).isoformat().replace("+00:00", "Z")
        exp_iso = (now_dt + _dt.timedelta(hours=24)).replace(microsecond=0).isoformat().replace("+00:00", "Z")

        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "UPDATE users SET password_hash = ?, password_updated_at = ?,"
                    " must_change_password = 1, temp_password_expires_at = ?"
                    " WHERE id = ?",
                    (password_hash, now_iso, exp_iso, entity_uid),
                )
                try:
                    await self._conn.execute(
                        "UPDATE assisted_reset_requests"
                        " SET status = 'completed', handled_by = ?, handled_at = ?"
                        " WHERE status = 'pending' AND (user_id = ? OR phone = ?)",
                        (actor_id, now_iso, entity_uid, str(target.get("phone") or "")),
                    )
                except Exception:  # noqa: BLE001 — optional table on pre-056 DB
                    pass
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise

        revoked = await self._sessions.revoke_user(entity_uid)
        try:
            from app.services.dispatch_service import write_audit  # noqa: PLC0415

            with WRITE_LOCK:
                await write_audit(
                    self._conn,
                    actor=actor_id,
                    action="user.temp_password_issued",
                    entity="users",
                    entity_id=entity_uid,
                )
                self._conn.commit()
        except Exception:  # noqa: BLE001 — reset already committed; keep it
            log.exception("temp password audit failed for %s", entity_uid)
        return {
            "ok": True,
            "user_id": entity_uid,
            "temp_password": temp_pw,
            "expires_at": exp_iso,
            "sessions_revoked": revoked,
        }

    async def change_own_password(self, user_id: str, new_password: str | None) -> dict:
        """Clear forced-change flag once the signed-in user sets a new 8+ char password."""
        clean_password = validate_password(new_password)
        password_hash = await hash_password(clean_password)
        now_iso = utc_now_iso()
        with WRITE_LOCK:
            try:
                await self._conn.execute(
                    "UPDATE users SET password_hash = ?, password_updated_at = ?,"
                    " must_change_password = 0, temp_password_expires_at = NULL"
                    " WHERE id = ?",
                    (password_hash, now_iso, user_id),
                )
                self._conn.commit()
            except Exception:
                self._conn.rollback()
                raise
        try:
            from app.services.dispatch_service import write_audit  # noqa: PLC0415

            with WRITE_LOCK:
                await write_audit(
                    self._conn,
                    actor=user_id,
                    action="user.password_changed",
                    entity="users",
                    entity_id=user_id,
                )
                self._conn.commit()
        except Exception:  # noqa: BLE001
            log.exception("password change audit failed for %s", user_id)
        return {"ok": True, "must_change_password": False}

    async def reset_user_password(
        self, user_id: str, new_password: str | None, *, actor_id: str
    ) -> dict:
        """Admin/support reset: hash a new password, revoke every session, audit."""
        clean_password = validate_password(new_password)
        target = await self._users.find_by_id(user_id)
        if target is None:
            raise NotFoundError("User not found.", {"id": user_id})
        if target.get("role") != "user":
            raise ValidationError(
                "Only customer accounts can have a password reset.",
                {"id": user_id},
            )
        password_hash = await hash_password(clean_password)
        await self._users.set_password(user_id, password_hash)
        revoked = await self._sessions.revoke_user(user_id)
        try:
            from app.services.dispatch_service import write_audit  # noqa: PLC0415

            with WRITE_LOCK:
                await write_audit(
                    self._conn, actor=actor_id, action="user.password_reset",
                    entity="users", entity_id=user_id,
                )
                self._conn.commit()
        except Exception:  # noqa: BLE001 — reset already committed; keep it
            log.exception("password reset audit failed for %s", user_id)
        return {"ok": True, "user_id": user_id, "sessions_revoked": revoked}

    async def _issue_session(self, user: dict, device_id: str, device: dict | None = None) -> dict:
        """Session minting shared by every login path (Firebase, DEV_AUTH,
        demo, vendor/access-code, user-register). Always stamps the absolute
        30-day cap (spec B3) — rotation preserves it, refresh() enforces it."""
        # 055: a fresh credential login cancels a pending account deletion.
        try:
            from app.services.account_deletion import cancel_pending_on_login  # noqa: PLC0415

            await cancel_pending_on_login(self._conn, str(user["id"]), str(user.get("role") or ""))
        except Exception:  # noqa: BLE001 — pre-047 DB / audit hiccup must never break login
            log.exception("deletion-cancel on login failed user=%s", user.get("id"))
        since = (_now() - _dt.timedelta(days=DEVICE_WINDOW_DAYS)).isoformat()
        bound = await self._sessions.device_user_ids(device_id, since)
        if user["id"] not in bound and len(bound) >= DEVICE_CAP:
            raise DeviceCapError(
                "Too many accounts on this device. Contact support.",
                {"device_id": device_id},
            )
        new_device = not await self._sessions.known_device(user["id"], device_id)
        access_min, refresh_days, abs_days = session_ttls_for_role(user["role"])
        access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        now = _now()
        row = await self._sessions.create(
            user_id=user["id"],
            role=user["role"],
            device_fp=device_id,
            access_hash=hash_token(access),
            refresh_hash=hash_token(refresh),
            family_id=new_uuid7(),
            expires_at=(now + _dt.timedelta(minutes=access_min)).isoformat(),
            refresh_expires_at=(now + _dt.timedelta(days=refresh_days)).isoformat(),
            session_expires_at=(now + _dt.timedelta(days=abs_days)).isoformat(),
            created_at=now.isoformat(),
        )
        out = {
            "access_token": access,
            "refresh_token": refresh,
            "token_type": "bearer",
            "role": user["role"],
            "user_id": user["id"],
            "new_device_alert": new_device,
            "expires_at": row["expires_at"],
            "details": {"integrity": integrity_status(device)},
        }
        if bool(int(user.get("must_change_password") or 0)):
            out["must_change_password"] = True
        restrictions = restrictions_for(user)
        if restrictions is not None:
            out["restrictions"] = restrictions
        return out

    # -- refresh / logout ----------------------------------------------------

    async def refresh(self, refresh_token: str, device_id: str) -> dict:
        h = hash_token(refresh_token or "")
        row = await self._sessions.find_by_refresh_hash(h)
        if row is None:
            burned = await self._sessions.find_burned(h)
            if burned is not None:  # C7: burned-token reuse kills the whole family
                await self._sessions.revoke_family(burned["family_id"])
                log.warning("refresh reuse: family %s revoked", burned["family_id"])
            raise UnauthError("Session expired. Please log in again.", {})
        if row["revoked_at"] is not None or _expired(row["refresh_expires_at"]):
            raise UnauthError("Session expired. Please log in again.", {})
        if device_id != row["device_fp"]:
            raise UnauthError("Session expired. Please log in again.", {})
        # 028 absolute 30-day cap (spec B3/F-refresh): day 30 forces re-login.
        # Plain 401 SESSION_EXPIRED — the family is left intact (no burn), but
        # reuse of a rotated token still burns (handled above). Pre-014 rows
        # without a cap backfill as min(refresh_expires_at, created+30d).
        cap = row.get("session_expires_at")
        if not cap:
            cap = _backfill_cap(row.get("created_at"), row["refresh_expires_at"])
            if cap is not None:
                await self._sessions.set_session_cap(row["id"], cap)
        if cap is not None and _expired(cap):
            raise UnauthError("Session expired. Please log in again.", {})
        await self._limit_check(f"refresh:user:{row['user_id']}", *REFRESH_USER_LIMIT)
        access_min, refresh_days, _ = session_ttls_for_role(row.get("role") or "")
        access, refresh = secrets.token_urlsafe(32), secrets.token_urlsafe(32)
        rotated = await self._sessions.rotate(
            old_refresh_hash=h,
            new_access_hash=hash_token(access),
            new_refresh_hash=hash_token(refresh),
            expires_at=(_now() + _dt.timedelta(minutes=access_min)).isoformat(),
            refresh_expires_at=(_now() + _dt.timedelta(days=refresh_days)).isoformat(),
        )
        if rotated is None:  # raced logout/reuse between check and rotate
            raise UnauthError("Session expired. Please log in again.", {})
        return {
            "access_token": access,
            "refresh_token": refresh,
            "token_type": "bearer",
            "expires_at": rotated["expires_at"],
        }

    async def logout(self, *, session_id: str, family_id: str, user_id: str,
                   device_id: str, revoke_all: bool = False) -> dict:
        if revoke_all:
            await self._sessions.revoke_family(family_id)
        else:
            await self._sessions.revoke_session(session_id)
        await _delete_device_token(self._conn, user_id, device_id)
        return {"ok": True}

    # -- profile ---------------------------------------------------------------

    async def household_invite_otp_start(self, phone: str, ip: str = "unknown") -> dict:
        """Scoped OTP start for invited household members.

        Anti-enumeration: returns identical 200 masked payload whether a valid
        pending invite exists or not, only sending an SMS when a pending_invite
        actually matches.
        """
        from app.adapters.sms import get_sms_provider  # noqa: PLC0415
        from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415
        from app.repositories.otp_repo import OtpRepo  # noqa: PLC0415

        phone_n = normalize_phone(phone or "")
        await self._limit_checks([
            (f"hh-otp:phone:{phone_n}", *OTP_START_PHONE_LIMIT),
            (f"hh-otp:ip:{ip or 'unknown'}", *OTP_START_IP_LIMIT),
        ])
        pending = await HouseholdRepo(self._conn).get_valid_pending_invite_by_phone(phone_n)
        if pending is not None:
            code = "".join(secrets.choice("0123456789") for _ in range(OTP_CODE_LEN))
            await OtpRepo(self._conn).issue(
                phone=phone_n,
                code_hash=hash_token(code),
                ttl_min=OTP_TTL_MIN,
            )
            get_sms_provider().send_otp(phone_n, code)
        return {
            "sent_to_masked": mask_phone(phone_n),
            "resend_after_s": RESEND_AFTER_S,
            "channel": "sms",
        }

    async def household_invite_otp_verify(
        self,
        *,
        phone: str,
        code: str,
        name: str,
        password: str,
        device_id: str,
        device: dict | None = None,
        ip: str = "unknown",
    ) -> dict:
        """Verify household invite OTP + require mandatory password setup.

        Creates or links the actor's user row while keeping the invite in
        ``pending_invite`` until the user explicitly taps Accept or Decline.
        """
        from app.repositories.household_repo import HouseholdRepo  # noqa: PLC0415
        from app.repositories.otp_repo import OtpRepo  # noqa: PLC0415

        if not (device_id or "").strip():
            raise ValidationError("Device id required.", {"device": "id"})
        clean_name = (name or "").strip()
        if not clean_name or len(clean_name) > 100:
            raise ValidationError("Enter your name (1-100 characters).", {"name": name})
        clean_password = validate_password(password)
        phone_n = normalize_phone(phone or "")
        await self._limit_checks([
            (f"hh-otp-verify:device:{device_id}", *OTP_VERIFY_DEVICE_LIMIT),
            (f"hh-otp-verify:ip:{ip or 'unknown'}", *REGISTER_IP_LIMIT),
        ])
        outcome = await OtpRepo(self._conn).consume(
            phone=phone_n,
            code_hash=hash_token((code or "").strip()),
            max_attempts=OTP_MAX_ATTEMPTS,
        )
        if outcome == "expired":
            raise ValidationError("Code expired. Please resend.", {"otp_code": "expired"})
        if outcome == "locked":
            raise RateLimitedError("Too many wrong attempts. Resend a new code.", {})
        if outcome != "ok":
            raise ValidationError("Wrong code. Try again.", {"otp_code": "mismatch"})

        hrepo = HouseholdRepo(self._conn)
        pending = await hrepo.get_valid_pending_invite_by_phone(phone_n)
        if pending is None:
            raise ValidationError("No active household invite found for this number.", {"phone": mask_phone(phone_n)})

        pw_hash = await hash_password(clean_password)
        existing = await self._users.find_by_phone(phone_n)
        if existing is not None:
            if existing.get("role") != "user":
                raise ValidationError("Wrong code. Try again.", {"otp_code": "mismatch"})
            uid = str(existing["id"])
            await self._users.set_password(uid, pw_hash)
            await self._users.update_profile(uid, name=clean_name)
            user = await self._users.find_by_id(uid)
            assert user is not None
        else:
            user = await self._users.create_register_user(
                user_id=new_uuid7(),
                phone=phone_n,
                name=clean_name,
                password_hash=pw_hash,
                created_via="household_invite",
            )

        with WRITE_LOCK:
            await self._conn.execute(
                "UPDATE household_members SET member_user_id = ?, updated_at = ? WHERE id = ?",
                (str(user["id"]), _now().isoformat(), str(pending["id"])),
            )
            self._conn.commit()
        session = await self._issue_session(user, device_id, device)
        session["pending_invite"] = {
            "id": str(pending["id"]),
            "household_id": str(pending["household_id"]),
            "head_name": pending.get("head_name") or "Household Head",
            "role": str(pending["role"]),
            "expires_at": str(pending["invite_expires_at"]),
        }
        return session

    async def me(self, user_id: str) -> dict:
        from app.services.household_service import HouseholdService  # noqa: PLC0415

        user = await self._users.find_by_id(user_id)
        if user is None:
            raise NotFoundError("User not found.", {"id": user_id})
        try:
            hh = await HouseholdService(self._conn).summary_for_actor(user_id)
        except Exception:  # pre-050 DBs
            hh = None
        entity_uid = str((hh or {}).get("entity_user_id") or user_id)
        hh_role = str((hh or {}).get("role") or "head")
        ledger_sum = (
            await _ledger(self._conn, entity_uid)
            if hh_role == "head"
            else {"held": 0, "deposit_paid": 0, "deposit_refunded": 0, "dues": 0}
        )
        from app.repositories.jar_limit_repo import JarLimitRepo  # noqa: PLC0415

        is_office, daily_limit = (
            await JarLimitRepo(self._conn).get_office_and_limit(entity_uid)
            if str(user.get("role") or "") == "user"
            else (False, 10)
        )
        pub = _public_user(user)
        pub["is_office"] = is_office
        pub["daily_jar_limit"] = daily_limit
        if str(user.get("role") or "") == "admin":
            from app.core.admin_rbac import normalize_admin_role, resolve_admin_permissions  # noqa: PLC0415

            raw_role = user.get("admin_role")
            raw_ov = user.get("admin_permissions_json")
            if raw_role is None:
                try:
                    rbac_row = (await self._conn.execute(
                        "SELECT admin_role, admin_permissions_json FROM users WHERE id = ?",
                        (user_id,),
                    )).fetchone()
                    if rbac_row is not None:
                        raw_role = rbac_row["admin_role"]
                        raw_ov = rbac_row["admin_permissions_json"]
                except Exception:  # noqa: BLE001 — pre-060 DBs default to super_admin
                    pass
            a_role = normalize_admin_role(raw_role)
            pub["admin_role"] = a_role
            pub["permissions"] = list(resolve_admin_permissions(a_role, raw_ov))
        out = {
            "user": pub,
            "addresses_count": await _count(self._conn, "addresses", "user_id", entity_uid) if hh_role in ("head", "manager") else 0,
            "ledger_summary": ledger_sum,
            "household": hh,
        }
        restrictions = restrictions_for(user)
        if restrictions is not None:
            out["restrictions"] = restrictions
        return out

    async def update_me(
        self,
        user_id: str,
        *,
        name: str | None = None,
        language: str | None = None,
        phone: str | None = None,
        email: str | None = None,
        require_delivery_otp: bool | None = None,
    ) -> dict:
        if language is not None and not LANG_RE.fullmatch(language):
            raise ValidationError("Unsupported language.", {"language": language})
        user_row = await self._users.find_by_id(user_id)
        if user_row and user_row.get("role") == "user":
            if phone is not None:
                norm_p = normalize_phone(phone.strip())
                curr_p = normalize_phone(user_row.get("phone") or "")
                if norm_p != curr_p:
                    raise ValidationError("Phone number cannot be changed. Contact support.", {"phone": phone})
        if name is not None:
            name = name.strip()[:80]
            if not name:
                raise ValidationError("Name cannot be blank.", {"name": name})
        if phone is not None:
            phone = normalize_phone(phone.strip())
            existing = await self._users.find_by_phone(phone)
            if existing is not None and existing.get("id") != user_id:
                if existing.get("role") != "user":
                    raise RoleReservedError(
                        "This number belongs to a staff account. Contact support.",
                        {"phone": mask_phone(phone)},
                    )
                raise PhoneTakenError(
                    "This number is already linked to another account.",
                    {"phone": mask_phone(phone)},
                )
        if email is not None:
            email = normalize_email(email)
        try:
            user = await self._users.update_profile(
                user_id,
                name=name,
                language=language,
                phone=phone,
                email=email,
                require_delivery_otp=require_delivery_otp,
            )
        except Exception as e:  # noqa: BLE001 — unique race between check and update
            if "unique" in str(e).lower() or "constraint" in str(e).lower():
                raise PhoneTakenError(
                    "This number is already linked to another account.",
                    {"phone": mask_phone(phone or "")},
                ) from e
            raise
        if user is None:
            raise NotFoundError("User not found.", {"id": user_id})
        if (name is not None or phone is not None) and user.get("assigned_vendor_id"):
            from app.services.realtime_notify import emit_sync_signal  # noqa: PLC0415

            await emit_sync_signal(
                vendor_id=str(user["assigned_vendor_id"]),
                entity_user_id=user_id,
                scope="customers",
                resource_id=user_id,
            )
        return {"user": _public_user(user)}
