"""게이트웨이 코어 (데모, 메모리 저장소).

스펙 v0.1의 에이전트 메서드를 그대로 구현한다. 전송 계층(MCP, JSON-RPC)과 분리되어 있어
테스트에서 직접 부를 수 있다. 실제 결제·배송은 없고, 운영·판매자·사용자 앱 쪽 행동은
`*_demo` 메서드로 흉내 낸다.
"""
from __future__ import annotations

import copy
import difflib
import re
import threading
import hashlib
import json
import secrets
from dataclasses import dataclass, field
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Callable

from . import categories, photos, schemas, seed

SPEC_VERSION = "0.2"
KST = timezone(timedelta(hours=9))
CURRENCY = "KRW"
POLICY_PATH = Path(__file__).with_name("fee-policy.demo.json")
CANCELLABLE = {"created", "paid", "proxy_queued", "proxy_purchased"}
SHIPPED_OR_LATER = {"shipped", "delivered", "confirmed", "disputed", "settled"}


# ---------------------------------------------------------------- 공통 도구


# 게이트웨이는 메모리 한 덩어리다. MCP 도구는 SDK가 다른 스레드에서 돌리므로, 사용자 전환·상태 저장과 겹치지 않게
# 이 잠금 안에서만 사용자를 바꿔 끼운다 (rpc_http.handle, server._result, store.dump).
GW_LOCK = threading.RLock()

def reorder_due(r: dict) -> "date | None":
    """재구매 항목이 떨어질 날(KST): 지난번 + 주기, 미뤘으면(snooze_until) 미룬 날. 주기가 없으면 None."""
    if not r.get("cycle_days"):
        return None
    due = (r["last_purchased_at"] + timedelta(days=r["cycle_days"])).astimezone(KST).date()
    snooze = r.get("snooze_until")
    if snooze and date.fromisoformat(snooze) > due:
        due = date.fromisoformat(snooze)
    return due


class Clock:
    """현재 시각. 데모에서 시간을 앞당길 수 있다."""

    def __init__(self, start: datetime | None = None):
        self._base = start or datetime.now(timezone.utc)
        self._real_start = datetime.now(timezone.utc)
        self._frozen = start is not None
        self.offset = timedelta(0)

    def now(self) -> datetime:
        if self._frozen:
            return self._base + self.offset
        return datetime.now(timezone.utc) + self.offset

    def advance(self, seconds: int) -> None:
        self.offset += timedelta(seconds=seconds)


def ts(dt: datetime) -> str:
    return dt.astimezone(KST).isoformat(timespec="seconds")


def money(amount: int) -> dict:
    return {"amount": int(amount), "currency": CURRENCY}


def new_id(prefix: str) -> str:
    alphabet = "ABCDEFGHJKMNPQRSTVWXYZ0123456789"
    return prefix + "_" + "".join(secrets.choice(alphabet) for _ in range(16))


class GatewayError(Exception):
    """스펙 errors.md의 ErrorData를 담는 오류."""

    def __init__(self, reason: str, message: str, *, retryable: bool = False,
                 next_actions: list[dict] | None = None):
        super().__init__(message)
        self.reason = reason
        self.message = message
        self.retryable = retryable
        self.next_actions = next_actions or []

    @property
    def code(self) -> int:
        return -32602 if self.reason == "INVALID_REQUEST" else -32000

    def data(self) -> dict:
        d = {"reason": self.reason, "retryable": self.retryable, "message": self.message}
        if self.next_actions:
            d["next_actions"] = self.next_actions
        return d

    def to_jsonrpc(self) -> dict:
        return {"code": self.code, "message": self.reason, "data": self.data()}


def invalid(message: str) -> GatewayError:
    return GatewayError("INVALID_REQUEST", message)


def not_found(message: str) -> GatewayError:
    return GatewayError("NOT_FOUND", message)


# ---------------------------------------------------------------- 내부 상태

@dataclass
class OfferState:
    offer_id: str
    product_id: str
    fulfillment_type: str
    item: int
    shipping: int
    ship_days: tuple[int, int]
    stock: int | None  # None = 역주문(재고 모름)
    seller_id: str | None = None
    sponsored: bool = False
    status: str = "active"
    reserved: int = 0
    checked_at: datetime | None = None

    @property
    def available(self) -> int | None:
        return None if self.stock is None else max(self.stock - self.reserved, 0)


@dataclass
class HoldState:
    hold_id: str
    offer_id: str
    product_id: str
    agent_id: str
    quantity: int
    total: int
    item_cost: int
    fee_policy_version: str
    expires_at: datetime
    status: str = "active"


@dataclass
class OrderState:
    order_id: str
    hold_id: str
    offer_id: str
    product_id: str
    agent_id: str
    fulfillment_type: str
    seller_id: str | None
    quantity: int
    total: int
    item_cost: int
    fee_policy_version: str
    created_at: datetime
    status: str = "created"
    events: list[dict] = field(default_factory=list)
    tracking: dict | None = None
    auto_confirm_at: datetime | None = None
    proxy_cost: int | None = None
    settlement: dict | None = None
    seller_response: dict | None = None  # 반품 요청에 대한 판매자 응답 (거절하면 관제가 중재)
    proxy: dict = field(default_factory=dict)  # 역주문: 담당자, 구매 기록(판매처·실제 금액·외부 주문 번호·영수증)


# ---------------------------------------------------------------- 게이트웨이

class Gateway:
    def __init__(self, clock: Clock | None = None, agent_id: str = seed.AGENT_ID,
                 user_id: str = seed.USER_ID, policy: dict | None = None, extra_products: int = 0):
        self.clock = clock or Clock()
        self.agent_id = agent_id
        self.user_id = user_id
        self.blocked_agents: set[str] = set()
        started = self.clock.now()

        self.policies: list[dict] = []
        self.policy_meta: dict[str, dict] = {}
        self.set_fee_policy(policy or json.loads(POLICY_PATH.read_text(encoding="utf-8")))

        self.sellers = {
            sid: {**s, "joined_at": started - timedelta(days=s["joined_days_ago"])}
            for sid, s in seed.SELLERS.items()
        }
        self.products = {p["product_id"]: copy.deepcopy(p) for p in seed.PRODUCTS}
        # 대량 데이터 시험용 합성 상품 (기본 0)
        self.products.update({p["product_id"]: p for p in seed.synthetic_products(extra_products)})
        self.product_updated_at: dict[str, datetime] = {}
        self.admin_jobs: list[dict] = []
        self.admin_job_undo: dict[str, list] = {}  # 일괄 작업 되돌리기 정보 (작업 ID → 상품별 이전 상태)
        self.seller_jobs: dict[str, list[dict]] = {}  # 판매자 대량 등록 기록
        self.offers: dict[str, OfferState] = {}
        for o in seed.OFFERS:
            self.offers[o["offer_id"]] = OfferState(
                offer_id=o["offer_id"], product_id=o["product_id"],
                fulfillment_type=o["fulfillment_type"], item=o["item"], shipping=o["shipping"],
                ship_days=o["ship_days"], stock=o["stock"], seller_id=o.get("seller_id"),
                sponsored=o.get("sponsored", False),
                # 역주문 조건은 판매처 가격을 주기적으로 긁어 온 시각
                checked_at=started - timedelta(hours=2) if o["stock"] is None else None,
            )
        self.reorder = [
            {**r, "last_purchased_at": started - timedelta(days=r.pop("last_purchased_days_ago"))}
            for r in copy.deepcopy(seed.REORDER)
        ]
        self.mandate = {
            **seed.MANDATE,
            "mandate_id": seed.MANDATE_ID,
            "agent_id": agent_id,
            "status": "active",
            "first_purchase_from_seller_requires_confirmation": False,
            "expires_at": started + timedelta(days=seed.MANDATE["valid_days"]),
            "spent_this_month": 0,
        }
        self.bought_from_sellers: set[str] = set()
        # 사용자별 상태: 요청마다 use_user()가 self.user_id·self.reorder·self.mandate를 그 사용자 것으로 바꿔 끼운다
        self.reorders: dict[str, list] = {user_id: self.reorder}
        self.mandates: dict[str, dict] = {user_id: self.mandate}
        # 상품 등록과 리워드 (사용자 앱)
        self.first_registrant = dict(seed.FIRST_REGISTRANTS)
        self.registrations: dict[str, dict] = {}
        self.rewards: list[dict] = []
        for r in self.reorder:
            rid = new_id("reg")
            self.registrations[rid] = {
                "registration_id": rid, "user_id": user_id, "status": "approved",
                "product_id": r["product_id"], "is_first_registrant": False,
                "images": [{"upload_ref": "upl_SEEDPHOTO01", "kind": "front"}],
                "reward": {"status": "none"},
                "created_at": r["last_purchased_at"], "updated_at": r["last_purchased_at"],
            }
        # 받은 사진 (aip_demo/photos.py, POST /upload): upload_ref → 주인·저장 위치·지각 해시
        self.uploads: dict[str, dict] = {}
        self.photos_required = False  # 사진 저장소가 있으면 True: 받은 사진의 upload_ref만 등록에 쓸 수 있다
        self.require_phone = False  # 실제 로그인 서버면 True: 휴대폰 확인을 마친 사용자만 등록
        self.holds: dict[str, HoldState] = {}
        self.orders: dict[str, OrderState] = {}
        self.confirmations: dict[str, dict] = {}
        self._idem: dict[tuple, tuple[str, Any]] = {}
        self.audit: list[dict] = []
        # 관제 콘솔이 다루는 상태 (admin.py)
        self.users: dict[str, dict] = {
            uid: {"user_id": uid, "status": "active", **info} for uid, info in seed.USERS.items()}
        self.claims: dict[str, dict] = {}
        self.blocks: list[dict] = []
        self.admin_audit: list[dict] = []
        # 역주문: 가입하지 않은 판매처와 운영팀이 손으로 확인한 가격 (spec/v0.2/proxy.md)
        self.proxy_stores = {s["store_id"]: {**copy.deepcopy(s), "seller_id": None, "note": None,
                                             "updated_at": started} for s in seed.PROXY_STORES}
        self.proxy_sources = {
            p["source_id"]: {"source_id": p["source_id"], "store_id": p["store_id"], "product_id": p["product_id"],
                             "item": p["item"], "shipping": p["shipping"], "available": True,
                             "checked_at": started - timedelta(hours=p["hours_ago"]), "checked_by": "opr_ALICE00001"}
            for p in seed.PROXY_SOURCES}
        self._seed_ops_scenario(started)
        self._seed_proxy_scenario(started)

    # ------------------------------------------------------------ 정책

    def use_user(self, user_id: str) -> None:
        """이번 요청의 사용자로 바꾼다. 요청은 이벤트 루프 한 스레드에서 차례로 처리되므로 겹치지 않는다."""
        if user_id not in self.users:
            raise GatewayError("PERMISSION_DENIED", "없는 사용자입니다.")
        self.user_id = user_id
        self.reorder = self.reorders.setdefault(user_id, [])
        if user_id not in self.mandates:
            # 새로 가입한 사용자: 한도 0원(모든 구매는 사용자 확인)으로 시작. 내 정보 > 결제 한도에서 정한다.
            self.mandates[user_id] = {
                "mandate_id": new_id("mdt"), "agent_id": self.agent_id, "status": "active",
                "per_order": 0, "monthly": 0, "allowed_categories": [], "valid_days": 365,
                "first_purchase_from_seller_requires_confirmation": True, "spent_this_month": 0,
                "expires_at": self.clock.now() + timedelta(days=365),
            }
        self.mandate = self.mandates[user_id]

    def set_fee_policy(self, policy: dict, status: str = "approved", proposed_by: str | None = None) -> dict:
        """정책 버전을 추가한다. 데모 도구는 바로 승인, 관제 콘솔은 제안(pending_approval) 후 다른 운영자가 승인.
        승인된 버전만 적용되고, 새 홀드부터 새 버전이 쓰인다."""
        schemas.check("fee-policy", policy)
        referral.check_periods(policy)
        from . import space  # space가 gateway를 불러 쓰므로 여기서
        space.check_policy(policy)
        if any(p["version"] == policy["version"] for p in self.policies):
            raise invalid(f"이미 있는 정책 버전입니다: {policy['version']}")
        self.policies.append(copy.deepcopy(policy))
        self.policy_meta[policy["version"]] = {
            "status": status, "proposed_by": proposed_by or policy.get("approved_by", "system"),
            "proposed_at": self.clock.now(), "decided_by": policy.get("approved_by") if status == "approved" else None,
            "decided_at": self.clock.now() if status == "approved" else None, "note": None}
        return {"version": policy["version"], "effective_from": policy["effective_from"]}

    def approved_policies(self) -> list[dict]:
        return [p for p in self.policies if self.policy_meta[p["version"]]["status"] == "approved"]

    def current_policy(self) -> dict:
        now = self.clock.now()
        approved = self.approved_policies()
        effective = [p for p in approved if datetime.fromisoformat(p["effective_from"]) <= now]
        if not effective:
            effective = approved[:1]
        # 같은 시각이면 나중에 들어온 버전 (관제 설정은 지금 시각으로 바로 새 버전을 만든다)
        return max(reversed(effective), key=lambda p: datetime.fromisoformat(p["effective_from"]))

    def policy(self, version: str) -> dict:
        return next(p for p in self.policies if p["version"] == version)

    def reward_policy(self, at: datetime | None = None) -> dict:
        """지금(또는 at) 적용되는 리워드 설정값: 정책 버전의 기본값 위에 그 시각의 기간별 금액을 얹는다.
        "_version"·"_period"에 어디서 온 값인지 적는다."""
        return referral.effective_reward(self.current_policy(), at or self.clock.now())

    # ------------------------------------------------------------ 공통 처리

    def _guard(self) -> None:
        if self.agent_id in self.blocked_agents:
            raise GatewayError("AGENT_BLOCKED", "관제에서 차단된 에이전트입니다.")
        self._sweep()

    def _sweep(self) -> None:
        """시간이 지나서 일어나는 전환: 홀드 만료, 확인 요청 만료, 자동 구매 확정."""
        now = self.clock.now()
        for h in self.holds.values():
            if h.status == "active" and h.expires_at <= now:
                h.status = "expired"
                self._unreserve(h)
        for c in self.confirmations.values():
            if c["status"] == "pending" and self.holds[c["hold_id"]].status != "active":
                c["status"] = "expired"
        for r in self.rewards:
            if r["status"] == "pending" and r["available_at"] <= now:
                u = self.users.get(r["user_id"]) or {}
                if u.get("reward_hold") or u.get("status") == "suspended":
                    continue  # 관제 '회원 관리'에서 보류했거나 정지된 회원: 풀릴 때까지 대기
                r["status"] = "granted"
        if not getattr(self, "_barcode_optional_migrated", False):
            self._barcode_optional_migrated = True
            for r in self.registrations.values():
                if (r["status"] == "needs_photo" and r.get("requested_photos") == ["barcode"]
                        and not r.get("barcode") and any(i.get("kind") == "front" for i in r["images"])):
                    r["status"] = "pending_review"
                    r.pop("requested_photos", None)
                    r.setdefault("signals", []).append("no_barcode")
        for o in self.orders.values():
            if o.status == "delivered" and o.auto_confirm_at and o.auto_confirm_at <= now:
                self._move(o, "confirmed", "자동 구매 확정")
                self._settle(o)

    def _idempotent(self, method: str, key: str, params: dict, fn: Callable[[], dict],
                    caller: str | None = None) -> dict:
        """같은 키로 다시 보내면 첫 성공 결과를 그대로 돌려준다. 실패는 저장하지 않는다."""
        if not isinstance(key, str) or not 8 <= len(key) <= 128:
            raise invalid("idempotency_key는 8~128자 문자열이어야 합니다.")
        digest = hashlib.sha256(json.dumps(params, sort_keys=True, default=str).encode()).hexdigest()
        slot = (caller or self.agent_id, method, key)
        if slot in self._idem:
            prev_digest, result = self._idem[slot]
            if prev_digest != digest:
                raise GatewayError("IDEMPOTENCY_CONFLICT",
                                   "같은 idempotency_key로 이미 다른 요청이 처리되었습니다. 새 키를 쓰세요.")
            return copy.deepcopy(result)
        result = fn()
        self._idem[slot] = (digest, copy.deepcopy(result))
        self.audit.append({"at": ts(self.clock.now()), "agent_id": None if caller else self.agent_id,
                           "user_id": self.user_id, "method": method, "idempotency_key": key})
        return result

    @staticmethod
    def _envelope(**body) -> dict:
        return {"spec_version": SPEC_VERSION, **body}

    def _move(self, order: OrderState, status: str, note: str | None = None) -> None:
        order.status = status
        ev = {"status": status, "at": ts(self.clock.now())}
        if note:
            ev["note"] = note
        order.events.append(ev)

    def _unreserve(self, hold: HoldState) -> None:
        offer = self.offers[hold.offer_id]
        if offer.stock is not None:
            offer.reserved = max(offer.reserved - hold.quantity, 0)

    def _top_category(self, product_id: str) -> str:
        return self.products[product_id]["category"]["internal"].split("/")[0]

    # ------------------------------------------------------------ 표현 (스키마 모양)

    def offer_view(self, offer: OfferState) -> dict:
        now = self.clock.now()
        today = now.astimezone(KST).date()
        if offer.stock is None:
            stock = {"status": "unknown", "checked_at": ts(offer.checked_at or now)}
        else:
            avail = offer.available
            status = "out_of_stock" if avail == 0 else "low" if avail <= 3 else "in_stock"
            stock = {"status": status, "available_quantity": avail, "checked_at": ts(now)}
        view = {
            "offer_id": offer.offer_id,
            "product_id": offer.product_id,
            "fulfillment_type": offer.fulfillment_type,
            "merchant_of_record": "gateway" if offer.fulfillment_type == "proxy" else "seller",
            "price": {
                "item": money(offer.item),
                "shipping": money(offer.shipping),
                "total": money(offer.item + offer.shipping),
            },
            "delivery_estimate": {
                "earliest": (today + timedelta(days=offer.ship_days[0])).isoformat(),
                "latest": (today + timedelta(days=offer.ship_days[1])).isoformat(),
                "ship_to_region": "KR",
            },
            "stock": stock,
            "status": offer.status,
        }
        if offer.seller_id:
            s = self.sellers[offer.seller_id]
            view["seller"] = {"seller_id": offer.seller_id, "name": s["name"], "trust": s["trust"]}
        if offer.sponsored:
            view["sponsored"] = True
        return view

    def _buyable(self, offer: OfferState) -> bool:
        # 스스로 가입해 관제 확인 전(pending_review)인 판매자의 조건은 손님에게 보이지 않는다
        if offer.seller_id and self.sellers.get(offer.seller_id, {}).get("status", "active") != "active":
            return False
        return (offer.status == "active" and self.products[offer.product_id]["catalog_status"] == "approved"
                and (offer.stock is None or offer.available > 0))

    def _best_offer(self, product_id: str) -> OfferState | None:
        """대표 판매 조건: 살 수 있는 조건 중 배송비 포함 총액이 가장 낮은 것. 광고 여부는 순위에 쓰지 않는다."""
        cands = [o for o in self.offers.values() if o.product_id == product_id and self._buyable(o)]
        return min(cands, key=lambda o: (o.item + o.shipping, o.fulfillment_type != "partner"), default=None)

    def product_view(self, product_id: str, fields: list[str] | None = None) -> dict:
        p = copy.deepcopy(self.products[product_id])
        p["demand"]["updated_at"] = ts(self.clock.now())
        best = self._best_offer(product_id)
        if best:
            p["best_offer"] = self.offer_view(best)
        if fields:
            keep = set(fields) | {"product_id"}
            p = {k: v for k, v in p.items() if k in keep}
        return p

    def hold_view(self, h: HoldState) -> dict:
        return {
            "hold_id": h.hold_id, "offer_id": h.offer_id, "quantity": h.quantity,
            "status": h.status, "price_locked": money(h.total),
            "fee_policy_version": h.fee_policy_version, "expires_at": ts(h.expires_at),
        }

    def order_view(self, o: OrderState) -> dict:
        v = {
            "order_id": o.order_id, "hold_id": o.hold_id, "status": o.status,
            "merchant_of_record": "gateway" if o.fulfillment_type == "proxy" else "seller",
            "fulfillment_type": o.fulfillment_type, "total": money(o.total),
            "fee_policy_version": o.fee_policy_version, "channel": "mcp",
            "created_at": ts(o.created_at), "events": copy.deepcopy(o.events),
        }
        if o.tracking:
            v["tracking"] = dict(o.tracking)
        if o.auto_confirm_at:
            v["auto_confirm_at"] = ts(o.auto_confirm_at)
        return v

    def _own_hold(self, hold_id: str) -> HoldState:
        h = self.holds.get(hold_id)
        if not h or h.agent_id != self.agent_id:
            raise not_found(f"홀드를 찾을 수 없습니다: {hold_id}")
        return h

    def _own_order(self, order_id: str) -> OrderState:
        o = self.orders.get(order_id)
        if not o or o.agent_id != self.agent_id:
            raise not_found(f"주문을 찾을 수 없습니다: {order_id}")
        return o

    # ============================================================ 에이전트 메서드

    def catalog_search(self, query: str | None = None, filters: dict | None = None,
                       fields: list[str] | None = None, limit: int = 10,
                       cursor: str | None = None) -> dict:
        self._guard()
        filters = filters or {}
        unknown = set(filters) - {"category", "brand", "max_total", "available_only"}
        if unknown:
            raise invalid(f"알 수 없는 필터: {sorted(unknown)}")
        if not 1 <= limit <= 50:
            raise invalid("limit은 1~50입니다.")
        tokens = [t.lower() for t in (query or "").split() if t]

        scored = []
        for pid, p in self.products.items():
            if p["catalog_status"] != "approved":
                continue
            if "category" in filters and not p["category"]["internal"].startswith(filters["category"]):
                continue
            if "brand" in filters and p.get("brand") != filters["brand"]:
                continue
            best = self._best_offer(pid)
            if filters.get("available_only") and not best:
                continue
            if "max_total" in filters and (not best or best.item + best.shipping > filters["max_total"]):
                continue
            # 검색 대상은 사람이 만든 정형 정보뿐. seller_text(판매자 문장)는 넣지 않는다.
            hay = " ".join([p["title"], p.get("brand", ""), p["category"]["internal"]]
                           + [str(a["value"]) for a in p["attributes"].values()]).lower()
            score = sum(1 for t in tokens if t in hay)
            if tokens and score == 0:
                continue
            scored.append((score, p["demand"]["verified_owners"], pid))
        scored.sort(reverse=True)

        try:
            start = int(cursor) if cursor else 0
        except ValueError:
            raise invalid("cursor 값이 올바르지 않습니다.")
        page = scored[start:start + limit]
        next_cursor = str(start + limit) if start + limit < len(scored) else None
        matched = {pid for _, _, pid in scored}
        sponsored = [self.offer_view(o) for o in self.offers.values()
                     if o.sponsored and o.product_id in matched and self._buyable(o)]
        return self._envelope(
            results=[self.product_view(pid, fields) for _, _, pid in page],
            sponsored=sponsored,
            next_cursor=next_cursor,
        )

    def catalog_get(self, product_id: str | None = None, gtin: str | None = None,
                    fields: list[str] | None = None) -> dict:
        self._guard()
        if gtin and not product_id:
            product_id = next((pid for pid, p in self.products.items() if gtin in p["gtins"]), None)
        if not product_id or product_id not in self.products \
                or self.products[product_id]["catalog_status"] != "approved":
            raise not_found("상품을 찾을 수 없습니다.")
        return self._envelope(product=self.product_view(product_id, fields))

    def offers_list(self, product_id: str, ship_to_region: str = "KR") -> dict:
        self._guard()
        if product_id not in self.products:
            raise not_found("상품을 찾을 수 없습니다.")
        if ship_to_region != "KR":
            return self._envelope(offers=[])
        if self.products[product_id]["catalog_status"] != "approved":
            return self._envelope(offers=[])
        offers = sorted((o for o in self.offers.values()
                         if o.product_id == product_id and o.status == "active"),
                        key=lambda o: (not self._buyable(o), o.item + o.shipping))
        return self._envelope(offers=[self.offer_view(o) for o in offers])

    def mandate_check(self, amount: int, category: str) -> dict:
        self._guard()
        return self._envelope(mandate=self._mandate_result(amount, category))

    def _mandate_result(self, amount: int, category: str, seller_id: str | None = None) -> dict:
        m = self.mandate
        if m["status"] != "active" or self.clock.now() >= m["expires_at"]:
            raise GatewayError("MANDATE_INVALID", "위임이 만료되었거나 사용자가 철회했습니다.",
                               next_actions=[{"type": "reconnect_user"}])
        remaining = max(m["monthly"] - m["spent_this_month"], 0)
        top = category.split("/")[0]
        if top not in m["allowed_categories"]:
            reason = "category_not_allowed"
        elif amount > m["per_order"]:
            reason = "over_per_order_limit"
        elif amount > remaining:
            reason = "over_monthly_limit"
        elif (seller_id and m["first_purchase_from_seller_requires_confirmation"]
              and seller_id not in self.bought_from_sellers):
            reason = "first_purchase_from_seller"
        else:
            reason = "within_limits"
        return {
            "mandate_id": m["mandate_id"],
            "allowed_without_confirmation": reason == "within_limits",
            "reason": reason,
            "limits": {
                "per_order": money(m["per_order"]),
                "monthly_remaining": money(remaining),
                "allowed_categories": list(m["allowed_categories"]),
            },
            "expires_at": ts(m["expires_at"]),
        }

    def mandate_request_confirmation(self, hold_id: str, message: str, idempotency_key: str) -> dict:
        self._guard()

        def run():
            h = self._own_hold(hold_id)
            if h.status != "active":
                raise GatewayError("HOLD_EXPIRED", "홀드가 활성 상태가 아닙니다.",
                                   next_actions=[{"type": "re_hold"}])
            cid = new_id("cfm")
            self.confirmations[cid] = {"confirmation_id": cid, "hold_id": hold_id,
                                       "status": "pending", "message": message[:500],
                                       "amount": h.total}
            return self._envelope(confirmation=self.confirmation_view(self.confirmations[cid]))

        return self._idempotent("mandate.requestConfirmation", idempotency_key,
                                {"hold_id": hold_id, "message": message}, run)

    def mandate_get_confirmation(self, confirmation_id: str) -> dict:
        self._guard()
        c = self.confirmations.get(confirmation_id)
        if not c or self.holds[c["hold_id"]].agent_id != self.agent_id:
            raise not_found("확인 요청을 찾을 수 없습니다.")
        return self._envelope(confirmation=self.confirmation_view(c))

    def confirmation_view(self, c: dict) -> dict:
        h = self.holds[c["hold_id"]]
        return {"confirmation_id": c["confirmation_id"], "hold_id": c["hold_id"],
                "status": c["status"], "message": c["message"], "amount": money(c["amount"]),
                "product_title": self.products[h.product_id]["title"],
                "expires_at": ts(h.expires_at)}

    def hold_create(self, offer_id: str, quantity: int, idempotency_key: str) -> dict:
        self._guard()

        def run():
            offer = self.offers.get(offer_id)
            if not offer or offer.status != "active" or \
                    self.products[offer.product_id]["catalog_status"] != "approved" or \
                    (offer.seller_id and self.sellers.get(offer.seller_id, {}).get("status", "active") != "active"):
                raise not_found(f"판매 조건을 찾을 수 없습니다: {offer_id}")
            if not 1 <= quantity <= 10:
                raise invalid("수량은 1~10입니다.")
            policy = self.current_policy()
            limit = policy["operational"]["max_active_holds_per_agent"]
            active = [h for h in self.holds.values()
                      if h.agent_id == self.agent_id and h.status == "active"]
            if len(active) >= limit:
                raise GatewayError("HOLD_LIMIT_EXCEEDED",
                                   f"동시 홀드 한도({limit}개)를 넘었습니다. 쓰지 않는 홀드를 해제하세요.",
                                   next_actions=[{"type": "release_holds"}])
            if offer.stock is not None and offer.available < quantity:
                alts = [o.offer_id for o in self.offers.values()
                        if o.product_id == offer.product_id and o.offer_id != offer_id
                        and self._buyable(o)]
                raise GatewayError("OUT_OF_STOCK", "선택한 판매 조건의 재고가 부족합니다.",
                                   next_actions=[{"type": "choose_alternative", "offer_ids": alts}]
                                   if alts else [])
            if offer.stock is not None:
                offer.reserved += quantity
            hid = new_id("hld")
            h = HoldState(
                hold_id=hid, offer_id=offer_id, product_id=offer.product_id,
                agent_id=self.agent_id, quantity=quantity,
                total=offer.item * quantity + offer.shipping, item_cost=offer.item * quantity,
                fee_policy_version=policy["version"],
                expires_at=self.clock.now() + timedelta(seconds=policy["operational"]["hold_ttl_seconds"]),
            )
            self.holds[hid] = h
            return self._envelope(hold=self.hold_view(h))

        return self._idempotent("hold.create", idempotency_key,
                                {"offer_id": offer_id, "quantity": quantity}, run)

    def hold_release(self, hold_id: str) -> dict:
        self._guard()
        h = self._own_hold(hold_id)
        if h.status == "converted":
            raise invalid("이미 주문으로 바뀐 홀드입니다.")
        if h.status == "active":
            h.status = "released"
            self._unreserve(h)
        return self._envelope(hold=self.hold_view(h))

    def order_create(self, hold_id: str, shipping_address_ref: str, payment_ref: str,
                     idempotency_key: str, confirmation_id: str | None = None) -> dict:
        self._guard()
        params = {"hold_id": hold_id, "shipping_address_ref": shipping_address_ref,
                  "payment_ref": payment_ref, "confirmation_id": confirmation_id}

        def run():
            h = self._own_hold(hold_id)
            if h.status == "expired":
                raise GatewayError("HOLD_EXPIRED", "홀드가 만료되었습니다. 다시 잡아 주세요.",
                                   next_actions=[{"type": "re_hold"}])
            if h.status != "active":
                raise invalid(f"홀드 상태가 {h.status}입니다.")
            if shipping_address_ref not in seed.ADDRESS_REFS:
                raise invalid("배송지 참조가 올바르지 않습니다.")
            if payment_ref not in seed.PAYMENT_REFS:
                raise invalid("결제 수단 참조가 올바르지 않습니다.")

            offer = self.offers[h.offer_id]
            check = self._mandate_result(h.total, self.products[h.product_id]["category"]["internal"],
                                         offer.seller_id)
            if not check["allowed_without_confirmation"]:
                c = self.confirmations.get(confirmation_id) if confirmation_id else None
                if c and c["hold_id"] != hold_id:
                    raise invalid("이 홀드에 대한 확인 요청이 아닙니다.")
                if c and c["status"] == "rejected":
                    raise GatewayError("CONFIRMATION_REJECTED", "사용자가 구매를 거절했습니다.")
                if not c or c["status"] != "approved":
                    raise GatewayError(
                        "CONFIRMATION_REQUIRED",
                        f"위임 범위를 넘습니다({check['reason']}). 사용자 앱 확인이 필요합니다."
                        if not c else "사용자 확인을 기다리는 중입니다.",
                        retryable=bool(c),
                        next_actions=[{"type": "request_user_confirmation"}],
                    )
            if seed.PAYMENT_REFS[payment_ref] == "declined":
                raise GatewayError("PAYMENT_DECLINED", "결제가 거절되었습니다. 다른 결제 수단이 필요합니다.",
                                   next_actions=[{"type": "request_user_confirmation"}])

            now = self.clock.now()
            first_sale = not any(x.product_id == h.product_id for x in self.orders.values())
            o = OrderState(
                order_id=new_id("ord"), hold_id=hold_id, offer_id=h.offer_id,
                product_id=h.product_id, agent_id=self.agent_id,
                fulfillment_type=offer.fulfillment_type, seller_id=offer.seller_id,
                quantity=h.quantity, total=h.total, item_cost=h.item_cost,
                fee_policy_version=h.fee_policy_version, created_at=now,
            )
            self._move(o, "created")
            self._move(o, "paid", "PG 에스크로 예치 (데모: 실제 결제 없음)")
            if o.fulfillment_type == "proxy":
                self._move(o, "proxy_queued", "운영팀 대행 주문 대기")
            else:
                offer.stock -= h.quantity  # 예약분을 판매분으로
                offer.reserved -= h.quantity
            h.status = "converted"
            self.mandate["spent_this_month"] += h.total
            self._remember_purchase(h.product_id, now)
            if offer.seller_id:
                self.bought_from_sellers.add(offer.seller_id)
            self.orders[o.order_id] = o
            if first_sale:
                self._grant_reward(h.product_id, "first_order_bonus")
            return self._envelope(order=self.order_view(o))

        return self._idempotent("order.create", idempotency_key, params, run)

    def _remember_purchase(self, product_id: str, at: datetime) -> None:
        for r in self.reorder:
            if r["product_id"] == product_id:
                r["last_purchased_at"] = at
                r.pop("stopped", None)  # 다시 샀으면 목록에 다시
                r.pop("snooze_until", None)
                return
        self.reorder.append({"product_id": product_id, "source": "previous_order",
                             "last_purchased_at": at, "cycle_days": None, "auto_order": False})

    def order_get(self, order_id: str) -> dict:
        self._guard()
        return self._envelope(order=self.order_view(self._own_order(order_id)))

    def order_cancel(self, order_id: str, reason: str, idempotency_key: str) -> dict:
        self._guard()

        def run():
            o = self._own_order(order_id)
            if o.status in SHIPPED_OR_LATER:
                raise GatewayError("NOT_CANCELLABLE", "이미 출고되어 취소할 수 없습니다. 반품을 요청하세요.",
                                   next_actions=[{"type": "request_return"}])
            if o.status not in CANCELLABLE:
                raise invalid(f"주문 상태가 {o.status}라서 취소할 수 없습니다.")
            self._cancel(o, reason)
            return self._envelope(order=self.order_view(o))

        return self._idempotent("order.cancel", idempotency_key,
                                {"order_id": order_id, "reason": reason}, run)

    def _cancel(self, o: OrderState, note: str) -> None:
        if o.fulfillment_type == "partner":
            self.offers[o.offer_id].stock += o.quantity
        if o.agent_id == self.agent_id:
            self.mandate["spent_this_month"] = max(self.mandate["spent_this_month"] - o.total, 0)
        self._move(o, "cancelled", note[:200])
        self._move(o, "refunded", "PG 에스크로 환불 지시")

    def order_request_return(self, order_id: str, reason: str, idempotency_key: str) -> dict:
        self._guard()

        def run():
            o = self._own_order(order_id)
            if o.status != "delivered":
                raise invalid(f"배송 완료 후 구매 확정 전에만 반품을 요청할 수 있습니다 (현재 {o.status}).")
            self._move(o, "disputed", f"반품 요청: {reason[:200]}")
            return self._envelope(order=self.order_view(o))

        return self._idempotent("order.requestReturn", idempotency_key,
                                {"order_id": order_id, "reason": reason}, run)

    def reorder_list(self, due_within_days: int | None = None) -> dict:
        self._guard()
        today = self.clock.now().astimezone(KST).date()
        items = []
        for r in self.reorder:
            if r.get("stopped"):  # 앱에서 "이제 안 써요"
                continue
            item = {
                "product_id": r["product_id"],
                "title": self.products[r["product_id"]]["title"],
                "source": r["source"],
                "last_purchased_at": ts(r["last_purchased_at"]),
                "auto_order": r["auto_order"],
                "category": self.products[r["product_id"]]["category"]["internal"],
            }
            if r.get("cycle_days"):
                due = reorder_due(r)
                item["cycle_days"] = r["cycle_days"]
                item["due_at"] = due.isoformat()
                if due_within_days is not None and due > today + timedelta(days=due_within_days):
                    continue
            elif due_within_days is not None:
                continue
            items.append(item)
        items.sort(key=lambda i: i.get("due_at", "9999"))
        return self._envelope(items=items)

    # ============================================================ 사용자 앱 메서드 (v0.2)
    # 사용자 본인 토큰으로 부르는 메서드. 에이전트에게는 노출하지 않는다.

    def _app(self, method: str, key: str, params: dict, fn: Callable[[], dict]) -> dict:
        self._sweep()
        return self._idempotent(method, key, params, fn, caller=self.user_id)

    def registration_view(self, r: dict) -> dict:
        v = {k: copy.deepcopy(r[k]) for k in
             ("registration_id", "status", "images", "reward")}
        for k in ("product_id", "is_first_registrant", "extracted", "requested_photos",
                  "rejection_reason", "repurchase_intent"):
            if r.get(k) is not None:
                v[k] = copy.deepcopy(r[k])
        nov = self._novelty(r)
        if nov:
            v["novelty"] = nov
            amount = (self.reward_policy().get("first_registration") or {}).get("amount", 0)
            if nov == "likely_first" and amount:
                v["expected_reward"] = money(amount)
        notice = self.fair_notice(r)
        if notice:
            v["notice"] = notice
        v["created_at"] = ts(r["created_at"])
        v["updated_at"] = ts(r["updated_at"])
        return v

    # 공정 이용: 사진 어뷰징으로 보는 신호. 한 달 안에 이런 등록이 abuse_review_after(관제 설정, 기본 3)번이면
    # 그 뒤 새 등록은 모두 사람이 확인한다 (repeat_suspect). 사용자에게는 이유를 대략만 알린다(콕 안내).
    ABUSE_SIGNALS = ("duplicate_photo", "assist_repeat", "photo_not_product")

    @staticmethod
    def fair_notice(r: dict) -> str | None:
        sig = set(r.get("signals") or [])
        if "repeat_suspect" in sig:
            return "repeat_warning"
        if "duplicate_photo" in sig:
            return "photo_seen"
        if "assist_repeat" in sig:
            return "photo_reused"
        return None

    def _repeat_suspect(self, r: dict) -> bool:
        after = self.reward_policy(r["created_at"]).get("abuse_review_after", 3)
        if not after:
            return False
        since = r["created_at"] - timedelta(days=30)
        n = sum(1 for x in self.registrations.values()
                if x["user_id"] == r["user_id"] and x["registration_id"] != r["registration_id"]
                and x["created_at"] >= since and set(x.get("signals") or []) & set(self.ABUSE_SIGNALS))
        return n >= after

    def _log_fair_notice(self, r: dict) -> None:
        """회원에게 간 공정 이용 안내 기록 (관제 회원 상세에서 제한·이의 신청 판단에 씀)."""
        code = self.fair_notice(r)
        u = self.users.get(r["user_id"])
        if not code or u is None:
            return
        log = u.setdefault("fair_notices", [])
        log.append({"at": ts(r["created_at"]), "code": code, "registration_id": r["registration_id"]})
        del log[:-50]

    @staticmethod
    def _name_key(brand: str | None, title: str | None) -> str:
        """같은 제품인지 볼 이름 열쇠: 브랜드+상품명에서 띄어쓰기·기호를 빼고 소문자로."""
        return re.sub(r"[\W_]+", "", f"{brand or ''}{title or ''}".lower())

    @staticmethod
    def _name_tokens(brand: str | None, title: str | None) -> set[str]:
        """이름 낱말 (소문자, 기호 빼고). 'WHITE 120g'과 '화이트 120g'처럼 표기가 달라도 겹치는 낱말로 비교한다."""
        return {t for t in re.split(r"[\W_]+", f"{brand or ''} {title or ''}".lower()) if t}

    @classmethod
    def name_similarity(cls, a: tuple, b: tuple) -> float:
        """두 제품 이름이 같은 제품일 가능성 (0~1). 사진 AI가 같은 제품을 조금씩 다르게 읽어도 잡히게:
        겹치는 낱말 비율(짧은 쪽 기준, 두 낱말 이상 겹칠 때)과 붙인 글자 비슷함 중 큰 값."""
        ta, tb = cls._name_tokens(*a), cls._name_tokens(*b)
        if not ta or not tb:
            return 0.0
        shared = len(ta & tb)
        overlap = shared / min(len(ta), len(tb)) if shared >= 2 else 0.0
        ka, kb = cls._name_key(*a), cls._name_key(*b)
        ratio = difflib.SequenceMatcher(None, ka, kb).ratio() if len(ka) >= 4 and len(kb) >= 4 else 0.0
        return round(max(overlap, ratio), 2)

    SIMILAR_AT = 0.6  # 이 이상이면 "비슷한 상품"으로 검수자에게 보여 주고, 새 상품 승인 전에 확인을 받는다

    def similar_products(self, r: dict, limit: int = 5) -> list[dict]:
        """바코드 없는 등록과 이름이 비슷한 카탈로그 상품 (검수자가 같은 제품인지 고르게).
        mine: 이 등록자가 이미 등록해 승인받은 상품 (같은 사람이 같은 제품을 다시 올린 것)."""
        ex = r.get("extracted") or {}
        me = (ex.get("brand"), ex.get("title"))
        if not (me[0] or me[1]):
            return []
        mine = {x.get("product_id") for x in self.registrations.values()
                if x["user_id"] == r["user_id"] and x["registration_id"] != r["registration_id"]
                and x["status"] == "approved"}
        out = []
        for pid, p in self.products.items():
            if p.get("catalog_status") != "approved":
                continue
            score = self.name_similarity(me, (p.get("brand"), p.get("title")))
            if score >= self.SIMILAR_AT:
                out.append({"product_id": pid, "title": p["title"], "brand": p.get("brand", ""),
                            "score": score, "mine": pid in mine})
        out.sort(key=lambda c: (not c["mine"], -c["score"]))
        return out[:limit]

    def _novelty(self, r: dict) -> str | None:
        """등록 직후 '처음 보는 제품'인지 서버가 판단한다 (앱이 찍자마자 보여 줌).
        first: 확정(최초 등록 리워드 대기 적립됨). known: 이미 있는 제품.
        likely_first: 바코드 없이 사진만 왔고, 카탈로그와 다른 사람의 등록에 같은 이름(브랜드+상품명)이 없다.
            사람 검수 승인 때 확정된다 (같은 제품으로 연결되면 처음이 아님).
        checking: 사진으로 이름을 못 읽었거나 제품 사진인지 의심돼 아직 판단할 수 없다."""
        st = r.get("status")
        if r.get("source") == "seller":
            return None
        if st == "approved":
            return "first" if r.get("is_first_registrant") else "known"
        if st != "pending_review":
            return None
        if {"photo_not_product", "duplicate_photo"} & set(r.get("signals") or []):
            return "checking"
        ex = r.get("extracted") or {}
        gtin = ex.get("gtin") or r.get("barcode")
        if gtin and self._product_by_gtin(gtin):
            return "known"
        key = self._name_key(ex.get("brand"), ex.get("title"))
        if len(key) < 2:
            return "checking"
        me = (ex.get("brand"), ex.get("title"))
        if any(p.get("catalog_status") == "approved"
               and self.name_similarity(me, (p.get("brand"), p.get("title"))) >= self.SIMILAR_AT
               for p in self.products.values()):
            return "known"
        for x in self.registrations.values():  # 먼저 올라와 검수를 기다리는 같은 제품 (내가 전에 올린 것도)
            if (x["registration_id"] != r["registration_id"]
                    and x.get("source") != "seller" and x["created_at"] <= r["created_at"]
                    and x["status"] in ("pending_review", "processing", "needs_photo", "approved")):
                xe = x.get("extracted") or {}
                if (gtin and (xe.get("gtin") or x.get("barcode")) == gtin) or \
                        self.name_similarity(me, (xe.get("brand"), xe.get("title"))) >= self.SIMILAR_AT:
                    return "known"
        return "likely_first"

    def _check_phone(self) -> None:
        if self.require_phone and not self.users.get(self.user_id, {}).get("phone_hash"):
            raise GatewayError("PERMISSION_DENIED", "휴대폰 번호 확인을 먼저 해 주세요. 한 번호에 한 계정만 리워드를 받을 수 있어요.")

    def _check_uploads(self, user_id: str, images: list[dict]) -> None:
        """사진 저장소가 있는 서버에서는 /upload로 받은 그 사용자의 사진만 쓸 수 있다."""
        if not self.photos_required:
            return
        for i in images:
            u = self.uploads.get(i.get("upload_ref"))
            if not u or u["user_id"] != user_id:
                raise invalid(f"받지 않은 사진입니다: {i.get('upload_ref')}. 먼저 /upload로 사진을 올리세요.")

    def photo_received(self, user_id: str, key: str, phash: str, width: int, height: int,
                       upload_ref: str | None = None, taken_at: datetime | None = None) -> dict:
        """POST /upload로 받아 저장한 사진을 기록한다. taken_at = 사진 EXIF의 촬영 시각(없으면 None)."""
        ref = upload_ref or new_id("upl")
        self.uploads[ref] = {"upload_ref": ref, "user_id": user_id, "key": key, "phash": phash,
                             "width": width, "height": height, "created_at": self.clock.now(),
                             "taken_at": taken_at}
        return {"upload_ref": ref, "width": width, "height": height}

    def registration_create(self, images: list[dict], idempotency_key: str,
                            barcode: str | None = None, repurchase_intent: str | None = None) -> dict:
        params = {"images": images, "barcode": barcode, "repurchase_intent": repurchase_intent}

        def run():
            self._check_phone()
            return self._envelope(registration=self.registration_view(
                self._register(self.user_id, images, barcode, repurchase_intent)))

        return self._app("registration.create", idempotency_key, params, run)

    def _register(self, user_id: str, images: list[dict], barcode: str | None,
                  repurchase_intent: str | None, at: datetime | None = None) -> dict:
        """등록 한 건 처리. 사용자 앱 호출과 데모 시나리오(다른 사용자)가 같이 쓴다."""
        if self.users.get(user_id, {}).get("status") == "suspended":
            raise GatewayError("ACCOUNT_SUSPENDED", "이용이 정지된 계정입니다. 고객센터에 문의하세요.")
        if not 1 <= len(images) <= 6:
            raise invalid("사진은 1~6장입니다.")
        if any(i.get("kind") not in {"front", "barcode", "label", "other"} or not i.get("upload_ref")
               for i in images):
            raise invalid("사진마다 upload_ref와 kind(front, barcode, label, other)가 필요합니다.")
        self._check_uploads(user_id, images)
        if repurchase_intent not in (None, "yes", "no", "unknown"):
            raise invalid("repurchase_intent는 yes, no, unknown 중 하나입니다.")
        now = at or self.clock.now()
        policy = self.current_policy()["operational"]
        today = now.astimezone(KST).date()
        todays = [r for r in self.registrations.values()
                  if r["user_id"] == user_id and r["created_at"].astimezone(KST).date() == today]
        missions.check_slot(self, user_id)  # 등록 칸(미션·레벨)이 다 찼으면 사용기로 안내
        limit = self.reward_policy(now).get("daily_registration_limit", 20)
        if len(todays) >= limit:
            raise GatewayError("REGISTRATION_LIMIT_EXCEEDED", f"오늘 등록 한도({limit}개)를 채웠습니다.",
                               next_actions=[{"type": "retry_after", "seconds": 3600}])
        if any(i.get("source") == "assist" for i in images):
            # 찍기 도움(앨범) 등록은 하루 한도를 따로 둔다 (관제 설정 > 리워드 "찍기 도움 하루 한도")
            assist_limit = self.reward_policy(now).get("assist_daily_limit", 20)
            used = sum(1 for r in todays if any(i.get("source") == "assist" for i in r["images"]))
            if used >= assist_limit:
                raise GatewayError("REGISTRATION_LIMIT_EXCEEDED",
                                   f"오늘 앨범으로 등록할 수 있는 한도({assist_limit}개)를 채웠습니다. 카메라로는 계속 찍을 수 있어요.",
                                   next_actions=[{"type": "retry_after", "seconds": 3600}])
            self._check_assist_fresh(images, now)
        seen = barcode or (self.vision_readings.get(self._vision_key(images)) or {}).get("gtin")
        if seen:  # 앱이 읽은 번호, 없으면 사진에서 읽은 번호
            self._check_not_registered(user_id, seen)
        rid = new_id("reg")
        r = {"registration_id": rid, "user_id": user_id, "status": "processing",
             "images": copy.deepcopy(images), "reward": {"status": "none"},
             "repurchase_intent": repurchase_intent, "barcode": barcode,
             "created_at": now, "updated_at": now, "signals": []}
        self.registrations[rid] = r
        self._process_registration(r)
        return r

    def _check_assist_fresh(self, images: list[dict], now: datetime) -> None:
        """찍기 도움(앨범) 사진은 방금 카메라로 찍은 것만 받는다 (관제 설정 "찍기 도움 사진 유효 시간", 0이면 끔).
        촬영 시각은 /upload 때 사진 EXIF에서 읽어 둔 값. 스크린숏·인터넷 이미지·오래된 사진은 시각이 없거나 오래돼 막힌다."""
        minutes = self.reward_policy(now).get("assist_max_age_minutes", 5)
        if not minutes or not self.photos_required:
            return
        for i in images:
            if i.get("source") != "assist":
                continue
            at = (self.uploads.get(i.get("upload_ref")) or {}).get("taken_at")
            if at is None:
                raise GatewayError("PHOTO_NOT_RECENT",
                                   "카메라로 찍은 사진이 아니라서 쓸 수 없어요. 휴대폰 카메라로 방금 찍은 사진을 골라 주세요.")
            age = now - at
            if age > timedelta(minutes=minutes) or age < -timedelta(minutes=2):
                raise GatewayError("PHOTO_NOT_RECENT",
                                   f"찍은 지 {minutes}분이 넘은 사진은 쓸 수 없어요. 휴대폰 카메라로 방금 찍은 사진을 골라 주세요.")

    def _check_not_registered(self, user_id: str, gtin: str, skip: str | None = None) -> None:
        """같은 사람이 같은 상품(바코드)을 이미 등록했으면 막는다. 바코드를 나중에 붙이는 경우(addPhotos)도 같다."""
        pid = self._product_by_gtin(gtin)
        if any(r["user_id"] == user_id and r["registration_id"] != skip
               and r["status"] in ("approved", "pending_review", "processing", "needs_photo")
               and (r.get("product_id") == pid if pid and r.get("product_id") else
                    (r.get("barcode") or (r.get("extracted") or {}).get("gtin")) == gtin)
               for r in self.registrations.values()):
            raise GatewayError("ALREADY_REGISTERED", "이미 등록한 상품입니다.")

    def registration_add_photos(self, registration_id: str, images: list[dict], idempotency_key: str,
                                barcode: str | None = None) -> dict:
        def run():
            r = self._own_registration(registration_id)
            # 바코드 없이 검수를 기다리는 등록에도 나중에 바코드를 더할 수 있다 (더하면 바로 다시 판정)
            if not (r["status"] == "needs_photo" or (r["status"] == "pending_review" and not r.get("barcode"))):
                raise invalid(f"사진을 더 받을 수 없는 상태입니다 ({r['status']}).")
            # 카메라로 바코드만 읽은 경우는 사진 없이 번호만 온다 (앞면 사진은 이미 받음)
            if not images and not barcode:
                raise invalid("사진이나 바코드 번호가 필요합니다.")
            if len(images) > 6 or any(i.get("kind") not in {"front", "barcode", "label", "other"} or not i.get("upload_ref")
                                      for i in images):
                raise invalid("사진은 최대 6장, 사진마다 upload_ref와 kind가 필요합니다.")
            self._check_uploads(r["user_id"], images)
            if barcode:
                self._check_not_registered(r["user_id"], barcode, skip=r["registration_id"])
            r["images"] = (r["images"] + copy.deepcopy(images))[:6]
            if barcode:
                r["barcode"] = barcode
            r["status"] = "processing"
            r.pop("requested_photos", None)
            self._process_registration(r)
            return self._envelope(registration=self.registration_view(r))

        return self._app("registration.addPhotos", idempotency_key,
                         {"registration_id": registration_id, "images": images, "barcode": barcode}, run)

    def registration_set_intent(self, registration_id: str, repurchase_intent: str, idempotency_key: str) -> dict:
        """등록한 뒤 "다 쓰면 다시 살지"를 바꾼다. 이미 승인된 등록이면 상품의 재구매 의향 비율도 고친다."""
        def run():
            if repurchase_intent not in ("yes", "no", "unknown"):
                raise invalid("repurchase_intent는 yes, no, unknown 중 하나입니다.")
            r = self._own_registration(registration_id)
            if r["status"] == "rejected":
                raise invalid("등록하지 못한 제품은 바꿀 수 없습니다.")
            old = r.get("repurchase_intent")
            if old != repurchase_intent:
                if r["status"] == "approved" and r.get("source") != "seller":
                    self._count_intent(self.products[r["product_id"]]["demand"], old, -1)
                    self._count_intent(self.products[r["product_id"]]["demand"], repurchase_intent, +1)
                r["repurchase_intent"] = repurchase_intent
                r["updated_at"] = self.clock.now()
            return self._envelope(registration=self.registration_view(r))

        return self._app("registration.setIntent", idempotency_key,
                         {"registration_id": registration_id, "repurchase_intent": repurchase_intent}, run)

    @staticmethod
    def _count_intent(d: dict, intent: str | None, step: int) -> None:
        """상품 수요의 재구매 의향 응답 수·비율에 한 사람의 답(yes/no)을 더하거나(+1) 뺀다(-1)."""
        if intent not in ("yes", "no"):
            return
        n = d.get("repurchase_intent_responses", 0)
        yes = round(d.get("repurchase_intent_ratio", 0) * n) + (step if intent == "yes" else 0)
        n = max(0, n + step)
        d["repurchase_intent_responses"] = n
        d["repurchase_intent_ratio"] = round(max(0, min(yes, n)) / n, 2) if n else 0

    def registration_get(self, registration_id: str) -> dict:
        self._sweep()
        return self._envelope(registration=self.registration_view(self._own_registration(registration_id)))

    def registration_list(self, status: str | None = None) -> dict:
        self._sweep()
        regs = sorted((r for r in self.registrations.values()
                       if r["user_id"] == self.user_id and (not status or r["status"] == status)),
                      key=lambda r: r["created_at"], reverse=True)
        return self._envelope(registrations=[self.registration_view(r) for r in regs], next_cursor=None)

    def _own_registration(self, registration_id: str) -> dict:
        r = self.registrations.get(registration_id)
        if not r or r["user_id"] != self.user_id:
            raise not_found("등록을 찾을 수 없습니다.")
        return r

    # ------------------------------------------------ 사진 인식 (aip_demo/vision.py)
    # 인식기(API 클라이언트)는 저장되는 게이트웨이 상태에 두지 않는다. HTTP 계층이 요청 처리 전에
    # vision_targets로 읽을 사진을 받아 인식하고, 결과(dict)를 vision_put으로 넣어 둔다.

    @staticmethod
    def _vision_key(images: list[dict]) -> str:
        return "|".join(sorted(str(i.get("upload_ref")) for i in images))

    def vision_targets(self, method: str, params: dict, user_id: str) -> tuple[str, list[tuple[str, str]]] | None:
        """(결과 키, [(사진 종류, 저장소 키)]) 또는 None(인식이 필요 없음)."""
        if not isinstance(params, dict):
            return None
        images, barcode = params.get("images"), params.get("barcode")
        if method == "registration.addPhotos":
            r = self.registrations.get(params.get("registration_id"))
            if not r or r["user_id"] != user_id or r["status"] != "needs_photo" or not isinstance(images, list):
                return None
            images, barcode = (r["images"] + images)[:6], barcode or r.get("barcode")
        elif method != "registration.create":
            return None
        if not isinstance(images, list) or not 1 <= len(images) <= 6 or not all(isinstance(i, dict) for i in images):
            return None
        if barcode and self.gtin_known(barcode):
            return None  # 이미 아는 바코드: 사진을 읽을 필요가 없다
        targets = []
        for i in images:
            u = self.uploads.get(i.get("upload_ref"))
            if not u or u["user_id"] != user_id or not u.get("key"):
                return None  # 받지 않았거나 지운 사진: 등록 처리에서 거절된다
            targets.append((i.get("kind", "other"), u["key"]))
        key = self._vision_key(images)
        return None if key in self.vision_readings else (key, targets)

    def review_vision_targets(self, registration_id: str) -> tuple[str, list[tuple[str, str]]] | None:
        """검수 대기 등록의 사진을 다시 읽을 때 (사진 AI를 켜기 전에 올라온 등록). 이미 읽었으면 None."""
        r = self.registrations.get(registration_id)
        if not r or r["status"] != "pending_review" or r.get("vision", {}).get("title"):
            return None
        targets = []
        for i in r["images"]:
            u = self.uploads.get(i.get("upload_ref"))
            if not u or not u.get("key"):
                return None
            targets.append((i.get("kind", "other"), u["key"]))
        key = self._vision_key(r["images"])
        return None if (self.vision_readings.get(key) or {}).get("title") else (key, targets)

    def refill_from_vision(self, r: dict) -> bool:
        """검수 대기 등록에 사진 인식 결과를 붙이고, 비어 있는 상품명·브랜드·분류를 채운다."""
        v = self._apply_vision(r)
        if not v or not v.get("title"):
            return False
        ex = r.setdefault("extracted", {})
        gtin = r.get("barcode") or ex.get("gtin")
        if not ex.get("title"):
            filled = self._extracted_from_vision(v, gtin)
            ex.update({k: x for k, x in filled.items() if x or k not in ex})
        if v.get("is_product") is False and "photo_not_product" not in r.setdefault("signals", []):
            r["signals"].append("photo_not_product")
        return True

    def gtin_known(self, gtin: str) -> bool:
        return bool(self._product_by_gtin(gtin)) or gtin in seed.BARCODE_DB

    def vision_put(self, key: str, reading: dict | None) -> None:
        if reading is None:
            return
        self.vision_readings[key] = reading
        while len(self.vision_readings) > 500:  # 오래된 것부터 버린다 (등록에는 따로 남는다)
            self.vision_readings.pop(next(iter(self.vision_readings)))

    @property
    def vision_readings(self) -> dict:
        return self.__dict__.setdefault("_vision_readings", {})  # 예전 저장 상태에도 없을 수 있다

    def _apply_vision(self, r: dict) -> dict | None:
        """이 등록의 사진 인식 결과를 붙이고, 앱이 바코드를 못 보냈으면 사진에서 읽은 번호를 쓴다."""
        v = self.vision_readings.get(self._vision_key(r["images"]))
        if not v:
            return None
        r["vision"] = copy.deepcopy(v)
        if v.get("gtin") and not r.get("barcode"):
            r["barcode"] = v["gtin"]
            r["barcode_source"] = "photo_ai"
        return v

    def _product_by_gtin(self, gtin: str) -> str | None:
        return next((pid for pid, p in self.products.items()
                     if gtin in p["gtins"] and p["catalog_status"] == "approved"), None)

    def _process_registration(self, r: dict) -> None:
        """바코드 조회 → 기존 상품 연결 또는 새 상품 생성, 자동 분류 신뢰도에 따라 검수로."""
        r["updated_at"] = self.clock.now()
        v = self._apply_vision(r)
        gtin = r.get("barcode")
        signals = self._risk_signals(r)
        if v and v.get("gtin") and gtin and v["gtin"] != gtin:
            signals.append("barcode_mismatch")  # 앱이 읽은 번호와 사진의 번호가 다름
        if v and v.get("is_product") is False:
            signals.append("photo_not_product")
        if self._repeat_suspect(r):
            signals.append("repeat_suspect")
        r["signals"] = signals
        self._log_fair_notice(r)
        if "duplicate_photo" in signals:
            # 다른 계정이 이미 쓴 사진 (받은 사진은 지각 해시, 데모 참조값은 upload_ref 비교)
            r["status"] = "rejected"
            r["rejection_reason"] = "duplicate_photo"
            return
        if "photo_not_product" in signals:
            if v.get("title"):
                r["extracted"] = self._extracted_from_vision(v, gtin)
            r["status"] = "pending_review"  # 사람이 보고 거절한다 (자동 거절하지 않음)
            return
        if not gtin:
            # 바코드는 선택이다 (박스가 없으면 바코드도 없다). 앞면 사진이 있으면 사람이 사진을 보고
            # 상품·브랜드(제조사)를 확정한다. 자동 승인은 하지 않는다: 리워드는 검수 승인 뒤.
            if v and v.get("title"):
                r["extracted"] = self._extracted_from_vision(v, None)
            if any(i.get("kind") == "front" for i in r["images"]):
                if "no_barcode" not in r["signals"]:
                    r["signals"].append("no_barcode")
                r["status"] = "pending_review"
            else:
                r["status"] = "needs_photo"
                r["requested_photos"] = ["front"]
            return
        pid = self._product_by_gtin(gtin)
        if pid:
            p = self.products[pid]
            r["extracted"] = {"gtin": gtin, "title": p["title"], "brand": p.get("brand", ""),
                              "category": copy.deepcopy(p["category"])}
            if {"gtin_burst", "barcode_mismatch", "gallery_photo", "repeat_suspect", "assist_repeat", "similar_photo"} & set(signals):
                r["status"] = "pending_review"
                return
            self._approve_registration(r, pid, first=False)
            return
        info = seed.BARCODE_DB.get(gtin)
        if not info:
            if not v or not v.get("title"):
                r["extracted"] = {"gtin": gtin}
                r["status"] = "pending_review"
                return
            # 바코드 DB에 없는 새 상품: 사진에서 읽은 값으로 검수 화면을 채운다.
            r["extracted"] = self._extracted_from_vision(v, gtin)
            op = self.current_policy()["operational"]
            if (op.get("photo_ai_auto_approve", False) and not signals
                    and r["extracted"]["category"]["confidence"] >= op.get("category_auto_approve_confidence", 0.85)):
                self._create_product_from(r)
            else:
                r["status"] = "pending_review"
            return
        r["extracted"] = {"gtin": gtin, **copy.deepcopy(info)}
        threshold = self.current_policy()["operational"].get("category_auto_approve_confidence", 0.85)
        if info["category"]["confidence"] >= threshold and not {"gtin_burst", "gallery_photo", "repeat_suspect", "assist_repeat", "similar_photo"} & set(signals):
            self._create_product_from(r)
        else:
            r["status"] = "pending_review"

    @staticmethod
    def _extracted_from_vision(v: dict, gtin: str | None) -> dict:
        ex = {"gtin": gtin, "title": v.get("title") or "", "brand": v.get("brand") or "",
              "manufacturer": v.get("manufacturer") or "", "package": copy.deepcopy(v.get("package") or {}),
              "category": copy.deepcopy(v["category"]), "category_names": list(v.get("category_names") or []),
              "attributes": copy.deepcopy(v.get("attributes", {})), "source": "photo_ai"}
        return ex if gtin else {k: x for k, x in ex.items() if k != "gtin"}

    def _risk_signals(self, r: dict) -> list[str]:
        """registration.md "어뷰징 대응": 중복 사진, 같은 GTIN 단시간 다계정 등록, 한 기기 다계정."""
        abuse = self.current_policy()["operational"].get("abuse", {})
        others = [x for x in self.registrations.values()
                  if x["user_id"] != r["user_id"] and x["registration_id"] != r["registration_id"]]
        signals = []
        if any(i.get("source") in ("gallery", "assist") for i in r["images"]):
            # 앨범에서 고른 사진: 집에 있는 제품인지 알 수 없어 사람이 보고 승인한다 (리워드도 그때)
            signals.append("gallery_photo")
        assist = any(i.get("source") == "assist" for i in r["images"])
        if assist:
            # 찍기 도움(접근성): 카메라로 찍기 어려운 사람이 앨범 사진으로 등록. 검수 화면에 따로 표시
            signals.append("assist_photo")
        refs = {i["upload_ref"] for i in r["images"]}
        mine = [self.uploads[ref]["phash"] for ref in refs if ref in self.uploads]
        if assist:
            # 내가 전에 올린 사진을 다시 쓴 것 같으면 "중복 의심" (거절하지 않고 사람이 본다)
            own = [(i["upload_ref"], self.uploads.get(i["upload_ref"], {}).get("phash"))
                   for x in self.registrations.values()
                   if x["user_id"] == r["user_id"] and x["registration_id"] != r["registration_id"]
                   for i in x["images"]]
            if any(ref in refs or (h and any(photos.distance(h, m) <= photos.DUPLICATE_DISTANCE for m in mine))
                   for ref, h in own):
                signals.append("assist_repeat")
        theirs = [(i["upload_ref"], self.uploads.get(i["upload_ref"], {}).get("phash"))
                  for x in others for i in x["images"]]
        near = [min((photos.distance(h, m) for m in mine), default=99) if h else 99 for _, h in theirs]
        if any(ref in refs for ref, _ in theirs) or any(d <= photos.SAME_DISTANCE for d in near):
            signals.append("duplicate_photo")  # 같은 사진을 다시 올림 → 거절
        elif any(d <= photos.DUPLICATE_DISTANCE for d in near):
            # 비슷하기만 한 사진: 여러 사람이 같은 제품을 비슷하게 찍을 수 있어 거절하지 않고 사람이 본다.
            # 어뷰징 횟수(ABUSE_SIGNALS)에도 넣지 않고, 콕 안내도 하지 않는다 (2026-12-19 사용자)
            signals.append("similar_photo")
        gtin = r.get("barcode")
        if gtin:
            window = timedelta(hours=abuse.get("gtin_burst_window_hours", 24))
            users = {x["user_id"] for x in others
                     if x.get("barcode") == gtin and r["created_at"] - x["created_at"] <= window}
            if len(users) + 1 >= abuse.get("gtin_burst_users", 3):
                signals.append("gtin_burst")
        device = self.users.get(r["user_id"], {}).get("device_id")
        if device:
            shared = [u for u in self.users.values() if u.get("device_id") == device]
            if len(shared) >= abuse.get("shared_device_accounts", 3):
                signals.append("shared_device")
        return signals

    def _create_product_from(self, r: dict, category_by: str | None = None) -> None:
        ex = r["extracted"]
        # 처음 보는 분류면 목록에 넣는다 (사진 AI가 제안한 한국어 이름, 또는 검수자가 적은 경로)
        added = categories.ensure(self, ex["category"]["internal"], ex.get("category_names"),
                                  by=category_by or ("photo_ai" if ex.get("source") == "photo_ai" else "catalog"))
        if added:
            r["categories_created"] = added
        pid = new_id("prd")
        self.products[pid] = {
            "product_id": pid, "gtins": [ex["gtin"]] if ex.get("gtin") else [], "title": ex["title"], "brand": ex.get("brand", ""),
            "category": copy.deepcopy(ex["category"]), "attributes": copy.deepcopy(ex.get("attributes", {})),
            "demand": {"verified_owners": 0},
            "manufacturer_verified": False, "catalog_status": "approved",
        }
        if ex.get("manufacturer"):  # 포장에 적힌 제조원 (확인 전). 제조사 찾기·입점 제안의 실마리
            self.products[pid]["manufacturer_label"] = ex["manufacturer"]
        if ex.get("package"):  # 판매원·품목보고번호·고객센터 등 (바코드 없이 제조사를 찾는 실마리)
            self.products[pid]["package_label"] = copy.deepcopy(ex["package"])
        by_seller = r.get("source") == "seller"
        if not by_seller:  # 판매자가 요청한 상품에는 최초 등록자(리워드 대상)가 없다
            self.first_registrant[pid] = r["user_id"]
        self._approve_registration(r, pid, first=not by_seller)

    def _approve_registration(self, r: dict, pid: str, first: bool) -> None:
        r["status"] = "approved"
        r["product_id"] = pid
        r["is_first_registrant"] = first
        r["updated_at"] = self.clock.now()
        r["approved_at"] = r["updated_at"]  # 승인 축하(celebrate.py)가 "마지막으로 본 뒤 승인된 것"을 고를 때
        if r.get("source") == "seller":
            return  # 판매자의 상품 등록 요청은 실수요가 아니다: 보유자 수·재구매 목록·리워드에 넣지 않는다
        d = self.products[pid]["demand"]
        d["verified_owners"] = d.get("verified_owners", 0) + 1
        self._count_intent(d, r.get("repurchase_intent"), +1)
        reorder = self.reorders.setdefault(r["user_id"], [])  # 검수 승인처럼 다른 사람이 처리해도 등록자 목록에
        if not any(x["product_id"] == pid for x in reorder):
            top = self.products[pid]["category"]["internal"].split("/")[0]
            reorder.append({"product_id": pid, "source": "user_registered",
                                 "last_purchased_at": r["created_at"],
                                 "cycle_days": categories.cycle_days(top), "auto_order": False})
        if first:
            entry = self._grant_reward(pid, "first_registration", registration_id=r["registration_id"])
            if entry:
                r["reward"] = {"status": "pending", "amount": money(entry["amount"])}
        referral.on_approved(self, r, pid)  # 첫 10개·11~20번째·초대 보상

    def _grant_reward(self, product_id: str, kind: str, registration_id: str | None = None) -> dict | None:
        """최초 등록자에게 분할 리워드 한 단계를 대기 상태로 적립한다. 금액은 정책 설정값."""
        user = self.first_registrant.get(product_id)
        amount = (self.reward_policy().get(kind) or {}).get("amount", 0)
        if not user or not amount:
            return None
        if any(e["product_id"] == product_id and e["type"] == kind for e in self.rewards):
            return None
        if not registration_id:
            registration_id = next((r["registration_id"] for r in self.registrations.values()
                                    if r.get("product_id") == product_id and r["user_id"] == user
                                    and r.get("is_first_registrant")), None)
        return self._grant(user, kind, amount, product_id=product_id, registration_id=registration_id)

    def _grant(self, user: str, kind: str, amount: int, product_id: str | None = None,
               registration_id: str | None = None, order_id: str | None = None, referee: str | None = None,
               once: bool = False) -> dict | None:
        """리워드 한 건을 대기 상태로 적립한다 (pending_days 뒤 granted). once면 사람마다 그 종류 한 번만."""
        if amount <= 0 or (once and any(e["user_id"] == user and e["type"] == kind for e in self.rewards)):
            return None
        if self.users.get(user, {}).get("status") == "withdrawn":
            return None  # 탈퇴한 사람에게는 새로 쌓지 않는다 (판매자 연결·첫 판매 보너스 등)
        if referee and any(e["user_id"] == user and e.get("referee") == referee for e in self.rewards):
            return None
        now = self.clock.now()
        policy = self.reward_policy(now)
        entry = {"entry_id": new_id("rwd"), "user_id": user, "type": kind, "amount": amount,
                 "status": "pending", "product_id": product_id, "registration_id": registration_id,
                 "available_at": now + timedelta(days=policy.get("pending_days", 7)), "created_at": now,
                 "policy_version": policy["_version"], "period": policy["_period"]}
        if order_id:
            entry["order_id"] = order_id
        if referee:
            entry["referee"] = referee
        self.rewards.append(entry)
        return entry

    def reward_ledger(self) -> dict:
        self._sweep()
        mine = [e for e in self.rewards if e["user_id"] == self.user_id]
        entries = []
        for e in sorted(mine, key=lambda e: e["created_at"], reverse=True):
            v = {"entry_id": e["entry_id"], "type": e["type"], "amount": money(e["amount"]),
                 "status": e["status"], "available_at": ts(e["available_at"]), "created_at": ts(e["created_at"])}
            if e.get("product_id"):
                v["product_id"] = e["product_id"]
            if e.get("registration_id"):
                v["registration_id"] = e["registration_id"]
            entries.append(v)
        return self._envelope(
            balance=money(sum(e["amount"] for e in mine if e["status"] == "granted")),
            pending=money(sum(e["amount"] for e in mine if e["status"] == "pending")),
            entries=entries, next_cursor=None,
            program=referral.view(self), progress=referral.progress(self, self.user_id),
            mission=missions.state(self, self.user_id))

    def reorder_set_auto(self, product_id: str, auto_order: bool, cycle_days: int | None = None) -> dict:
        self._sweep()
        item = next((r for r in self.reorder if r["product_id"] == product_id), None)
        if not item:
            raise not_found("재구매 목록에 없는 상품입니다.")
        if cycle_days is not None and cycle_days < 1:
            raise invalid("cycle_days는 1 이상입니다.")
        item["auto_order"] = bool(auto_order)
        if cycle_days:
            item["cycle_days"] = cycle_days
        return self.reorder_list()

    def mandate_view(self) -> dict:
        m = self.mandate
        status = "active" if m["status"] == "active" and self.clock.now() < m["expires_at"] else (
            "revoked" if m["status"] == "revoked" else "expired")
        return {"mandate_id": m["mandate_id"], "agent_id": m["agent_id"], "status": status,
                "per_order": money(m["per_order"]), "monthly": money(m["monthly"]),
                "allowed_categories": list(m["allowed_categories"]),
                "first_purchase_from_seller_requires_confirmation": m["first_purchase_from_seller_requires_confirmation"],
                "expires_at": ts(m["expires_at"])}

    def _own_mandate(self, agent_id: str) -> dict:
        if not self.mandate or agent_id != self.mandate.get("agent_id"):
            raise not_found("이 에이전트에게 준 위임이 없습니다.")
        return self.mandate

    def mandate_get(self, agent_id: str) -> dict:
        self._sweep()
        self._own_mandate(agent_id)
        return self._envelope(mandate=self.mandate_view())

    def mandate_update(self, agent_id: str, idempotency_key: str, per_order: int | None = None,
                       monthly: int | None = None, allowed_categories: list[str] | None = None,
                       expires_at: str | None = None,
                       first_purchase_from_seller_requires_confirmation: bool | None = None) -> dict:
        params = {"agent_id": agent_id, "per_order": per_order, "monthly": monthly,
                  "allowed_categories": allowed_categories, "expires_at": expires_at,
                  "first": first_purchase_from_seller_requires_confirmation}

        def run():
            m = self._own_mandate(agent_id)
            if per_order is not None:
                if per_order < 0:
                    raise invalid("per_order는 0 이상입니다.")
                m["per_order"] = per_order
            if monthly is not None:
                if monthly < 0:
                    raise invalid("monthly는 0 이상입니다.")
                m["monthly"] = monthly
            if allowed_categories is not None:
                m["allowed_categories"] = list(allowed_categories)
            if expires_at is not None:
                try:
                    m["expires_at"] = datetime.fromisoformat(expires_at)
                except ValueError:
                    raise invalid("expires_at은 RFC 3339 시각입니다.")
            if first_purchase_from_seller_requires_confirmation is not None:
                m["first_purchase_from_seller_requires_confirmation"] = first_purchase_from_seller_requires_confirmation
            m["status"] = "active"
            return self._envelope(mandate=self.mandate_view())

        return self._app("mandate.update", idempotency_key, params, run)

    def mandate_revoke(self, agent_id: str) -> dict:
        self._sweep()
        self._own_mandate(agent_id)["status"] = "revoked"
        return self._envelope(mandate=self.mandate_view())

    def _my_agent_ids(self) -> set[str]:
        """이 사용자의 비서들: 기본 위임 + "nod.로 로그인"으로 연결한 비서(연결마다 agt_… 하나, agent_oauth.py).
        실제 Claude·ChatGPT의 확인 요청·주문은 연결한 비서 쪽 ID로 들어온다."""
        ids = {(self.mandate or {}).get("agent_id")}
        ids |= {g["agent_id"] for g in getattr(self, "agent_grants", {}).values() if g.get("user_id") == self.user_id}
        ids.discard(None)
        return ids

    def confirmation_list(self) -> dict:
        self._sweep()
        mine = self._my_agent_ids()
        pending = [self.confirmation_view(c) for c in self.confirmations.values()
                   if c["status"] == "pending" and self.holds[c["hold_id"]].agent_id in mine]
        return self._envelope(confirmations=pending)

    def confirmation_respond(self, confirmation_id: str, approve: bool, idempotency_key: str) -> dict:
        def run():
            c = self.confirmations.get(confirmation_id)
            if not c or self.holds[c["hold_id"]].agent_id not in self._my_agent_ids():
                raise not_found("확인 요청을 찾을 수 없습니다.")
            if c["status"] != "pending":
                raise invalid(f"이미 처리된 확인 요청입니다 ({c['status']}).")
            c["status"] = "approved" if approve else "rejected"
            return self._envelope(confirmation=self.confirmation_view(c))

        return self._app("confirmation.respond", idempotency_key,
                         {"confirmation_id": confirmation_id, "approve": approve}, run)

    def order_confirm_purchase(self, order_id: str, idempotency_key: str) -> dict:
        def run():
            o = self.orders.get(order_id)
            if not o or o.agent_id not in self._my_agent_ids():
                raise not_found("주문을 찾을 수 없습니다.")
            if o.status != "delivered":
                raise invalid(f"배송 완료 상태에서만 구매 확정할 수 있습니다 (현재 {o.status}).")
            self._move(o, "confirmed", "사용자 앱에서 구매 확정")
            self._settle(o)
            return self._envelope(order=self.order_view(o))

        return self._app("order.confirmPurchase", idempotency_key, {"order_id": order_id}, run)

    # ------------------------------------------------------------ 판매자 Claim (판매 조건을 걸 권리)

    def claim_submit(self, seller_id: str, product_id: str, item: int, shipping: int, stock: int,
                     ship_days: tuple[int, int] = (2, 3), documents: list[dict] | None = None,
                     at: datetime | None = None, claim_id: str | None = None) -> dict:
        """판매자가 상품에 판매 조건을 걸겠다고 신청한다 (seller.offer.upsert의 첫 단계).
        정책의 claim_review_categories에 드는 카테고리면 관제 심사, 아니면 바로 판매 시작."""
        if product_id not in self.products or self.products[product_id]["catalog_status"] != "approved":
            raise not_found("상품을 찾을 수 없습니다.")
        if seller_id not in self.sellers:
            raise not_found("판매자를 찾을 수 없습니다.")
        if self.sellers[seller_id].get("status") == "suspended":
            raise GatewayError("ACCOUNT_SUSPENDED", "관제에서 차단된 판매자입니다.")
        if item < 0 or shipping < 0 or stock < 0:
            raise invalid("가격·배송비·재고는 0 이상입니다.")
        if any(c["seller_id"] == seller_id and c["product_id"] == product_id and c["status"] == "pending"
               for c in self.claims.values()):
            raise invalid("이미 심사 중인 신청이 있습니다.")
        now = at or self.clock.now()
        review = self._top_category(product_id) in self.current_policy()["operational"].get(
            "claim_review_categories", [])
        cid = claim_id or new_id("clm")
        c = {"claim_id": cid, "seller_id": seller_id, "product_id": product_id,
             "terms": {"item": item, "shipping": shipping, "stock": stock, "ship_days": list(ship_days)},
             "documents": copy.deepcopy(documents or []), "status": "pending" if review else "approved",
             "submitted_at": now, "decided_at": None, "decided_by": None, "offer_id": None, "note": None}
        self.claims[cid] = c
        if not review:
            self._activate_claim(c, "auto")
        return c

    def _activate_claim(self, c: dict, by: str) -> None:
        t = c["terms"]
        oid = new_id("off")
        self.offers[oid] = OfferState(offer_id=oid, product_id=c["product_id"], fulfillment_type="partner",
                                      item=t["item"], shipping=t["shipping"], ship_days=tuple(t["ship_days"]),
                                      stock=t["stock"], seller_id=c["seller_id"])
        c.update(status="approved", offer_id=oid, decided_at=self.clock.now(), decided_by=by)
        self._grant_reward(c["product_id"], "claim_bonus")

    # ------------------------------------------------------------ 운영 시나리오 (관제 콘솔 데모용)

    def _seed_ops_scenario(self, started: datetime) -> None:
        for s in seed.SCENARIO_REGISTRATIONS:
            self._register(s["user_id"], [{"upload_ref": s["photo"], "kind": "front"}], s["barcode"], "yes",
                           at=started - timedelta(minutes=s["minutes_ago"]))
        for c in seed.SCENARIO_CLAIMS:
            self.claim_submit(c["seller_id"], c["product_id"], c["item"], c["shipping"], c["stock"],
                              c["ship_days"], c["documents"], at=started - timedelta(minutes=c["minutes_ago"]),
                              claim_id=c["claim_id"])
        steps = [("created", 0, None), ("paid", 0, "PG 에스크로 예치"), ("shipped", 1, "송장 등록"),
                 ("delivered", 2, "택배사 배송 완료"), ("disputed", 3, None), ("confirmed", 9, "자동 구매 확정")]
        for d in seed.SCENARIO_ORDERS:
            offer = self.offers[d["offer_id"]]
            created = started - timedelta(days=d["days_ago"], hours=1)
            total = offer.item * d["quantity"] + offer.shipping
            o = OrderState(order_id=d["order_id"], hold_id="hld_" + d["order_id"][4:], offer_id=offer.offer_id,
                           product_id=offer.product_id, agent_id=d["agent_id"],
                           fulfillment_type=offer.fulfillment_type, seller_id=offer.seller_id,
                           quantity=d["quantity"], total=total, item_cost=offer.item * d["quantity"],
                           fee_policy_version=self.current_policy()["version"], created_at=created)
            path = [st for st in steps if (st[0] != "disputed" or d["until"] == "disputed")
                    and (st[0] != "confirmed" or d["until"] == "settled")]
            for status, days, note in path:
                if status == "disputed":
                    note = f"반품 요청: {d['reason']}"
                o.status = status
                ev = {"status": status, "at": ts(created + timedelta(days=days))}
                if note:
                    ev["note"] = note
                o.events.append(ev)
                if status == "shipped":
                    o.tracking = {"carrier": "예시택배", "tracking_number": "123456789012"}
                if status == d["until"]:
                    break
            if d["until"] == "settled":
                self._settle(o)
                o.events[-1]["at"] = ts(created + timedelta(days=9))
            self.orders[o.order_id] = o

    def _seed_proxy_scenario(self, started: datetime) -> None:
        for d in seed.SCENARIO_PROXY_ORDERS:
            offer = self.offers[d["offer_id"]]
            created = started - timedelta(hours=d["hours_ago"])
            total = offer.item * d["quantity"] + offer.shipping
            o = OrderState(order_id=d["order_id"], hold_id="hld_" + d["order_id"][4:], offer_id=offer.offer_id,
                           product_id=offer.product_id, agent_id=d["agent_id"], fulfillment_type="proxy",
                           seller_id=None, quantity=d["quantity"], total=total, item_cost=offer.item * d["quantity"],
                           fee_policy_version=self.current_policy()["version"], created_at=created)
            o.events = [{"status": "created", "at": ts(created)},
                        {"status": "paid", "at": ts(created), "note": "PG 에스크로 예치"},
                        {"status": "proxy_queued", "at": ts(created), "note": "운영팀 대행 주문 대기"}]
            o.status = "proxy_queued"
            buy = d.get("purchased")
            if buy:
                src = self.proxy_sources[buy["source_id"]]
                at = created + timedelta(hours=2)
                o.proxy_cost = buy["actual_cost"]
                o.proxy = {"assigned_to": "opr_ALICE00001", "assigned_at": at,
                           "purchase": {"store_id": src["store_id"], "source_id": src["source_id"],
                                        "actual_cost": buy["actual_cost"], "external_order_ref": buy["external_order_ref"],
                                        "receipt_ref": "doc_RECEIPT00001", "by": "opr_ALICE00001", "at": at}}
                for status, days, note in (("proxy_purchased", 0, "판매처에서 대행 구매 완료"),
                                           ("shipped", 1, "판매처 송장 입력"), ("delivered", 2, "택배사 배송 완료"),
                                           ("confirmed", 9, "자동 구매 확정")):
                    o.status = status
                    o.events.append({"status": status, "at": ts(at + timedelta(days=days)), "note": note})
                o.tracking = {"carrier": "예시택배", "tracking_number": "556677889900"}
                self._settle(o)
            self.orders[o.order_id] = o

    # ------------------------------------------------------------ 데모: 운영 검수·판매자 Claim

    def review_registration_demo(self, registration_id: str, approve: bool,
                                 title: str | None = None, category: str | None = None,
                                 rejection_reason: str = "not_a_product", product_id: str | None = None,
                                 category_names: list | None = None, category_by: str | None = None,
                                 confirm_new: bool = False) -> dict:
        self._sweep()
        r = self.registrations.get(registration_id)
        if not r or r["status"] != "pending_review":
            raise invalid("검수 대기 중인 등록이 아닙니다.")
        if not approve:
            r["status"] = "rejected"
            r["rejection_reason"] = rejection_reason
            r["updated_at"] = self.clock.now()
            return self.registration_view(r)
        ex = r.setdefault("extracted", {})
        if product_id:
            # 바코드 없는 등록을 이미 있는 상품으로 확정 (같은 제품을 다른 사람이 먼저 올림)
            p = self.products.get(product_id)
            if not p or p["catalog_status"] != "approved":
                raise invalid("연결할 상품을 찾을 수 없습니다.")
            if any(x["user_id"] == r["user_id"] and x["registration_id"] != registration_id
                   and x["status"] == "approved" and x.get("product_id") == product_id
                   for x in self.registrations.values()):
                raise invalid("이 사용자가 이미 등록한 상품입니다. 중복 등록으로 거절하세요.")
            ex.update({"title": p["title"], "brand": p.get("brand", ""), "category": copy.deepcopy(p["category"])})
            self._approve_registration(r, product_id, first=False)
            return self.registration_view(r)
        if title:
            ex["title"] = title
        if category:
            before = (ex.get("category") or {}).get("internal") or ""
            if category != before:  # 검수자가 분류를 바꾸면 AI가 붙인 이름은 같은 앞부분까지만 쓴다
                a, b, keep = before.split("/"), category.split("/"), []
                for i, n in enumerate(ex.get("category_names") or []):
                    if a[:i + 1] != b[:i + 1]:
                        break
                    keep.append(n)
                ex["category_names"] = keep
            ex["category"] = {"internal": category, "confidence": 1.0}
        if category_names:
            ex["category_names"] = list(category_names)
        if not ex.get("title") or not ex.get("category"):
            raise invalid("승인하려면 title과 category가 필요합니다.")
        ex.setdefault("brand", "")
        pid = self._product_by_gtin(ex["gtin"]) if ex.get("gtin") else None
        if not pid and not ex.get("gtin") and r.get("source") != "seller":
            # 바코드 없는 제품을 새 상품(최초 등록 리워드)으로 올리기 전에: 이름이 비슷한 상품이 있으면 확인을 받는다.
            # 같은 사람이 이미 등록한 비슷한 상품이면 새 상품으로 올릴 수 없다 (같은 제품을 다시 올려 리워드를 두 번 받는 것을 막음).
            similar = self.similar_products(r)
            own = [c for c in similar if c["mine"]]
            if own:
                c = own[0]
                raise invalid(f"이 사용자가 이미 등록한 비슷한 상품이 있습니다: {c['title']} ({c['product_id']}). "
                              "같은 제품이면 그 상품으로 연결하거나 중복으로 거절하세요.")
            if similar and not confirm_new:
                c = similar[0]
                raise invalid(f"이름이 비슷한 상품이 있습니다: {c['title']} ({c['product_id']}). "
                              "같은 제품이면 그 상품으로 연결하세요(리워드 없음). 다른 제품이 맞으면 '다른 제품이 맞아요'를 고르고 다시 승인하세요.")
        if pid:  # 검수 중에 다른 사람이 먼저 승인받음
            self._approve_registration(r, pid, first=False)
        else:
            self._create_product_from(r, category_by=category_by)
        return self.registration_view(r)

    def seller_claim_demo(self, product_id: str, seller_id: str, item: int, shipping: int, stock: int) -> dict:
        """판매자가 등록 상품에 판매 조건을 건다 (seller.offer.upsert). 최초 등록자에게 claim_bonus."""
        self._sweep()
        if product_id not in self.products:
            raise not_found("상품을 찾을 수 없습니다.")
        if seller_id not in self.sellers:
            raise not_found("판매자를 찾을 수 없습니다.")
        oid = new_id("off")
        self.offers[oid] = OfferState(offer_id=oid, product_id=product_id, fulfillment_type="partner",
                                      item=item, shipping=shipping, ship_days=(2, 3), stock=stock,
                                      seller_id=seller_id)
        self._grant_reward(product_id, "claim_bonus")
        return self.offer_view(self.offers[oid])

    # ============================================================ 데모: 사용자 앱·판매자·운영

    def user_respond_demo(self, confirmation_id: str, approve: bool) -> dict:
        return self.confirmation_respond(confirmation_id, approve, f"demo-{confirmation_id}")["confirmation"]

    def proxy_purchase_demo(self, order_id: str, actual_cost: int | None) -> dict:
        """운영팀이 판매처에서 대신 구매한 결과를 입력한다.

        actual_cost는 판매처에 실제로 낸 금액(배송비 포함). None이면 판매처 품절.
        고객이 낸 총액보다 비싸면 그 차액(손실)이 정책의 proxy_cost_cap 이내일 때만 게이트웨이가 부담한다.
        """
        self._sweep()
        o = self.orders.get(order_id)
        if not o or o.status != "proxy_queued":
            raise invalid("대행 주문 대기 상태의 주문이 아닙니다.")
        if actual_cost is None:
            self._cancel(o, "판매처 품절로 대행 구매 불가")
            return self.order_view(o)
        cap = self._rule_amount(self.policy(o.fee_policy_version), "proxy_cost_cap", o, base=0)
        loss = actual_cost - o.total
        if loss > cap:
            self._cancel(o, f"판매처 가격 상승: 손실 {loss}원이 부담 한도 {cap}원을 넘어 취소")
            return self.order_view(o)
        o.proxy_cost = actual_cost
        note = "판매처에서 대행 구매 완료"
        if loss > 0:
            note += f", 차액 {loss:,}원은 판매자 확보 비용"
        self._move(o, "proxy_purchased", note)
        return self.order_view(o)

    def ship_demo(self, order_id: str, carrier: str = "예시택배", tracking_number: str = "000000000000") -> dict:
        self._sweep()
        o = self.orders.get(order_id)
        ok = {"paid"} if o and o.fulfillment_type == "partner" else {"proxy_purchased"}
        if not o or o.status not in ok:
            raise invalid("출고할 수 있는 상태가 아닙니다.")
        o.tracking = {"carrier": carrier, "tracking_number": tracking_number}
        self._move(o, "shipped", "송장 등록")
        return self.order_view(o)

    def deliver_demo(self, order_id: str) -> dict:
        self._sweep()
        o = self.orders.get(order_id)
        if not o or o.status != "shipped":
            raise invalid("배송 중인 주문이 아닙니다.")
        days = self.policy(o.fee_policy_version)["operational"]["auto_confirm_days"]
        o.auto_confirm_at = self.clock.now() + timedelta(days=days)
        self._move(o, "delivered", "택배사 배송 완료")
        return self.order_view(o)

    def user_confirm_demo(self, order_id: str) -> dict:
        return self.order_confirm_purchase(order_id, f"demo-confirm-{order_id}")["order"]

    def resolve_return_demo(self, order_id: str, accept: bool) -> dict:
        self._sweep()
        o = self.orders.get(order_id)
        if not o or o.status != "disputed":
            raise invalid("반품·분쟁 중인 주문이 아닙니다.")
        if accept:
            self._move(o, "refunded", "반품 입고 확인, PG 에스크로 환불 지시")
        else:
            self._settle(o, note="반품 거절, 정산 진행")
        return self.order_view(o)

    def advance_time_demo(self, seconds: int) -> dict:
        self.clock.advance(seconds)
        self._sweep()
        return {"now": ts(self.clock.now())}

    # ------------------------------------------------------------ 정산 (수수료 정책 버전대로)

    def _rule_amount(self, policy: dict, fee_type: str, o: OrderState, base: int) -> int:
        """해당 유형의 규칙 중 조건이 맞고 priority가 가장 높은 규칙 하나를 적용한다."""
        rules = [r for r in policy["rules"]
                 if r["type"] == fee_type and r["enabled"] and self._matches(r.get("conditions", {}), o)]
        if not rules:
            return 0
        r = max(rules, key=lambda r: r["priority"])
        return base * r.get("rate_bps", 0) // 10000 + r.get("fixed", {}).get("amount", 0)

    def _matches(self, cond: dict, o: OrderState) -> bool:
        cat = self.products[o.product_id]["category"]["internal"]
        if "categories" in cond and not any(cat.startswith(c) for c in cond["categories"]):
            return False
        if "channels" in cond and "mcp" not in cond["channels"]:
            return False
        if "countries" in cond and "KR" not in cond["countries"]:
            return False
        if "from" in cond and o.created_at < datetime.fromisoformat(cond["from"]):
            return False
        if "until" in cond and o.created_at >= datetime.fromisoformat(cond["until"]):
            return False
        if "new_seller_days" in cond:
            if not o.seller_id:
                return False
            joined = self.sellers[o.seller_id]["joined_at"]
            if o.created_at - joined > timedelta(days=cond["new_seller_days"]):
                return False
        if "seller_tiers" in cond:
            return False  # 데모에는 판매자 등급이 없다
        return True

    def _settle(self, o: OrderState, note: str = "PG에 정산 지시") -> None:
        policy = self.policy(o.fee_policy_version)
        referral.on_settled(self, o)  # 내가 처음 올린 제품이 팔리면 일부 적립
        fees = {t: self._rule_amount(policy, t, o, o.total)
                for t in ("platform_fee", "payment_fee", "reward_fund")}
        if o.fulfillment_type == "proxy":
            fees["platform_fee"] = 0  # 역주문은 게이트웨이가 판매 주체라 플랫폼 수수료가 없다
        s = {"order_id": o.order_id, "fee_policy_version": o.fee_policy_version,
             "gross": o.total, "fees": fees}
        if o.fulfillment_type == "partner":
            s["seller_payout"] = o.total - sum(fees.values())
        else:
            s["proxy_cost"] = o.proxy_cost
            # 고객 결제액보다 비싸게 산 차액은 손실이 아니라 판매자 확보 비용(가입 유도 마케팅)으로 집계한다.
            s["acquisition_cost"] = max((o.proxy_cost or 0) - o.total, 0)
            s["gateway_net"] = o.total - (o.proxy_cost or 0) - fees["payment_fee"] - fees["reward_fund"]
        o.settlement = s
        self._move(o, "settled", note)

    def settlement_demo(self, order_id: str) -> dict:
        o = self.orders.get(order_id)
        if not o:
            raise not_found("주문을 찾을 수 없습니다.")
        return o.settlement or {"order_id": order_id, "status": o.status, "settled": False}


from . import missions, referral  # noqa: E402  (referral·missions가 이 모듈을 가져다 쓴다)
