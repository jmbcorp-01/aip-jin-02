"""운영자·판매자 개인 계정.

운영자: 관제 콘솔에서 운영자 계정을 만들면 OTP 비밀값(TOTP, RFC 6238)이 한 번 나온다. 운영자는 그것을
인증 앱(Google Authenticator 등)에 넣고, 로그인할 때 `운영자 ID + 6자리 코드`를 낸다
(`POST /auth/operator/login`). 메일·비밀번호는 쓰지 않는다. 세션은 12시간.
- 같은 코드는 두 번 못 쓴다(재사용 차단). 15분에 5번 틀리면 15분 잠근다.
- 처음 운영자는 기존 고정 토큰(AIP_OPERATORS_JSON)으로 들어가 만든다. 다 옮긴 뒤 고정 토큰은 비밀에서 지운다.

판매자: 관제 운영자가 판매자별 API 키를 발급·폐기한다(`admin.seller.key.*`). 키는 발급 때 한 번만 보이고,
서버는 해시만 저장한다. 판매자 콘솔은 이 키로 `POST /seller/rpc`를 부른다.

실서비스(AIP_USER_AUTH=required)에서는 데모 고정 토큰(demo-op-*, demo-seller-*)을 받지 않는다.
환경 변수로 넣은 고정 토큰만 받는다.
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import os
import secrets
import struct
import time
import urllib.parse
from typing import Any

from . import seed
from .gateway import Gateway, GatewayError, invalid, new_id, not_found

NOW = time.time  # 테스트에서 바꾼다. TOTP는 실제 시각을 써야 해서 게이트웨이 시계를 쓰지 않는다.
SESSION_SECONDS = 12 * 3600
LOCK_AFTER, LOCK_WINDOW = 5, 15 * 60
ISSUER = "nod. 관제"
ROLES = ("reviewer", "trust_safety", "policy_admin", "proxy_ops")


def production() -> bool:
    return os.environ.get("AIP_USER_AUTH", "").strip() == "required"


def _state(gw: Gateway) -> None:
    for k in ("operators", "operator_sessions", "operator_failures", "seller_api_keys"):
        if not hasattr(gw, k):
            setattr(gw, k, {})
    if not getattr(gw, "account_secret", None):
        gw.account_secret = secrets.token_bytes(32)


def _h(gw: Gateway, purpose: str, value: str) -> str:
    _state(gw)
    return hmac.new(gw.account_secret, f"{purpose}:{value}".encode(), hashlib.sha256).hexdigest()


# ---------------------------------------------------------------- TOTP

def totp(secret_b32: str, at: float | None = None, step: int | None = None) -> str:
    key = base64.b32decode(secret_b32 + "=" * (-len(secret_b32) % 8))
    counter = int((NOW() if at is None else at) // 30) if step is None else step
    d = hmac.new(key, struct.pack(">Q", counter), hashlib.sha1).digest()
    o = d[-1] & 0x0F
    return f"{(struct.unpack('>I', d[o:o + 4])[0] & 0x7FFFFFFF) % 1_000_000:06d}"


def _match_step(secret_b32: str, code: str) -> int | None:
    """앞뒤 30초까지 허용. 맞은 시간 칸 번호를 준다."""
    now_step = int(NOW() // 30)
    for s in (now_step, now_step - 1, now_step + 1):
        if hmac.compare_digest(totp(secret_b32, step=s), code):
            return s
    return None


def otpauth_uri(operator_id: str, name: str, secret_b32: str) -> str:
    label = urllib.parse.quote(f"{ISSUER}:{name} ({operator_id})")
    return f"otpauth://totp/{label}?" + urllib.parse.urlencode(
        {"secret": secret_b32, "issuer": ISSUER, "algorithm": "SHA1", "digits": 6, "period": 30})


# ---------------------------------------------------------------- 운영자

def _op_view(o: dict) -> dict:
    return {"operator_id": o["operator_id"], "name": o["name"], "roles": list(o["roles"]),
            "status": o["status"], "created_at": o["created_at"], "created_by": o.get("created_by"),
            "last_login_at": o.get("last_login_at"), "otp_ready": bool(o.get("last_step"))}


def _roles(roles: Any) -> list[str]:
    if not isinstance(roles, list) or any(r not in ROLES for r in roles):
        raise invalid(f"역할은 {', '.join(ROLES)} 중에서 고르세요.")
    return sorted(set(roles))


def create_operator(gw: Gateway, name: str, roles: list[str], by: str) -> dict:
    _state(gw)
    name = (name or "").strip()[:40]
    if not name:
        raise invalid("이름을 적어 주세요.")
    oid = new_id("opr")
    secret_b32 = base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")
    gw.operators[oid] = {"operator_id": oid, "name": name, "roles": _roles(roles), "status": "active",
                         "totp_secret": secret_b32, "last_step": None, "created_at": int(NOW()), "created_by": by}
    return {"operator": _op_view(gw.operators[oid]), "otp_secret": secret_b32,
            "otpauth_uri": otpauth_uri(oid, name, secret_b32)}


def reset_otp(gw: Gateway, operator_id: str) -> dict:
    o = _get_op(gw, operator_id)
    o["totp_secret"] = base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")
    o["last_step"] = None
    _drop_sessions(gw, operator_id)
    return {"operator": _op_view(o), "otp_secret": o["totp_secret"],
            "otpauth_uri": otpauth_uri(operator_id, o["name"], o["totp_secret"])}


def update_operator(gw: Gateway, operator_id: str, roles: list[str] | None = None,
                    status: str | None = None) -> dict:
    o = _get_op(gw, operator_id)
    if roles is not None:
        o["roles"] = _roles(roles)
    if status is not None:
        if status not in ("active", "disabled"):
            raise invalid("status는 active 또는 disabled입니다.")
        o["status"] = status
        if status == "disabled":
            _drop_sessions(gw, operator_id)
    return _op_view(o)


def list_operators(gw: Gateway) -> list[dict]:
    _state(gw)
    return [_op_view(o) for o in sorted(gw.operators.values(), key=lambda o: o["created_at"])]


def _get_op(gw: Gateway, operator_id: str) -> dict:
    _state(gw)
    o = gw.operators.get(operator_id)
    if not o:
        raise not_found(f"운영자 {operator_id}를 찾을 수 없습니다.")
    return o


def _drop_sessions(gw: Gateway, operator_id: str) -> None:
    for k in [k for k, s in gw.operator_sessions.items() if s["operator_id"] == operator_id]:
        del gw.operator_sessions[k]


def login(gw: Gateway, operator_id: str, code: str) -> dict:
    """운영자 ID + 6자리 코드 → 12시간 세션 토큰. 틀린 이유는 구분해 알려 주지 않는다."""
    _state(gw)
    now = NOW()
    operator_id = (operator_id or "").strip()
    code = "".join(ch for ch in str(code or "") if ch.isdigit())
    fails = [t for t in gw.operator_failures.get(operator_id, []) if t > now - LOCK_WINDOW]
    gw.operator_failures[operator_id] = fails
    if len(fails) >= LOCK_AFTER:
        raise GatewayError("RATE_LIMITED", "여러 번 틀려서 15분 동안 잠겼습니다.", retryable=True)
    o = gw.operators.get(operator_id)
    step = _match_step(o["totp_secret"], code) if o and o["status"] == "active" and len(code) == 6 else None
    if step is None or (o.get("last_step") and step <= o["last_step"]):
        fails.append(now)
        raise GatewayError("PERMISSION_DENIED", "운영자 ID나 코드가 맞지 않습니다.")
    o["last_step"] = step
    o["last_login_at"] = int(now)
    gw.operator_failures.pop(operator_id, None)
    for k in [k for k, s in gw.operator_sessions.items() if s["exp"] < now]:
        del gw.operator_sessions[k]
    token = "nod_op_" + secrets.token_urlsafe(32)
    gw.operator_sessions[_h(gw, "op", token)] = {"operator_id": operator_id, "exp": now + SESSION_SECONDS}
    return {"token": token, "expires_in": SESSION_SECONDS,
            "operator": {"operator_id": o["operator_id"], "name": o["name"], "roles": list(o["roles"])}}


def logout(gw: Gateway, token: str | None) -> dict:
    _state(gw)
    gw.operator_sessions.pop(_h(gw, "op", token or ""), None)
    return {"ok": True}


def operator_for(token: str | None, gw: Gateway | None = None) -> dict | None:
    if not token:
        return None
    if gw is not None and token.startswith("nod_op_"):
        _state(gw)
        s = gw.operator_sessions.get(_h(gw, "op", token))
        if not s or s["exp"] < NOW():
            return None
        o = gw.operators.get(s["operator_id"])
        if not o or o["status"] != "active":
            return None
        return {"operator_id": o["operator_id"], "name": o["name"], "roles": list(o["roles"])}
    if production() and not seed.OPERATORS_FROM_ENV:
        return None  # 실서비스에서 데모 고정 토큰은 받지 않는다
    return seed.OPERATORS.get(token)


# ---------------------------------------------------------------- 판매자 API 키

def _key_view(k: dict) -> dict:
    return {"key_id": k["key_id"], "seller_id": k["seller_id"], "label": k["label"], "prefix": k["prefix"],
            "created_at": k["created_at"], "created_by": k["created_by"], "last_used_at": k.get("last_used_at"),
            "revoked_at": k.get("revoked_at"), "revoked_by": k.get("revoked_by"),
            "status": "revoked" if k.get("revoked_at") else "active"}


def issue_seller_key(gw: Gateway, seller_id: str, label: str, by: str) -> dict:
    _state(gw)
    if seller_id not in gw.sellers:
        raise not_found(f"판매자 {seller_id}를 찾을 수 없습니다.")
    key = "nod_sk_" + secrets.token_urlsafe(32)
    rec = {"key_id": new_id("key"), "seller_id": seller_id, "label": (label or "").strip()[:40] or "기본",
           "prefix": key[:12], "created_at": int(NOW()), "created_by": by}
    gw.seller_api_keys[_h(gw, "sk", key)] = rec
    return {"key": key, "api_key": _key_view(rec)}


def list_seller_keys(gw: Gateway, seller_id: str | None = None) -> list[dict]:
    _state(gw)
    return [_key_view(k) for k in sorted(gw.seller_api_keys.values(), key=lambda k: k["created_at"], reverse=True)
            if seller_id in (None, k["seller_id"])]


def revoke_seller_key(gw: Gateway, key_id: str, by: str) -> dict:
    _state(gw)
    for k in gw.seller_api_keys.values():
        if k["key_id"] == key_id:
            if not k.get("revoked_at"):
                k["revoked_at"], k["revoked_by"] = int(NOW()), by
            return _key_view(k)
    raise not_found(f"API 키 {key_id}를 찾을 수 없습니다.")


def seller_for(key: str | None, gw: Gateway | None = None) -> str | None:
    if not key:
        return None
    if gw is not None and key.startswith("nod_ss_"):  # 스스로 가입한 판매자의 로그인 세션 (seller_signup.py)
        from . import seller_signup
        return seller_signup.seller_for_session(gw, key)
    if gw is not None and key.startswith("nod_sk_"):
        _state(gw)
        k = gw.seller_api_keys.get(_h(gw, "sk", key))
        if not k or k.get("revoked_at"):
            return None
        k["last_used_at"] = int(NOW())
        return k["seller_id"]
    if production() and not seed.SELLER_KEYS_FROM_ENV:
        return None
    return seed.SELLER_KEYS.get(key)
