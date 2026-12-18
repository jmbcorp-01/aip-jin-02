"""판매자 메서드 (`seller.*`, spec/v0.2/seller.md).

판매자는 상품 정보를 만들지 않는다. 바코드(GTIN)로 카탈로그에서 상품을 찾아 가격·재고·배송만 건다.
판매자 API 키로만 부르고(에이전트·사용자 토큰 불가), 자기 판매 조건·주문만 보고 바꿀 수 있다.
모든 쓰기는 idempotency_key를 받는다.
"""
from __future__ import annotations

import copy
from datetime import timedelta
from typing import Callable

from . import options, seed
from .seller_bulk import SellerBulkOps
from .gateway import (KST, SPEC_VERSION, Gateway, GatewayError, OfferState, OrderState, invalid, money, new_id,
                      not_found, ts)

WRITES = {"seller.offer.upsert", "seller.offer.saveUnits", "seller.offer.setStock", "seller.offer.setStatus", "seller.order.ship",
          "seller.return.respond", "seller.product.request", "seller.bulk.apply"}


class Seller(SellerBulkOps):
    """판매자 한 곳의 세션. 판매자 ID는 전송 계층이 API 키로 찾아 넘긴다."""

    def __init__(self, gw: Gateway, seller_id: str):
        self.gw = gw
        self.sid = seller_id

    def call(self, method: str, params: dict) -> dict:
        fn: Callable[..., dict] | None = getattr(self, "m_" + method.removeprefix("seller.").replace(".", "_"), None)
        if not method.startswith("seller.") or fn is None:
            raise KeyError(method)
        self.gw._sweep()
        if self.gw.sellers[self.sid].get("status") == "suspended" and method in WRITES:
            raise GatewayError("ACCOUNT_SUSPENDED", "관제에서 판매가 중지된 판매자입니다. 운영팀에 문의하세요.")
        return fn(**params)

    def _write(self, method: str, key: str, params: dict, fn: Callable[[], dict]) -> dict:
        return self.gw._idempotent(method, key, params, fn, caller=self.sid)

    @staticmethod
    def _env(**body) -> dict:
        return {"spec_version": SPEC_VERSION, **body}

    def _gtin_ok(self, gtin: str, checksum: bool = False) -> None:
        """형식 검사. 새 상품 요청은 체크 숫자까지 본다 (데모 카탈로그 GTIN은 체크 숫자가 맞지 않는 예시값)."""
        if not isinstance(gtin, str) or not gtin.isdigit() or len(gtin) not in (8, 12, 13, 14):
            raise invalid("GTIN은 숫자 8·12·13·14자리입니다.")
        if not checksum:
            return
        digits = [int(c) for c in gtin]
        check = (10 - sum(d * (3 if i % 2 == 0 else 1) for i, d in enumerate(reversed(digits[:-1]))) % 10) % 10
        if check != digits[-1]:
            raise invalid("GTIN 체크 숫자가 맞지 않습니다. 바코드를 다시 확인하세요.")

    # ------------------------------------------------------------ 내 정보

    def m_me(self) -> dict:
        s = self.gw.sellers[self.sid]
        me = {"seller_id": self.sid, "name": s["name"], "status": s.get("status", "active"),
              "joined_at": ts(s["joined_at"]), "trust": copy.deepcopy(s["trust"])}
        if s.get("email"):  # 스스로 가입한 판매자: 제안 받은 바코드는 가입 후 바로 가격을 넣을 수 있게
            me.update(email=s["email"], invited_gtins=list(s.get("invited_gtins") or []),
                      invited_product_ids=list(s.get("invited_product_ids") or []),  # 바코드 없는 제안 제품
                      invite_company=s.get("invite_company"))
        return self._env(seller=me)

    # ------------------------------------------------------------ 카탈로그 찾기

    def m_catalog_search(self, query: str, limit: int = 20) -> dict:
        """이름·브랜드로 상품 찾기. 바코드가 없는 제품(사진만으로 등록된 제품)도 여기서 찾는다.
        승인된 상품만, 실제로 가진 가구가 많은 순."""
        if not isinstance(query, str) or len(query.strip()) < 2 or len(query) > 100:
            raise invalid("검색어는 2~100자입니다.")
        if not isinstance(limit, int) or not 1 <= limit <= 50:
            raise invalid("limit은 1~50입니다.")
        gw = self.gw

        def norm(x) -> str:
            return "".join(str(x or "").lower().split())
        words = [norm(w) for w in query.split() if norm(w)]
        hits = []
        for pid, p in gw.products.items():
            if p.get("catalog_status") != "approved":
                continue
            text = norm(p.get("title")) + " " + norm(p.get("brand"))
            if all(w in text for w in words):
                hits.append((pid, p))
        hits.sort(key=lambda x: (-x[1]["demand"].get("verified_owners", 0), x[1]["title"]))
        mine = {o.product_id for o in gw.offers.values() if o.seller_id == self.sid}
        items = [{"product_id": pid, "gtin": (p.get("gtins") or [""])[0], "title": p["title"],
                  "brand": p.get("brand", ""), "category": p["category"]["internal"],
                  "verified_owners": p["demand"].get("verified_owners", 0), "my_offer": pid in mine}
                 for pid, p in hits[:limit]]
        return self._env(items=items, total=len(hits))

    def m_catalog_lookup(self, gtin: str | None = None, product_id: str | None = None) -> dict:
        """바코드(또는 이름 검색에서 고른 product_id)로 상품을 찾는다. 판매자는 여기서 나온 상품에 판매 조건만 건다."""
        gw = self.gw
        if product_id is not None:
            if not isinstance(product_id, str) or product_id not in gw.products \
                    or gw.products[product_id].get("catalog_status") != "approved":
                raise not_found("카탈로그에 없는 상품입니다.")
            pid = product_id
            gtin = (gw.products[pid].get("gtins") or [""])[0]
        else:
            if gtin is None:
                raise invalid("gtin 또는 product_id 중 하나가 필요합니다.")
            self._gtin_ok(gtin)
            pid = gw._product_by_gtin(gtin)
        if not pid:
            pending = any(r.get("source") == "seller" and r.get("barcode") == gtin and r["user_id"] == self.sid
                          and r["status"] == "pending_review" for r in gw.registrations.values())
            return self._env(found=False, gtin=gtin, product_request_pending=pending)
        p = gw.products[pid]
        top = p["category"]["internal"].split("/")[0]
        mine = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid]
        others = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id != self.sid and gw._buyable(o)]
        lowest = min((o.item + o.shipping for o in others), default=None)
        claim = next((c for c in gw.claims.values() if c["product_id"] == pid and c["seller_id"] == self.sid
                      and c["status"] == "pending"), None)
        return self._env(
            found=True, gtin=gtin,
            product={"product_id": pid, "title": p["title"], "brand": p.get("brand", ""),
                     "category": p["category"]["internal"], "attributes": copy.deepcopy(p["attributes"]),
                     "manufacturer_verified": p.get("manufacturer_verified", False)},
            demand={"verified_owners": p["demand"].get("verified_owners", 0),
                    "repurchase_intent_ratio": p["demand"].get("repurchase_intent_ratio")},
            market={"offers": len(others), "lowest_total": money(lowest) if lowest is not None else None,
                    "proxy_only": bool(others) and all(o.fulfillment_type == "proxy" for o in others)},
            review_required=top in gw.current_policy()["operational"].get("claim_review_categories", []),
            my_offer=self._offer_view(mine[0]) if mine else None,
            pending_claim=self._claim_view(claim) if claim else None,
            options={"template": options.template_view(gw, p["category"]["internal"]),
                     **options.draft(gw, pid),
                     "units": [self._unit_view(o) for o in sorted(mine, key=lambda o: o.offer_id)]},
        )

    # ------------------------------------------------------------ 판매 조건

    def _offer_view(self, o: OfferState) -> dict:
        gw = self.gw
        sold = sum(x.quantity for x in gw.orders.values() if x.offer_id == o.offer_id
                   and x.status not in ("cancelled", "refunded", "failed"))
        return {"offer": gw.offer_view(o), "product_title": gw.products[o.product_id]["title"],
                "variant_label": (getattr(o, "variant", None) or {}).get("label"),
                "gtin": (gw.products[o.product_id]["gtins"] or [""])[0], "stock_total": o.stock or 0,
                "reserved": o.reserved, "sold": sold, "ship_days": list(o.ship_days)}

    def _unit_view(self, o: OfferState) -> dict:
        """판매 단위 하나 (판매자 화면). 옵션 없는 예전 조건은 '단일'."""
        v = getattr(o, "variant", None) or {}
        up = options.unit_price(v.get("options") or [], o.item)
        return {"offer_id": o.offer_id, "label": v.get("label") or "단일", "options": list(v.get("options") or []),
                "gtin": v.get("gtin"), "item_price": o.item, "shipping": o.shipping, "stock_total": o.stock or 0,
                "reserved": o.reserved, "status": o.status, "ship_days": list(o.ship_days),
                **({"unit_price": up} if up else {})}

    def _claim_view(self, c: dict) -> dict:
        t = c["terms"]
        v = {"claim_id": c["claim_id"], "status": c["status"], "product_id": c["product_id"],
             "product_title": self.gw.products[c["product_id"]]["title"],
             "terms": {"item": money(t["item"]), "shipping": money(t["shipping"]), "stock": t["stock"],
                       "ship_days": list(t["ship_days"])},
             "submitted_at": ts(c["submitted_at"]), "note": c["note"]}
        if c.get("units"):
            v["units"] = [{"label": (u.get("variant") or {}).get("label") or "단일", "item_price": u["item"],
                           "stock": u["stock"], "active": u.get("active", True)} for u in c["units"]]
        return v

    def _own_offer(self, offer_id: str) -> OfferState:
        o = self.gw.offers.get(offer_id)
        if not o or o.seller_id != self.sid:
            raise not_found("판매 조건을 찾을 수 없습니다.")
        return o

    def m_voice_list(self) -> dict:
        """'고객 목소리': 내가 파는 제품마다 nod. 사용자 사용기 익명 집계 (5명 미만은 숫자 없음)."""
        from . import missions
        gw = self.gw
        pids = list(dict.fromkeys(o.product_id for o in sorted(gw.offers.values(), key=lambda o: o.product_id)
                                  if o.seller_id == self.sid))
        return self._env(**missions.seller_voice(gw, pids))

    def m_offer_list(self) -> dict:
        gw = self.gw
        offers = sorted((o for o in gw.offers.values() if o.seller_id == self.sid),
                        key=lambda o: gw.products[o.product_id]["title"])
        claims = sorted((c for c in gw.claims.values() if c["seller_id"] == self.sid and c["status"] != "approved"),
                        key=lambda c: c["submitted_at"], reverse=True)
        return self._env(offers=[self._offer_view(o) for o in offers], claims=[self._claim_view(c) for c in claims])

    @staticmethod
    def _terms_ok(item_price: int, shipping: int, stock: int, ship_days: list[int]) -> tuple[int, int]:
        for name, v in (("item_price", item_price), ("shipping", shipping), ("stock", stock)):
            if not isinstance(v, int) or isinstance(v, bool) or v < 0:
                raise invalid(f"{name}는 0 이상의 정수입니다.")
        if item_price == 0:
            raise invalid("가격은 0원보다 커야 합니다.")
        if not (isinstance(ship_days, list) and len(ship_days) == 2 and all(isinstance(d, int) for d in ship_days)
                and 0 <= ship_days[0] <= ship_days[1] <= 30):
            raise invalid("ship_days는 [가장 빠른, 가장 늦은] 도착일 수 (0~30)입니다.")
        return ship_days[0], ship_days[1]

    def m_offer_upsert(self, idempotency_key: str, item_price: int, shipping: int, stock: int,
                       ship_days: list[int] | None = None, product_id: str | None = None,
                       gtin: str | None = None) -> dict:
        """GTIN(또는 product_id)의 상품에 판매 조건을 건다. 처음이면 Claim 신청(심사 카테고리면 관제 심사),
        이미 걸었으면 가격·배송비·재고·도착일을 바꾼다. 이미 잡힌 홀드의 가격은 바뀌지 않는다."""
        ship_days = ship_days or [2, 3]
        params = {"product_id": product_id, "gtin": gtin, "item_price": item_price, "shipping": shipping,
                  "stock": stock, "ship_days": ship_days}

        def run():
            gw = self.gw
            days = self._terms_ok(item_price, shipping, stock, ship_days)
            pid = product_id
            if not pid and gtin:
                self._gtin_ok(gtin)
                pid = gw._product_by_gtin(gtin)
            if not pid or pid not in gw.products or gw.products[pid]["catalog_status"] != "approved":
                raise not_found("카탈로그에 없는 상품입니다. seller.product.request로 등록을 요청하세요.")
            mine_all = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid]
            if any(getattr(o, "variant", None) for o in mine_all):
                raise invalid("옵션별 판매 단위로 파는 상품입니다. seller.offer.saveUnits로 판매 단위를 바꾸세요.")
            mine = mine_all[0] if mine_all else None
            if mine:
                if mine.status == "suspended":
                    raise GatewayError("ACCOUNT_SUSPENDED", "관제에서 중지한 판매 조건입니다. 운영팀에 문의하세요.")
                if stock < mine.reserved:
                    raise invalid(f"지금 비서들이 잡아 둔 수량({mine.reserved}개)보다 재고를 적게 할 수 없습니다.")
                mine.item, mine.shipping, mine.stock, mine.ship_days = item_price, shipping, stock, days
                return self._env(result="updated", offer=self._offer_view(mine), claim=None)
            c = gw.claim_submit(self.sid, pid, item_price, shipping, stock, days)
            if c["status"] == "approved":
                return self._env(result="live", offer=self._offer_view(gw.offers[c["offer_id"]]),
                                 claim=self._claim_view(c))
            return self._env(result="pending_review", offer=None, claim=self._claim_view(c))

        return self._write("seller.offer.upsert", idempotency_key, params, run)

    def _resolve_pid(self, product_id: str | None, gtin: str | None) -> str:
        gw = self.gw
        pid = product_id
        if not pid and gtin:
            self._gtin_ok(gtin)
            pid = gw._product_by_gtin(gtin)
        if not pid or pid not in gw.products or gw.products[pid]["catalog_status"] != "approved":
            raise not_found("카탈로그에 없는 상품입니다. seller.product.request로 등록을 요청하세요.")
        return pid

    def save_units(self, pid: str, units: list[dict], shipping: int, ship_days: list[int],
                   replace: bool = True) -> dict:
        """판매 단위(옵션별 가격·재고·바코드)를 건다. 처음이면 Claim(심사 분류는 관제 심사, 판매 단위 모두 함께),
        이미 팔면 옵션이 같은 단위는 고치고 새 단위는 더한다. replace면 목록에 없는 단위는 멈춘다(주문 기록 때문에 지우지 않음).
        units는 options.clean_units로 맞춘 것."""
        gw = self.gw
        days = self._terms_ok(1, shipping, 0, ship_days)
        cat = gw.products[pid]["category"]["internal"]
        for u in units:
            if u["gtin"]:
                other = gw._product_by_gtin(u["gtin"])
                if other and other != pid:
                    raise invalid(f"{u['label']}: 바코드 {u['gtin']}은(는) 다른 상품({gw.products[other]['title']})의 바코드입니다.")
        mine = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid]
        if any(o.status == "suspended" for o in mine):
            raise GatewayError("ACCOUNT_SUSPENDED", "관제에서 중지한 판매 조건입니다. 운영팀에 문의하세요.")
        if any(c["seller_id"] == self.sid and c["product_id"] == pid and c["status"] == "pending"
               for c in gw.claims.values()):
            raise invalid("이미 심사 중인 신청이 있습니다. 운영팀 확인을 기다려 주세요.")

        def variant(u):
            return ({"key": u["key"], "label": u["label"], "options": copy.deepcopy(u["options"]), "gtin": u["gtin"]}
                    if u["options"] or u["gtin"] else None)

        if not mine:
            first = next(u for u in units if u["active"])
            c = gw.claim_submit(self.sid, pid, first["item_price"], shipping, first["stock"], days,
                                                units=[{"variant": variant(u), "item": u["item_price"], "stock": u["stock"],
                                        "active": u["active"],
                                        **({"shipping": u["shipping"], "ship_days": list(u["ship_days"])}
                                           if "shipping" in u else {})} for u in units])
            result = "live" if c["status"] == "approved" else "pending_review"
            mine = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid]
            return {"result": result, "claim": self._claim_view(c),
                    "units": [self._unit_view(o) for o in sorted(mine, key=lambda o: o.offer_id)]}

        by_key = {((getattr(o, "variant", None) or {}).get("key") or ""): o for o in mine}
        legacy = by_key.get("")
        matched: set[str] = set()
        plan = []
        for u in units:
            o = by_key.get(u["key"])
            if o is None and legacy is not None and legacy.offer_id not in matched and u["key"]:
                o = legacy  # 옵션 없이 팔던 '단일'을 첫 판매 단위로 이어 쓴다 (주문 기록 유지)
            if o is not None and o.offer_id in matched:
                o = None
            if o is not None:
                matched.add(o.offer_id)
                if u["active"] and u["stock"] < o.reserved:
                    raise invalid(f"{u['label']}: 비서들이 잡아 둔 {o.reserved}개보다 재고를 적게 할 수 없습니다.")
            plan.append((u, o))
        for u, o in plan:
            if o is None:
                if not u["active"]:
                    continue
                oid = new_id("off")
                gw.offers[oid] = OfferState(offer_id=oid, product_id=pid, fulfillment_type="partner",
                                            item=u["item_price"], shipping=u.get("shipping", shipping),
                                            ship_days=tuple(u.get("ship_days") or days),
                                            stock=u["stock"], seller_id=self.sid, variant=variant(u))
                continue
            o.variant = variant(u)
            o.shipping, o.ship_days = u.get("shipping", shipping), tuple(u.get("ship_days") or days)
            if u["active"]:
                o.item, o.stock, o.status = u["item_price"], u["stock"], "active"
            else:
                o.status = "paused"
        if replace:
            for o in mine:
                if o.offer_id not in matched and o.status == "active":
                    o.status = "paused"
        mine = [o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid]
        return {"result": "updated", "claim": None,
                "units": [self._unit_view(o) for o in sorted(mine, key=lambda o: o.offer_id)]}

    def m_offer_saveUnits(self, idempotency_key: str, units: list[dict], shipping: int,
                          ship_days: list[int] | None = None, product_id: str | None = None,
                          gtin: str | None = None) -> dict:
        """상품 걸기: 옵션별 판매 단위 저장 (options.py). 판매 단위 1개 이상, 분류의 필수 항목을 채워야 한다.
        판매자가 확인(저장)한 값만 AI 비서에게 간다. 목록에 없는 기존 판매 단위는 멈춘다."""
        ship_days = ship_days or [2, 3]
        params = {"product_id": product_id, "gtin": gtin, "units": units, "shipping": shipping, "ship_days": ship_days}

        def run():
            pid = self._resolve_pid(product_id, gtin)
            cat = self.gw.products[pid]["category"]["internal"]
            clean, custom = options.clean_units(self.gw, cat, units)
            out = self.save_units(pid, clean, shipping, ship_days, replace=True)
            options.note_custom(self.gw, cat, self.sid, custom)
            return self._env(**out)

        return self._write("seller.offer.saveUnits", idempotency_key, params, run)

    def m_offer_setStock(self, offer_id: str, stock: int, idempotency_key: str) -> dict:
        def run():
            o = self._own_offer(offer_id)
            if not isinstance(stock, int) or stock < 0:
                raise invalid("stock은 0 이상의 정수입니다.")
            if stock < o.reserved:
                raise invalid(f"지금 비서들이 잡아 둔 수량({o.reserved}개)보다 재고를 적게 할 수 없습니다.")
            o.stock = stock
            return self._env(offer=self._offer_view(o))

        return self._write("seller.offer.setStock", idempotency_key, {"offer_id": offer_id, "stock": stock}, run)

    def m_offer_setStatus(self, offer_id: str, status: str, idempotency_key: str) -> dict:
        """active ↔ paused. 관제가 중지한(suspended) 조건은 판매자가 되살릴 수 없다."""
        def run():
            o = self._own_offer(offer_id)
            if status not in ("active", "paused"):
                raise invalid("status는 active 또는 paused입니다.")
            if o.status == "suspended":
                raise GatewayError("ACCOUNT_SUSPENDED", "관제에서 중지한 판매 조건입니다. 운영팀에 문의하세요.")
            o.status = status
            return self._env(offer=self._offer_view(o))

        return self._write("seller.offer.setStatus", idempotency_key, {"offer_id": offer_id, "status": status}, run)

    # ------------------------------------------------------------ 카탈로그에 없는 상품

    def m_product_request(self, gtin: str, title: str, idempotency_key: str, brand: str | None = None,
                          images: list[dict] | None = None) -> dict:
        """카탈로그에 없는 상품의 등록을 요청한다. 사용자 등록과 같은 관제 검수를 거치고,
        판매자가 요청한 상품은 실수요(보유자 수)와 리워드에 넣지 않는다."""
        def run():
            gw = self.gw
            self._gtin_ok(gtin, checksum=True)
            if gw._product_by_gtin(gtin):
                raise invalid("이미 카탈로그에 있는 상품입니다. 바로 판매 조건을 거세요.")
            if not title or not title.strip():
                raise invalid("상품명(title)이 필요합니다.")
            if any(r.get("source") == "seller" and r.get("barcode") == gtin and r["status"] == "pending_review"
                   for r in gw.registrations.values()):
                raise invalid("이미 검수 중인 상품입니다.")
            now = gw.clock.now()
            info = seed.BARCODE_DB.get(gtin, {})
            rid = new_id("reg")
            r = {"registration_id": rid, "user_id": self.sid, "source": "seller", "status": "pending_review",
                 "images": copy.deepcopy(images or [{"upload_ref": f"upl_SELLER{gtin[-6:]}", "kind": "front"}]),
                 "reward": {"status": "none"}, "repurchase_intent": None, "barcode": gtin,
                 "extracted": {"gtin": gtin, "title": title.strip(), "brand": (brand or "").strip(),
                               **({"category": copy.deepcopy(info["category"])} if info else {})},
                 "created_at": now, "updated_at": now, "signals": []}
            gw.registrations[rid] = r
            return self._env(request={"request_id": rid, "gtin": gtin, "title": title.strip(),
                                      "status": "pending_review", "created_at": ts(now)})

        return self._write("seller.product.request", idempotency_key,
                           {"gtin": gtin, "title": title, "brand": brand, "images": images}, run)

    # ------------------------------------------------------------ 주문·출고·반품

    def _own_order(self, order_id: str) -> OrderState:
        o = self.gw.orders.get(order_id)
        if not o or o.seller_id != self.sid:
            raise not_found("주문을 찾을 수 없습니다.")
        return o

    def _order_view(self, o: OrderState) -> dict:
        gw = self.gw
        v = {"order": gw.order_view(o), "product_title": gw.products[o.product_id]["title"],
             "quantity": o.quantity, "unit_price": money(o.item_cost // max(o.quantity, 1)),
             # 판매자에게는 배송지 참조만 준다. 실제 주소는 출고 시스템이 참조로 받아 간다 (개인정보 최소화).
             "ship_to_ref": "addr_" + o.order_id[4:]}
        if o.status == "paid":
            due = o.created_at + timedelta(days=self.gw.offers[o.offer_id].ship_days[0] or 1)
            v["ship_by"] = due.astimezone(KST).date().isoformat()
        if o.status == "disputed":
            req = next((e for e in reversed(o.events) if e["status"] == "disputed"), {})
            v["return_reason"] = req.get("note", "")
        if o.seller_response:
            v["seller_response"] = {**o.seller_response, "at": ts(o.seller_response["at"])}
        return v

    def m_order_list(self, status: str | None = None) -> dict:
        os_ = sorted((o for o in self.gw.orders.values() if o.seller_id == self.sid
                      and (not status or o.status == status)), key=lambda o: o.created_at, reverse=True)
        return self._env(orders=[self._order_view(o) for o in os_])

    def m_order_ship(self, order_id: str, carrier: str, tracking_number: str, idempotency_key: str) -> dict:
        def run():
            o = self._own_order(order_id)
            if o.status != "paid":
                raise invalid(f"출고할 수 있는 상태가 아닙니다 ({o.status}).")
            if not carrier.strip() or not tracking_number.strip().isdigit() or not 8 <= len(tracking_number.strip()) <= 20:
                raise invalid("택배사와 송장 번호(숫자 8~20자리)를 넣어 주세요.")
            self.gw.ship_demo(order_id, carrier.strip(), tracking_number.strip())
            return self._env(order=self._order_view(o))

        return self._write("seller.order.ship", idempotency_key,
                           {"order_id": order_id, "carrier": carrier, "tracking_number": tracking_number}, run)

    def m_return_respond(self, order_id: str, accept: bool, idempotency_key: str, note: str | None = None) -> dict:
        """반품 요청 수락 → 환불(PG 에스크로 환불 지시). 거절 → 사유와 함께 관제 분쟁으로 넘어가 운영팀이 중재."""
        def run():
            o = self._own_order(order_id)
            if o.status != "disputed":
                raise invalid(f"반품 요청 중인 주문이 아닙니다 ({o.status}).")
            if o.seller_response:
                raise invalid("이미 응답했습니다. 운영팀 중재를 기다려 주세요.")
            if not accept and not (note or "").strip():
                raise invalid("거절 사유를 적어 주세요. 운영팀이 중재할 때 봅니다.")
            o.seller_response = {"accept": bool(accept), "note": (note or "").strip()[:500], "at": self.gw.clock.now()}
            if accept:
                self.gw.resolve_return_demo(order_id, True)
            return self._env(order=self._order_view(o))

        return self._write("seller.return.respond", idempotency_key,
                           {"order_id": order_id, "accept": accept, "note": note}, run)

    # ------------------------------------------------------------ 정산

    def m_settlement_list(self) -> dict:
        items = []
        for o in sorted(self.gw.orders.values(), key=lambda o: o.created_at, reverse=True):
            if o.seller_id != self.sid or not o.settlement:
                continue
            s = o.settlement
            at = next((e["at"] for e in reversed(o.events) if e["status"] == "settled"), None)
            items.append({"order_id": o.order_id, "product_title": self.gw.products[o.product_id]["title"],
                          "fee_policy_version": s["fee_policy_version"], "gross": money(s["gross"]),
                          "fees": {k: money(v) for k, v in s["fees"].items()},
                          "payout": money(s.get("seller_payout", 0)), "settled_at": at})
        total = sum(i["payout"]["amount"] for i in items)
        return self._env(items=items, total_payout=money(total))


def seller_for(key: str | None, gw: Gateway | None = None) -> str | None:
    """API 키 → 판매자 ID. 관제가 발급한 키(nod_sk_…) 또는 환경 변수로 넣은 고정 키 (accounts.py)."""
    from . import accounts
    return accounts.seller_for(key, gw)
