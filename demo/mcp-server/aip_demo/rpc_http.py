"""HTTP JSON-RPC 바인딩: 사용자 앱이 부르는 `POST /rpc` (스펙 v0.2 "사용자 앱 메서드").

MCP 바인딩(server.py)과 같은 게이트웨이를 쓰고, 메서드 이름은 스펙 그대로(`registration.create` 등)입니다.
데모라 사용자는 한 명(seed.USER_ID)이고 토큰 검사는 하지 않습니다. 실제 서비스에서는 사용자 본인 토큰이 필요합니다.
`demo.*` 메서드는 운영자·판매자·에이전트 동작을 흉내 내는 데모 전용입니다.
관제 콘솔은 `POST /admin/rpc`에 운영자 토큰(`Authorization: Bearer demo-op-alice`)을 붙여 `admin.*`를,
판매자 콘솔은 `POST /seller/rpc`에 판매자 API 키(`Authorization: Bearer demo-seller-newshop`)를 붙여 `seller.*`를 부릅니다.

실행: python -m aip_demo --transport rpc-http   (기본 127.0.0.1:8080, HOST·PORT 환경 변수로 변경)
"""
from __future__ import annotations

import asyncio
import contextlib
import copy
import html
import json
import logging
import os
import threading
import urllib.parse
import uuid
from datetime import timedelta
from typing import Any, Callable

from starlette.applications import Starlette
from starlette.background import BackgroundTask, BackgroundTasks
from starlette.middleware import Middleware
from starlette.middleware.cors import CORSMiddleware
from starlette.requests import Request
from starlette.responses import HTMLResponse, JSONResponse, RedirectResponse, Response
from starlette.routing import Route

from . import accounts, analytics, celebrate, content, missions, notify, referral, review_check, space, space_ai
from .admin import Admin, operator_for
from .seller import Seller, seller_for
from . import agent_oauth, auth, categories, fx, i18n, mailer, maker, maker_admin, nts, photos, seed, seller_signup, vision
from .gateway import GW_LOCK, Gateway, GatewayError, invalid, new_id

log = logging.getLogger("aip.http")
from .limits import ProtectMiddleware, RateLimiter
from . import clock_fix
from .store import Persistence, Store, store_from_env

Params = dict[str, Any]


def _key() -> str:
    return f"demo-{uuid.uuid4().hex[:16]}"


def _first_product_needing(gw: Gateway, kind: str) -> str:
    """이 사용자가 최초 등록자인 상품 중 아직 kind 리워드가 없는 것."""
    have = {e["product_id"] for e in gw.rewards if e["type"] == kind}
    for r in sorted(gw.registrations.values(), key=lambda r: r["created_at"]):
        if r["user_id"] == gw.user_id and r.get("is_first_registrant") and r["product_id"] not in have:
            return r["product_id"]
    raise invalid("처음 등록해 승인된 상품 중 대상이 없습니다.")


def _demo_review(gw: Gateway, p: Params) -> dict:
    rid = p.get("registration_id") or next(
        (r["registration_id"] for r in sorted(gw.registrations.values(), key=lambda r: r["created_at"])
         if r["user_id"] == gw.user_id and r["status"] == "pending_review"), None)
    if not rid:
        raise invalid("검수 대기 중인 등록이 없습니다.")
    return {"registration": gw.review_registration_demo(rid, p.get("approve", True), p.get("title"), p.get("category"))}


def _demo_seller_claim(gw: Gateway, p: Params) -> dict:
    pid = p.get("product_id") or _first_product_needing(gw, "claim_bonus")
    return {"offer": gw.seller_claim_demo(pid, p.get("seller_id", "slr_NEWSHOP0001"), p.get("item_price", 12000),
                                          p.get("shipping", 0), p.get("stock", 10))}


def _demo_first_order(gw: Gateway, p: Params) -> dict:
    """판매 조건이 걸린 상품을 에이전트가 처음 사서 확정까지 (first_order_bonus)."""
    pid = p.get("product_id") or _first_product_needing(gw, "first_order_bonus")
    offer = next((o for o in gw.offers.values() if o.product_id == pid and o.fulfillment_type == "partner"), None)
    if not offer:
        gw.seller_claim_demo(pid, "slr_NEWSHOP0001", 12000, 0, 10)
        offer = next(o for o in gw.offers.values() if o.product_id == pid and o.fulfillment_type == "partner")
    hold = gw.hold_create(offer.offer_id, 1, _key())["hold"]
    conf = gw.mandate_request_confirmation(hold["hold_id"], "데모 첫 거래", _key())["confirmation"]
    gw.confirmation_respond(conf["confirmation_id"], True, _key())
    order = gw.order_create(hold["hold_id"], "addr_DEMOHOME01", "pm_DEMOCARD01", _key(),
                            confirmation_id=conf["confirmation_id"])["order"]
    for step in (gw.ship_demo, gw.deliver_demo):
        step(order["order_id"])
    return gw.order_confirm_purchase(order["order_id"], _key())


def _demo_agent_asks(gw: Gateway, p: Params) -> dict:
    """에이전트가 한도를 넘는 구매를 잡고 사용자 앱에 확인을 요청한다."""
    hold = gw.hold_create(p.get("offer_id", "off_CREAMBEAUTY1"), p.get("quantity", 3), _key())["hold"]
    msg = p.get("message", "지난번과 같은 크림이에요. 3개 묶음이 하나씩 사는 것보다 싸서 3개로 골랐어요.")
    return gw.mandate_request_confirmation(hold["hold_id"], msg, _key())


METHODS: dict[str, Callable[[Gateway, Params], dict]] = {
    # 사용자 앱 메서드 (spec/v0.2/methods.md)
    "registration.create": lambda gw, p: gw.registration_create(
        p["images"], p["idempotency_key"], p.get("barcode"), p.get("repurchase_intent")),
    "registration.addPhotos": lambda gw, p: gw.registration_add_photos(
        p["registration_id"], p["images"], p["idempotency_key"], p.get("barcode")),
    "registration.setIntent": lambda gw, p: gw.registration_set_intent(
        p["registration_id"], p["repurchase_intent"], p["idempotency_key"]),
    "registration.get": lambda gw, p: gw.registration_get(p["registration_id"]),
    "registration.list": lambda gw, p: gw.registration_list(p.get("status")),
    "reward.ledger": lambda gw, p: gw.reward_ledger(),
    # 미션·레벨과 사용기 (aip_demo/missions.py)
    "mission.get": lambda gw, p: {"mission": missions.state(gw, gw.user_id)},
    "review.list": lambda gw, p: missions.review_list(gw, gw.user_id),
    "review.create": lambda gw, p: missions.review_create(gw, gw.user_id, p["product_id"], p["answers"],
                                                          p["idempotency_key"]),
    "reorder.list": lambda gw, p: gw.reorder_list(p.get("due_within_days")),
    "reorder.setAuto": lambda gw, p: gw.reorder_set_auto(p["product_id"], p["auto_order"], p.get("cycle_days")),
    # 재구매 알림에서 고르는 것 (aip_demo/notify.py)
    "reorder.snooze": lambda gw, p: notify.snooze(gw, p["product_id"], p.get("days", notify.SNOOZE_DAYS)),
    "reorder.skipNext": lambda gw, p: notify.skip_next(gw, p["product_id"]),
    "reorder.stop": lambda gw, p: notify.stop(gw, p["product_id"]),
    # 우리 집 3D 공간: 집·사무실, 방 배치, 옮긴 자리 (aip_demo/space.py)
    "space.get": lambda gw, p: space.view(gw, gw.user_id),
    "space.set": lambda gw, p: space.update(gw, gw.user_id, p.get("space")),
    "notify.prefs.get": lambda gw, p: notify.prefs_view(gw, gw.user_id),
    "notify.prefs.update": lambda gw, p: notify.update_prefs(gw, gw.user_id, p.get("changes")),
    "notify.device.register": lambda gw, p: notify.register_device(gw, gw.user_id, p["token"], p["platform"]),
    "notify.inbox.list": lambda gw, p: notify.inbox_list(gw, gw.user_id),
    "notify.inbox.read": lambda gw, p: notify.inbox_read(gw, gw.user_id, p.get("ids")),
    # 앱 안내 글·약관 개정 확인 (aip_demo/content.py)
    "content.get": lambda gw, p: content.content_get(gw, p.get("lang") or i18n.user_lang(gw, gw.user_id)),
    "legal.pending": lambda gw, p: content.legal_pending(gw, gw.user_id),
    "legal.ack": lambda gw, p: content.legal_ack(gw, gw.user_id, p["doc"], p["version"]),
    # 승인 축하: 아직 안 본 승인 묶음 · 봤다고 적기 (aip_demo/celebrate.py)
    "celebrate.pending": lambda gw, p: celebrate.pending(gw, gw.user_id),
    "celebrate.seen": lambda gw, p: celebrate.seen(gw, gw.user_id, p.get("as_of"), bool(p.get("full", True))),
    # 내 동네 (시·구, 사용자가 직접 고름. aip_demo/analytics.py)
    "profile.region.get": lambda gw, p: analytics.region_get(gw, gw.user_id),
    "profile.region.set": lambda gw, p: analytics.region_set(gw, gw.user_id, p.get("sido"), p.get("sigungu")),
    # 화면 언어 (알림·푸시 언어. aip_demo/i18n.py)
    "profile.language.set": lambda gw, p: auth.language_set(gw, gw.user_id, p.get("lang")),
    "mandate.get": lambda gw, p: gw.mandate_get(p.get("agent_id", gw.agent_id)),
    "mandate.update": lambda gw, p: gw.mandate_update(
        p.get("agent_id", gw.agent_id), p["idempotency_key"], p.get("per_order"), p.get("monthly"),
        p.get("allowed_categories"), p.get("expires_at"), p.get("first_purchase_from_seller_requires_confirmation")),
    "mandate.revoke": lambda gw, p: gw.mandate_revoke(p.get("agent_id", gw.agent_id)),
    "confirmation.list": lambda gw, p: gw.confirmation_list(),
    "confirmation.respond": lambda gw, p: gw.confirmation_respond(
        p["confirmation_id"], p["approve"], p["idempotency_key"]),
    "order.confirmPurchase": lambda gw, p: gw.order_confirm_purchase(p["order_id"], p["idempotency_key"]),
    # 데모 전용
    "demo.reviewRegistration": _demo_review,
    "demo.sellerClaim": _demo_seller_claim,
    "demo.firstOrder": _demo_first_order,
    "demo.agentAsksConfirmation": _demo_agent_asks,
    "demo.advanceTime": lambda gw, p: gw.advance_time_demo(int(p["seconds"])),
    "demo.policy": lambda gw, p: {"policy": gw.current_policy()},
    "demo.runNotifications": lambda gw, p: notify.run_demo(gw),
}

# 가족·친구 초대와 함께 챙기는 목록 (aip_demo/referral.py)
METHODS.update({
    "invite.get": lambda gw, p: referral.invite_get(gw, gw.user_id),
    "invite.apply": lambda gw, p: referral.invite_apply(gw, gw.user_id, p["code"], p.get("mode", "reward_only"),
                                                        p.get("share", True)),
    "family.list": lambda gw, p: referral.family_list(gw, gw.user_id),
    "family.items": lambda gw, p: referral.family_items(gw, gw.user_id, p["link_id"]),
    "family.setShare": lambda gw, p: referral.family_set_share(gw, gw.user_id, p["link_id"], p["share"]),
    "family.remove": lambda gw, p: referral.family_remove(gw, gw.user_id, p["link_id"]),
    "family.nudge": lambda gw, p: referral.family_nudge(gw, gw.user_id, p["link_id"], p["product_id"]),
    "demo.inviteFamily": lambda gw, p: _demo_invite_family(gw, p),
})


def _demo_invite_family(gw: Gateway, p: Params) -> dict:
    """데모: 엄마가 내 초대 링크로 가입해 목록을 보여주고, 제품 몇 개를 올린 상태를 만든다."""
    me = gw.user_id
    code = referral.code_of(gw, me)
    uid = "usr_DEMOMOM0001"
    if uid not in gw.users:
        gw.users[uid] = {"user_id": uid, "status": "active", "display": "엄마", "device_id": "dev_DEMOMOM0001",
                         "joined_at": gw.clock.now()}
        gw.use_user(uid)
        try:
            referral.invite_apply(gw, uid, code, p.get("mode", "parents"), True)
            now = gw.clock.now()
            for pid, ago, cycle in (("prd_SHAMPOO00001", 27, 30), ("prd_VITAMIND0001", 85, 90), ("prd_CREAM0000001", 10, 45)):
                if pid in gw.products:
                    gw.reorder.append({"product_id": pid, "source": "user_registered",
                                       "last_purchased_at": now - timedelta(days=ago), "cycle_days": cycle,
                                       "auto_order": False})
        finally:
            gw.use_user(me)
    return referral.family_list(gw, me)


def _error(id_: Any, code: int, message: str, data: dict | None = None) -> dict:
    err: dict[str, Any] = {"code": code, "message": message}
    if data is not None:
        err["data"] = data
    return {"jsonrpc": "2.0", "id": id_, "error": err}


def _auth_methods(token: str | None, sms: Callable[[str, str], None]) -> dict[str, Callable[[Gateway, Params], dict]]:
    """로그인한 사용자 본인 정보·휴대폰 확인 (aip_demo/auth.py)"""
    return {
        "auth.me": lambda gw, p: {"user": auth.me(gw, gw.user_id)},
        "auth.consent": lambda gw, p: auth.consent(gw, gw.user_id),
        "auth.phone.start": lambda gw, p: auth.phone_start(gw, gw.user_id, p["phone"], sms),
        "auth.phone.verify": lambda gw, p: auth.phone_verify(gw, gw.user_id, p["code"]),
        "auth.logout": lambda gw, p: auth.logout(gw, token or ""),
        "auth.withdraw": lambda gw, p: _withdraw(gw, p),
        # 앱 "내 정보 > 연결된 AI 비서" (aip_demo/agent_oauth.py)
        "auth.agents.list": lambda gw, p: {"items": agent_oauth.grants_for(gw, gw.user_id)},
        "auth.agents.revoke": lambda gw, p: agent_oauth.revoke_grant(gw, gw.user_id, p["grant_id"]),
        # 비서에게 주는 정보 항목별 켜고 끄기 (동의·철회 시각을 남김)
        "auth.agents.share": lambda gw, p: agent_oauth.set_share(gw, gw.user_id, p["grant_id"], p.get("changes")),
        # 비서별 한도 바꾸기 (연결할 때 고른 값과 같은 선택지)
        "auth.agents.limits": lambda gw, p: {"agent": agent_oauth.set_limits(
            gw, gw.user_id, p["grant_id"], p.get("per_order"), p.get("monthly"), p.get("categories"))},
    }


def _withdraw(gw: Gateway, p: Params) -> dict:
    """앱 "내 정보"의 탈퇴. confirm=true가 있어야 한다. 카카오 연결 끊기·애플 토큰 회수는 다른 스레드에서 한다(실패해도 탈퇴는 끝남)."""
    if p.get("confirm") is not True:
        raise invalid("탈퇴하려면 confirm: true 가 필요합니다.")
    agent_oauth.revoke_user(gw, gw.user_id)  # 연결된 AI 비서도 모두 끊는다
    notify.forget_user(gw, gw.user_id)
    referral.forget_user(gw, gw.user_id)
    missions.forget_user(gw, gw.user_id)  # 사용기 원문을 지운다
    celebrate.forget_user(gw, gw.user_id)
    analytics.forget_user(gw, gw.user_id)  # 가명 키 연결을 끊어 옛 사용 로그를 누구 것인지 모르게
    links = auth.withdraw(gw, gw.user_id, "user_request")
    for provider, subject in links:
        token = auth.take_token(gw, provider, subject)
        if provider == "kakao":
            threading.Thread(target=_quietly, args=(auth.kakao_unlink_remote, subject), daemon=True).start()
        elif provider == "apple" and token:
            threading.Thread(target=_quietly, args=(auth.apple_revoke, token), daemon=True).start()
    return {"ok": True}


def _quietly(fn: Callable, *args) -> None:
    try:
        fn(*args)
    except Exception:
        logging.getLogger("aip.auth").warning("제공자 연결 끊기 실패 (%s)", getattr(fn, "__name__", fn))


def handle(gw: Gateway, msg: Any, user_id: str | None = None, token: str | None = None,
           sms: Callable[[str, str], None] | None = None, allow_demo: bool = True) -> dict:
    """JSON-RPC 요청 하나를 처리해 응답 객체를 돌려준다. user_id가 있으면 그 사용자로 처리한다."""
    if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0" or not isinstance(msg.get("method"), str):
        return _error(msg.get("id") if isinstance(msg, dict) else None, -32600, "Invalid Request")
    id_ = msg.get("id")
    fn = METHODS.get(msg["method"]) or _auth_methods(token, sms or (lambda *_: None)).get(msg["method"])
    if not allow_demo and msg["method"].startswith("demo."):
        fn = None  # 실서비스에서는 데모 조작(검수 승인·시간 넘기기 등)을 막는다
    if fn is None:
        return _error(id_, -32601, "Method not found")
    params = msg.get("params") or {}
    if not isinstance(params, dict):
        return _error(id_, -32602, "INVALID_REQUEST",
                      {"reason": "INVALID_REQUEST", "retryable": False, "message": "params는 객체여야 합니다."})
    with GW_LOCK:
        try:
            if user_id:
                gw.use_user(user_id)
            return {"jsonrpc": "2.0", "id": id_, "result": fn(gw, params)}
        except GatewayError as e:
            return {"jsonrpc": "2.0", "id": id_, "error": e.to_jsonrpc()}
        except (KeyError, TypeError) as e:
            return _error(id_, -32602, "INVALID_REQUEST",
                          {"reason": "INVALID_REQUEST", "retryable": False, "message": f"필수 입력이 없거나 형식이 틀립니다: {e}"})
        finally:
            if user_id and user_id != seed.USER_ID:
                gw.use_user(seed.USER_ID)  # 에이전트(MCP)·데모 도구는 데모 사용자 기준


def _handle_scoped(msg: Any, session: Any, who: str) -> dict:
    """운영자·판매자처럼 토큰으로 주체가 정해지는 JSON-RPC. session이 None이면 PERMISSION_DENIED."""
    if not isinstance(msg, dict) or msg.get("jsonrpc") != "2.0" or not isinstance(msg.get("method"), str):
        return _error(msg.get("id") if isinstance(msg, dict) else None, -32600, "Invalid Request")
    id_ = msg.get("id")
    if session is None:
        return _error(id_, -32000, "PERMISSION_DENIED",
                      {"reason": "PERMISSION_DENIED", "retryable": False, "message": f"{who} 인증이 필요합니다."})
    params = msg.get("params") or {}
    if not isinstance(params, dict):
        return _error(id_, -32602, "INVALID_REQUEST",
                      {"reason": "INVALID_REQUEST", "retryable": False, "message": "params는 객체여야 합니다."})
    try:
        return {"jsonrpc": "2.0", "id": id_, "result": session.call(msg["method"], params)}
    except GatewayError as e:
        return {"jsonrpc": "2.0", "id": id_, "error": e.to_jsonrpc()}
    except KeyError as e:
        if e.args and e.args[0] == msg["method"]:
            return _error(id_, -32601, "Method not found")
        return _error(id_, -32602, "INVALID_REQUEST",
                      {"reason": "INVALID_REQUEST", "retryable": False, "message": f"필수 입력이 없거나 형식이 틀립니다: {e}"})
    except TypeError as e:
        return _error(id_, -32602, "INVALID_REQUEST",
                      {"reason": "INVALID_REQUEST", "retryable": False, "message": f"필수 입력이 없거나 형식이 틀립니다: {e}"})


def handle_admin(gw: Gateway, msg: Any, token: str | None) -> dict:
    """관제 콘솔 JSON-RPC (`POST /admin/rpc`). 운영자 토큰이 없거나 틀리면 PERMISSION_DENIED."""
    op = operator_for(token, gw)
    return _handle_scoped(msg, Admin(gw, op) if op else None, "운영자")


def handle_seller(gw: Gateway, msg: Any, key: str | None) -> dict:
    """판매자 콘솔 JSON-RPC (`POST /seller/rpc`). 판매자 API 키가 없거나 틀리면 PERMISSION_DENIED."""
    sid = seller_for(key, gw)
    return _handle_scoped(msg, Seller(gw, sid) if sid else None, "판매자")


def build_app(gw: Gateway | None = None, mcp: bool = False, store: Store | None | bool = None,
              photo_store: photos.PhotoStore | None | bool = None, limiter: RateLimiter | None = None,
              recognizer: vision.Recognizer | None | bool = None,
              maker_resolver: maker.Resolver | None | bool = None,
              event_store: analytics.EventStore | None = None,
              review_ai: review_check.ClaudeReviewer | None | bool = None,
              space_placer: space_ai.ClaudePlacer | None | bool = None) -> Starlette:
    """store: None이면 환경 변수(AIP_DATABASE_URL, AIP_STATE_FILE)로 고르고, False면 저장하지 않는다.
    photo_store: None이면 환경 변수(AIP_PHOTO_BUCKET, AIP_PHOTO_DIR), False면 사진을 받지 않는다(데모).
    recognizer: None이면 환경 변수(ANTHROPIC_API_KEY), False면 사진 인식을 하지 않는다. 사진 저장소가 있어야 쓴다.
    maker_resolver: None이면 환경 변수(FOODSAFETY_API_KEY, GEMINI_API_KEY), False면 회사 찾기를 하지 않는다."""
    gw = gw or Gateway(extra_products=int(os.environ.get("AIP_DEMO_EXTRA_PRODUCTS", "0") or 0))
    if store is None:
        store = store_from_env()
    persistence = Persistence(gw, store) if store else None
    photo_store = photos.photo_store_from_env() if photo_store is None else (photo_store or None)
    if persistence:
        # 서버가 요청을 받기 전에 불러온다. 읽을 수 없으면 StateError로 멈춘다(덮어쓰지 않음).
        persistence.load_into_gateway()
        if os.environ.get("AIP_USER_AUTH", "").strip() == "required":
            # 실서버(로그인 필수)는 시간 넘기기가 막혀 있다: 데모 때 남은 시계 어긋남을 바로잡는다 (aip_demo/clock_fix.py)
            clock_fix.undo_demo_clock(gw)
    # 설정값은 불러온 상태가 아니라 지금 환경을 따른다
    gw.photos_required = photo_store is not None
    recognizer = (vision.recognizer_from_env() if recognizer is None else (recognizer or None)) if photo_store else None
    maker_resolver = maker.resolver_from_env() if maker_resolver is None else (maker_resolver or None)
    gw.__dict__["maker_lookup_enabled"] = maker_resolver is not None
    gw.__dict__["photo_ai_enabled"] = recognizer is not None
    # 앱 사용 로그 (aip_demo/analytics.py). 관제 통계가 같은 저장소를 읽는다.
    events = event_store or analytics.event_store_from_env()
    analytics.attach(gw, events)  # 저장되는 게이트웨이 상태 밖에 둔다

    async def read_photos(msg: Any, uid: str) -> None:
        """등록 요청이면 처리 전에 사진을 읽어 둔다: 무료 바코드 해독 먼저, 처음 보는 제품일 때만 AI.
        느린 일은 다른 스레드에서 해 다른 요청을 막지 않는다."""
        if photo_store is None or not isinstance(msg, dict):
            return
        target = gw.vision_targets(msg.get("method", ""), msg.get("params") or {}, uid)
        if not target:
            return
        key, items = target
        try:
            images = [(kind, await asyncio.to_thread(photo_store.get, k)) for kind, k in items]
            code = await asyncio.to_thread(vision.decode_barcode, images)
            reading = None
            if recognizer is not None and not (code and gw.gtin_known(code)):
                reading = await asyncio.to_thread(vision.recognize, recognizer, images, categories.known_paths(gw))
        except Exception:  # 인식은 덤이다: 실패해도 등록은 지금처럼 처리한다
            logging.getLogger("aip.vision").exception("사진 인식 실패")
            return
        if code:  # 바코드 해독기가 읽은 번호가 AI가 읽은 번호보다 정확하다
            reading = {**(reading or {}), "gtin": code, "gtin_source": "decoder"}
        gw.vision_put(key, reading)

    reviewer = review_check.reviewer_from_env() if review_ai is None else (review_ai or None)

    async def check_review(msg: Any, uid: str) -> None:
        """사용기 저장 전에 AI 품질 검사를 다른 스레드에서 해 둔다 (실패해도 규칙 점수로 처리)."""
        if reviewer is None or not isinstance(msg, dict) or msg.get("method") != "review.create":
            return
        p = msg.get("params") or {}
        pid, raw = p.get("product_id"), p.get("answers")
        if not isinstance(pid, str) or not isinstance(raw, dict) or pid not in gw.products:
            return
        try:
            a = missions.clean_answers(raw, missions.cfg(gw)["min_chars"])
            result = await asyncio.to_thread(reviewer.check, a, gw.products[pid])
        except Exception:
            return  # 형식 오류는 처리할 때 다시 걸린다
        if result:
            missions._state(gw)
            gw.review_checks[missions.check_key(pid, a)] = result

    placer = space_ai.placer_from_env() if space_placer is None else (space_placer or None)
    gw.__dict__["space_ai_enabled"] = placer is not None
    placing = {"on": False, "seen": None}

    async def place_categories() -> None:
        """응답을 보낸 다음: 분류→방 표에 안 맞는 새 분류를 AI에게 물어 방을 기억해 둔다 (aip_demo/space_ai.py)."""
        if placer is None or placing["on"]:
            return
        # 분류·상품·표·시간(1시간 단위)이 그대로면 다시 볼 것이 없다 (요청마다 상품 전체를 훑지 않게)
        seen = (len(categories.registry(gw)), len(gw.products), gw.current_policy()["version"],
                len(space.ai_picks(gw)), int(gw.clock.now().timestamp() // space.AI_RETRY_SECONDS))
        if seen == placing["seen"]:
            return
        placing["seen"] = seen
        items = space.unplaced(gw, space_ai.BATCH)
        if not items:
            return
        placing["on"] = True
        try:
            picks = await asyncio.to_thread(placer.place, items, space.ai_rooms())
        except Exception:  # 방 고르기는 덤: 실패하면 기본 방, 나중에 다시
            logging.getLogger("aip.space").exception("AI 방 고르기 실패")
            picks = {}
        finally:
            placing["on"] = False
        space.ai_put(gw, [it["category"] for it in items], picks)

    auth_required = os.environ.get("AIP_USER_AUTH", "").strip() == "required"
    gw.require_phone = auth_required  # 실제 로그인 서버에서는 휴대폰 확인 전 등록 불가
    sms = auth.sms_sender_from_env()

    def _user(request: Request) -> tuple[str | None, str | None, JSONResponse | None]:
        """(user_id, token, 거절 응답). 로그인 필수가 아니면 토큰 없는 요청은 데모 사용자."""
        token = _bearer(request)
        uid = auth.user_for_token(gw, token)
        if uid is None and (auth_required or token):
            return None, token, JSONResponse(
                _error(None, -32000, "PERMISSION_DENIED", {"reason": "PERMISSION_DENIED", "retryable": False,
                                                          "message": "로그인이 필요합니다."}), status_code=401)
        return uid or seed.USER_ID, token, None

    def empty_trash() -> None:
        """탈퇴한 사용자의 사진 파일을 저장소에서 지운다 (다른 스레드, 실패하면 다음 기회에 다시)."""
        trash = gw.__dict__.get("photo_trash")
        if not trash or photo_store is None:
            return
        keys = list(trash)
        trash.clear()

        def run():
            for k in keys:
                try:
                    photo_store.delete(k)
                except Exception:
                    gw.__dict__.setdefault("photo_trash", []).append(k)
                    logging.getLogger("aip.photos").warning("탈퇴 사진 삭제 실패, 다음에 다시")
        threading.Thread(target=run, daemon=True).start()

    async def rpc(request: Request) -> JSONResponse:
        try:
            return await _rpc(request)
        finally:
            empty_trash()

    async def _rpc(request: Request) -> JSONResponse:
        uid, token, denied = _user(request)
        if denied:
            return denied
        try:
            msg = json.loads(await request.body())
        except (ValueError, UnicodeDecodeError):
            return JSONResponse(_error(None, -32700, "Parse error"))
        if isinstance(msg, list):  # 배치
            if len(msg) > 20:
                return JSONResponse(_error(None, -32600, "Invalid Request"))
            for m in msg:
                await read_photos(m, uid)
                await check_review(m, uid)
            return JSONResponse([handle(gw, m, uid, token, sms, not auth_required) for m in msg] if msg
                                else _error(None, -32600, "Invalid Request"), background=BackgroundTask(place_categories))
        await read_photos(msg, uid)
        await check_review(msg, uid)
        return JSONResponse(handle(gw, msg, uid, token, sms, not auth_required), background=BackgroundTask(place_categories))

    # ---------------------------------------------------------- 로그인 (aip_demo/auth.py)

    async def policy(_: Request) -> JSONResponse:
        """앱 문구용 운영 정책(리워드 금액 등). 로그인 전에도 읽는다."""
        # 관제 '설정'에서 바꾼 값·기간별 금액까지 반영한 지금 값. 정책에 없는 항목은 기본값으로 채운다.
        op = copy.deepcopy(gw.current_policy()["operational"])
        eff = {k: v for k, v in gw.reward_policy().items() if not k.startswith("_")}
        op["reward"] = {**copy.deepcopy(referral.DEFAULT_PROGRAM), **eff}
        op["fx"] = fx.public_view(gw)  # 나라별 통화 (꺼져 있으면 enabled=false)
        return JSONResponse({"operational": op})

    async def legal_page(request: Request) -> Response:
        """noddot.app/terms·/privacy (Caddy가 /legal/<doc>로 넘김): 관제에서 고친 지금 버전, ?v=N은 지난 버전."""
        v = request.query_params.get("v")
        try:
            with GW_LOCK:
                body = content.page(gw, request.path_params["doc"], int(v) if v and v.isdigit() else None,
                                    request.query_params.get("lang"))
        except GatewayError:
            return HTMLResponse("<p>문서를 찾을 수 없습니다.</p>", status_code=404)
        return HTMLResponse(body, headers={"Cache-Control": "no-cache"})

    async def invite_peek(request: Request) -> JSONResponse:
        """초대 링크를 연 사람에게(로그인 전) 초대한 사람 이름과 리워드만."""
        try:
            with GW_LOCK:
                return JSONResponse(referral.invite_peek(gw, request.path_params["code"]),
                                    headers={"cache-control": "no-store"})
        except GatewayError as e:
            return JSONResponse({"error": e.message}, 404)

    async def kakao_unlink(request: Request) -> JSONResponse:
        """카카오에서 사용자가 연결을 끊었을 때 (카카오 디벨로퍼스 콘솔에 https://api.noddot.app/auth/kakao/unlink 등록).
        예전 방식(어드민 키 헤더 + app_id·user_id)과 웹훅 방식(SET, 서명 검증) 둘 다 받는다. 3초 안에 답해야 한다."""
        header = request.headers.get("authorization")
        if header and header.startswith("KakaoAK "):
            if not auth.kakao_admin_ok(header):
                return JSONResponse({"error": "unauthorized"}, status_code=401)
            params = dict(request.query_params)
            if request.method == "POST":
                params.update({k: v for k, v in (await request.form()).items() if isinstance(v, str)})
            app_id = os.environ.get("KAKAO_APP_ID", "").strip()
            if app_id and params.get("app_id") != app_id:
                return JSONResponse({"error": "wrong app"}, status_code=400)
            if params.get("user_id"):
                auth.unlink_provider(gw, "kakao", str(params["user_id"]))
                empty_trash()
            return JSONResponse({"ok": True})
        body = (await request.body()).decode(errors="replace").strip()
        if request.method != "POST" or not body:
            return JSONResponse({"error": "bad request"}, status_code=400)
        try:
            ids = await asyncio.to_thread(auth.kakao_set_unlinked, body)
        except ValueError as e:
            logging.getLogger("aip.auth").warning("카카오 웹훅 검증 실패: %s", e)
            return JSONResponse({"error": "invalid token"}, status_code=400)
        for sid in ids:
            auth.unlink_provider(gw, "kakao", sid)
        empty_trash()
        return JSONResponse({"ok": True}, status_code=202)

    async def auth_providers(_: Request) -> JSONResponse:
        return JSONResponse({"providers": [{"id": p, "name": auth.PROVIDER_NAMES[p]}
                                           for p in auth.PROVIDERS if auth.configured(p)]})

    async def auth_start(request: Request):
        provider = request.path_params["provider"]
        redirect = request.query_params.get("redirect", "")
        if provider not in auth.PROVIDERS or not auth.configured(provider):
            return JSONResponse({"error": {"reason": "NOT_FOUND", "message": "쓸 수 없는 로그인 방법입니다."}}, 404)
        if not auth.allowed_redirect(redirect):
            return JSONResponse({"error": {"reason": "INVALID_REQUEST", "message": "돌아갈 앱 주소가 허용 목록에 없습니다."}}, 400)
        return RedirectResponse(auth.authorize_url(provider, auth.make_state(gw, provider, redirect)), 302)

    async def auth_callback(request: Request):
        provider = request.path_params["provider"]
        q = dict(request.query_params)
        if request.method == "POST":  # 애플은 form_post
            q.update({k: v for k, v in (await request.form()).items() if isinstance(v, str)})
        try:
            redirect = auth.read_state(gw, provider, q.get("state", ""))
        except GatewayError as e:
            return JSONResponse({"error": {"reason": "INVALID_REQUEST", "message": e.message}}, 400)

        def back(**params) -> RedirectResponse:
            sep = "&" if "?" in redirect else "?"
            return RedirectResponse(redirect + sep + urllib.parse.urlencode(params), 303)
        if q.get("error") or not q.get("code"):
            return back(login_error="로그인을 취소했거나 실패했어요.")
        try:
            ident = await asyncio.to_thread(auth.fetch_identity, provider, q["code"], q.get("state", ""))
            uid = auth.sign_in(gw, ident)
        except GatewayError as e:
            return back(login_error=e.message, login_reason=e.reason)  # 앱은 ACCOUNT_SUSPENDED면 이용 제한 안내 화면
        except Exception:  # noqa: BLE001 - 제공자 응답 이상
            logging.getLogger("aip.auth").exception("%s 로그인 실패", provider)
            return back(login_error="로그인 중 문제가 생겼어요. 다시 해 주세요.")
        return back(login_code=auth.issue_login_code(gw, uid))

    async def auth_exchange(request: Request) -> JSONResponse:
        try:
            body = json.loads(await request.body())
            return JSONResponse(auth.exchange(gw, body.get("login_code", ""), request.headers.get("x-device-id")))
        except (ValueError, AttributeError):
            return JSONResponse({"error": {"reason": "INVALID_REQUEST", "message": "login_code가 필요합니다."}}, 400)
        except GatewayError as e:
            return JSONResponse({"error": {"reason": e.reason, "message": e.message}}, 400)

    def _bearer(request: Request) -> str | None:
        auth = request.headers.get("authorization", "")
        return auth.removeprefix("Bearer ").strip() if auth.startswith("Bearer ") else None

    async def find_makers(msg: Any, token: str | None) -> None:
        """admin.maker.lookup이면 회사 찾기(외부 API, 느림)를 다른 스레드에서 먼저 해 둔다. 권한은 reviewer."""
        if maker_resolver is None or not isinstance(msg, dict) or msg.get("method") != "admin.maker.lookup":
            return
        op = operator_for(token, gw)
        params = msg.get("params") if isinstance(msg.get("params"), dict) else {}
        asked = [x for k in ("gtins", "brand_keys") if isinstance(params.get(k), list) for x in params[k]]
        if not op or "reviewer" not in op["roles"] or not asked:
            return
        targets = maker_admin.lookup_targets(gw, asked, bool(params.get("force")))
        maker_admin.maker_put(gw, await resolve_all(targets, "회사 찾기 실패"))

    async def resolve_all(targets: list[str], fail: str) -> list[dict]:
        """바코드는 번호로, 바코드 없는 묶음(brand:...)은 포장 글자(제품명·판매원·품목보고번호 등)로 찾는다."""
        results = []
        for t in targets:
            try:
                if maker_admin.is_brand_key(t):
                    clues = maker_admin.clues_for(gw, t)
                    results.append(await asyncio.to_thread(maker_resolver.resolve_product, t, clues))
                else:
                    results.append(await asyncio.to_thread(maker_resolver.resolve, t))
            except Exception:  # 찾기는 덤: 실패한 것은 다음에 다시
                logging.getLogger("aip.maker").exception(fail)
        return results

    auto_running = {"on": False}

    async def auto_find_makers() -> None:
        """검수 승인·제조사 후보 조회 뒤 (응답을 보낸 다음): 기준 가구 수를 넘은 묶음 중 회사를 아직 안 찾은 바코드를
        자동으로 찾아 둔다. 찾기만 하고, 확정·입점 제안은 운영자가 한다."""
        if maker_resolver is None or auto_running["on"]:
            return
        auto_running["on"] = True
        try:
            results = await resolve_all(maker_admin.auto_lookup_targets(gw), "자동 회사 찾기 실패")
            if results:
                maker_admin.maker_put(gw, results)
                logging.getLogger("aip.maker").info("자동 회사 찾기 %d개", len(results))
        finally:
            auto_running["on"] = False

    async def reread_photos(msg: Any, token: str | None) -> None:
        """admin.review.recognize면 검수 대기 등록의 사진을 다른 스레드에서 다시 읽어 둔다 (사진 AI를 켜기 전에 올라온 것)."""
        if recognizer is None or photo_store is None or not isinstance(msg, dict) \
                or msg.get("method") != "admin.review.recognize":
            return
        op = operator_for(token, gw)
        params = msg.get("params") if isinstance(msg.get("params"), dict) else {}
        if not op or "reviewer" not in op["roles"]:
            return
        target = gw.review_vision_targets(str(params.get("registration_id", "")))
        if not target:
            return
        key, items = target
        try:
            images = [(kind, await asyncio.to_thread(photo_store.get, k)) for kind, k in items]
            reading = await asyncio.to_thread(vision.recognize, recognizer, images, categories.known_paths(gw))
        except Exception:
            logging.getLogger("aip.vision").exception("검수 사진 다시 읽기 실패")
            return
        if reading:
            gw.vision_put(key, reading)

    def _scoped(handler: Callable[[Gateway, Any, str | None], dict], lookup: Callable[[str | None], Any]):
        async def endpoint(request: Request) -> JSONResponse:
            token = _bearer(request)
            try:
                msg = json.loads(await request.body())
            except (ValueError, UnicodeDecodeError):
                return JSONResponse(_error(None, -32700, "Parse error"))
            if handler is handle_admin:
                await find_makers(msg, token)
                await reread_photos(msg, token)
            res = handler(gw, msg, token)
            after = None
            if handler is handle_admin and isinstance(msg, dict) and "result" in res \
                    and msg.get("method") in ("admin.review.decide", "admin.maker.candidates"):
                after = BackgroundTasks()
                after.add_task(auto_find_makers)
                after.add_task(place_categories)
            return JSONResponse(res, status_code=401 if lookup(token) is None and "error" in res else 200,
                                background=after)
        return endpoint

    async def operator_login(request: Request) -> JSONResponse:
        """관제 운영자 로그인: {operator_id, code(인증 앱 6자리)} → {token, expires_in, operator}."""
        try:
            body = json.loads(await request.body())
            return JSONResponse(accounts.login(gw, str(body.get("operator_id", "")), str(body.get("code", ""))))
        except (ValueError, AttributeError):
            return JSONResponse({"error": {"reason": "INVALID_REQUEST", "message": "operator_id와 code가 필요합니다."}}, 400)
        except GatewayError as e:
            return JSONResponse({"error": {"reason": e.reason, "message": e.message}},
                                429 if e.reason == "RATE_LIMITED" else 401)

    async def operator_logout(request: Request) -> JSONResponse:
        return JSONResponse(accounts.logout(gw, _bearer(request)))

    # ---------------------------------------------------------- 판매자 스스로 가입·로그인 (aip_demo/seller_signup.py)

    def _signup_error(e: GatewayError) -> JSONResponse:
        code = {"RATE_LIMITED": 429, "PERMISSION_DENIED": 401, "NOT_FOUND": 404, "CONFLICT": 409,
                "MAIL_NOT_CONFIGURED": 503, "MAIL_FAILED": 502}.get(e.reason, 400)
        return JSONResponse({"error": {"reason": e.reason, "message": e.message}}, code)

    async def _body(request: Request) -> dict:
        try:
            body = json.loads(await request.body())
        except (ValueError, UnicodeDecodeError):
            body = None
        if not isinstance(body, dict):
            raise GatewayError("INVALID_REQUEST", "JSON 객체를 보내 주세요.")
        return body

    async def seller_invite(request: Request) -> JSONResponse:
        """제안 링크 요약 {invite} → 회사·제품별 등록 가구 수 (로그인 없이, 개인 정보 없음)."""
        try:
            body = await _body(request)
            return JSONResponse(seller_signup.invite_summary(gw, str(body.get("invite", ""))))
        except GatewayError as e:
            return _signup_error(e)

    async def seller_start(request: Request) -> JSONResponse:
        """{email, invite?} → 가입·로그인 메일 링크. 메일이 설정 안 된 데모·로컬에서는 dev_link로 링크를 돌려준다."""
        outbox: list[tuple[str, str, str]] = []
        try:
            body = await _body(request)
            # 실제 도메인에 올린 서버(AIP_PUBLIC_API가 https)는 로그인 켜기 전이라도 링크를 응답에 넣지 않는다:
            # 메일을 실제로 받은 사람만 가입·로그인할 수 있어야 한다.
            deployed = accounts.production() or os.environ.get("AIP_PUBLIC_API", "").startswith("https://")
            if deployed and not mailer.configured():
                raise GatewayError("MAIL_NOT_CONFIGURED", "메일 발송이 아직 준비되지 않았습니다. 운영팀에 문의해 주세요.")
            out = seller_signup.start(gw, str(body.get("email", "")), body.get("invite") or None,
                                      lambda to, subj, text: outbox.append((to, subj, text)))
            if mailer.configured():
                try:
                    await asyncio.to_thread(mailer.send, *outbox[0])
                except Exception:
                    logging.getLogger("aip.mail").exception("메일 보내기 실패")
                    raise GatewayError("MAIL_FAILED", "메일을 보내지 못했습니다. 잠시 뒤 다시 시도해 주세요.", retryable=True)
            elif outbox:
                out["dev_link"] = outbox[0][2].split("\n\n")[1]
            return JSONResponse(out)
        except GatewayError as e:
            return _signup_error(e)

    async def seller_verify(request: Request) -> JSONResponse:
        try:
            body = await _body(request)
            return JSONResponse(seller_signup.verify(gw, str(body.get("token", ""))))
        except GatewayError as e:
            return _signup_error(e)

    async def seller_business(request: Request) -> JSONResponse:
        try:
            body = await _body(request)
            brn = "".join(ch for ch in str(body.get("brn", "")) if ch.isdigit())
            check = await asyncio.to_thread(nts.status, brn) if seller_signup.brn_ok(brn) else None
            return JSONResponse(seller_signup.business(gw, str(body.get("ticket", "")), body, check))
        except GatewayError as e:
            return _signup_error(e)

    async def seller_otp(request: Request) -> JSONResponse:
        try:
            body = await _body(request)
            return JSONResponse(seller_signup.otp(gw, str(body.get("ticket", "")), str(body.get("code", ""))))
        except GatewayError as e:
            return _signup_error(e)

    async def seller_logout(request: Request) -> JSONResponse:
        return JSONResponse(seller_signup.logout(gw, _bearer(request)))

    async def upload(request: Request) -> JSONResponse:
        """사진 한 장 받기: 본문은 사진 바이트, Content-Type은 image/jpeg·png·webp. 응답 {upload_ref, width, height}."""
        def fail(status: int, reason: str, message: str) -> JSONResponse:
            return JSONResponse({"error": {"reason": reason, "message": message}}, status_code=status)
        if photo_store is None:
            return fail(404, "NOT_AVAILABLE", "이 서버는 사진을 받지 않습니다(데모).")
        uid, _, denied = _user(request)
        if denied:
            return denied
        ctype = request.headers.get("content-type", "").split(";")[0].strip().lower()
        if ctype not in photos.ALLOWED_TYPES:
            return fail(415, "INVALID_REQUEST", "JPEG, PNG, WebP 사진만 받습니다.")
        limit = photos.max_bytes()
        if int(request.headers.get("content-length") or 0) > limit:
            return fail(413, "INVALID_REQUEST", "사진이 너무 큽니다.")
        body = bytearray()
        async for chunk in request.stream():
            body += chunk
            if len(body) > limit:
                return fail(413, "INVALID_REQUEST", "사진이 너무 큽니다.")
        try:
            data, phash, w, h = await asyncio.to_thread(photos.clean, bytes(body))
        except photos.PhotoRejected as e:
            return fail(400, "INVALID_REQUEST", str(e))
        try:  # 앱이 알려 주는 기기 시간대(분). 사진에 시간대가 없을 때만 쓴다
            tz = int(request.headers.get("x-tz-offset") or "")
        except ValueError:
            tz = None
        shot_at = photos.taken_at(bytes(body), tz)  # 저장본은 EXIF를 지우므로 원본에서 촬영 시각만 읽어 둔다
        ref = new_id("upl")
        key = photos.key_for(ref, gw.clock.now())
        await asyncio.to_thread(photo_store.put, key, data)
        return JSONResponse(gw.photo_received(uid, key, phash, w, h, upload_ref=ref, taken_at=shot_at))

    async def admin_photo(request: Request) -> Response:
        """관제 검수: 사용자가 올린 사진 한 장을 운영자에게 보여 준다 (바코드 없는 등록은 사진을 보고 확정).
        운영자 토큰이 있어야 한다."""
        op = operator_for(_bearer(request), gw)
        if op is None:
            return JSONResponse({"error": {"reason": "PERMISSION_DENIED", "message": "운영자 로그인이 필요합니다."}}, 401)
        if photo_store is None:
            return JSONResponse({"error": {"reason": "NOT_AVAILABLE", "message": "이 서버는 사진을 받지 않습니다(데모)."}}, 404)
        ref = request.path_params["upload_ref"]
        with GW_LOCK:
            u = (gw.uploads.get(ref) or {}).copy()
        if not u.get("key"):
            return JSONResponse({"error": {"reason": "NOT_FOUND", "message": "사진을 찾을 수 없습니다."}}, 404)
        try:
            data = await asyncio.to_thread(photo_store.get, u["key"])
        except Exception:  # noqa: BLE001  (지운 사진: 탈퇴·보관 기간 정리)
            return JSONResponse({"error": {"reason": "NOT_FOUND", "message": "사진이 지워졌습니다."}}, 404)
        return Response(data, media_type="image/jpeg", headers={"cache-control": "private, max-age=300"})

    async def health(_: Request) -> JSONResponse:
        """감시(uptime) 확인용. 저장이 계속 실패하면 503."""
        state = persistence.health() if persistence else None
        ok = state is None or state["ok"]
        return JSONResponse({"ok": ok, "persisted": persistence is not None, "state": state,
                             "photos": photo_store is not None, "photo_ai": recognizer is not None,
                             "maker_lookup": maker_resolver is not None,
                             "login_required": auth_required,
                             # 앱 점검·강제 업데이트 (환경 AIP_MAINTENANCE=안내 문구, AIP_MIN_APP_VERSION=1.2.0)
                             "app": {"maintenance": os.environ.get("AIP_MAINTENANCE", "").strip() or None,
                                     "min_version": os.environ.get("AIP_MIN_APP_VERSION", "").strip() or None},
                             "methods": sorted(METHODS)}, status_code=200 if ok else 503)

    async def events_in(request: Request) -> JSONResponse:
        """앱 사용 로그 묶음 받기 (aip_demo/analytics.py). 로그인했으면 가명 키, 아니면 앱 실행마다 바뀌는 임시 번호만.
        IP·기기 정보 헤더는 저장하지 않는다."""
        token = _bearer(request)
        uid = auth.user_for_token(gw, token) if token else None
        if uid is None and not auth_required and not token:
            uid = seed.USER_ID  # 로그인 없는 데모 서버
        try:
            body = json.loads(await request.body())
        except (ValueError, UnicodeDecodeError):
            return JSONResponse({"error": {"reason": "INVALID_REQUEST", "message": "JSON이 아닙니다."}}, status_code=400)
        try:
            with GW_LOCK:
                rows, dropped = analytics.prepare(gw, body, uid)
        except GatewayError as e:
            return JSONResponse({"error": {"reason": e.reason, "message": e.message}}, status_code=400)
        if rows:
            await asyncio.to_thread(events.add, rows)
        return JSONResponse({"accepted": len(rows), "dropped": dropped})

    async def _cleanup_loop():
        """보관 기간 정리: 한 시간마다 오래된 사용 로그와 결정이 끝난 원본 사진을 지운다."""
        while True:
            await asyncio.sleep(float(os.environ.get("AIP_CLEANUP_INTERVAL", "3600") or 3600))
            try:
                await asyncio.to_thread(cleanup_once)
            except Exception:  # noqa: BLE001
                log.exception("보관 기간 정리 실패")

    def cleanup_once() -> dict:
        with GW_LOCK:
            keys = analytics.photos_due(gw) if photo_store is not None else []
        failed = []
        for k in keys:
            try:
                photo_store.delete(k)
            except Exception:  # noqa: BLE001
                failed.append(k)
        if failed:
            with GW_LOCK:
                gw.__dict__.setdefault("photo_trash", []).extend(failed)  # 다음 요청 때 다시 지운다
        purged = analytics.purge_old(gw, events)
        with GW_LOCK:
            phones = auth.purge_withdrawn_phones(gw)
        if keys or purged or phones:
            log.info("보관 기간 정리: 사진 %d장, 사용 로그 %d건, 탈퇴 휴대폰 해시 %d건 삭제", len(keys) - len(failed), purged, phones)
        return {"photos_deleted": len(keys) - len(failed), "events_purged": purged, "phones_purged": phones}


    async def _notify_loop():
        """재구매 알림: 5분마다 확인해서 각자 알림 시간에 하루 한 번 보낸다(aip_demo/notify.py)."""
        while True:
            await asyncio.sleep(float(os.environ.get("AIP_NOTIFY_INTERVAL", "300") or 300))
            try:
                await asyncio.to_thread(_notify_once)
            except Exception:  # noqa: BLE001
                log.exception("재구매 알림 실패")

    def _fx_once():
        """환율: 하루 한 번. 받는 동안(네트워크)은 잠그지 않고, 저장할 때만 잠근다."""
        with GW_LOCK:
            if not fx.due(gw):
                return
        got = {}
        for url in fx.urls():
            try:
                got[url] = fx._get_json(url)
            except Exception as e:  # noqa: BLE001
                got[url] = e

        def fetch(url):
            v = got[url]
            if isinstance(v, Exception):
                raise v
            return v
        with GW_LOCK:
            fx.refresh(gw, fetch=fetch)

    def _notify_once():
        if os.environ.get("AIP_FX", "1") != "0":
            try:
                _fx_once()
            except Exception:  # noqa: BLE001
                log.exception("환율 받기 실패")
        with GW_LOCK:
            out = notify.run_due(gw)
        if out["notifications"]:
            log.info("재구매 알림: 사용자 %d명, 알림 %d개, 푸시 %d", out["users"], out["notifications"], out["pushed"])

    @contextlib.asynccontextmanager
    async def lifespan(app):
        async with contextlib.AsyncExitStack() as stack:
            if mcp_lifespan:
                await stack.enter_async_context(mcp_lifespan(app))
            task = None
            if persistence:
                persistence.save_now()  # 처음 시작한 상태도 바로 남긴다
                task = asyncio.create_task(persistence.run(float(os.environ.get("AIP_STATE_INTERVAL", "2") or 2)))
            notifier = None
            if os.environ.get("AIP_NOTIFY", "1") != "0":
                notifier = asyncio.create_task(_notify_loop())
            cleaner = asyncio.create_task(_cleanup_loop())
            try:
                yield
            finally:
                cleaner.cancel()
                with contextlib.suppress(asyncio.CancelledError):
                    await cleaner
                if notifier:
                    notifier.cancel()
                    with contextlib.suppress(asyncio.CancelledError):
                        await notifier
                if task:
                    task.cancel()
                    with contextlib.suppress(asyncio.CancelledError):
                        await task
                    persistence.save_now()  # 배포·재시작 직전 마지막 저장

    async def offer_optout(request: Request) -> HTMLResponse:
        """입점 제안 메일의 수신 거부. GET은 확인 화면(메일 보안 검사기가 링크를 열어도 거부되지 않게), POST가 실제 거부."""
        from . import maker_offer

        def page(body: str, status: int = 200) -> HTMLResponse:
            return HTMLResponse(body, status, headers={"cache-control": "no-store", "x-frame-options": "DENY",
                                                       "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; "
                                                       "form-action 'self'; frame-ancestors 'none'"})
        if request.method == "POST":
            form = urllib.parse.parse_qs((await request.body())[:4096].decode("utf-8", "replace"))
            token = (form.get("t") or [""])[0]
        else:
            token = request.query_params.get("t", "")
        with GW_LOCK:
            o = maker_offer.optout_find(gw, token)
            if o is None:
                return page(agent_oauth.message_page("링크가 맞지 않아요", "수신 거부 링크를 다시 확인해 주세요."), 404)
            if request.method == "POST":
                maker_offer.optout(gw, token)
                return page(agent_oauth.message_page("수신 거부했어요",
                                                     f"{o['company']}에는 nod. 입점 제안을 다시 보내지 않습니다."))
        t = html.escape(token, quote=True)
        return page(agent_oauth._page("수신 거부", (
            f"<h1>입점 제안 수신 거부</h1><div class=\"note\">{html.escape(o['company'])}에 nod. 입점 제안을 더 보내지 않습니다. "
            "이미 받은 제안 링크도 닫힙니다.</div>"
            f"<form method=\"post\" action=\"/offer/optout\"><input type=\"hidden\" name=\"t\" value=\"{t}\">"
            "<button type=\"submit\">수신 거부</button></form>")))

    routes = [Route("/rpc", rpc, methods=["POST"]), Route("/upload", upload, methods=["POST"]),
              Route("/events", events_in, methods=["POST"]),
              Route("/policy", policy, methods=["GET"]),
              Route("/legal/{doc}", legal_page, methods=["GET"]),
              Route("/auth/providers", auth_providers, methods=["GET"]),
              Route("/auth/exchange", auth_exchange, methods=["POST"]),
              Route("/auth/kakao/unlink", kakao_unlink, methods=["GET", "POST"]),
              Route("/auth/{provider}/start", auth_start, methods=["GET"]),
              Route("/auth/{provider}/callback", auth_callback, methods=["GET", "POST"]), 
              Route("/auth/operator/login", operator_login, methods=["POST"]),
              Route("/auth/operator/logout", operator_logout, methods=["POST"]),
              Route("/auth/seller/invite", seller_invite, methods=["POST"]),
              Route("/auth/seller/start", seller_start, methods=["POST"]),
              Route("/auth/seller/verify", seller_verify, methods=["POST"]),
              Route("/auth/seller/business", seller_business, methods=["POST"]),
              Route("/auth/seller/otp", seller_otp, methods=["POST"]),
              Route("/auth/seller/logout", seller_logout, methods=["POST"]),
              Route("/offer/optout", offer_optout, methods=["GET", "POST"]),
              Route("/invite/{code}", invite_peek, methods=["GET"]),
              Route("/admin/photo/{upload_ref}", admin_photo, methods=["GET"]),
              Route("/admin/rpc", _scoped(handle_admin, lambda t: operator_for(t, gw)), methods=["POST"]),
              Route("/seller/rpc", _scoped(handle_seller, lambda k: seller_for(k, gw)), methods=["POST"]),
              Route("/", health, methods=["GET"])]
    mcp_lifespan = None
    if mcp:
        # 에이전트용 MCP(streamable HTTP)를 같은 프로세스·같은 게이트웨이로 `/mcp`에 붙인다.
        # 공개 서버에서는 데모 조작 도구(demo_*)를 기본으로 숨긴다 (AIP_MCP_DEMO_CONTROLS=1이면 노출).
        from mcp.server.transport_security import TransportSecuritySettings

        from .server import build_server
        server = build_server(gw, demo_controls=os.environ.get("AIP_MCP_DEMO_CONTROLS", "0") == "1")
        hosts = [h.strip() for h in os.environ.get("AIP_ALLOWED_HOSTS", "").split(",") if h.strip()]
        security = (TransportSecuritySettings(enable_dns_rebinding_protection=True, allowed_hosts=hosts,
                                              allowed_origins=[f"https://{h}" for h in hosts])
                    if hosts else TransportSecuritySettings(enable_dns_rebinding_protection=False))
        mcp_app = server.streamable_http_app(streamable_http_path="/mcp", transport_security=security)
        if agent_oauth.enabled():
            routes += _agent_oauth_routes(gw)
        routes += list(mcp_app.routes)
        mcp_lifespan = mcp_app.router.lifespan_context

    # 앱(웹 빌드 포함)이 다른 주소에서 부른다. AIP_CORS_ORIGINS(쉼표 구분)가 없으면 데모처럼 모든 출처 허용.
    origins = [o.strip() for o in os.environ.get("AIP_CORS_ORIGINS", "").split(",") if o.strip()] or ["*"]
    app = Starlette(
        routes=routes,
        lifespan=lifespan,
        middleware=[Middleware(CORSMiddleware, allow_origins=origins, allow_methods=["POST", "GET", "DELETE"],
                               allow_headers=["content-type", "authorization", "x-device-id", "mcp-session-id", "mcp-protocol-version"],
                               expose_headers=["mcp-session-id", "www-authenticate"]),
                    Middleware(ProtectMiddleware, limiter=limiter),
                    Middleware(AgentAuthMiddleware, gw=gw, on=mcp and agent_oauth.enabled())],
    )
    app.state.cleanup = cleanup_once  # 테스트·운영 도구에서 바로 돌릴 수 있게
    return app


# ---------------------------------------------------------------- AI 비서 연결 (/mcp OAuth, aip_demo/agent_oauth.py)

def _agent_oauth_routes(gw: Gateway) -> list[Route]:
    """인증 서버(MCP SDK 처리기 + 우리 저장소)와 연결 화면. AIP_AGENT_OAUTH=1 또는 로그인 켠 서버에서만."""
    from mcp.server.auth.routes import build_metadata, create_auth_routes, create_protected_resource_routes
    from mcp.server.auth.settings import ClientRegistrationOptions, RevocationOptions
    from pydantic import AnyHttpUrl

    provider = agent_oauth.NodOAuthProvider(gw)
    reg = ClientRegistrationOptions(enabled=True, valid_scopes=[agent_oauth.SCOPE], default_scopes=[agent_oauth.SCOPE])
    rev = RevocationOptions(enabled=True)
    issuer = AnyHttpUrl(agent_oauth.issuer())
    sdk = create_auth_routes(provider, issuer_url=issuer, client_registration_options=reg, revocation_options=rev)
    meta = build_metadata(issuer, None, reg, rev).model_dump(mode="json", exclude_none=True)
    meta.update(agent_oauth.metadata_extra())

    async def as_metadata(request: Request) -> JSONResponse:
        return JSONResponse(meta, headers={"access-control-allow-origin": "*", "cache-control": "public, max-age=3600"})

    prm = create_protected_resource_routes(resource_url=AnyHttpUrl(agent_oauth.resource_url()), authorization_servers=[issuer],
                                           scopes_supported=[agent_oauth.SCOPE], resource_name="nod.")

    def page(body: str, status: int = 200) -> HTMLResponse:
        return HTMLResponse(body, status, headers={"cache-control": "no-store", "x-frame-options": "DENY",
                                                   "content-security-policy": "default-src 'none'; style-src 'unsafe-inline'; "
                                                   "form-action 'self' https: http://localhost:* http://127.0.0.1:*; frame-ancestors 'none'"})

    async def consent(request: Request):
        q = request.query_params
        rid = q.get("req", "")
        try:
            p = agent_oauth.pending(gw, rid)
            client = await provider.get_client(p["client_id"])
            if client is None:
                raise invalid("알 수 없는 AI 비서입니다. 비서에서 다시 연결해 주세요.")
            if q.get("login_code"):
                agent_oauth.attach_user(gw, rid, q["login_code"])
                return RedirectResponse(f"/oauth/consent?req={urllib.parse.quote(rid)}", 303)  # 주소에서 코드 지우기
            if q.get("demo") == "1" and not accounts.production():
                p["user_id"] = seed.USER_ID
            if not p["user_id"]:
                providers = [x for x in auth.PROVIDERS if auth.configured(x)]
                return page(agent_oauth.login_page(rid, client, p["redirect_uri"], providers,
                                                   demo=not accounts.production(), error=q.get("login_error")))
            u = gw.users.get(p["user_id"]) or {}
            if u.get("status") != "active":
                return page(agent_oauth.message_page("연결할 수 없어요", "이용할 수 없는 계정입니다."), 403)
            if accounts.production() and not u.get("phone_hash"):
                return page(agent_oauth.message_page("휴대폰 확인이 필요해요",
                                                     "nod. 앱에서 휴대폰 확인을 마친 뒤 AI 비서에서 다시 연결해 주세요."), 403)
            return page(agent_oauth.consent_page(rid, p, client, agent_oauth.who_label(gw, p["user_id"])))
        except GatewayError as e:
            return page(agent_oauth.message_page("연결할 수 없어요", e.message), 400)

    async def consent_post(request: Request):
        form = await request.form()
        rid, csrf = str(form.get("req", "")), str(form.get("csrf", ""))
        try:
            p = agent_oauth.pending(gw, rid)
            if form.get("action") == "deny":
                return RedirectResponse(agent_oauth.deny(gw, rid, csrf), 303)
            client = await provider.get_client(p["client_id"])
            if client is None:
                raise invalid("알 수 없는 AI 비서입니다.")
            data = {"per_order": form.get("per_order", ""), "monthly": form.get("monthly", ""),
                    "categories": [str(x) for x in form.getlist("categories")],
                    "share": [str(x) for x in form.getlist("share")]}
            try:
                limits = agent_oauth.parse_limits(data)
            except GatewayError as e:
                return page(agent_oauth.consent_page(rid, p, client, agent_oauth.who_label(gw, p["user_id"] or ""),
                                                     error=e.message), 400)
            return RedirectResponse(agent_oauth.approve(gw, rid, csrf, limits, client), 303)
        except GatewayError as e:
            return page(agent_oauth.message_page("연결할 수 없어요", e.message), 400)

    return [Route("/.well-known/oauth-authorization-server", as_metadata, methods=["GET", "OPTIONS"]),
            *prm, *[r for r in sdk if r.path != "/.well-known/oauth-authorization-server"],
            Route("/oauth/consent", consent, methods=["GET"]),
            Route("/oauth/consent", consent_post, methods=["POST"])]


class AgentAuthMiddleware:
    """/mcp 요청의 Bearer 토큰 → 연결(grant)을 이번 요청에 붙인다. 토큰 없이 로그인이 필요한 도구를 부르면 401로
    비서에게 연결(OAuth)을 시작하게 한다. 검색·상세·판매 조건 도구는 로그인 없이 된다."""

    def __init__(self, app, gw: Gateway, on: bool):
        self.app, self.gw, self.on = app, gw, on

    async def __call__(self, scope, receive, send):
        if not self.on or scope["type"] != "http" or scope["path"].rstrip("/") != "/mcp" or scope["method"] == "OPTIONS":
            return await self.app(scope, receive, send)
        headers = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
        authz = headers.get("authorization", "")
        meta = agent_oauth.resource_metadata_url()
        if authz.startswith("Bearer "):
            with GW_LOCK:
                g = agent_oauth.grant_for_token(self.gw, authz[7:].strip())
            if g is None:
                return await _unauthorized(send, f'Bearer error="invalid_token", resource_metadata="{meta}"',
                                           "연결이 끝났거나 토큰이 올바르지 않습니다. 다시 연결해 주세요.")
            agent_oauth.CURRENT.set(g)
            return await self.app(scope, receive, send)
        if scope["method"] != "POST":
            return await self.app(scope, receive, send)
        chunks, more = [], True
        while more:
            m = await receive()
            chunks.append(m.get("body", b""))
            more = m.get("more_body", False)
        body = b"".join(chunks)
        if _needs_login(body):
            return await _unauthorized(send, f'Bearer resource_metadata="{meta}", scope="{agent_oauth.SCOPE}"',
                                       "이 도구는 nod. 계정 연결이 필요합니다.")
        sent = False

        async def replay():
            nonlocal sent
            if not sent:
                sent = True
                return {"type": "http.request", "body": body, "more_body": False}
            return await receive()
        return await self.app(scope, replay, send)


def _needs_login(body: bytes) -> bool:
    try:
        msg = json.loads(body)
    except ValueError:
        return False
    msgs = msg if isinstance(msg, list) else [msg]
    for m in msgs:
        if isinstance(m, dict) and m.get("method") == "tools/call":
            name = (m.get("params") or {}).get("name") if isinstance(m.get("params"), dict) else None
            if name not in agent_oauth.PUBLIC_TOOLS:
                return True
    return False


async def _unauthorized(send, www: str, message: str) -> None:
    body = json.dumps({"jsonrpc": "2.0", "id": None, "error": {"code": -32001, "message": "UNAUTHORIZED", "data": {
        "reason": "PERMISSION_DENIED", "retryable": False, "message": message,
        "next_actions": [{"type": "reconnect_user"}]}}}, ensure_ascii=False).encode()
    await send({"type": "http.response.start", "status": 401, "headers": [
        (b"content-type", b"application/json; charset=utf-8"), (b"www-authenticate", www.encode()),
        (b"content-length", str(len(body)).encode())]})
    await send({"type": "http.response.body", "body": body})
