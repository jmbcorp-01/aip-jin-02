"""입점 제안 보내기와 따라가기.

흐름: 관제에서 회사 확정 → 여기서 제안 메일을 자동으로 쓴다(가구 수·제품만, 개인 정보 없음) →
운영자가 받는 곳을 확인하고 "보내기"를 누른다 → 받는 쪽이 링크를 열었는지·가입했는지·판매를 켰는지 따라간다.

- 완전 자동으로 보내지 않는다. 운영자 클릭 한 번이 있어야 나간다.
- 메일이 없는 회사는 channel="manual": 링크·통화 안내문·문자 문구만 만들고, 운영자가 전화·업무폰 문자로 보낸 뒤 "보냄"으로 남긴다.
- 수신 거부한 주소·회사에는 다시 보낼 수 없다. 7일 동안 링크를 안 열면 한 번 더(최대 2번).
- 열람 추적 픽셀은 쓰지 않는다. "열림"은 제안 링크를 연 것만 센다.
- 제목의 (광고) 표시는 AIP_OFFER_AD_LABEL(기본 켜짐, "0"이면 끔). 정보통신망법 50조 해당 여부는 법률 검토 질문.
"""
from __future__ import annotations

import os
import re
import secrets
import time
from typing import Any

from . import accounts, mailer, maker, seller_signup
from .accounts import _h
from .gateway import Gateway, GatewayError, invalid, new_id, not_found

NOW = time.time
DAY = 86400
RESEND_AFTER_DAYS = 7
MAX_SENDS = 2  # 한 회사에 링크가 살아 있는 동안 보낼 수 있는 횟수(처음 + 다시 1번)
EMAIL = re.compile(r"[A-Za-z0-9._%+-]{1,64}@[A-Za-z0-9.-]{1,190}\.[A-Za-z]{2,}")
PHONE = re.compile(r"(?:0\d{1,2}|1\d{3})-?\d{3,4}-?\d{4}")
COMPANY = "주식회사 제이엠비코퍼레이션"
ADDRESS = "경기도 고양시 일산동구 중앙로1275번길 60-30, 401-104호"
BRN = "109-87-02378"


def _state(gw: Gateway) -> None:
    for k in ("maker_offers", "offer_optouts"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


def ad_label() -> bool:
    return os.environ.get("AIP_OFFER_AD_LABEL", "1").strip() != "0"


def public_api() -> str:
    return (os.environ.get("AIP_PUBLIC_API") or "http://127.0.0.1:8080").rstrip("/")


def deployed() -> bool:
    return accounts.production() or public_api().startswith("https://")


def contact_parts(contact: str | None) -> dict:
    """확정 때 적은 연락처 글에서 메일·전화를 뽑는다."""
    text = contact or ""
    return {"emails": list(dict.fromkeys(m.group(0).lower() for m in EMAIL.finditer(text))),
            "phones": list(dict.fromkeys(m.group(0) for m in PHONE.finditer(text)))}


def fee_rate_bps(gw: Gateway) -> int | None:
    """지금 정책의 기본 플랫폼 수수료(조건 없는 규칙). 없으면 None → 메일에 수수료 줄을 넣지 않는다."""
    try:
        rules = [r for r in gw.current_policy()["rules"]
                 if r["type"] == "platform_fee" and r.get("enabled") and not r.get("conditions")]
    except Exception:  # noqa: BLE001 - 정책 모양이 달라도 제안은 쓸 수 있어야 한다
        return None
    if not rules:
        return None
    return int(max(rules, key=lambda r: r.get("priority", 0)).get("rate_bps", 0))


def new_seller_free_days(gw: Gateway) -> int | None:
    """신규 판매자 수수료 면제 규칙(new_seller_days, 0%)이 있으면 그 일수."""
    try:
        rules = [r for r in gw.current_policy()["rules"]
                 if r["type"] == "platform_fee" and r.get("enabled") and "new_seller_days" in (r.get("conditions") or {})
                 and not r.get("rate_bps") and not (r.get("fixed") or {}).get("amount")]
    except Exception:  # noqa: BLE001
        return None
    return int(rules[0]["conditions"]["new_seller_days"]) if rules else None


def _pct(bps: int) -> str:
    v = bps / 100
    return f"{v:g}%"


def _company_key(name: str | None) -> str:
    return maker.normalize_company(name or "") or ""


# ---------------------------------------------------------------- 상태

def _invite_record(gw: Gateway, o: dict) -> dict | None:
    return gw.seller_invites.get(o["invite_hash"]) if hasattr(gw, "seller_invites") else None


def stage(gw: Gateway, o: dict) -> dict:
    """보낸 제안 하나가 어디까지 왔는지: sent → opened → joining → joined → selling (또는 opted_out·expired)."""
    inv = _invite_record(gw, o) or {}
    for k in ("opened_at", "joining_at", "seller_id"):  # 링크가 30일 지나 지워져도 기록은 제안에 남긴다
        if inv.get(k) and not o.get(k):
            o[k] = inv[k]
    out: dict[str, Any] = {"opened_at": o.get("opened_at"), "joining_at": o.get("joining_at"),
                           "seller_id": o.get("seller_id"), "selling": False}
    sid = inv.get("seller_id")
    s = gw.sellers.get(sid) if sid else None
    if s:
        out["seller_status"] = s.get("status")
        out["selling"] = s.get("status") == "active"
        out["offers"] = sum(1 for f in gw.offers.values() if f.seller_id == sid and f.status == "active")
    if o.get("opted_out_at"):
        st = "opted_out"
    elif out["selling"]:
        st = "selling"
    elif sid:
        st = "joined"
    elif o.get("joining_at"):
        st = "joining"
    elif o.get("opened_at"):
        st = "opened"
    elif o["expires_at"] < NOW():
        st = "expired"
    else:
        st = "sent"
    out["stage"] = st
    return out


def _view(gw: Gateway, o: dict) -> dict:
    v = {k: o.get(k) for k in ("offer_id", "group_key", "company", "channel", "to", "sent_at", "sent_by",
                               "expires_at", "attempt", "households", "repurchase_households", "subject")}
    v.update(stage(gw, o))
    v["days"] = int((NOW() - o["sent_at"]) // DAY)
    v["can_resend"] = can_send(gw, o["group_key"], o["company"], o.get("to"))[0]
    return v


def _offers_for(gw: Gateway, group_key: str, company: str | None) -> list[dict]:
    ck = _company_key(company)
    return sorted((o for o in gw.maker_offers.values()
                   if o["group_key"] == group_key or (ck and _company_key(o["company"]) == ck)),
                  key=lambda o: o["sent_at"])


def opted_out(gw: Gateway, company: str | None, to: str | None) -> bool:
    _state(gw)
    keys = {"company:" + _company_key(company)} if company else set()
    if to:
        keys.add("to:" + to.strip().lower())
    return any(k in gw.offer_optouts for k in keys)


def can_send(gw: Gateway, group_key: str, company: str | None, to: str | None) -> tuple[bool, str | None]:
    """보낼 수 있는지와, 못 보내면 그 까닭."""
    _state(gw)
    if opted_out(gw, company, to):
        return False, "수신 거부한 회사·주소입니다. 다시 보낼 수 없습니다."
    live = [o for o in _offers_for(gw, group_key, company) if o["expires_at"] > NOW()]
    if not live:
        return True, None
    last = live[-1]
    st = stage(gw, last)["stage"]
    if st != "sent":
        return False, "이미 링크를 열었습니다. 가입을 기다리세요(링크가 30일 지나면 새로 보낼 수 있음)."
    if len(live) >= MAX_SENDS:
        return False, f"이 링크로 이미 {MAX_SENDS}번 보냈습니다. 30일이 지나면 새로 보낼 수 있습니다."
    if NOW() - last["sent_at"] < RESEND_AFTER_DAYS * DAY:
        left = RESEND_AFTER_DAYS - int((NOW() - last["sent_at"]) // DAY)
        return False, f"보낸 지 {RESEND_AFTER_DAYS}일이 지나야 다시 보낼 수 있습니다({left}일 남음)."
    return True, None


# ---------------------------------------------------------------- 제안 글

def compose(gw: Gateway, group: dict, invite_url: str, optout_url: str | None) -> dict:
    """그룹(maker_admin._maker_groups 한 줄)으로 제목·본문을 만든다. 숫자는 지금 값."""
    company = group["company"]
    h, again = group["households"], group["repurchase_households"]
    top = group["products"][:3]
    rest = group["products"][3:]
    subject = f"[nod.] {company} 제품을 다시 사려는 {again}가구가 기다리고 있습니다" if again else \
        f"[nod.] {company} 제품을 쓰는 {h}가구가 nod.에 있습니다"
    if ad_label():
        subject = "(광고) " + subject
    lines = [f"{company} 입점 담당자님께,", "",
             "nod.는 가정에서 쓰는 제품을 사진으로 등록해 두면 AI 비서가 떨어질 때 다시 사 주는 서비스입니다. "
             f"지금 nod. 사용자 {h}가구가 {company} 제품을 집에 두고 있고, 그중 {again}가구는 \"다시 살 것\"으로 표시했습니다.", ""]
    for p in top:
        lines.append(f"- {p.get('title') or p['gtin']}: {p['households']}가구")
    if rest:
        lines.append(f"- 그 외 {len(rest)}개: {sum(p['households'] for p in rest)}가구")
    lines.append("")
    fee = fee_rate_bps(gw)
    lines.append("중간 유통 없이 이 가구들에 바로 파실 수 있습니다. 가입은 메일 확인과 사업자번호 확인으로 끝나고, "
                 "가입하면 위 제품이 자동으로 연결됩니다."
                 + (f" 수수료는 판매 금액의 {_pct(fee)}이며 가입비·월 이용료는 없습니다." if fee is not None else "")
                 + (f" 가입 후 {free}일 동안은 수수료도 없습니다." if (free := new_seller_free_days(gw)) else ""))
    lines += ["", f"제안 내용 보고 가입하기 (30일 동안 유효): {invite_url}", "",
              "개인 정보는 담지 않았습니다(가구 수만).",
              f"보낸 곳: {COMPANY} · {ADDRESS} · 사업자 {BRN}"]
    if optout_url:
        lines.append(f"더 받지 않으려면 수신 거부: {optout_url} (같은 회사에는 다시 보내지 않습니다)")
    body = "\n".join(lines)
    call = (f"안녕하세요, nod. 입점팀입니다. nod. 사용자 {h}가구가 {company} 제품을 등록했고 {again}가구가 다시 사려고 합니다. "
            "중간 유통 없이 바로 판매하실 수 있도록 제안 링크를 문자로 보내 드려도 될까요?")
    sms = f"[nod.] {company} 입점 제안: 등록 {h}가구·다시 살 {again}가구. 내용 보기 {invite_url}"
    return {"subject": subject, "body": body, "call_script": call, "sms": sms}


def preview(gw: Gateway, group: dict) -> dict:
    """보내기 전 화면: 링크 자리는 예시로 채운다(보낼 때 새로 만든다)."""
    _state(gw)
    parts = contact_parts(group.get("contact"))
    ok, why = can_send(gw, group["group_key"], group["company"], parts["emails"][0] if parts["emails"] else None)
    c = compose(gw, group, f"{seller_signup.seller_origin()}/?invite=…", f"{public_api()}/offer/optout?t=…")
    history = [_view(gw, o) for o in _offers_for(gw, group["group_key"], group["company"])]
    return {"group_key": group["group_key"], "company": group["company"], **parts, **c,
            "can_send": ok, "blocked_reason": why, "mail_ready": mailer.configured() or not deployed(),
            "ad_label": ad_label(), "history": history}


def send(gw: Gateway, group: dict, channel: str, to: str | None, by: str) -> dict:
    """제안 보내기. channel=email이면 SES로, manual이면 링크·안내문만 만들어 "보냄"으로 남긴다."""
    _state(gw)
    if channel not in ("email", "manual"):
        raise invalid("channel은 email 또는 manual입니다.")
    if group.get("status") != "confirmed":
        raise invalid("확정한 회사에만 제안을 보낼 수 있습니다.")
    to = (to or "").strip().lower() or None
    if channel == "email":
        if not to or not EMAIL.fullmatch(to):
            raise invalid("받는 메일 주소를 확인해 주세요.")
        if deployed() and not mailer.configured():
            raise GatewayError("MAIL_NOT_CONFIGURED", "메일 발송이 아직 준비되지 않았습니다.")
    elif to and not (EMAIL.fullmatch(to) or PHONE.fullmatch(to)):
        raise invalid("연락한 곳은 메일 주소나 전화번호로 적어 주세요.")
    ok, why = can_send(gw, group["group_key"], group["company"], to)
    if not ok:
        raise GatewayError("CONFLICT", why or "보낼 수 없습니다.")
    inv = seller_signup.create_invite(gw, group, by=by)
    token = inv["invite_url"].rsplit("invite=", 1)[-1]
    optout = "nod_oo_" + secrets.token_urlsafe(18)
    optout_url = f"{public_api()}/offer/optout?t={optout}"
    c = compose(gw, group, inv["invite_url"], optout_url)
    live = [o for o in _offers_for(gw, group["group_key"], group["company"]) if o["expires_at"] > NOW()]
    oid = new_id("ofr")
    o = {"offer_id": oid, "group_key": group["group_key"], "company": group["company"], "channel": channel,
         "to": to, "sent_at": NOW(), "sent_by": by, "expires_at": inv["expires_at"],
         "invite_hash": _h(gw, "inv", token), "optout_hash": _h(gw, "oo", optout), "attempt": len(live) + 1,
         "households": group["households"], "repurchase_households": group["repurchase_households"],
         "subject": c["subject"]}
    if channel == "email":
        try:
            mailer.send(to, c["subject"], c["body"])
        except Exception as e:  # noqa: BLE001 - SES 오류는 그대로 알려 주고 기록은 남기지 않는다
            gw.seller_invites.pop(o["invite_hash"], None)
            raise GatewayError("MAIL_FAILED", f"메일을 보내지 못했습니다: {type(e).__name__}") from e
    gw.maker_offers[oid] = o
    out = {"offer": _view(gw, o)}
    if channel == "manual":
        out.update(invite_url=inv["invite_url"], call_script=c["call_script"], sms=c["sms"])
    return out


def list_offers(gw: Gateway, stage_filter: str | None = None) -> dict:
    _state(gw)
    items = [_view(gw, o) for o in sorted(gw.maker_offers.values(), key=lambda o: -o["sent_at"])]
    month = time.strftime("%Y-%m", time.localtime(NOW()))
    this_month = [i for i in items if time.strftime("%Y-%m", time.localtime(i["sent_at"])) == month]
    counts = {"sent": len(this_month),
              "opened": sum(1 for i in this_month if i["opened_at"]),
              "joined": sum(1 for i in this_month if i["seller_id"]),
              "selling": sum(1 for i in this_month if i["selling"])}
    if stage_filter:
        items = [i for i in items if i["stage"] == stage_filter]
    return {"items": items, "this_month": counts}


# ---------------------------------------------------------------- 받는 쪽 기록

def optout_find(gw: Gateway, token: str) -> dict | None:
    _state(gw)
    h = _h(gw, "oo", str(token or ""))
    return next((o for o in gw.maker_offers.values() if o.get("optout_hash") == h), None)


def optout(gw: Gateway, token: str) -> dict:
    """수신 거부: 그 회사와 그 주소 모두 막는다. 이미 연 제안 링크도 닫는다."""
    o = optout_find(gw, token)
    if o is None:
        raise not_found("수신 거부 링크가 맞지 않습니다.")
    now = int(NOW())
    gw.offer_optouts["company:" + _company_key(o["company"])] = now
    if o.get("to"):
        gw.offer_optouts["to:" + o["to"]] = now
    for x in gw.maker_offers.values():
        if _company_key(x["company"]) == _company_key(o["company"]):
            x.setdefault("opted_out_at", now)
            gw.seller_invites.pop(x["invite_hash"], None)
    return {"company": o["company"], "opted_out": True}
