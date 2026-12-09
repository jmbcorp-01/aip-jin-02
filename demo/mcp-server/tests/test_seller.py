"""판매자 메서드 (POST /seller/rpc, spec/v0.2/seller.md)."""
import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

NEW, BEAUTY = "demo-seller-newshop", "demo-seller-beauty"
WRITES = {"upsert", "setStock", "setStatus", "ship", "respond", "request", "decide", "create", "lift", "revoke", "resolve", "propose"}


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def client(gw):
    return TestClient(build_app(gw))


def _caller(client, path, default_token):
    n = iter(range(1, 10_000))
    keys = iter(range(1, 10_000))

    def call(method, token=default_token, **params):
        if method.split(".")[-1] in WRITES and "idempotency_key" not in params:
            params["idempotency_key"] = f"seller-key-{next(keys):04d}"
        res = client.post(path, headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            schema = "seller" if path == "/seller/rpc" else "admin"
            errors = schemas.errors_def(schema, method, res["result"])
            assert not errors, errors
        elif "data" in res["error"]:
            assert not schemas.errors("error", res["error"]["data"])
        return res
    return call


@pytest.fixture
def seller(client):
    return _caller(client, "/seller/rpc", NEW)


@pytest.fixture
def admin(client):
    return _caller(client, "/admin/rpc", "demo-op-alice")


def reason(res):
    return res["error"]["data"]["reason"]


def test_requires_seller_key(client):
    res = client.post("/seller/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "seller.me"})
    assert res.status_code == 401 and res.json()["error"]["data"]["reason"] == "PERMISSION_DENIED"
    # 운영자 토큰으로 판매자 메서드를, 판매자 키로 관제 메서드를 부를 수 없다
    res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {NEW}"},
                      json={"jsonrpc": "2.0", "id": 1, "method": "admin.dashboard"})
    assert res.status_code == 401


def test_lookup_shows_catalog_demand_and_market(seller):
    r = seller("seller.catalog.lookup", gtin="8801111222233")["result"]
    assert r["found"] and r["product"]["title"].startswith("예시 비타민D")
    assert r["demand"]["verified_owners"] == 57
    assert r["market"]["proxy_only"] is True        # 가입 판매자 없이 역주문만 있는 상품
    assert r["review_required"] is True             # 건강식품 = Claim 심사 카테고리
    assert r["pending_claim"]["claim_id"] == "clm_VITAMINNEW01"   # 시나리오에서 이미 신청해 둠
    miss = seller("seller.catalog.lookup", gtin="8809999000013")["result"]
    assert miss == {"spec_version": "0.2", "found": False, "gtin": "8809999000013", "product_request_pending": False}
    assert reason(seller("seller.catalog.lookup", gtin="12ab")) == "INVALID_REQUEST"


def test_upsert_goes_live_outside_review_categories(seller, gw):
    # 가전몰이 아닌 새 판매자가 가습기에 판매 조건: 심사 카테고리가 아니라 바로 판매
    r = seller("seller.offer.upsert", gtin="8802222333344", item_price=55000, shipping=0, stock=4,
               ship_days=[1, 2])["result"]
    assert r["result"] == "live" and r["offer"]["offer"]["status"] == "active"
    oid = r["offer"]["offer"]["offer_id"]
    assert oid in {o["offer_id"] for o in gw.offers_list("prd_HUMIDIFIER01")["offers"]}
    # 두 번째 upsert는 수정
    r2 = seller("seller.offer.upsert", product_id="prd_HUMIDIFIER01", item_price=53000, shipping=0, stock=6)["result"]
    assert r2["result"] == "updated" and r2["offer"]["offer"]["price"]["item"]["amount"] == 53000


def test_upsert_in_review_category_waits_for_admin(admin, gw):
    client = TestClient(build_app(gw))
    beauty = _caller(client, "/seller/rpc", BEAUTY)
    r = beauty("seller.offer.upsert", gtin="8801111222233", item_price=15500, shipping=0, stock=10)["result"]
    assert r["result"] == "pending_review" and r["offer"] is None
    assert reason(beauty("seller.offer.upsert", gtin="8801111222233", item_price=15000, shipping=0,
                         stock=10)) == "INVALID_REQUEST"   # 이미 심사 중
    claim = next(c for c in admin("admin.claim.list")["result"]["items"] if c["seller"]["seller_id"] == "slr_BEAUTYSHOP01")
    admin("admin.claim.decide", claim_id=claim["claim_id"], approve=True)
    offers = beauty("seller.offer.list")["result"]["offers"]
    assert any(o["product_title"].startswith("예시 비타민D") for o in offers)


def test_stock_and_pause(seller, gw):
    offers = seller("seller.offer.list")["result"]["offers"]
    cream = next(o for o in offers if o["offer"]["offer_id"] == "off_CREAMNEW001")
    gw.hold_create("off_CREAMNEW001", 2, "agent-hold-0001")
    assert reason(seller("seller.offer.setStock", offer_id="off_CREAMNEW001", stock=1)) == "INVALID_REQUEST"
    r = seller("seller.offer.setStock", offer_id="off_CREAMNEW001", stock=8)["result"]["offer"]
    assert r["reserved"] == 2 and r["offer"]["stock"]["available_quantity"] == 6 and cream["sold"] == 2
    seller("seller.offer.setStatus", offer_id="off_CREAMNEW001", status="paused")
    assert "off_CREAMNEW001" not in {o["offer_id"] for o in gw.offers_list("prd_CREAM0000001")["offers"]}
    # 남의 판매 조건은 못 건드린다
    assert reason(seller("seller.offer.setStock", offer_id="off_CREAMBEAUTY1", stock=1)) == "NOT_FOUND"


def test_admin_suspended_offer_cannot_be_reactivated(seller, admin):
    admin("admin.block.create", target_type="offer", target_id="off_SHAMPOONEW01", reason="가품 신고")
    assert reason(seller("seller.offer.setStatus", offer_id="off_SHAMPOONEW01", status="active")) == "ACCOUNT_SUSPENDED"


def test_ship_paid_order(seller):
    orders = seller("seller.order.list", status="paid")["result"]["orders"]
    o = orders[0]
    assert o["order"]["order_id"] == "ord_TOSHIP000001" and o["ship_by"]
    assert "ship_to_ref" in o
    assert reason(seller("seller.order.ship", order_id=o["order"]["order_id"], carrier="예시택배",
                         tracking_number="12")) == "INVALID_REQUEST"
    r = seller("seller.order.ship", order_id=o["order"]["order_id"], carrier="예시택배",
               tracking_number="998877665544")["result"]["order"]
    assert r["order"]["status"] == "shipped" and r["order"]["tracking"]["tracking_number"] == "998877665544"


def test_return_reject_goes_to_admin_dispute(admin, seller):
    o = seller("seller.order.list", status="disputed")["result"]["orders"][0]
    assert "깨져" in o["return_reason"]
    assert reason(seller("seller.return.respond", order_id=o["order"]["order_id"], accept=False)) == "INVALID_REQUEST"
    r = seller("seller.return.respond", order_id=o["order"]["order_id"], accept=False,
               note="출고 전 사진상 파손 없음")["result"]["order"]
    assert r["order"]["status"] == "disputed" and r["seller_response"]["accept"] is False
    d = admin("admin.dispute.list")["result"]["items"][0]
    assert d["seller_response"]["note"] == "출고 전 사진상 파손 없음"


def test_return_accept_refunds(seller):
    r = seller("seller.return.respond", order_id="ord_DISPUTE00001", accept=True)["result"]["order"]
    assert r["order"]["status"] == "refunded"


def test_product_request_reviewed_without_rewards(seller, admin, gw):
    assert reason(seller("seller.product.request", gtin="8801234567890", title="x")) == "INVALID_REQUEST"  # 체크 숫자
    req = seller("seller.product.request", gtin="8809999000013", title="예시 바디워시 500ml", brand="예시 리빙")["result"]
    rid = req["request"]["request_id"]
    assert seller("seller.catalog.lookup", gtin="8809999000013")["result"]["product_request_pending"] is True
    item = next(i for i in admin("admin.review.list")["result"]["items"] if i["registration_id"] == rid)
    assert item["source"] == "seller" and item["user"]["display"].startswith("판매자")
    admin("admin.review.decide", registration_id=rid, approve=True, category="household/bath/bodywash")
    look = seller("seller.catalog.lookup", gtin="8809999000013")["result"]
    assert look["found"] and look["demand"]["verified_owners"] == 0     # 판매자 요청은 실수요가 아니다
    assert not any(e["product_id"] == look["product"]["product_id"] for e in gw.rewards)


def test_settlement_list(seller):
    r = seller("seller.settlement.list")["result"]
    assert [i["order_id"] for i in r["items"]] == ["ord_SETTLED00001"]
    i = r["items"][0]
    # 신규 판매자 90일 수수료 면제: 플랫폼 수수료 0, 리워드 적립 0.2%
    assert i["fees"]["platform_fee"]["amount"] == 0
    assert i["payout"]["amount"] == i["gross"]["amount"] - i["fees"]["reward_fund"]["amount"]
    assert r["total_payout"] == i["payout"]


def test_suspended_seller_cannot_write(seller, admin):
    admin("admin.block.create", target_type="seller", target_id="slr_NEWSHOP0001", reason="정산 계좌 도용 의심")
    assert reason(seller("seller.offer.setStock", offer_id="off_CREAMNEW001", stock=5)) == "ACCOUNT_SUSPENDED"
    assert seller("seller.me")["result"]["seller"]["status"] == "suspended"


def test_console_samples_match_schema():
    """판매자 콘솔 미리보기·화면 테스트가 쓰는 샘플 응답도 스키마를 지켜야 한다 (tool/make_samples.py로 다시 뽑음)."""
    import json
    from pathlib import Path
    path = Path(__file__).resolve().parents[3] / "apps" / "seller_console_flutter" / "assets" / "sample_responses.json"
    for key, body in json.loads(path.read_text(encoding="utf-8")).items():
        assert not schemas.errors_def("seller", key.split(":")[0], body), key
