"""재구매 알림 (시안: UserNotifyLock·UserReorderAsk·UserAutoOrderAsk·UserNotifySettings).

- 사용자마다 하루 한 번, 정한 시간(기본 오전 9시)에 모아서 보낸다. 밤 9시~아침 8시(KST)에는 보내지 않는다.
- "곧 떨어져요": 떨어지기 3일 전부터, 그 주기에 한 번. 앱에서 비서에게 맡기기 / 아직 남았어요(7일 미룸) / 직접 살게요 / 이제 안 써요.
- "내일 비서가 주문해요": 자동 주문을 켠 제품이 내일 떨어질 때. 앱에서 이번엔 건너뛰기(다음 주기로).
- 보내는 길: 앱 알림함(항상) + 푸시(FCM, 비밀 FIREBASE_SERVICE_ACCOUNT가 있을 때). 푸시 실패는 알림함에 영향 없음.
- 할인·이벤트(광고) 알림은 따로 동의를 받고 날짜를 남긴다. 재구매·주문·리워드 알림은 서비스 안내라 기본 켜짐.
"""
from __future__ import annotations

import json
import logging
import os
import threading
import time
import urllib.error
import urllib.parse
import urllib.request
from datetime import date, datetime, timedelta
from typing import Any

from . import i18n
from .gateway import KST, Gateway, invalid, new_id, not_found, reorder_due, ts

log = logging.getLogger("aip.notify")

DUE_AHEAD_DAYS = 3
SNOOZE_DAYS = 7
QUIET_FROM, QUIET_UNTIL = 21, 8  # 21시부터 다음 날 8시 전까지 보내지 않음
HOURS = list(range(QUIET_UNTIL, QUIET_FROM))  # 고를 수 있는 시간 8~20시
INBOX_MAX = 100
DEFAULT_PREFS = {"reorder_due": True, "auto_order_heads_up": True, "rewards": True, "orders": True,
                 "marketing": False, "marketing_agreed_at": None, "hour": 9}


def _state(gw: Gateway) -> None:
    for k in ("notify_prefs", "push_tokens", "inbox", "notify_sent", "notify_last_run"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


# ---------------------------------------------------------------- 재구매 날짜

due_date = reorder_due


def _item(gw: Gateway, product_id: str) -> dict:
    r = next((x for x in gw.reorder if x["product_id"] == product_id and not x.get("stopped")), None)
    if r is None:
        raise not_found("재구매 목록에 없는 상품입니다.")
    return r


def snooze(gw: Gateway, product_id: str, days: int = SNOOZE_DAYS) -> dict:
    """아직 남았어요: 오늘부터 days일 뒤로 미룬다."""
    if not isinstance(days, int) or not 1 <= days <= 60:
        raise invalid("days는 1~60입니다.")
    r = _item(gw, product_id)
    today = gw.clock.now().astimezone(KST).date()
    r["snooze_until"] = (today + timedelta(days=days)).isoformat()
    return gw.reorder_list()


def skip_next(gw: Gateway, product_id: str) -> dict:
    """비서 자동 주문 이번엔 건너뛰기: 이번 떨어질 날에서 한 주기 뒤로."""
    r = _item(gw, product_id)
    due = due_date(r)
    if due is None:
        raise invalid("주기가 없는 제품입니다.")
    r["snooze_until"] = (due + timedelta(days=r["cycle_days"])).isoformat()
    return gw.reorder_list()


def stop(gw: Gateway, product_id: str) -> dict:
    """이제 안 써요: 재구매 목록과 알림에서 뺀다(자동 주문도 끔). 다시 사면 목록에 다시 들어온다."""
    r = _item(gw, product_id)
    r["stopped"] = True
    r["auto_order"] = False
    return gw.reorder_list()


# ---------------------------------------------------------------- 설정·기기·알림함

def prefs(gw: Gateway, uid: str) -> dict:
    _state(gw)
    return {**DEFAULT_PREFS, **gw.notify_prefs.get(uid, {})}


def prefs_view(gw: Gateway, uid: str) -> dict:
    p = prefs(gw, uid)
    return {"prefs": p, "hours": HOURS, "quiet": {"from": QUIET_FROM, "until": QUIET_UNTIL},
            "push": {"devices": len(gw.push_tokens.get(uid, {})), "enabled": push_configured()}}


def update_prefs(gw: Gateway, uid: str, changes: dict) -> dict:
    _state(gw)
    if not isinstance(changes, dict) or not changes:
        raise invalid("바꿀 설정을 보내 주세요.")
    p = prefs(gw, uid)
    for k, v in changes.items():
        if k in ("reorder_due", "auto_order_heads_up", "rewards", "orders", "marketing"):
            if not isinstance(v, bool):
                raise invalid(f"{k}는 true/false입니다.")
            if k == "marketing" and v != p["marketing"]:
                p["marketing_agreed_at"] = ts(gw.clock.now()) if v else None  # 광고 수신 동의·철회 날짜
            p[k] = v
        elif k == "hour":
            if v not in HOURS:
                raise invalid(f"알림 시간은 {HOURS[0]}~{HOURS[-1]}시 중 하나입니다.")
            p[k] = v
        else:
            raise invalid(f"모르는 설정: {k}")
    gw.notify_prefs[uid] = p
    return prefs_view(gw, uid)


def register_device(gw: Gateway, uid: str, token: str, platform: str) -> dict:
    _state(gw)
    if platform not in ("ios", "android", "web"):
        raise invalid("platform은 ios, android, web 중 하나입니다.")
    if not isinstance(token, str) or not 20 <= len(token) <= 4096:
        raise invalid("푸시 토큰이 올바르지 않습니다.")
    # 같은 토큰이 다른 계정에 남아 있으면 옮긴다(한 기기 한 계정)
    for other in gw.push_tokens.values():
        other.pop(token, None)
    devs = gw.push_tokens.setdefault(uid, {})
    devs[token] = {"platform": platform, "updated_at": ts(gw.clock.now())}
    while len(devs) > 5:
        devs.pop(next(iter(devs)))
    return {"registered": True, "devices": len(devs)}


def registration_decided(gw: Gateway, r: dict) -> None:
    """검수가 끝난 등록을 등록한 사람에게 알린다 (앱 알림함 + 리워드 알림이 켜져 있으면 푸시).
    등록 화면이 "확인되면 알려 드려요"라고 약속한 알림이다."""
    _state(gw)
    uid = r["user_id"]
    if r.get("source") == "seller" or gw.users.get(uid, {}).get("status", "active") != "active":
        return
    lang = i18n.user_lang(gw, uid)
    title_ = (r.get("extracted") or {}).get("title") or i18n.t(lang, "registered_item")
    if r["status"] == "approved":
        amount = (r.get("reward") or {}).get("amount", {}).get("amount")
        title = i18n.t(lang, "approved_title", title_)
        days = gw.reward_policy(gw.clock.now()).get("pending_days", 7)
        when = i18n.t(lang, "usable_now") if days <= 0 else i18n.t(lang, "usable_in_days", days)
        body = (i18n.t(lang, "approved_first", i18n.won(lang, amount), when) if amount
                else i18n.t(lang, "approved_not_first"))
    elif r["status"] == "rejected":
        title = i18n.t(lang, "rejected_title", title_)
        body = i18n.t(lang, "rejected_body")
    else:
        return
    item = {"notification_id": new_id("ntf"), "kind": "registration", "registration_id": r["registration_id"],
            "status": r["status"], "title": title, "body": body, "created_at": ts(gw.clock.now()), "read_at": None}
    if r.get("product_id"):
        item["product_id"] = r["product_id"]
    box = gw.inbox.setdefault(uid, [])
    box.append(item)
    del box[:-INBOX_MAX]
    if prefs(gw, uid).get("rewards", True):
        push(gw, uid, title, body, {"kind": "registration", "registration_id": r["registration_id"]})


def inbox_list(gw: Gateway, uid: str) -> dict:
    _state(gw)
    items = list(reversed(gw.inbox.get(uid, [])))
    return {"items": items, "unread": sum(1 for i in items if not i.get("read_at"))}


def inbox_read(gw: Gateway, uid: str, ids: list | None = None) -> dict:
    """ids가 없으면 모두 읽음."""
    _state(gw)
    now = ts(gw.clock.now())
    for i in gw.inbox.get(uid, []):
        if not i.get("read_at") and (ids is None or i["notification_id"] in ids):
            i["read_at"] = now
    return inbox_list(gw, uid)


def forget_user(gw: Gateway, uid: str) -> None:
    """탈퇴: 알림 설정·기기·알림함을 지운다."""
    _state(gw)
    for k in ("notify_prefs", "push_tokens", "inbox", "notify_sent", "notify_last_run"):
        getattr(gw, k).pop(uid, None)


# ---------------------------------------------------------------- 하루 한 번 모아 보내기

def _agent_name(gw: Gateway, uid: str) -> str:
    grants = [g for g in getattr(gw, "agent_grants", {}).values() if g.get("user_id") == uid and not g.get("revoked_at")]
    if grants:
        name = max(grants, key=lambda g: g.get("last_used_at", 0)).get("client_name")
        if name:
            return name
    return i18n.t(i18n.user_lang(gw, uid), "agent")


def _price(gw: Gateway, product_id: str) -> int | None:
    totals = [o.item + o.shipping for o in gw.offers.values()
              if o.product_id == product_id and o.status == "active" and (o.stock is None or o.stock > 0)]
    return min(totals) if totals else None


def collect(gw: Gateway, uid: str, today: date) -> list[dict]:
    """오늘 보낼 알림 (아직 안 보낸 것만)."""
    p = prefs(gw, uid)
    lang = i18n.user_lang(gw, uid)
    sent = gw.notify_sent.setdefault(uid, {})
    out = []
    for r in gw.reorders.get(uid, []):
        if r.get("stopped"):
            continue
        due = due_date(r)
        if due is None:
            continue
        pid = r["product_id"]
        title = gw.products.get(pid, {}).get("title", pid)
        left = (due - today).days
        if r.get("auto_order"):
            key = f"auto:{pid}:{due.isoformat()}"
            if p["auto_order_heads_up"] and left == 1 and key not in sent:
                price = _price(gw, pid)
                who = _agent_name(gw, uid)
                out.append({"key": key, "kind": "auto_order_heads_up", "product_id": pid, "due_at": due.isoformat(),
                            "title": i18n.t(lang, "auto_title", title),
                            "body": i18n.t(lang, "auto_body", who, f" ({i18n.won(lang, price)})" if price else "")})
        else:
            key = f"due:{pid}:{due.isoformat()}"
            if p["reorder_due"] and left <= DUE_AHEAD_DAYS and key not in sent:
                days = (today - r["last_purchased_at"].astimezone(KST).date()).days
                out.append({"key": key, "kind": "reorder_due", "product_id": pid, "due_at": due.isoformat(),
                            "title": i18n.t(lang, "due_title", title),
                            "body": i18n.t(lang, "due_body", days)})
    return out


def run_due(gw: Gateway, now: datetime | None = None, only: str | None = None, force: bool = False) -> dict:
    """모든 사용자에 대해, 지금이 그 사람의 알림 시간 이후(조용한 시간 제외)이고 오늘 아직 안 돌렸으면 모아서 보낸다.
    force는 데모 도구용: 시간·하루 한 번 검사를 건너뛴다(이미 보낸 알림은 다시 안 보냄)."""
    _state(gw)
    now = now or gw.clock.now()
    local = now.astimezone(KST)
    today = local.date()
    if not force and (local.hour >= QUIET_FROM or local.hour < QUIET_UNTIL):
        return {"users": 0, "notifications": 0, "pushed": 0}
    users = notes = pushed = 0
    for uid, u in list(gw.users.items()):
        if u.get("status", "active") != "active" or (only and uid != only):
            continue
        if not force and (local.hour < prefs(gw, uid)["hour"] or gw.notify_last_run.get(uid) == today.isoformat()):
            continue
        gw.notify_last_run[uid] = today.isoformat()
        items = collect(gw, uid, today)
        if not items:
            continue
        users += 1
        box = gw.inbox.setdefault(uid, [])
        for it in items:
            gw.notify_sent[uid][it.pop("key")] = ts(now)
            box.append({"notification_id": new_id("ntf"), **it, "created_at": ts(now), "read_at": None})
            notes += 1
        del box[:-INBOX_MAX]
        lang = i18n.user_lang(gw, uid)
        title = items[0]["title"] if len(items) == 1 else i18n.t(lang, "due_many", len(items))
        body = items[0]["body"] if len(items) == 1 else ", ".join(
            it["title"].split(" · ", 1)[-1] for it in items[:3]) + (i18n.t(lang, "and_more") if len(items) > 3 else "")
        pushed += push(gw, uid, title, body, {"kind": items[0]["kind"] if len(items) == 1 else "inbox",
                                              "product_id": items[0]["product_id"] if len(items) == 1 else ""})
    return {"users": users, "notifications": notes, "pushed": pushed}


def run_demo(gw: Gateway) -> dict:
    """데모 도구: 지금 사용자의 알림을 시간과 상관없이 바로 모아 본다."""
    return {**run_due(gw, only=gw.user_id, force=True), **inbox_list(gw, gw.user_id)}


# ---------------------------------------------------------------- 푸시 (FCM HTTP v1)

_fcm_token: dict[str, Any] = {"value": None, "exp": 0.0}
_fcm_lock = threading.Lock()


def push_configured() -> bool:
    return bool(os.environ.get("FIREBASE_SERVICE_ACCOUNT", "").strip())


def _service_account() -> dict:
    """JSON 그대로 또는 base64(배포가 .env 한 줄로 넣을 때)."""
    v = os.environ["FIREBASE_SERVICE_ACCOUNT"].strip()
    if not v.startswith("{"):
        import base64
        v = base64.b64decode(v).decode()
    return json.loads(v)


def _access_token() -> str:
    """서비스 계정 JWT로 구글 OAuth 토큰(1시간)을 받는다."""
    import jwt

    with _fcm_lock:
        if _fcm_token["value"] and _fcm_token["exp"] > time.time() + 60:
            return _fcm_token["value"]
        sa = _service_account()
        now = int(time.time())
        assertion = jwt.encode({"iss": sa["client_email"], "scope": "https://www.googleapis.com/auth/firebase.messaging",
                                "aud": "https://oauth2.googleapis.com/token", "iat": now, "exp": now + 3600},
                               sa["private_key"], algorithm="RS256")
        body = urllib.parse.urlencode({"grant_type": "urn:ietf:params:oauth:grant-type:jwt-bearer",
                                       "assertion": assertion}).encode()
        with urllib.request.urlopen(urllib.request.Request("https://oauth2.googleapis.com/token", body), timeout=10) as r:
            tok = json.loads(r.read())
        _fcm_token.update(value=tok["access_token"], exp=time.time() + int(tok.get("expires_in", 3600)))
        return _fcm_token["value"]


def _send_fcm(token: str, title: str, body: str, data: dict) -> bool:
    """보냈으면 True. 토큰이 죽었으면(UNREGISTERED·404) False."""
    sa = _service_account()
    msg = {"message": {"token": token, "notification": {"title": title, "body": body},
                       "data": {k: str(v) for k, v in data.items()},
                       "apns": {"payload": {"aps": {"sound": "default"}}},
                       "android": {"priority": "normal"}}}
    req = urllib.request.Request(f"https://fcm.googleapis.com/v1/projects/{sa['project_id']}/messages:send",
                                 json.dumps(msg).encode(), headers={"authorization": f"Bearer {_access_token()}",
                                                                    "content-type": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=10):
            return True
    except urllib.error.HTTPError as e:
        if e.code in (400, 404):
            return False
        raise


def push(gw: Gateway, uid: str, title: str, body: str, data: dict) -> int:
    """그 사용자 기기 모두에 푸시. 설정이 없거나 실패하면 0(알림함에는 이미 들어가 있음)."""
    if not push_configured():
        return 0
    n = 0
    for token in list(gw.push_tokens.get(uid, {})):
        try:
            if _send_fcm(token, title, body, data):
                n += 1
            else:
                gw.push_tokens[uid].pop(token, None)
        except Exception as e:  # noqa: BLE001 - 푸시 실패가 알림 예약을 멈추면 안 된다
            log.warning("푸시 실패: %s", type(e).__name__)
    return n

