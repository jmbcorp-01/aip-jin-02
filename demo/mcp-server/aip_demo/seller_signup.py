"""판매자 스스로 가입·로그인 (spec/v0.2/seller.md "가입과 로그인").

비밀번호는 없다. 메일 링크(30분, 한 번) → 인증 앱 6자리(TOTP)로 들어온다.

가입: start(메일, 제안 링크) → 메일 링크 → verify → business(사업자 정보, 국세청 상태) → otp(인증 앱 연결)
      → 판매자 계정 생성, 상태 pending_review. 관제가 확인(admin.seller.approve)해야 판매 조건이 손님에게 보인다.
로그인: start(메일) → 메일 링크 → verify → otp(6자리 또는 복구 코드) → 세션 토큰(nod_ss_, 12시간)

입점 제안 링크(admin.maker.invite)로 들어오면 그 회사 묶음의 바코드가 가입 후 자동으로 연결된다.
메일 주소가 이미 있는지 없는지는 start의 응답으로 알 수 없게 한다(항상 같은 답).
"""
from __future__ import annotations

import base64
import os
import re
import secrets
import time
import urllib.parse
from typing import Any, Callable

from . import accounts
from .accounts import _h
from .gateway import Gateway, GatewayError, invalid, new_id, not_found

NOW = time.time
LINK_SECONDS = 30 * 60
TICKET_SECONDS = 30 * 60
INVITE_SECONDS = 30 * 24 * 3600
SESSION_SECONDS = accounts.SESSION_SECONDS
LOCK_AFTER, LOCK_WINDOW = accounts.LOCK_AFTER, accounts.LOCK_WINDOW
ISSUER = "nod. 판매자"
EMAIL = re.compile(r"^[^@\s]{1,64}@[A-Za-z0-9.-]{1,190}\.[A-Za-z]{2,}$")
NEW_SELLER_TRUST = {"orders_counted": 0}  # 비율은 주문이 쌓인 뒤에


def _state(gw: Gateway) -> None:
    accounts._state(gw)
    for k in ("seller_invites", "seller_links", "seller_tickets", "seller_accounts", "seller_sessions",
              "seller_failures"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


def seller_origin() -> str:
    return os.environ.get("AIP_SELLER_ORIGIN", "").rstrip("/") or "http://127.0.0.1:8090"


def _email(v: Any) -> str:
    e = str(v or "").strip().lower()
    if not EMAIL.match(e):
        raise invalid("메일 주소를 확인해 주세요.")
    return e


def brn_ok(brn: str) -> bool:
    """사업자등록번호 10자리 검증 숫자."""
    if not re.fullmatch(r"\d{10}", brn):
        return False
    d = [int(c) for c in brn]
    w = [1, 3, 7, 1, 3, 7, 1, 3, 5]
    s = sum(a * b for a, b in zip(d[:9], w)) + (d[8] * 5) // 10
    return (10 - s % 10) % 10 == d[9]


def _sweep(gw: Gateway) -> None:
    now = NOW()
    for store in (gw.seller_links, gw.seller_tickets, gw.seller_sessions, gw.seller_invites):
        for k in [k for k, v in store.items() if v["exp"] < now]:
            del store[k]


# ---------------------------------------------------------------- 입점 제안 링크

def create_invite(gw: Gateway, group: dict, by: str) -> dict:
    """확정한 회사 묶음의 제안 링크. 원문 토큰은 이때 한 번만 보인다."""
    _state(gw)
    token = "nod_inv_" + secrets.token_urlsafe(24)
    exp = NOW() + INVITE_SECONDS
    gw.seller_invites[_h(gw, "inv", token)] = {
        "group_key": group["group_key"], "company": group["company"], "by": by, "exp": exp,
        "gtins": [p["gtin"] for p in group["products"] if p["gtin"]],
        # 바코드 없는 제품(사진만으로 등록)은 상품 ID로 담는다
        "product_ids": [p["product_id"] for p in group["products"] if not p["gtin"] and p.get("product_id")]}
    return {"invite_url": f"{seller_origin()}/?invite={token}", "expires_at": int(exp)}


def _invite(gw: Gateway, token: str | None) -> dict | None:
    if not token:
        return None
    inv = gw.seller_invites.get(_h(gw, "inv", str(token)))
    if not inv or inv["exp"] < NOW():
        return None
    return inv


def invite_summary(gw: Gateway, token: str) -> dict:
    """제안 링크를 연 판매자에게 보여 줄 것: 회사명, 제품별 등록 가구·다시 살 가구. 개인 정보는 없다."""
    _state(gw)
    inv = _invite(gw, token)
    if inv is None:
        raise not_found("제안 링크가 없거나 기간이 지났습니다. nod. 운영팀에 새 링크를 요청해 주세요.")
    inv.setdefault("opened_at", int(NOW()))  # 보낸 제안 따라가기: 링크를 연 것만 센다(메일 열람 픽셀 없음)
    from .maker_admin import registration_gtin  # 순환 import 피하기
    want = set(inv["gtins"]) | {f"pid:{p}" for p in inv.get("product_ids") or []}
    homes: dict[str, set] = {g: set() for g in want}
    again: dict[str, set] = {g: set() for g in want}
    titles: dict[str, str | None] = {}
    for r in gw.registrations.values():
        if r.get("status") not in ("approved", "pending_review", "processing", "needs_photo"):
            continue
        g = registration_gtin(gw, r) or (f"pid:{r['product_id']}" if r.get("product_id") else None)
        if g not in want:
            continue
        homes[g].add(r["user_id"])
        if r.get("repurchase_intent") is True:
            again[g].add(r["user_id"])
        if not titles.get(g):
            p = gw.products.get(r.get("product_id") or "")
            titles[g] = (p or {}).get("title")
    products = sorted(({"gtin": "" if g.startswith("pid:") else g, "title": titles.get(g),
                        "households": len(homes[g]), "repurchase_households": len(again[g]),
                        **({"product_id": g[4:]} if g.startswith("pid:") else {})} for g in want),
                      key=lambda p: (-p["households"], p["gtin"], p.get("product_id", "")))
    all_homes = set().union(*homes.values()) if homes else set()
    return {"company": inv["company"], "households": len(all_homes), "products": products,
            "expires_at": int(inv["exp"])}


# ---------------------------------------------------------------- 메일 링크

def start(gw: Gateway, email: str, invite: str | None, send: Callable[[str, str, str], None]) -> dict:
    """메일 링크 보내기. 가입이든 로그인이든 같은 답을 돌려준다."""
    _state(gw)
    _sweep(gw)
    e = _email(email)
    if invite and _invite(gw, invite) is None:
        raise not_found("제안 링크가 없거나 기간이 지났습니다.")
    recent = [v for v in gw.seller_links.values() if v["email"] == e and v["exp"] > NOW() + LINK_SECONDS - 60]
    if recent:
        raise GatewayError("RATE_LIMITED", "방금 보낸 링크가 있습니다. 1분 뒤에 다시 시도해 주세요.", retryable=True)
    token = "nod_ml_" + secrets.token_urlsafe(24)
    gw.seller_links[_h(gw, "ml", token)] = {"email": e, "invite": invite or None, "exp": NOW() + LINK_SECONDS}
    if invite:
        inv = _invite(gw, invite)
        inv.setdefault("joining_at", int(NOW()))
        inv.setdefault("opened_at", int(NOW()))
    url = f"{seller_origin()}/?mail={token}"
    existing = e in gw.seller_accounts
    subject = "nod. 판매자 로그인 링크" if existing else "nod. 판매자 가입 링크"
    body = (f"아래 링크를 30분 안에 눌러 주세요. 한 번만 쓸 수 있습니다.\n\n{url}\n\n"
            "요청하지 않았다면 이 메일은 무시해도 됩니다.\n\n주식회사 제이엠비코퍼레이션 · nod.")
    send(e, subject, body)
    return {"sent": True, "expires_in": LINK_SECONDS}


def verify(gw: Gateway, mail_token: str) -> dict:
    """메일 링크를 눌렀을 때. 있는 계정이면 인증 앱 코드 단계, 없으면 사업자 정보 단계."""
    _state(gw)
    _sweep(gw)
    link = gw.seller_links.pop(_h(gw, "ml", str(mail_token or "")), None)
    if not link:
        raise GatewayError("PERMISSION_DENIED", "링크가 없거나 이미 썼거나 30분이 지났습니다. 메일을 다시 받아 주세요.")
    e = link["email"]
    ticket = "nod_tk_" + secrets.token_urlsafe(24)
    acct = gw.seller_accounts.get(e)
    stage = "otp" if acct else "business"
    gw.seller_tickets[_h(gw, "tk", ticket)] = {"email": e, "invite": link["invite"], "stage": stage,
                                               "exp": NOW() + TICKET_SECONDS}
    out: dict[str, Any] = {"stage": stage, "ticket": ticket, "email": e}
    if stage == "business" and link["invite"] and _invite(gw, link["invite"]):
        out["invite"] = invite_summary(gw, link["invite"])
    return out


def _ticket(gw: Gateway, ticket: str, stage: str) -> dict:
    t = gw.seller_tickets.get(_h(gw, "tk", str(ticket or "")))
    if not t or t["exp"] < NOW() or t["stage"] != stage:
        raise GatewayError("PERMISSION_DENIED", "가입 시간이 지났습니다. 메일 링크를 다시 받아 주세요.")
    return t


def business(gw: Gateway, ticket: str, info: dict, nts: dict | None) -> dict:
    """사업자 정보 저장 + 인증 앱 비밀값 발급. nts: 국세청 상태 조회 결과(키가 없으면 None → 운영자가 확인)."""
    _state(gw)
    t = _ticket(gw, ticket, "business")
    brn = re.sub(r"\D", "", str(info.get("brn", "")))
    if not brn_ok(brn):
        raise invalid("사업자등록번호 10자리를 확인해 주세요.")
    name = str(info.get("company", "")).strip()
    ceo = str(info.get("ceo", "")).strip()
    phone = re.sub(r"[^\d-]", "", str(info.get("cs_phone", "")))
    if not name or len(name) > 100 or not ceo or len(ceo) > 50:
        raise invalid("상호와 대표자를 사업자등록증과 같게 적어 주세요.")
    if len(re.sub(r"\D", "", phone)) < 8:
        raise invalid("고객 문의 전화번호를 적어 주세요.")
    if info.get("agree_terms") is not True or info.get("agree_privacy") is not True:
        raise invalid("필수 약관에 동의해 주세요.")
    if nts and nts.get("b_stt_cd") in ("02", "03"):
        raise GatewayError("INVALID_REQUEST", f"국세청 조회 결과 {nts.get('b_stt') or '휴업·폐업'} 상태라 가입할 수 없습니다.")
    if nts is not None and not nts.get("b_stt_cd"):
        raise invalid("국세청에 등록되지 않은 사업자등록번호입니다.")
    if any(a.get("brn") == brn for a in gw.seller_accounts.values()):
        raise GatewayError("CONFLICT", "이미 가입한 사업자입니다. 가입한 메일로 로그인하거나 운영팀에 문의해 주세요.")
    secret = base64.b32encode(secrets.token_bytes(20)).decode().rstrip("=")
    t.update(stage="otp_setup", totp_secret=secret, exp=NOW() + TICKET_SECONDS, business={
        "brn": brn, "company": name, "ceo": ceo, "cs_phone": phone,
        "mail_order_no": str(info.get("mail_order_no") or "").strip()[:40] or None,
        "nts": ({"status": nts.get("b_stt"), "code": nts.get("b_stt_cd"), "tax_type": nts.get("tax_type"),
                 "checked_at": int(NOW())} if nts else None)})
    return {"ticket": ticket, "totp_secret": secret,
            "otpauth_uri": otpauth_uri(t["email"], secret),
            "nts": t["business"]["nts"]}


def otpauth_uri(email: str, secret_b32: str) -> str:
    label = urllib.parse.quote(f"{ISSUER}:{email}")
    return f"otpauth://totp/{label}?" + urllib.parse.urlencode(
        {"secret": secret_b32, "issuer": ISSUER, "algorithm": "SHA1", "digits": 6, "period": 30})


def _session(gw: Gateway, seller_id: str) -> dict:
    token = "nod_ss_" + secrets.token_urlsafe(32)
    gw.seller_sessions[_h(gw, "ss", token)] = {"seller_id": seller_id, "exp": NOW() + SESSION_SECONDS}
    s = gw.sellers[seller_id]
    return {"token": token, "expires_in": SESSION_SECONDS,
            "seller": {"seller_id": seller_id, "name": s["name"], "status": s.get("status", "active")}}


def _fail(gw: Gateway, email: str) -> None:
    gw.seller_failures.setdefault(email, []).append(NOW())


def otp(gw: Gateway, ticket: str, code: str) -> dict:
    """가입 마무리(인증 앱 연결 확인) 또는 로그인(6자리·복구 코드)."""
    _state(gw)
    t = gw.seller_tickets.get(_h(gw, "tk", str(ticket or "")))
    if not t or t["exp"] < NOW() or t["stage"] not in ("otp_setup", "otp"):
        raise GatewayError("PERMISSION_DENIED", "시간이 지났습니다. 메일 링크를 다시 받아 주세요.")
    e = t["email"]
    fails = [x for x in gw.seller_failures.get(e, []) if x > NOW() - LOCK_WINDOW]
    gw.seller_failures[e] = fails
    if len(fails) >= LOCK_AFTER:
        raise GatewayError("RATE_LIMITED", "여러 번 틀려서 15분 동안 잠겼습니다.", retryable=True)
    raw = str(code or "").strip().lower()
    digits = "".join(ch for ch in raw if ch.isdigit())

    if t["stage"] == "otp_setup":
        step = accounts._match_step(t["totp_secret"], digits) if len(digits) == 6 else None
        if step is None:
            _fail(gw, e)
            raise GatewayError("PERMISSION_DENIED", "코드가 맞지 않습니다. 인증 앱의 지금 숫자를 넣어 주세요.")
        b = t["business"]
        sid = new_id("slr")
        inv = _invite(gw, t.get("invite"))
        gw.sellers[sid] = {"name": b["company"], "status": "pending_review", "joined_at": gw.clock.now(),
                           "joined_days_ago": 0, "trust": dict(NEW_SELLER_TRUST), "email": e, "business": b,
                           "invited_gtins": list(inv["gtins"]) if inv else [],
                           "invited_product_ids": list(inv.get("product_ids") or []) if inv else [],
                           "invite_company": inv["company"] if inv else None}
        if inv is not None:
            inv["seller_id"] = sid
        codes = [f"{secrets.token_hex(2)}-{secrets.token_hex(2)}" for _ in range(8)]
        gw.seller_accounts[e] = {"seller_id": sid, "email": e, "brn": b["brn"], "totp_secret": t["totp_secret"],
                                 "last_step": step, "recovery": [_h(gw, "rc", c) for c in codes],
                                 "created_at": int(NOW())}
        gw.seller_tickets.pop(_h(gw, "tk", ticket), None)
        gw.seller_failures.pop(e, None)
        return {**_session(gw, sid), "recovery_codes": codes}

    acct = gw.seller_accounts.get(e)
    if not acct or gw.sellers.get(acct["seller_id"], {}).get("status") == "closed":
        _fail(gw, e)
        raise GatewayError("PERMISSION_DENIED", "코드가 맞지 않습니다.")
    step = accounts._match_step(acct["totp_secret"], digits) if len(digits) == 6 and "-" not in raw else None
    if step is not None and step > (acct.get("last_step") or 0):
        acct["last_step"] = step
    elif re.fullmatch(r"[0-9a-f]{4}-[0-9a-f]{4}", raw) and _h(gw, "rc", raw) in acct["recovery"]:
        acct["recovery"].remove(_h(gw, "rc", raw))  # 복구 코드는 한 번씩
    else:
        _fail(gw, e)
        raise GatewayError("PERMISSION_DENIED", "코드가 맞지 않습니다.")
    gw.seller_tickets.pop(_h(gw, "tk", ticket), None)
    gw.seller_failures.pop(e, None)
    out = _session(gw, acct["seller_id"])
    out["recovery_left"] = len(acct["recovery"])
    return out


def logout(gw: Gateway, token: str | None) -> dict:
    _state(gw)
    gw.seller_sessions.pop(_h(gw, "ss", token or ""), None)
    return {"ok": True}


def seller_for_session(gw: Gateway, token: str) -> str | None:
    _state(gw)
    s = gw.seller_sessions.get(_h(gw, "ss", token))
    if not s or s["exp"] < NOW():
        return None
    if gw.sellers.get(s["seller_id"], {}).get("status") == "closed":
        return None
    return s["seller_id"]
