"""역주문(대행 구매) 운영 메서드 (admin.proxy.*, spec/v0.2/proxy.md)."""
import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, BOB, VIEWER = "demo-op-alice", "demo-op-bob", "demo-op-viewer"
QUEUED = "ord_PROXYQUEUE01"          # 비타민 D, 고객 결제 18,800원, 3시간 전
WRITES = {"assign", "purchase", "cancel", "ship", "upsert", "update"}


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def admin(gw):
    client = TestClient(build_app(gw))
    n = iter(range(1, 10_000))

    def call(method, token=ALICE, **params):
        if method.split(".")[-1] in WRITES and "idempotency_key" not in params:
            params["idempotency_key"] = f"proxy-key-{next(n):04d}"
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            errors = schemas.errors_def("admin", method, res["result"])
            assert not errors, errors
        else:
            assert not schemas.errors("error", res["error"]["data"])
        return res
    return call


def reason(res):
    return res["error"]["data"]["reason"]


def queued(admin):
    return next(i for i in admin("admin.proxy.queue")["result"]["items"] if i["order"]["order_id"] == QUEUED)


def test_queue_shows_candidates_cheapest_first(admin):
    res = admin("admin.proxy.queue")["result"]
    assert res["sla_hours"] == 24
    item = queued(admin)
    assert item["assigned_to"] is None and not item["overdue"]
    assert item["cost_cap"]["amount"] == 3000
    names = [c["store_name"] for c in item["candidates"]]
    assert names == ["예시 약국몰", "예시 건강마트 온라인"]          # 16,900 < 18,800
    pharm, health = item["candidates"]
    assert pharm["expected_gap"] == -1900 and pharm["within_cap"]
    assert pharm["stale"] and not health["stale"]                     # 30시간 전 확인 → 다시 확인


def test_roles_and_single_owner(admin):
    assert reason(admin("admin.proxy.assign", token=VIEWER, order_id=QUEUED)) == "PERMISSION_DENIED"
    # 맡지 않고는 구매 기록을 못 남긴다
    assert reason(admin("admin.proxy.purchase", order_id=QUEUED, source_id="pxp_VITHEALTH01", actual_cost=18800,
                        external_order_ref="HM-1", receipt_ref="rcpt-1")) == "PERMISSION_DENIED"
    assert admin("admin.proxy.assign", order_id=QUEUED)["result"]["item"]["assigned_to"] == "opr_ALICE00001"
    assert reason(admin("admin.proxy.assign", token=BOB, order_id=QUEUED)) == "PERMISSION_DENIED"
    assert reason(admin("admin.proxy.cancel", token=BOB, order_id=QUEUED, reason_code="other")) == "PERMISSION_DENIED"


def test_purchase_needs_receipt_and_respects_cap(admin, gw):
    admin("admin.proxy.assign", order_id=QUEUED)
    base = dict(order_id=QUEUED, source_id="pxp_VITHEALTH01", external_order_ref="HM-20261209-1")
    assert reason(admin("admin.proxy.purchase", actual_cost=18800, receipt_ref=" ", **base)) == "INVALID_REQUEST"
    # 18,800원 결제에 22,000원 → 차액 3,200원 > 한도 3,000원
    assert reason(admin("admin.proxy.purchase", actual_cost=22000, receipt_ref="rcpt-1", **base)) == "PRICE_CHANGED"
    assert gw.orders[QUEUED].status == "proxy_queued"

    item = admin("admin.proxy.purchase", actual_cost=21000, receipt_ref="rcpt-1", **base)["result"]["item"]
    assert item["order"]["status"] == "proxy_purchased"
    assert item["purchase"]["acquisition_cost"]["amount"] == 2200
    assert item["purchase"]["store_name"] == "예시 건강마트 온라인"
    # 산 가격이 최신 확인 가격이 된다
    assert gw.proxy_sources["pxp_VITHEALTH01"]["item"] == 18000
    assert gw.offers[gw.orders[QUEUED].offer_id].checked_at == gw.clock.now()

    # 송장 입력 대기 목록으로 넘어가고, 송장을 넣으면 고객 주문이 배송 중이 된다
    waiting = admin("admin.proxy.queue", status="proxy_purchased")["result"]["items"]
    assert [i["order"]["order_id"] for i in waiting] == [QUEUED]
    assert reason(admin("admin.proxy.ship", order_id=QUEUED, carrier="예시택배", tracking_number="12ab")) == "INVALID_REQUEST"
    shipped = admin("admin.proxy.ship", order_id=QUEUED, carrier="예시택배", tracking_number="123456789012")
    assert shipped["result"]["item"]["order"]["status"] == "shipped"

    audit = admin("admin.audit.list")["result"]["items"]
    assert {"proxy.assign", "proxy.purchase", "proxy.ship"} <= {a["action"] for a in audit}


def test_cancel_refunds_customer(admin, gw):
    admin("admin.proxy.assign", order_id=QUEUED)
    assert reason(admin("admin.proxy.cancel", order_id=QUEUED, reason_code="nope")) == "INVALID_REQUEST"
    item = admin("admin.proxy.cancel", order_id=QUEUED, reason_code="out_of_stock", note="두 곳 모두 품절")["result"]["item"]
    assert item["cancel_reason"] == "out_of_stock"
    assert gw.orders[QUEUED].status in ("cancelled", "refunded")
    assert any("판매처 품절: 두 곳 모두 품절" in (e.get("note") or "") for e in gw.orders[QUEUED].events)


def test_idempotent_purchase(admin):
    admin("admin.proxy.assign", order_id=QUEUED)
    args = dict(order_id=QUEUED, source_id="pxp_VITPHARM001", actual_cost=16900, external_order_ref="PH-1",
                receipt_ref="rcpt-2", idempotency_key="same-proxy-key")
    a = admin("admin.proxy.purchase", **args)["result"]
    b = admin("admin.proxy.purchase", **args)["result"]
    assert a == b
    assert reason(admin("admin.proxy.purchase", **{**args, "actual_cost": 17000})) == "IDEMPOTENCY_CONFLICT"


def test_overdue_after_sla(admin, gw):
    gw.clock.advance(22 * 3600)                    # 결제 3시간 전 + 22시간 = 25시간
    assert queued(admin)["overdue"]
    counts = admin("admin.dashboard")["result"]["counts"]
    assert counts["proxy_queue"] >= 1 and counts["proxy_overdue"] >= 1


def test_stores_rank_by_proxy_sales(admin):
    stores = admin("admin.proxy.stores")["result"]["items"]
    top = stores[0]
    assert top["store_id"] == "pxs_HEALTHMART01"                     # 지난 대행 구매 1건
    assert top["stats"]["proxy_orders"] == 1
    assert top["stats"]["acquisition_cost"]["amount"] == 500          # 19,300 - 18,800


def test_source_upsert_and_new_store(admin, gw):
    assert reason(admin("admin.proxy.source.upsert", product_id="prd_VITAMIND0001", item_price=-1, shipping=0,
                        store_id="pxs_HEALTHMART01")) == "INVALID_REQUEST"
    assert reason(admin("admin.proxy.source.upsert", product_id="prd_VITAMIND0001", item_price=15000,
                        shipping=0)) == "INVALID_REQUEST"           # 판매처 정보 없음
    res = admin("admin.proxy.source.upsert", product_id="prd_VITAMIND0001", item_price=15000, shipping=2500,
                store={"name": "예시 새 약국", "url": "https://newpharm.example", "contact": ""})["result"]["item"]
    assert res["store_name"] == "예시 새 약국" and not res["stale"]
    new = next(s for s in admin("admin.proxy.stores")["result"]["items"] if s["name"] == "예시 새 약국")
    assert new["lead_status"] == "new" and new["stats"]["products"] == 1
    # 같은 판매처·상품이면 새로 만들지 않고 고친다
    again = admin("admin.proxy.source.upsert", product_id="prd_VITAMIND0001", item_price=14500, shipping=2500,
                  store_id=new["store_id"], available=False)["result"]["item"]
    assert again["source_id"] == res["source_id"] and not again["available"]
    # 품절 표시된 판매처는 구매 후보에서 빠진다
    assert new["store_id"] not in {c["store_id"] for c in queued(admin)["candidates"]}


def test_lead_funnel(admin):
    assert reason(admin("admin.proxy.store.update", store_id="pxs_PHARMMALL001", lead_status="maybe")) == "INVALID_REQUEST"
    assert reason(admin("admin.proxy.store.update", store_id="pxs_PHARMMALL001", lead_status="joined")) == "INVALID_REQUEST"
    assert reason(admin("admin.proxy.store.update", token=VIEWER, store_id="pxs_PHARMMALL001",
                        lead_status="onboarding")) == "PERMISSION_DENIED"
    st = admin("admin.proxy.store.update", store_id="pxs_PHARMMALL001", lead_status="joined",
               seller_id="slr_NEWSHOP0001", note="입점 계약 완료")["result"]["item"]
    assert st["lead_status"] == "joined" and st["seller_id"] == "slr_NEWSHOP0001"
