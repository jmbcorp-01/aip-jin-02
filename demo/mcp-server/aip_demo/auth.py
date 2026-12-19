"""사용자 로그인: 네이버·카카오·애플·구글 + 휴대폰 번호 확인 (한 번호에 한 계정).

흐름 (웹·앱 같음)
1) 앱이 `GET /auth/<제공자>/start?redirect=<앱 주소>`를 연다 → 제공자 로그인 화면으로 이동
2) 제공자가 `/auth/<제공자>/callback`으로 돌려보냄 → 서버가 code를 토큰으로 바꾸고 사용자 정보를 받음
3) 사용자를 찾거나 만들고, 1회용 로그인 코드를 붙여 앱 주소로 돌려보냄 (`?login_code=...`)
4) 앱이 `POST /auth/exchange {login_code}` → 세션 토큰. 이후 `/rpc`, `/upload`에 `Authorization: Bearer <토큰>`

휴대폰 번호
- 네이버·카카오는 제공자가 확인한 번호를 받는다(동의항목 필수).
- 애플·구글은 번호를 주지 않으므로 가입 후 문자 인증 한 번(`auth.phone.start` → `auth.phone.verify`).
- 같은 번호가 이미 다른 계정에 있으면: 제공자가 준 번호면 그 계정에 이 로그인 방법을 이어 붙이고,
  문자 인증이면 거절한다(그 계정의 로그인 방법으로 들어오라고 안내).
- 번호는 HMAC 값과 끝 4자리만 저장한다.

설정 (환경 변수, 값은 Secrets Manager noddot/alpha/app-tokens-login)
KAKAO_REST_KEY, KAKAO_CLIENT_SECRET, NAVER_CLIENT_ID, NAVER_CLIENT_SECRET, GOOGLE_CLIENT_ID, GOOGLE_CLIENT_SECRET,
APPLE_TEAM_ID, APPLE_KEY_ID, APPLE_SERVICES_ID, APPLE_PRIVATE_KEY, AIP_PUBLIC_API (예: https://api.noddot.app),
AIP_APP_ORIGINS (돌려보낼 수 있는 앱 주소, 쉼표 구분)
"""
from __future__ import annotations

import base64
import hashlib
import hmac
import json
import os
import re
import secrets
import time
import urllib.parse
import urllib.request
from dataclasses import dataclass
from datetime import timedelta
from typing import Callable

from . import i18n
from .gateway import Gateway, GatewayError, invalid, new_id

SESSION_DAYS = 30
LOGIN_CODE_SECONDS = 120
STATE_SECONDS = 600
OTP_SECONDS = 180
OTP_MAX_TRIES = 5
OTP_SENDS_PER_HOUR = 5

PROVIDERS = ("kakao", "naver", "google", "apple")
PROVIDER_NAMES = {"kakao": "카카오", "naver": "네이버", "google": "구글", "apple": "애플"}
NEEDS_SMS = {"google", "apple"}  # 휴대폰 번호를 주지 않는 제공자


# ---------------------------------------------------------------- HTTP (테스트에서 바꿔 끼운다)

def http_json(method: str, url: str, data: dict | None = None, headers: dict | None = None) -> dict:
    body = urllib.parse.urlencode(data).encode() if data is not None else None
    req = urllib.request.Request(url, data=body, method=method, headers={
        "accept": "application/json", **({"content-type": "application/x-www-form-urlencoded"} if body else {}),
        **(headers or {})})
    with urllib.request.urlopen(req, timeout=10) as r:  # noqa: S310 - 고정된 제공자 주소만 부른다
        return json.loads(r.read().decode())


HTTP: Callable[..., dict] = http_json


def _b64url(b: bytes) -> str:
    return base64.urlsafe_b64encode(b).rstrip(b"=").decode()


def _b64url_decode(s: str) -> bytes:
    return base64.urlsafe_b64decode(s + "=" * (-len(s) % 4))


def jwt_payload(token: str) -> dict:
    """토큰 엔드포인트에서 TLS로 직접 받은 id_token이라 서명 검사 없이 내용만 읽는다 (OIDC Core 3.1.3.7)."""
    return json.loads(_b64url_decode(token.split(".")[1]))


def normalize_phone(raw: str | None) -> str | None:
    """+82 10-1234-5678, 010-1234-5678, +821012345678 → 01012345678. 한국 휴대폰이 아니면 None."""
    if not raw:
        return None
    d = re.sub(r"\D", "", raw)
    if d.startswith("82"):
        d = "0" + d[2:]
    return d if re.fullmatch(r"01\d{8,9}", d) else None


# ---------------------------------------------------------------- 제공자

@dataclass
class Identity:
    provider: str
    subject: str
    name: str | None = None
    phone: str | None = None  # 제공자가 확인한 번호 (정규화)
    refresh_token: str | None = None  # 애플만: 탈퇴 때 토큰 회수(revoke)에 쓴다


def _env(k: str) -> str:
    return os.environ.get(k, "").strip()


def configured(provider: str) -> bool:
    need = {"kakao": ["KAKAO_REST_KEY"], "naver": ["NAVER_CLIENT_ID", "NAVER_CLIENT_SECRET"],
            "google": ["GOOGLE_CLIENT_ID", "GOOGLE_CLIENT_SECRET"],
            "apple": ["APPLE_TEAM_ID", "APPLE_KEY_ID", "APPLE_SERVICES_ID", "APPLE_PRIVATE_KEY"]}[provider]
    return all(_env(k) for k in need)


def callback_url(provider: str) -> str:
    return f"{_env('AIP_PUBLIC_API') or 'http://127.0.0.1:8080'}/auth/{provider}/callback"


def authorize_url(provider: str, state: str) -> str:
    cb = callback_url(provider)
    if provider == "kakao":
        return "https://kauth.kakao.com/oauth/authorize?" + urllib.parse.urlencode(
            {"client_id": _env("KAKAO_REST_KEY"), "redirect_uri": cb, "response_type": "code", "state": state})
    if provider == "naver":
        return "https://nid.naver.com/oauth2.0/authorize?" + urllib.parse.urlencode(
            {"client_id": _env("NAVER_CLIENT_ID"), "redirect_uri": cb, "response_type": "code", "state": state})
    if provider == "google":
        return "https://accounts.google.com/o/oauth2/v2/auth?" + urllib.parse.urlencode(
            {"client_id": _env("GOOGLE_CLIENT_ID"), "redirect_uri": cb, "response_type": "code",
             "scope": "openid profile", "state": state, "prompt": "select_account"})
    return "https://appleid.apple.com/auth/authorize?" + urllib.parse.urlencode(
        {"client_id": _env("APPLE_SERVICES_ID"), "redirect_uri": cb, "response_type": "code",
         "response_mode": "form_post", "scope": "name", "state": state})


def apple_client_secret(now: int | None = None) -> str:
    """애플 client_secret: 팀 키(.p8)로 서명한 ES256 JWT (최대 6개월, 여기선 10분)."""
    from cryptography.hazmat.primitives import hashes, serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    from cryptography.hazmat.primitives.asymmetric.utils import decode_dss_signature

    now = now or int(time.time())
    header = {"alg": "ES256", "kid": _env("APPLE_KEY_ID")}
    claims = {"iss": _env("APPLE_TEAM_ID"), "iat": now, "exp": now + 600, "aud": "https://appleid.apple.com",
              "sub": _env("APPLE_SERVICES_ID")}
    signing = f"{_b64url(json.dumps(header).encode())}.{_b64url(json.dumps(claims).encode())}"
    key = serialization.load_pem_private_key(apple_pem(_env("APPLE_PRIVATE_KEY")), password=None)
    r, s = decode_dss_signature(key.sign(signing.encode(), ec.ECDSA(hashes.SHA256())))
    return f"{signing}.{_b64url(r.to_bytes(32, 'big') + s.to_bytes(32, 'big'))}"


def apple_pem(raw: str) -> bytes:
    """.p8 내용을 어떤 모양으로 붙여 넣었든 PEM으로 되돌린다.

    콘솔 입력칸이 줄바꿈을 지우거나, \\n 으로 바뀌었거나, 가운데 본문만 넣은 경우 모두 받는다."""
    body = re.sub(r"-----(BEGIN|END) PRIVATE KEY-----", "", raw.replace("\\n", "\n"))
    body = re.sub(r"\s+", "", body)
    lines = "\n".join(body[i:i + 64] for i in range(0, len(body), 64))
    return f"-----BEGIN PRIVATE KEY-----\n{lines}\n-----END PRIVATE KEY-----\n".encode()


def fetch_identity(provider: str, code: str, state: str) -> Identity:
    cb = callback_url(provider)
    if provider == "kakao":
        tok = HTTP("POST", "https://kauth.kakao.com/oauth/token", {
            "grant_type": "authorization_code", "client_id": _env("KAKAO_REST_KEY"), "redirect_uri": cb, "code": code,
            **({"client_secret": _env("KAKAO_CLIENT_SECRET")} if _env("KAKAO_CLIENT_SECRET") else {})})
        me = HTTP("GET", "https://kapi.kakao.com/v2/user/me", headers={"authorization": f"Bearer {tok['access_token']}"})
        acct = me.get("kakao_account") or {}
        return Identity("kakao", str(me["id"]), acct.get("name") or (acct.get("profile") or {}).get("nickname"),
                        normalize_phone(acct.get("phone_number")))
    if provider == "naver":
        tok = HTTP("POST", "https://nid.naver.com/oauth2.0/token", {
            "grant_type": "authorization_code", "client_id": _env("NAVER_CLIENT_ID"),
            "client_secret": _env("NAVER_CLIENT_SECRET"), "code": code, "state": state})
        me = HTTP("GET", "https://openapi.naver.com/v1/nid/me", headers={"authorization": f"Bearer {tok['access_token']}"})
        r = me.get("response") or {}
        return Identity("naver", str(r["id"]), r.get("name") or r.get("nickname"),
                        normalize_phone(r.get("mobile_e164") or r.get("mobile")))
    if provider == "google":
        tok = HTTP("POST", "https://oauth2.googleapis.com/token", {
            "grant_type": "authorization_code", "client_id": _env("GOOGLE_CLIENT_ID"),
            "client_secret": _env("GOOGLE_CLIENT_SECRET"), "redirect_uri": cb, "code": code})
        p = jwt_payload(tok["id_token"])
        return Identity("google", str(p["sub"]), p.get("name"))
    tok = HTTP("POST", "https://appleid.apple.com/auth/token", {
        "grant_type": "authorization_code", "client_id": _env("APPLE_SERVICES_ID"),
        "client_secret": apple_client_secret(), "redirect_uri": cb, "code": code})
    p = jwt_payload(tok["id_token"])
    return Identity("apple", str(p["sub"]), refresh_token=tok.get("refresh_token"))


def apple_revoke(token: str) -> None:
    """애플 로그인 연결 회수. 앱스토어 심사 규정(5.1.1(v)): 계정 삭제 때 애플 토큰을 회수해야 한다."""
    HTTP("POST", "https://appleid.apple.com/auth/revoke", {
        "client_id": _env("APPLE_SERVICES_ID"), "client_secret": apple_client_secret(),
        "token": token, "token_type_hint": "refresh_token"})


# ---------------------------------------------------------------- 계정·세션 (게이트웨이 상태에 저장)

def _secret(gw: Gateway) -> bytes:
    if not getattr(gw, "auth_secret", None):
        gw.auth_secret = secrets.token_bytes(32)
    return gw.auth_secret


def _h(gw: Gateway, purpose: str, value: str) -> str:
    return hmac.new(_secret(gw), f"{purpose}:{value}".encode(), hashlib.sha256).hexdigest()


def _now(gw: Gateway) -> float:
    return gw.clock.now().timestamp()


def make_state(gw: Gateway, provider: str, redirect: str) -> str:
    body = _b64url(json.dumps({"p": provider, "r": redirect, "n": secrets.token_hex(8),
                               "e": int(_now(gw)) + STATE_SECONDS}).encode())
    return f"{body}.{_h(gw, 'state', body)[:32]}"


def read_state(gw: Gateway, provider: str, state: str) -> str:
    """state를 검사하고 돌아갈 앱 주소를 준다."""
    try:
        body, sig = state.split(".")
        ok = hmac.compare_digest(sig, _h(gw, "state", body)[:32])
        d = json.loads(_b64url_decode(body))
    except (ValueError, json.JSONDecodeError) as e:
        raise invalid("로그인 요청이 올바르지 않습니다.") from e
    if not ok or d.get("p") != provider or d.get("e", 0) < _now(gw):
        raise invalid("로그인 요청이 만료됐거나 올바르지 않습니다. 다시 시도하세요.")
    return d["r"]


APP_REDIRECT = "noddot://auth"


def allowed_redirect(url: str) -> bool:
    origins = [o.strip().rstrip("/") for o in _env("AIP_APP_ORIGINS").split(",") if o.strip()]
    p = urllib.parse.urlparse(url)
    origin = f"{p.scheme}://{p.netloc}"
    if url == APP_REDIRECT:
        return True  # 휴대폰 앱: 로그인 창이 이 주소로 돌아오면 앱이 받는다
    api = (os.environ.get("AIP_PUBLIC_API") or "").rstrip("/")
    if api and url.startswith(api + "/oauth/consent?"):
        return True  # AI 비서 연결 화면 (agent_oauth.py): 로그인한 뒤 같은 서버의 연결 화면으로 돌아온다
    if origins:
        return origin in origins
    return p.scheme in ("http", "https") and p.hostname in ("localhost", "127.0.0.1")


def _auth_state(gw: Gateway) -> None:
    for k in ("identities", "phone_index", "sessions", "login_codes", "otps", "provider_tokens"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


def sign_in(gw: Gateway, ident: Identity, device_id: str | None = None) -> str:
    """제공자 신원으로 사용자를 찾거나 만들고 user_id를 준다."""
    _auth_state(gw)
    key = f"{ident.provider}:{ident.subject}"
    uid = gw.identities.get(key)
    phone_key = _h(gw, "phone", ident.phone) if ident.phone else None
    if uid is None and phone_key and phone_key in gw.phone_index:
        uid = gw.phone_index[phone_key]  # 같은 사람이 다른 로그인 방법으로 옴 → 이어 붙임
    if uid is None:
        uid = new_id("usr")
        gw.users[uid] = {"user_id": uid, "status": "active", "display": ident.name or "사용자",
                         "device_id": device_id, "joined_at": gw.clock.now(), "providers": [],
                         "phone_hash": None, "phone_last4": None, "signup_consent_at": None}
    u = gw.users[uid]
    if u.get("status") == "suspended":
        raise GatewayError("ACCOUNT_SUSPENDED", "이용이 정지된 계정입니다. 고객센터에 문의하세요.")
    if u.get("status") == "withdrawn":
        # 탈퇴 후 같은 번호로 다시 가입: 휴대폰 해시로 이전 계정에 다시 붙인다 (리워드는 탈퇴 때 회수됨)
        u.update(status="active", display=ident.name or "사용자", withdrawn_at=None)
    gw.identities[key] = uid
    if ident.refresh_token:
        gw.provider_tokens[key] = ident.refresh_token
    if ident.provider not in u.setdefault("providers", []):
        u["providers"].append(ident.provider)
    if phone_key and not u.get("phone_hash"):
        u["phone_hash"], u["phone_last4"] = phone_key, ident.phone[-4:]
        gw.phone_index[phone_key] = uid
    if device_id:
        u["device_id"] = device_id
    return uid


def issue_login_code(gw: Gateway, uid: str) -> str:
    _auth_state(gw)
    code = secrets.token_urlsafe(24)
    gw.login_codes[_h(gw, "code", code)] = {"user_id": uid, "exp": _now(gw) + LOGIN_CODE_SECONDS}
    return code


def exchange(gw: Gateway, code: str, device_id: str | None = None) -> dict:
    _auth_state(gw)
    c = gw.login_codes.pop(_h(gw, "code", code or ""), None)
    if not c or c["exp"] < _now(gw):
        raise invalid("로그인 코드가 만료됐습니다. 다시 로그인하세요.")
    token = secrets.token_urlsafe(32)
    gw.sessions[_h(gw, "session", token)] = {"user_id": c["user_id"], "exp": _now(gw) + SESSION_DAYS * 86400,
                                             "device_id": device_id, "created_at": _now(gw)}
    if device_id:
        gw.users[c["user_id"]]["device_id"] = device_id
    return {"token": token, "expires_in": SESSION_DAYS * 86400, "user": me(gw, c["user_id"])}


def user_for_token(gw: Gateway, token: str | None) -> str | None:
    if not token:
        return None
    _auth_state(gw)
    s = gw.sessions.get(_h(gw, "session", token))
    if not s or s["exp"] < _now(gw):
        return None
    if gw.users.get(s["user_id"], {}).get("status") in ("suspended", "withdrawn"):
        return None
    # 쓰는 동안은 로그인이 풀리지 않게: 하루에 한 번 만료일을 다시 30일 뒤로 (30일 안 쓰면 그때 만료)
    fresh = _now(gw) + SESSION_DAYS * 86400
    if fresh - s["exp"] >= 86400:
        s["exp"] = fresh
    return s["user_id"]


def logout(gw: Gateway, token: str) -> dict:
    _auth_state(gw)
    gw.sessions.pop(_h(gw, "session", token), None)
    return {"ok": True}


def me(gw: Gateway, uid: str) -> dict:
    u = gw.users[uid]
    return {"user_id": uid, "display": u.get("display"), "providers": list(u.get("providers", [])),
            "phone_verified": bool(u.get("phone_hash")), "phone_last4": u.get("phone_last4"),
            # 가입 동의 전: 이 로그인으로 새로 만들어진 계정. 앱은 가입 동의 화면을 보여 주고 auth.consent를 부른다.
            # 키가 없는 옛 계정은 동의를 마친 것으로 본다.
            "consent_needed": "signup_consent_at" in u and u["signup_consent_at"] is None,
            # 고른 화면 언어 (없으면 휴대폰 언어를 따름). 알림·푸시도 이 언어로 (i18n.py)
            "lang": u.get("lang"),
            # 사는 나라 (가입 휴대폰 번호 나라). 통화는 이 나라를 따른다 (fx.py). 지금은 한국 번호만 받는다.
            "country": u.get("country", "KR")}


def language_set(gw: Gateway, uid: str, lang: str | None) -> dict:
    """화면 언어를 계정에 저장한다. None 이면 '휴대폰 언어 따르기'(서버 글은 한국어)."""
    if lang is not None and lang not in i18n.LANGS:
        raise invalid("지원하지 않는 언어예요.")
    u = gw.users.setdefault(uid, {"user_id": uid, "status": "active"})
    if lang is None:
        u.pop("lang", None)
    else:
        u["lang"] = lang
    return {"lang": u.get("lang")}


def consent(gw: Gateway, uid: str) -> dict:
    """가입 동의(만 14세 이상·이용약관·개인정보 수집·이용)를 받은 시각을 남긴다. 이미 있으면 그대로."""
    u = gw.users[uid]
    if not u.get("signup_consent_at"):
        u["signup_consent_at"] = gw.clock.now()
    return {"user": me(gw, uid)}


# ---------------------------------------------------------------- 문자 인증 (애플·구글 가입자)

def _review_code(phone: str) -> str | None:
    """앱 심사용 번호 (AIP_REVIEW_PHONE + AIP_REVIEW_CODE). 심사원은 한국 문자를 받을 수 없어서,
    이 번호는 문자를 보내지 않고 정해 둔 인증번호로 통과한다. 심사 끝나면 비밀에서 지운다."""
    num, code = normalize_phone(_env("AIP_REVIEW_PHONE")), _env("AIP_REVIEW_CODE")
    if num and phone == num and re.fullmatch(r"\d{6}", code):
        return code
    return None


def phone_start(gw: Gateway, uid: str, phone_raw: str, send: Callable[[str, str], None]) -> dict:
    _auth_state(gw)
    phone = normalize_phone(phone_raw)
    if not phone:
        raise invalid("휴대폰 번호 형식이 아니에요. 010으로 시작하는 번호를 넣어 주세요.")
    if gw.users[uid].get("phone_hash"):
        raise invalid("이미 휴대폰 확인을 마쳤습니다.")
    pk = _h(gw, "phone", phone)
    review = _review_code(phone)
    owner = gw.phone_index.get(pk)
    if not review and owner not in (None, uid) and gw.users.get(owner, {}).get("status") == "suspended":
        raise GatewayError("ACCOUNT_SUSPENDED", "이용이 정지된 계정의 번호예요. 고객센터에 문의하세요.")
    # 다른 계정이 쓰는 번호여도 문자를 보낸다: 인증되면 그 계정(같은 사람)으로 이어 붙인다 (phone_verify)
    now = _now(gw)
    recent = max(len([t for t in gw.otps.get(k, []) if t > now - 3600]) for k in (f"sent:{uid}", f"sent:{pk}"))
    if recent >= OTP_SENDS_PER_HOUR:  # 계정별·번호별 각각 시간당 한도
        raise GatewayError("RATE_LIMITED", "인증 문자를 너무 많이 보냈어요. 1시간 뒤 다시 해 주세요.", retryable=True,
                           next_actions=[{"type": "retry_after", "seconds": 3600}])
    code = review or f"{secrets.randbelow(1_000_000):06d}"
    gw.otps[uid] = {"phone_hash": pk, "last4": phone[-4:], "code_hash": _h(gw, "otp", code), "exp": now + OTP_SECONDS,
                    "tries": 0, "review": bool(review)}
    for k in (f"sent:{uid}", f"sent:{pk}"):
        gw.otps[k] = [t for t in gw.otps.get(k, []) if t > now - 3600] + [now]
    if not review:
        send(phone, f"[nod.] 인증번호 {code} (3분 안에 입력)")
    return {"sent": True, "expires_in": OTP_SECONDS}


def phone_verify(gw: Gateway, uid: str, code: str) -> dict:
    _auth_state(gw)
    o = gw.otps.get(uid)
    if not o or o["exp"] < _now(gw):
        raise invalid("인증번호가 만료됐어요. 다시 받아 주세요.")
    o["tries"] += 1
    if o["tries"] > OTP_MAX_TRIES:
        gw.otps.pop(uid, None)
        raise invalid("인증번호를 너무 많이 틀렸어요. 다시 받아 주세요.")
    if not hmac.compare_digest(o["code_hash"], _h(gw, "otp", str(code).strip())):
        raise invalid("인증번호가 맞지 않아요.")
    review = o.get("review")
    prev = gw.phone_index.get(o["phone_hash"])
    if not review and prev not in (None, uid):
        if gw.users.get(prev, {}).get("status") == "suspended":
            gw.otps.pop(uid, None)
            raise GatewayError("ACCOUNT_SUSPENDED", "이용이 정지된 계정의 번호예요. 고객센터에 문의하세요.")
        # 이 번호를 이미 확인한 계정이 있다 = 같은 사람. 방금 만든 빈 계정 대신 그 계정으로 들어가게 이어 붙인다.
        # - 탈퇴했던 사람이 다시 가입 (첫 10개 보너스 등을 두 번 받지 못하게)
        # - 웹에서 가입한 사람이 앱에서 다른 로그인 방법(또는 다른 카카오 계정)으로 들어옴
        # (네이버처럼 번호를 주는 제공자는 sign_in에서 같은 일을 한다)
        gw.otps.pop(uid, None)
        return {"user": me(gw, _rejoin(gw, uid, prev, o["last4"])), "merged": True}
    gw.otps.pop(uid, None)
    u = gw.users[uid]
    u["phone_hash"], u["phone_last4"] = o["phone_hash"], o["last4"]
    if review:
        u["review_account"] = True  # 심사용: 번호 하나로 여러 계정, 관제에서 걸러 볼 수 있게 표시
    else:
        gw.phone_index[o["phone_hash"]] = uid
    return {"user": me(gw, uid)}


def _withdrawn(gw: Gateway, uid: str) -> bool:
    return gw.users.get(uid, {}).get("status") == "withdrawn"


def _rejoin(gw: Gateway, new_uid: str, old_uid: str, last4: str) -> str:
    """방금 만든 빈 계정(new_uid, 휴대폰 확인 전이라 등록·리워드 없음)의 로그인 수단·세션을 같은 번호의 이전 계정으로 옮긴다."""
    new, old = gw.users[new_uid], gw.users[old_uid]
    for k, v in list(gw.identities.items()):
        if v == new_uid:
            gw.identities[k] = old_uid
    for s in gw.sessions.values():
        if s["user_id"] == new_uid:
            s["user_id"] = old_uid
    if _withdrawn(gw, old_uid):
        old.update(status="active", display=new.get("display") or "사용자", withdrawn_at=None, withdraw_reason=None,
                   providers=list(new.get("providers") or []), device_id=new.get("device_id"),
                   phone_last4=last4)
    else:  # 쓰고 있던 계정: 이름·기록은 그대로, 로그인 방법만 하나 더
        for p in new.get("providers") or []:
            if p not in old.setdefault("providers", []):
                old["providers"].append(p)
        if new.get("device_id"):
            old["device_id"] = new["device_id"]
    new.update(status="withdrawn", withdrawn_at=gw.clock.now(), withdraw_reason="merged_into:" + old_uid,
               display=None, providers=[], device_id=None)
    return old_uid


# ---------------------------------------------------------------- 문자 보내기

def _solapi_auth(api_key: str, api_secret: str) -> str:
    """솔라피 HMAC-SHA256 인증 머리글. 서명 = HMAC(시크릿, 날짜+salt) 16진수."""
    from datetime import datetime as _dt, timezone as _tz

    date = _dt.now(_tz.utc).isoformat()
    salt = secrets.token_hex(16)
    sig = hmac.new(api_secret.encode(), (date + salt).encode(), hashlib.sha256).hexdigest()
    return f"HMAC-SHA256 ApiKey={api_key}, Date={date}, salt={salt}, signature={sig}"


def sms_sender_from_env() -> Callable[[str, str], None]:
    """인증 문자 보내기. 솔라피(SOLAPI_API_KEY, SOLAPI_API_SECRET, SOLAPI_SEND_NO)를 먼저 쓰고,
    없으면 NHN Cloud(NHN_SMS_APP_KEY, NHN_SMS_SECRET_KEY, NHN_SMS_SEND_NO). 둘 다 없으면 서버 로그에만 남김(개발용)."""
    fail = GatewayError("INVALID_REQUEST", "인증 문자를 보내지 못했어요. 잠시 뒤 다시 해 주세요.", retryable=True)

    s_key, s_secret, s_from = _env("SOLAPI_API_KEY"), _env("SOLAPI_API_SECRET"), _env("SOLAPI_SEND_NO")
    if s_key and s_secret and s_from:
        s_from = re.sub(r"\D", "", s_from)

        def solapi_send(phone: str, text: str) -> None:
            body = json.dumps({"messages": [{"to": phone, "from": s_from, "text": text}]}).encode()
            req = urllib.request.Request(
                "https://api.solapi.com/messages/v4/send-many/detail", data=body, method="POST",
                headers={"content-type": "application/json", "Authorization": _solapi_auth(s_key, s_secret)})
            try:
                with urllib.request.urlopen(req, timeout=10) as r:  # noqa: S310
                    res = json.loads(r.read().decode())
            except Exception as e:  # 4xx·5xx·네트워크
                raise fail from e
            if res.get("failedMessageList"):
                raise fail
        return solapi_send

    app_key, secret_key, send_no = _env("NHN_SMS_APP_KEY"), _env("NHN_SMS_SECRET_KEY"), _env("NHN_SMS_SEND_NO")
    if not (app_key and secret_key and send_no):
        import logging

        log = logging.getLogger("aip.sms")

        def dev_send(phone: str, text: str) -> None:
            log.warning("문자 발송 설정 없음. %s****%s 에게 보낼 문자: %s", phone[:3], phone[-4:], text)
            DEV_OUTBOX.append((phone, text))
        return dev_send

    def nhn_send(phone: str, text: str) -> None:
        body = json.dumps({"body": text, "sendNo": send_no, "recipientList": [{"recipientNo": phone}]}).encode()
        req = urllib.request.Request(
            f"https://api-sms.cloud.toast.com/sms/v3.0/appKeys/{app_key}/sender/sms", data=body, method="POST",
            headers={"content-type": "application/json;charset=UTF-8", "X-Secret-Key": secret_key})
        with urllib.request.urlopen(req, timeout=10) as r:  # noqa: S310
            res = json.loads(r.read().decode())
        if not (res.get("header") or {}).get("isSuccessful"):
            raise fail
    return nhn_send


DEV_OUTBOX: list[tuple[str, str]] = []


def session_days() -> timedelta:
    return timedelta(days=SESSION_DAYS)


# ---------------------------------------------------------------- 탈퇴·연결 해제

KAKAO_ISSUER = "https://kauth.kakao.com"
KAKAO_JWKS = KAKAO_ISSUER + "/.well-known/jwks.json"
_jwks_client = None


def withdraw(gw: Gateway, uid: str, reason: str) -> list[tuple[str, str]]:
    """회원 탈퇴. 개인정보는 지우고, 방침대로 휴대폰 해시(부정 재가입 방지)만 남긴다.
    남은 리워드는 회수, 재구매 목록·위임은 정리, 세션은 모두 끊는다. 끊은 (제공자, 제공자 사용자 번호)를 돌려준다."""
    from . import seed
    _auth_state(gw)
    if uid == seed.USER_ID:
        raise invalid("데모 사용자는 탈퇴할 수 없습니다.")
    u = gw.users.get(uid)
    if not u or u.get("status") == "withdrawn":
        return []
    links = [tuple(k.split(":", 1)) for k, v in gw.identities.items() if v == uid]
    for provider, subject in links:
        gw.identities.pop(f"{provider}:{subject}", None)
    for k in [k for k, s in gw.sessions.items() if s["user_id"] == uid]:
        gw.sessions.pop(k)
    for e in gw.rewards:
        if e["user_id"] == uid and e["status"] in ("pending", "granted"):
            e["status"] = "revoked"
            e["revoked_reason"] = "withdrawn"
    for r in gw.registrations.values():  # 검수 대기 등은 닫는다: 관제 검수 목록에서 빠지고, 나중에 승인돼 리워드가 쌓이지 않게
        if r["user_id"] == uid and r["status"] in ("pending_review", "needs_photo", "processing"):
            r.update(status="rejected", rejection_reason="account_withdrawn", updated_at=gw.clock.now())
    gw.reorders.pop(uid, None)
    from . import space
    space.forget(gw, uid)  # 3D 공간 배치·옮긴 자리
    m = gw.mandates.get(uid)
    if m:
        m["status"] = "revoked"
    # 올린 사진 파일은 지운다(서버가 저장소에서 따로 지움). 같은 사진 반복 방지용 지문(phash)만 남긴다.
    trash = gw.__dict__.setdefault("photo_trash", [])
    for up in gw.uploads.values():
        if up["user_id"] == uid and up.get("key"):
            trash.append(up.pop("key"))
            up["deleted_at"] = gw.clock.now()
    u.update(status="withdrawn", withdrawn_at=gw.clock.now(), withdraw_reason=reason, display=None,
             providers=[], phone_last4=None, device_id=None)
    return links


PHONE_KEEP_DAYS = 183  # 개인정보처리방침: 부정 재가입 방지용 휴대폰 해시는 탈퇴 후 6개월 보관


def purge_withdrawn_phones(gw: Gateway, days: int = PHONE_KEEP_DAYS) -> int:
    """탈퇴 후 보관 기간이 지난 휴대폰 해시를 지운다 (서버의 보관 기간 정리가 한 시간마다 부름). 지운 수를 돌려준다."""
    _auth_state(gw)
    cut = gw.clock.now() - timedelta(days=days)
    n = 0
    for uid, u in gw.users.items():
        if u.get("status") == "withdrawn" and u.get("phone_hash") and u.get("withdrawn_at") and u["withdrawn_at"] < cut:
            if gw.phone_index.get(u["phone_hash"]) == uid:
                gw.phone_index.pop(u["phone_hash"], None)
            u["phone_hash"] = None
            n += 1
    return n


def take_token(gw: Gateway, provider: str, subject: str) -> str | None:
    """저장한 제공자 토큰을 꺼내고 지운다 (탈퇴 뒤 회수용)."""
    _auth_state(gw)
    return gw.provider_tokens.pop(f"{provider}:{subject}", None)


def unlink_provider(gw: Gateway, provider: str, subject: str) -> str | None:
    """제공자 쪽에서 연결을 끊었을 때. 다른 로그인 방법이 남아 있으면 이 방법만 떼고, 없으면 탈퇴 처리."""
    _auth_state(gw)
    uid = gw.identities.pop(f"{provider}:{subject}", None)
    gw.provider_tokens.pop(f"{provider}:{subject}", None)
    if uid is None or uid not in gw.users:
        return None
    u = gw.users[uid]
    if provider in u.get("providers", []):
        u["providers"].remove(provider)
    if not any(v == uid for v in gw.identities.values()):
        withdraw(gw, uid, f"{provider}_unlinked")
    return uid


def kakao_admin_ok(header: str | None) -> bool:
    """예전 방식 연결 끊기 알림: Authorization: KakaoAK <대표 어드민 키>."""
    key = _env("KAKAO_ADMIN_KEY")
    if not key or not header or not header.startswith("KakaoAK "):
        return False
    return hmac.compare_digest(header[len("KakaoAK "):].strip(), key)


def kakao_set_unlinked(token: str, jwk_client=None) -> list[str]:
    """웹훅(SET, RFC 8417) 검증: RS256 서명(카카오 JWKS), iss, aud(REST API 키), typ.
    user-unlinked 이벤트의 카카오 사용자 번호들. 검증 실패면 ValueError."""
    import jwt
    global _jwks_client
    if not _env("KAKAO_REST_KEY"):
        raise ValueError("KAKAO_REST_KEY 없음")
    try:
        header = jwt.get_unverified_header(token)
        if header.get("typ") != "secevent+jwt":
            raise ValueError("typ")
        client = jwk_client or _jwks_client or jwt.PyJWKClient(KAKAO_JWKS, cache_keys=True, lifespan=3600)
        if jwk_client is None:
            _jwks_client = client
        key = client.get_signing_key_from_jwt(token).key
        claims = jwt.decode(token, key, algorithms=["RS256"], audience=_env("KAKAO_REST_KEY"),
                            issuer=KAKAO_ISSUER, options={"require": ["iss", "aud", "events"], "verify_exp": False})
    except jwt.PyJWTError as e:
        raise ValueError(type(e).__name__) from e
    ids = []
    for kind, ev in (claims.get("events") or {}).items():
        if not kind.rstrip("/").endswith("user-unlinked"):
            continue  # 다른 이벤트는 받기만 한다
        ev = ev if isinstance(ev, dict) else {}
        subject = ev.get("subject") or claims.get("sub_id") or {}
        sid = (subject.get("sub") or subject.get("id") or subject.get("user_id")
               if isinstance(subject, dict) else None) or claims.get("sub")
        if sid:
            ids.append(str(sid))
    return ids


def kakao_unlink_remote(kakao_user_id: str) -> None:
    """우리 쪽 탈퇴 때 카카오 연결도 끊는다 (어드민 키가 있을 때만, 실패해도 탈퇴는 끝난 것)."""
    key = _env("KAKAO_ADMIN_KEY")
    if not key:
        return
    HTTP("POST", "https://kapi.kakao.com/v1/user/unlink",
         {"target_id_type": "user_id", "target_id": kakao_user_id},
         headers={"authorization": f"KakaoAK {key}"})
