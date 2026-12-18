"""승인 축하: 관제에서 등록이 승인되면, 사용자가 앱을 켜거나 푸시를 눌러 들어올 때 콕이 전체 화면으로 축하한다.

시안: "nod. 디자인 시안 (최종 모음)" 캔버스의 "승인 축하 콕 (시안 12/18)" 페이지.

- 기준은 "마지막으로 축하를 본 뒤 새로 승인된 것". 본 시각을 서버에 적어 다른 폰에서도 다시 안 뜬다.
- 여러 개는 한 화면에 묶는다(kind=many). 처음 등록 보너스(기준 개수는 관제 설정)나 레벨업이 끼면 kind=big.
- 금액은 그 사이 쌓인 리워드(대기 포함) 합계. 금액·기준 개수는 모두 관제 설정값(정책 operational.reward)을 따른다.
- 전체 화면은 하루 daily_full번(한국 시각 기준). 넘으면 full=false → 앱은 작은 토스트로. 큰 순간(big)은 늘 전체 화면.
- 반려된 등록은 넣지 않는다(알림함의 "다시 찍기"로).
- 관제 설정 celebrate.enabled로 끄면 아무것도 보내지 않는다.
"""
from __future__ import annotations

from datetime import datetime, timedelta

from . import missions
from .gateway import KST, Gateway, money, ts

DEFAULT = {"enabled": True, "daily_full": 1}
# 이 기능을 처음 켰을 때(본 기록이 없는 사람) 얼마나 거슬러 올라가 보여 줄지
FIRST_LOOKBACK = timedelta(days=3)
# 승인과 함께 쌓이는 리워드 종류 (판매 나눔·사용기 리워드는 이 축하에 넣지 않는다)
KINDS = ("first_registration", "extra_registration", "starter_bonus", "referral_bonus")
MAX_ITEMS = 20


def _state(gw: Gateway) -> None:
    if not hasattr(gw, "celebrate_seen"):
        gw.celebrate_seen = {}  # user_id -> {"at": datetime, "level": int, "full_day": "YYYY-MM-DD", "full_count": int}


def cfg(gw: Gateway) -> dict:
    r = gw.reward_policy()
    return {**DEFAULT, **{k: v for k, v in (r.get("celebrate") or {}).items() if k in DEFAULT}}


def _approved_at(r: dict) -> datetime:
    return r.get("approved_at") or r["updated_at"]


def _level(gw: Gateway, uid: str) -> int:
    s = missions.state(gw, uid)
    return int(s.get("level") or 0) if s.get("enabled") else 0


def pending(gw: Gateway, uid: str) -> dict:
    """아직 축하를 안 본 승인 묶음. show=false면 띄울 것이 없다."""
    _state(gw)
    c = cfg(gw)
    if not c["enabled"]:
        return {"enabled": False, "show": False}
    now = gw.clock.now()
    seen = gw.celebrate_seen.get(uid) or {}
    since = seen.get("at") or (now - FIRST_LOOKBACK)
    regs = sorted((r for r in gw.registrations.values()
                   if r["user_id"] == uid and r.get("source") != "seller" and r["status"] == "approved"
                   and _approved_at(r) > since),
                  key=_approved_at)
    entries = [e for e in gw.rewards if e["user_id"] == uid and e["type"] in KINDS
               and e["status"] != "revoked" and e["created_at"] > since]
    by_reg: dict[str, int] = {}
    for e in entries:
        if e.get("registration_id") and e["type"] in ("first_registration", "extra_registration"):
            by_reg[e["registration_id"]] = by_reg.get(e["registration_id"], 0) + e["amount"]
    items = []
    for r in regs[-MAX_ITEMS:]:
        p = gw.products.get(r.get("product_id") or "") or {}
        items.append({"registration_id": r["registration_id"], "product_id": r.get("product_id"),
                      "title": p.get("title") or (r.get("extracted") or {}).get("title") or "등록한 제품",
                      "category": (p.get("category") or {}).get("internal"),
                      "first": bool(r.get("is_first_registrant")),
                      "amount": money(by_reg.get(r["registration_id"], 0))})
    starter = next((e for e in entries if e["type"] == "starter_bonus"), None)
    referral = sum(e["amount"] for e in entries if e["type"] == "referral_bonus")
    level = _level(gw, uid)
    seen_level = seen.get("level", level)  # 처음이면 지금 레벨을 본 것으로 (지난 레벨업은 다시 안 띄움)
    level_up = None
    if level >= 2 and level > seen_level:
        s = missions.state(gw, uid)
        level_up = {"level": level, "level_name": s.get("level_name"),
                    "slots_per_review": s.get("slots_per_review", 0)}
    total = sum(e["amount"] for e in entries)
    waiting = [e["available_at"] for e in entries if e["status"] == "pending"]
    big = bool(starter or level_up)
    kind = "big" if big else ("many" if len(regs) >= 2 else ("one" if regs else None))
    today = now.astimezone(KST).strftime("%Y-%m-%d")
    used = seen.get("full_count", 0) if seen.get("full_day") == today else 0
    return {
        "enabled": True, "show": kind is not None, "kind": kind,
        "full": big or used < c["daily_full"],
        "count": len(regs), "first_count": sum(1 for r in regs if r.get("is_first_registrant")),
        "items": items, "more": max(0, len(regs) - MAX_ITEMS),
        "total": money(total), "referral": money(referral) if referral else None,
        "available_from": ts(min(waiting)) if waiting else None,
        "bonus": {"amount": money(starter["amount"]), "count": _starter_count(gw)} if starter else None,
        "level_up": level_up,
        "as_of": ts(now),
    }


def _starter_count(gw: Gateway) -> int:
    from . import referral
    return referral.program(gw)["starter_bonus"]["count"]


def seen(gw: Gateway, uid: str, as_of: str | None = None, full: bool = True) -> dict:
    """축하를 봤다고 적는다. as_of는 pending이 준 시각(그 뒤에 승인된 것은 다음에 보여 준다)."""
    _state(gw)
    now = gw.clock.now()
    at = now
    if as_of:
        try:
            at = min(now, datetime.fromisoformat(as_of))
        except ValueError:
            at = now
    cur = gw.celebrate_seen.get(uid) or {}
    if cur.get("at") and cur["at"] > at:
        at = cur["at"]
    today = now.astimezone(KST).strftime("%Y-%m-%d")
    count = cur.get("full_count", 0) if cur.get("full_day") == today else 0
    gw.celebrate_seen[uid] = {"at": at, "level": _level(gw, uid), "full_day": today,
                              "full_count": count + (1 if full else 0)}
    return {"seen": True, "at": ts(at)}


def forget_user(gw: Gateway, uid: str) -> None:
    _state(gw)
    gw.celebrate_seen.pop(uid, None)
