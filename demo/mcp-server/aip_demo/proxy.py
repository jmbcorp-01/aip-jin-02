"""역주문(대행 구매) 운영 메서드 (`admin.proxy.*`, spec/v0.2/proxy.md).

가입하지 않은 판매처에서 팔리는 상품을 고객이 사면, 게이트웨이가 판매 주체가 되어 운영팀이 그 판매처에서 대신 산다.
- 사람이 한다: 판매처 가격은 운영자가 직접 확인해 적고, 주문도 운영자가 판매처에서 직접 넣는다.
  판매처 페이지를 긁어 오거나 자동으로 결제하는 기능은 만들지 않는다 (판매처 약관·법률 검토 전).
- 한 주문은 한 운영자가 맡는다 (이중 구매 방지). 구매 기록에는 외부 주문 번호와 영수증이 필요하다.
- 고객 결제액보다 비싸게 산 차액은 정책의 proxy_cost_cap 안에서만 게이트웨이가 부담하고, 손실이 아니라
  판매자 확보 비용(acquisition_cost)으로 집계한다. 판매처별 실적은 가입 유도(영업) 자료가 된다.
"""
from __future__ import annotations

from datetime import timedelta
from typing import TYPE_CHECKING

from .gateway import GatewayError, OrderState, invalid, money, new_id, not_found, ts

if TYPE_CHECKING:
    from .gateway import Gateway

LEAD_STATUSES = ["new", "contacted", "onboarding", "joined", "declined"]
CANCEL_REASONS = {"out_of_stock": "판매처 품절", "price_over_cap": "판매처 가격 상승이 부담 한도를 넘음",
                  "store_unreachable": "판매처 주문 불가", "other": "기타"}


class ProxyOps:
    """Admin에 섞어 쓰는 역주문 메서드. self.gw, self.op, self._write, self._log, self._env를 쓴다."""

    gw: "Gateway"
    op: dict

    # ------------------------------------------------------------ 보기

    def _proxy_rule(self, name: str) -> int:
        return self.gw.current_policy()["operational"].get("proxy", {}).get(name, 24)

    def _sla_hours(self) -> int:
        return self._proxy_rule("purchase_sla_hours")

    def _cap(self, o: OrderState) -> int:
        return self.gw._rule_amount(self.gw.policy(o.fee_policy_version), "proxy_cost_cap", o, base=0)

    def _source_view(self, s: dict, o: OrderState | None = None) -> dict:
        gw = self.gw
        cost = s["item"] * (o.quantity if o else 1) + s["shipping"]
        v = {"source_id": s["source_id"], "store_id": s["store_id"], "store_name": gw.proxy_stores[s["store_id"]]["name"],
             "product_id": s["product_id"], "product_title": gw.products[s["product_id"]]["title"],
             "item": money(s["item"]), "shipping": money(s["shipping"]), "available": s["available"],
             "checked_at": ts(s["checked_at"]), "checked_by": s["checked_by"],
             "stale": gw.clock.now() - s["checked_at"] > timedelta(hours=self._proxy_rule("source_stale_hours"))}
        if o is not None:
            v["expected_cost"] = money(cost)
            v["expected_gap"] = cost - o.total          # +면 게이트웨이 부담, -면 남음
            v["within_cap"] = cost - o.total <= self._cap(o)
        return v

    def _proxy_view(self, o: OrderState) -> dict:
        gw = self.gw
        p = o.proxy or {}
        paid_at = next((e["at"] for e in o.events if e["status"] == "paid"), ts(o.created_at))
        sources = sorted((s for s in gw.proxy_sources.values() if s["product_id"] == o.product_id and s["available"]),
                         key=lambda s: s["item"] * o.quantity + s["shipping"])
        v = {"order": gw.order_view(o), "product_title": gw.products[o.product_id]["title"], "quantity": o.quantity,
             "paid_at": paid_at, "purchase_due": ts(o.created_at + timedelta(hours=self._sla_hours())),
             "overdue": o.status == "proxy_queued" and gw.clock.now() > o.created_at + timedelta(hours=self._sla_hours()),
             "cost_cap": money(self._cap(o)), "assigned_to": p.get("assigned_to"),
             "candidates": [self._source_view(s, o) for s in sources]}
        if p.get("purchase"):
            b = p["purchase"]
            v["purchase"] = {**{k: b[k] for k in ("store_id", "source_id", "external_order_ref", "receipt_ref", "by")},
                             "store_name": gw.proxy_stores[b["store_id"]]["name"],
                             "actual_cost": money(b["actual_cost"]), "at": ts(b["at"]),
                             "acquisition_cost": money(max(b["actual_cost"] - o.total, 0))}
        if p.get("cancel_reason"):
            v["cancel_reason"] = p["cancel_reason"]
        return v

    def m_proxy_queue(self, status: str = "proxy_queued") -> dict:
        """대행 구매할 주문(proxy_queued) 또는 송장 입력할 주문(proxy_purchased). 먼저 들어온 순."""
        if status not in ("proxy_queued", "proxy_purchased"):
            raise invalid("status는 proxy_queued 또는 proxy_purchased입니다.")
        os_ = sorted((o for o in self.gw.orders.values() if o.fulfillment_type == "proxy" and o.status == status),
                     key=lambda o: o.created_at)
        return self._env(items=[self._proxy_view(o) for o in os_], sla_hours=self._sla_hours())

    # ------------------------------------------------------------ 처리

    def _proxy_order(self, order_id: str, status: str) -> OrderState:
        o = self.gw.orders.get(order_id)
        if not o or o.fulfillment_type != "proxy":
            raise not_found("역주문 주문을 찾을 수 없습니다.")
        if o.status != status:
            raise invalid(f"이 작업을 할 수 있는 상태가 아닙니다 ({o.status}).")
        return o

    def _mine(self, o: OrderState) -> None:
        owner = (o.proxy or {}).get("assigned_to")
        if owner != self.op["operator_id"]:
            raise GatewayError("PERMISSION_DENIED", "이 주문을 맡은 운영자만 처리할 수 있습니다. 먼저 '맡기'를 하세요."
                               if not owner else f"다른 운영자({owner})가 맡은 주문입니다.")

    def m_proxy_assign(self, order_id: str, idempotency_key: str) -> dict:
        def run():
            o = self._proxy_order(order_id, "proxy_queued")
            owner = (o.proxy or {}).get("assigned_to")
            if owner and owner != self.op["operator_id"]:
                raise GatewayError("PERMISSION_DENIED", f"다른 운영자({owner})가 이미 맡았습니다.")
            o.proxy = {**(o.proxy or {}), "assigned_to": self.op["operator_id"], "assigned_at": self.gw.clock.now()}
            self._log("proxy.assign", "order", order_id)
            return self._env(item=self._proxy_view(o))

        return self._write("admin.proxy.assign", idempotency_key, {"order_id": order_id}, run)

    def m_proxy_purchase(self, order_id: str, source_id: str, actual_cost: int, external_order_ref: str,
                         receipt_ref: str, idempotency_key: str) -> dict:
        """판매처에서 직접 산 결과를 적는다. actual_cost = 판매처에 실제로 낸 금액(배송비 포함)."""
        params = dict(order_id=order_id, source_id=source_id, actual_cost=actual_cost,
                      external_order_ref=external_order_ref, receipt_ref=receipt_ref)

        def run():
            gw = self.gw
            o = self._proxy_order(order_id, "proxy_queued")
            self._mine(o)
            src = gw.proxy_sources.get(source_id)
            if not src or src["product_id"] != o.product_id:
                raise not_found("이 상품의 판매처 가격 기록을 찾을 수 없습니다.")
            if not isinstance(actual_cost, int) or isinstance(actual_cost, bool) or actual_cost <= 0:
                raise invalid("actual_cost는 판매처에 낸 금액(원, 배송비 포함)입니다.")
            if not (external_order_ref or "").strip() or not (receipt_ref or "").strip():
                raise invalid("판매처 주문 번호와 영수증(receipt_ref)이 필요합니다. 정산·세무 증빙입니다.")
            cap = self._cap(o)
            gap = actual_cost - o.total
            if gap > cap:
                raise GatewayError("PRICE_CHANGED",
                                   f"고객 결제액보다 {gap:,}원 비쌉니다 (부담 한도 {cap:,}원). 다른 판매처를 찾거나 취소하세요.")
            o.proxy_cost = actual_cost
            o.proxy["purchase"] = {"store_id": src["store_id"], "source_id": source_id, "actual_cost": actual_cost,
                                   "external_order_ref": external_order_ref.strip()[:100],
                                   "receipt_ref": receipt_ref.strip()[:100], "by": self.op["operator_id"],
                                   "at": gw.clock.now()}
            # 산 가격이 곧 최신 확인 가격이다
            src.update(item=(actual_cost - src["shipping"]) // max(o.quantity, 1) if actual_cost > src["shipping"]
                       else src["item"], checked_at=gw.clock.now(), checked_by=self.op["operator_id"])
            gw.offers[o.offer_id].checked_at = gw.clock.now()
            note = f"{gw.proxy_stores[src['store_id']]['name']}에서 대행 구매 완료"
            if gap > 0:
                note += f", 차액 {gap:,}원은 판매자 확보 비용"
            gw._move(o, "proxy_purchased", note)
            self._log("proxy.purchase", "order", order_id, None, store_id=src["store_id"], actual_cost=actual_cost,
                      gap=gap, external_order_ref=external_order_ref)
            return self._env(item=self._proxy_view(o))

        return self._write("admin.proxy.purchase", idempotency_key, params, run)

    def m_proxy_cancel(self, order_id: str, reason_code: str, idempotency_key: str, note: str | None = None) -> dict:
        """대행 구매를 못 하면 취소하고 PG 에스크로 환불을 지시한다 (고객 비서는 order.get으로 확인)."""
        def run():
            o = self._proxy_order(order_id, "proxy_queued")
            self._mine(o)
            if reason_code not in CANCEL_REASONS:
                raise invalid(f"reason_code는 {sorted(CANCEL_REASONS)} 중 하나입니다.")
            text = CANCEL_REASONS[reason_code] + (f": {note.strip()[:200]}" if note and note.strip() else "")
            o.proxy["cancel_reason"] = reason_code
            self.gw._cancel(o, "대행 구매 불가 (" + text + ")")
            self._log("proxy.cancel", "order", order_id, text)
            return self._env(item=self._proxy_view(o))

        return self._write("admin.proxy.cancel", idempotency_key,
                           {"order_id": order_id, "reason_code": reason_code, "note": note}, run)

    def m_proxy_ship(self, order_id: str, carrier: str, tracking_number: str, idempotency_key: str) -> dict:
        def run():
            o = self._proxy_order(order_id, "proxy_purchased")
            self._mine(o)
            if not carrier.strip() or not tracking_number.strip().isdigit() or not 8 <= len(tracking_number.strip()) <= 20:
                raise invalid("택배사와 송장 번호(숫자 8~20자리)를 넣어 주세요.")
            self.gw.ship_demo(order_id, carrier.strip(), tracking_number.strip())
            self._log("proxy.ship", "order", order_id)
            return self._env(item=self._proxy_view(o))

        return self._write("admin.proxy.ship", idempotency_key,
                           {"order_id": order_id, "carrier": carrier, "tracking_number": tracking_number}, run)

    # ------------------------------------------------------------ 판매처와 가입 유도

    def _store_view(self, st: dict) -> dict:
        gw = self.gw
        orders = [o for o in gw.orders.values() if (o.proxy or {}).get("purchase", {}).get("store_id") == st["store_id"]
                  and o.status not in ("cancelled", "refunded")]
        pids = {s["product_id"] for s in gw.proxy_sources.values() if s["store_id"] == st["store_id"]}
        owners = sum(gw.products[p]["demand"].get("verified_owners", 0) for p in pids)
        return {"store_id": st["store_id"], "name": st["name"], "url": st["url"], "contact": st["contact"],
                "lead_status": st["lead_status"], "seller_id": st["seller_id"], "note": st["note"],
                "updated_at": ts(st["updated_at"]),
                "stats": {"proxy_orders": len(orders), "gmv": money(sum(o.total for o in orders)),
                          "acquisition_cost": money(sum(max((o.proxy_cost or 0) - o.total, 0) for o in orders)),
                          "products": len(pids), "verified_owners": owners},
                "sources": [self._source_view(s) for s in gw.proxy_sources.values() if s["store_id"] == st["store_id"]]}

    def m_proxy_stores(self) -> dict:
        """가입하지 않은 판매처 목록. 대신 판 실적이 많은 곳부터 (가입 유도 우선순위)."""
        stores = [self._store_view(s) for s in self.gw.proxy_stores.values()]
        stores.sort(key=lambda v: (-v["stats"]["gmv"]["amount"], -v["stats"]["verified_owners"], v["name"]))
        return self._env(items=stores)

    def m_proxy_source_upsert(self, product_id: str, item_price: int, shipping: int, idempotency_key: str,
                              store_id: str | None = None, store: dict | None = None, available: bool = True) -> dict:
        """운영자가 판매처 페이지에서 직접 확인한 가격을 적는다 (자동 수집 없음). 새 판매처면 store={name, url, contact}."""
        params = dict(product_id=product_id, item_price=item_price, shipping=shipping, store_id=store_id,
                      store=store, available=available)

        def run():
            gw = self.gw
            if product_id not in gw.products:
                raise not_found("상품을 찾을 수 없습니다.")
            for name, v in (("item_price", item_price), ("shipping", shipping)):
                if not isinstance(v, int) or isinstance(v, bool) or v < 0:
                    raise invalid(f"{name}는 0 이상의 정수입니다.")
            now = gw.clock.now()
            sid = store_id
            if not sid:
                if not store or not (store.get("name") or "").strip():
                    raise invalid("store_id 또는 새 판매처 정보 store={name, url, contact}가 필요합니다.")
                sid = new_id("pxs")
                gw.proxy_stores[sid] = {"store_id": sid, "name": store["name"].strip()[:100],
                                        "url": (store.get("url") or "").strip()[:300],
                                        "contact": (store.get("contact") or "").strip()[:200],
                                        "lead_status": "new", "seller_id": None, "note": None, "updated_at": now}
            elif sid not in gw.proxy_stores:
                raise not_found("판매처를 찾을 수 없습니다.")
            src = next((s for s in gw.proxy_sources.values() if s["store_id"] == sid and s["product_id"] == product_id), None)
            if not src:
                src = {"source_id": new_id("pxp"), "store_id": sid, "product_id": product_id}
                gw.proxy_sources[src["source_id"]] = src
            src.update(item=item_price, shipping=shipping, available=bool(available), checked_at=now,
                       checked_by=self.op["operator_id"])
            # 이 상품의 역주문 조건에 "재고 확인 시각"을 새로 찍는다 (에이전트가 보는 stock.checked_at)
            for o in gw.offers.values():
                if o.product_id == product_id and o.fulfillment_type == "proxy":
                    o.checked_at = now
            self._log("proxy.source", "store", sid, None, product_id=product_id, item=item_price, shipping=shipping,
                      available=bool(available))
            return self._env(item=self._source_view(src))

        return self._write("admin.proxy.source.upsert", idempotency_key, params, run)

    def m_proxy_store_update(self, store_id: str, idempotency_key: str, lead_status: str | None = None,
                             note: str | None = None, seller_id: str | None = None) -> dict:
        """가입 유도 진행 상황. joined면 가입한 판매자 ID를 연결한다 (이후 그 판매자가 판매 조건을 걸면 역주문 대신 제휴 판매)."""
        def run():
            gw = self.gw
            st = gw.proxy_stores.get(store_id)
            if not st:
                raise not_found("판매처를 찾을 수 없습니다.")
            if lead_status is not None and lead_status not in LEAD_STATUSES:
                raise invalid(f"lead_status는 {LEAD_STATUSES} 중 하나입니다.")
            if lead_status == "joined" and not (seller_id or st["seller_id"]):
                raise invalid("가입 완료(joined)에는 판매자 ID(seller_id)가 필요합니다.")
            if seller_id is not None and seller_id not in gw.sellers:
                raise not_found("판매자를 찾을 수 없습니다.")
            if lead_status is not None:
                st["lead_status"] = lead_status
            if seller_id is not None:
                st["seller_id"] = seller_id
            if note is not None:
                st["note"] = note.strip()[:500]
            st["updated_at"] = gw.clock.now()
            self._log("proxy.lead", "store", store_id, note, lead_status=st["lead_status"], seller_id=st["seller_id"])
            return self._env(item=self._store_view(st))

        return self._write("admin.proxy.store.update", idempotency_key,
                           {"store_id": store_id, "lead_status": lead_status, "note": note, "seller_id": seller_id}, run)
