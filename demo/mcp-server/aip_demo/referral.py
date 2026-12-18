"""새 리워드 구성 · 가족·친구 초대 · 함께 챙기는 목록 (시안: UserRewards3·UserScan3·UserInvite·UserInviteAccept·UserFamilyList).

리워드 (모두 정책 operational.reward 설정값, 없으면 DEFAULT_PROGRAM):
- 첫 10개 등록이 확인되면 starter_bonus 5,000원 (확인 = 승인된 내 등록)
- 아무도 안 올린 바코드 first_registration 500원 (기존 최초 등록자 리워드)
- 11~20번째 등록 extra_registration 개당 50원, 20개 넘으면 없음
- 초대: 초대받은 사람이 첫 10개를 마치면 두 사람 모두 referral_bonus 2,000원. 한 단계만(초대받은 사람이 또 초대해도
  처음 초대한 사람에게는 없음). 같은 기기·같은 휴대폰 번호는 제외. 한 사람당 max_referrals명까지.
- 내가 처음 올린 제품이 nod.에서 팔리면(구매 확정) sale_share_bps 만큼 계속 적립
- 지급 방식은 스위치로 분리: payout.bank_withdraw(본인 확인 후 계좌 출금), payout.in_app_spend(nod. 결제 차감).
  앱 안 결제 사용은 선불전자지급수단 검토 전이라 기본 꺼짐.

가족 연결: 초대 링크에 함께하는 방식(parents·household·reward_only)이 들어간다. 목록은 각자 "보여주기"를
켠 사람 것만 상대에게 보인다. 초대한 사람은 처음엔 꺼져 있고 직접 켠다(2026-12-15 사용자 결정). 제품 이름·주기·떨어질 날짜만 보이고 주문·결제·리워드는 안 보인다.
"""
from __future__ import annotations

import copy
import secrets
from datetime import datetime, timedelta

from . import i18n
from . import missions as _missions
from .gateway import KST, Gateway, GatewayError, invalid, new_id, not_found, reorder_due, ts

CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789"  # 헷갈리는 0·O·1·I 뺌
MODES = ("parents", "household", "reward_only")
DEFAULT_PROGRAM = {
    "starter_bonus": {"count": 10, "amount": 5000},
    "extra_registration": {"from": 11, "to": 20, "amount": 50},
    "referral_bonus": {"amount": 2000, "max_referrals": 5, "entry_days": 7},
    "sale_share_bps": 50,
    "sale_share_confirmed": False,  # 비율이 정해지면 정책에서 true → 앱이 숫자를 보임
    "payout": {"bank_withdraw": False, "in_app_spend": False, "min_withdraw": 5000},
    "missions": dict(_missions.DEFAULT),  # 미션·레벨과 사용기 (aip_demo/missions.py)
    "celebrate": {"enabled": True, "daily_full": 1},  # 승인 축하 화면 (aip_demo/celebrate.py)
}
INVITE_BASE = "https://app.noddot.app/i/"


def _state(gw: Gateway) -> None:
    if not hasattr(gw, "family_links"):
        gw.family_links = {}  # link_id -> {...}
    if not hasattr(gw, "approved_counts"):
        gw.approved_counts = {}  # user_id -> 승인된 내 등록 수


PERIOD_KEYS = ("starter_bonus", "first_registration", "extra_registration", "referral_bonus",
               "sale_share_bps", "daily_registration_limit")


def _when(v: str) -> datetime:
    t = datetime.fromisoformat(v)
    if t.tzinfo is None:
        raise invalid(f"기간 시각에 시간대를 넣어 주세요: {v}")
    return t


def check_periods(policy: dict) -> None:
    """기간별 리워드 금액 검사: 시작 < 끝, 이름 겹침 없음, 기간 겹침 없음."""
    periods = policy["operational"].get("reward", {}).get("periods") or []
    names = set()
    spans = []
    for p in periods:
        if p["name"] in names:
            raise invalid(f"기간 이름이 겹칩니다: {p['name']}")
        names.add(p["name"])
        a, b = _when(p["from"]), _when(p["until"])
        if a >= b:
            raise invalid(f"{p['name']}: 끝나는 시각이 시작보다 뒤여야 합니다.")
        spans.append((a, b, p["name"]))
    spans.sort()
    for (a1, b1, n1), (a2, b2, n2) in zip(spans, spans[1:]):
        if a2 < b1:
            raise invalid(f"기간이 겹칩니다: {n1} · {n2}")


def active_period(reward: dict, at: datetime) -> dict | None:
    for p in reward.get("periods") or []:
        if _when(p["from"]) <= at < _when(p["until"]):
            return p
    return None


def effective_reward(policy: dict, at: datetime) -> dict:
    """정책 버전의 리워드 기본값 + 그 시각의 기간별 금액."""
    r = copy.deepcopy(policy["operational"].get("reward", {}))
    period = active_period(r, at)
    r.pop("periods", None)
    if period:
        for k, v in period["amounts"].items():
            if k in ("sale_share_bps", "daily_registration_limit"):
                r[k] = v
            else:
                base = r.get(k) or {}
                if k not in r and k in DEFAULT_PROGRAM:
                    base = dict(DEFAULT_PROGRAM[k])
                r[k] = {**base, "amount": v}
    r["_version"] = policy["version"]
    r["_period"] = period["name"] if period else None
    return r


def period_states(policy: dict, now: datetime) -> list[dict]:
    """관제 콘솔 미리보기: 기간마다 지났는지·진행 중인지·예정인지."""
    out = []
    for p in sorted(policy["operational"].get("reward", {}).get("periods") or [], key=lambda p: _when(p["from"])):
        a, b = _when(p["from"]), _when(p["until"])
        state = "past" if b <= now else "active" if a <= now else "scheduled"
        out.append({"name": p["name"], "from": p["from"], "until": p["until"], "amounts": dict(p["amounts"]),
                    "state": state})
    return out


def program(gw: Gateway) -> dict:
    """정책값(지금 기간 금액 포함) 위에 기본값을 채운 리워드 구성."""
    r = gw.reward_policy()
    out = {}
    for k, v in DEFAULT_PROGRAM.items():
        if isinstance(v, dict):
            out[k] = {**v, **{kk: vv for kk, vv in (r.get(k) or {}).items() if kk != "currency"}}
        else:
            out[k] = r.get(k, v)
    out["first_registration"] = (r.get("first_registration") or {}).get("amount", 0)
    return out


def view(gw: Gateway) -> dict:
    """앱 리워드 탭이 그리는 구성 (금액은 원)."""
    p = program(gw)
    return {"starter_bonus": p["starter_bonus"], "first_registration": p["first_registration"],
            "extra_registration": p["extra_registration"],
            "referral_bonus": {"amount": p["referral_bonus"]["amount"]},
            "sale_share_bps": p["sale_share_bps"], "sale_share_confirmed": bool(p["sale_share_confirmed"]),
            "payout": p["payout"]}


def progress(gw: Gateway, uid: str) -> dict:
    _state(gw)
    pending = sum(1 for r in gw.registrations.values()
                  if r["user_id"] == uid and r["status"] == "pending_review" and r.get("source") != "seller")
    p = program(gw)
    return {"approved": gw.approved_counts.get(uid, 0), "pending_review": pending,
            "starter_count": p["starter_bonus"]["count"], "extra_until": p["extra_registration"]["to"]}


# ---------------------------------------------------------------- 리워드 적립

def on_approved(gw: Gateway, r: dict, pid: str) -> None:
    """사용자 등록 하나가 승인될 때(게이트웨이 _approve_registration에서). 몇 번째인지로 보상을 정한다."""
    _state(gw)
    uid = r["user_id"]
    n = gw.approved_counts.get(uid, 0) + 1
    gw.approved_counts[uid] = n
    p = program(gw)
    st, ex = p["starter_bonus"], p["extra_registration"]
    if n == st["count"]:
        gw._grant(uid, "starter_bonus", st["amount"], product_id=pid, registration_id=r["registration_id"], once=True)
        _referral_done(gw, uid, pid)
    elif ex["from"] <= n <= ex["to"]:
        gw._grant(uid, "extra_registration", ex["amount"], product_id=pid, registration_id=r["registration_id"])


def on_settled(gw: Gateway, order) -> None:
    """구매 확정 뒤 정산 때: 그 제품을 처음 올린 사람에게 판매액의 일부."""
    user = gw.first_registrant.get(order.product_id)
    bps = program(gw)["sale_share_bps"]
    amount = order.total * bps // 10000
    if user and amount >= 1:
        gw._grant(user, "sale_share", amount, product_id=order.product_id, order_id=order.order_id)


def _same_person(gw: Gateway, a: str, b: str) -> bool:
    ua, ub = gw.users.get(a, {}), gw.users.get(b, {})
    if ua.get("device_id") and ua.get("device_id") == ub.get("device_id"):
        return True
    return bool(ua.get("phone_hash")) and ua.get("phone_hash") == ub.get("phone_hash")


def _referral_done(gw: Gateway, uid: str, pid: str) -> None:
    """초대받은 사람이 첫 10개를 마쳤을 때 두 사람 모두에게. 한 단계만."""
    u = gw.users.get(uid, {})
    ref = u.get("referred_by")
    if not ref or u.get("referral_rewarded") or ref not in gw.users:
        return
    u["referral_rewarded"] = True
    if _same_person(gw, uid, ref):
        u["referral_blocked"] = "same_device_or_phone"
        return
    p = program(gw)["referral_bonus"]
    done = sum(1 for x in gw.users.values() if x.get("referred_by") == ref and x.get("referral_rewarded")
               and not x.get("referral_blocked"))
    if done > p["max_referrals"]:
        u["referral_blocked"] = "max_referrals"
        return
    gw._grant(uid, "referral_bonus", p["amount"], product_id=pid, once=True)
    gw._grant(ref, "referral_bonus", p["amount"], product_id=pid, referee=uid)


# ---------------------------------------------------------------- 초대 코드·링크

def code_of(gw: Gateway, uid: str) -> str:
    u = gw.users[uid]
    if not u.get("referral_code"):
        taken = {x.get("referral_code") for x in gw.users.values()}
        while True:
            c = "".join(secrets.choice(CODE_CHARS) for _ in range(6))
            if c not in taken:
                break
        u["referral_code"] = c
    return u["referral_code"]


def _by_code(gw: Gateway, code: str) -> str | None:
    code = (code or "").strip().upper().replace("-", "")
    return next((x["user_id"] for x in gw.users.values() if x.get("referral_code") == code), None)


def _name(gw: Gateway, uid: str) -> str:
    return gw.users.get(uid, {}).get("display") or "사용자"


def invite_get(gw: Gateway, uid: str) -> dict:
    _state(gw)
    u = gw.users[uid]
    p = program(gw)["referral_bonus"]
    code = code_of(gw, uid)
    invited = []
    for x in gw.users.values():
        if x.get("referred_by") != uid:
            continue
        n = gw.approved_counts.get(x["user_id"], 0)
        invited.append({"name": _name(gw, x["user_id"]), "joined_at": ts(x["referred_at"]),
                        "approved": n, "rewarded": bool(x.get("referral_rewarded")) and not x.get("referral_blocked"),
                        "blocked": x.get("referral_blocked")})
    used = sum(1 for i in invited if i["rewarded"])
    joined = u.get("joined_at") or gw.clock.now()
    entry_until = joined + timedelta(days=p["entry_days"])
    return {"code": code, "link": INVITE_BASE + code, "amount": p["amount"],
            "starter_count": program(gw)["starter_bonus"]["count"],
            "remaining": max(0, p["max_referrals"] - used), "invited": invited,
            "referred_by": _name(gw, u["referred_by"]) if u.get("referred_by") else None,
            "entry_open": not u.get("referred_by") and gw.clock.now() <= entry_until,
            "entry_until": ts(entry_until)}


def invite_peek(gw: Gateway, code: str) -> dict:
    """초대 링크를 연 사람에게(로그인 전) 초대한 사람 이름만."""
    ref = _by_code(gw, code)
    if not ref:
        raise not_found("초대 번호를 찾을 수 없어요.")
    return {"name": _name(gw, ref), "amount": program(gw)["referral_bonus"]["amount"],
            "starter_count": program(gw)["starter_bonus"]["count"]}


def invite_apply(gw: Gateway, uid: str, code: str, mode: str = "reward_only", share: bool = True) -> dict:
    """가입 뒤 추천인 연결: 링크로 들어왔으면 앱이 자동으로, 아니면 가입 뒤 entry_days 안에 번호를 직접."""
    _state(gw)
    if mode not in MODES:
        raise invalid("mode는 parents, household, reward_only 중 하나입니다.")
    u = gw.users[uid]
    if u.get("referred_by"):
        raise GatewayError("ALREADY_REGISTERED", "이미 추천인이 있어요.")
    p = program(gw)["referral_bonus"]
    joined = u.get("joined_at") or gw.clock.now()
    if gw.clock.now() > joined + timedelta(days=p["entry_days"]):
        raise invalid(f"추천인 번호는 가입하고 {p['entry_days']}일 안에만 넣을 수 있어요.")
    ref = _by_code(gw, code)
    if not ref:
        raise not_found("초대 번호를 찾을 수 없어요.")
    if ref == uid:
        raise invalid("내 번호는 넣을 수 없어요.")
    if gw.users[ref].get("referred_by") == uid:
        raise invalid("나를 초대한 사람을 다시 초대할 수는 없어요.")
    u["referred_by"], u["referred_at"] = ref, gw.clock.now()
    if _same_person(gw, uid, ref):
        u["referral_blocked"] = "same_device_or_phone"  # 연결은 하되 보상은 없음 (가족 목록은 쓸 수 있음)
    link = None
    if mode != "reward_only":
        link = _link(gw, ref, uid, mode, share)
    # 이미 10개를 마친 뒤 번호를 넣었으면 바로 확인
    if gw.approved_counts.get(uid, 0) >= program(gw)["starter_bonus"]["count"]:
        _referral_done(gw, uid, None)
    return {**invite_get(gw, uid), "family_link_id": link}


# ---------------------------------------------------------------- 가족 목록

def _link(gw: Gateway, inviter: str, invitee: str, mode: str, share: bool) -> str:
    for l in gw.family_links.values():
        if {l["a"], l["b"]} == {inviter, invitee}:
            return l["link_id"]
    lid = new_id("fam")
    # 방식(mode)은 초대받은 쪽이 보내 온 값이라 초대한 쪽 목록 공개를 정하지 않는다(추천인 번호만 아는 남이
    # household로 연결해 내 목록을 보는 일을 막음). 초대한 쪽은 앱 가족·친구 초대 화면에서 직접 "보여주기"를 켠다.
    gw.family_links[lid] = {"link_id": lid, "a": inviter, "b": invitee, "mode": mode,
                            "share": {inviter: False, invitee: bool(share)},
                            "created_at": gw.clock.now()}
    return lid


def _mine(gw: Gateway, uid: str, link_id: str) -> dict:
    _state(gw)
    l = gw.family_links.get(link_id)
    if not l or uid not in (l["a"], l["b"]):
        raise not_found("연결된 가족이 아니에요.")
    return l


def _other(l: dict, uid: str) -> str:
    return l["b"] if l["a"] == uid else l["a"]


def _visible_items(gw: Gateway, uid: str) -> list[dict]:
    items = []
    for r in gw.reorders.get(uid, []):
        if r.get("stopped"):
            continue
        it = {"product_id": r["product_id"], "title": gw.products[r["product_id"]]["title"],
              "cycle_days": r.get("cycle_days")}
        if r.get("cycle_days"):
            it["due_at"] = reorder_due(r).isoformat()
        items.append(it)
    items.sort(key=lambda i: i.get("due_at", "9999"))
    return items


def family_list(gw: Gateway, uid: str) -> dict:
    _state(gw)
    out = []
    for l in gw.family_links.values():
        if uid not in (l["a"], l["b"]):
            continue
        o = _other(l, uid)
        if gw.users.get(o, {}).get("status", "active") != "active":
            continue
        shares = l["share"].get(o, False)
        out.append({"link_id": l["link_id"], "name": _name(gw, o), "mode": l["mode"],
                    "i_invited": l["a"] == uid, "they_share": shares, "i_share": l["share"].get(uid, False),
                    "count": len(_visible_items(gw, o)) if shares else None})
    return {"items": out}


def family_items(gw: Gateway, uid: str, link_id: str) -> dict:
    l = _mine(gw, uid, link_id)
    o = _other(l, uid)
    if not l["share"].get(o):
        raise GatewayError("PERMISSION_DENIED", f"{_name(gw, o)} 님이 목록을 보여주지 않았어요.")
    return {"link_id": link_id, "name": _name(gw, o), "items": _visible_items(gw, o)}


def family_set_share(gw: Gateway, uid: str, link_id: str, share: bool) -> dict:
    l = _mine(gw, uid, link_id)
    l["share"][uid] = bool(share)
    return family_list(gw, uid)


def family_remove(gw: Gateway, uid: str, link_id: str) -> dict:
    _mine(gw, uid, link_id)
    del gw.family_links[link_id]
    return family_list(gw, uid)


def family_nudge(gw: Gateway, uid: str, link_id: str, product_id: str) -> dict:
    """"엄마에게 알려 주기": 상대 알림함에 넣는다(하루 한 제품 한 번)."""
    from . import notify
    l = _mine(gw, uid, link_id)
    o = _other(l, uid)
    item = next((i for i in family_items(gw, uid, link_id)["items"] if i["product_id"] == product_id), None)
    if not item:
        raise not_found("그 목록에 없는 제품이에요.")
    notify._state(gw)
    today = gw.clock.now().astimezone(KST).date().isoformat()
    key = f"nudge:{uid}:{product_id}:{today}"
    sent = gw.notify_sent.setdefault(o, {})
    if key not in sent:
        sent[key] = ts(gw.clock.now())
        lang = i18n.user_lang(gw, o)
        gw.inbox.setdefault(o, []).append({
            "notification_id": new_id("ntf"), "kind": "reorder_due", "product_id": product_id,
            "due_at": item.get("due_at"), "title": i18n.t(lang, "due_title", item["title"]),
            "body": i18n.t(lang, "nudge_body_inbox", _name(gw, uid)), "created_at": ts(gw.clock.now()),
            "read_at": None})
        notify.push(gw, o, i18n.t(lang, "due_title", item["title"]), i18n.t(lang, "nudge_body", _name(gw, uid)),
                    {"kind": "reorder_due", "product_id": product_id})
    return {"sent": True, "to": _name(gw, o)}


def forget_user(gw: Gateway, uid: str) -> None:
    """탈퇴: 가족 연결을 지운다. 추천 기록은 어뷰징 확인용으로 남긴다(보상은 이미 원장에)."""
    _state(gw)
    for lid in [k for k, l in gw.family_links.items() if uid in (l["a"], l["b"])]:
        del gw.family_links[lid]
