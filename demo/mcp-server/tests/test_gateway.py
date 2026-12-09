"""게이트웨이 코어: 스펙 규칙과 스키마 준수."""
import copy
import json

import pytest

from aip_demo import schemas
from aip_demo.gateway import POLICY_PATH, GatewayError

ADDR, CARD, DECLINED = "addr_DEMOHOME01", "pm_DEMOCARD01", "pm_DECLINED01"


def reason_of(excinfo):
    err = excinfo.value
    assert not schemas.errors("error", err.data()), err.data()
    return err.reason


def buy(gw, offer_id, key, qty=1, **kw):
    hold = gw.hold_create(offer_id, qty, f"hold-{key}")["hold"]
    return hold, gw.order_create(hold["hold_id"], ADDR, CARD, f"order-{key}", **kw)


# ---------------------------------------------------------------- 스키마 준수

def test_every_view_matches_schema(gw):
    for pid in gw.products:
        assert schemas.errors("product", gw.catalog_get(pid)["product"]) == []
        for offer in gw.offers_list(pid)["offers"]:
            assert schemas.errors("offer", offer) == []
    for item in gw.reorder_list()["items"]:
        assert schemas.errors("reorder-item", item) == []
    m = gw.mandate_check(10000, "beauty/skincare/cream")["mandate"]
    assert schemas.errors("mandate-check", m) == []


def test_response_envelopes_match_schema(gw):
    checks = [
        ("catalog.search", gw.catalog_search("크림")),
        ("catalog.get", gw.catalog_get("prd_CREAM0000001")),
        ("offers.list", gw.offers_list("prd_CREAM0000001")),
        ("mandate.check", gw.mandate_check(10000, "beauty/skincare/cream")),
        ("reorder.list", gw.reorder_list()),
    ]
    h = gw.hold_create("off_HUMIDGADGET1", 1, "env-hold-01")
    checks.append(("hold", h))
    c = gw.mandate_request_confirmation(h["hold"]["hold_id"], "살까요?", "env-cfm-01")
    checks.append(("mandate.confirmation", c))
    checks.append(("confirmation.list", gw.confirmation_list()))
    checks.append(("mandate.confirmation",
                   gw.confirmation_respond(c["confirmation"]["confirmation_id"], True, "env-resp-01")))
    checks.append(("order", gw.order_create(h["hold"]["hold_id"], ADDR, CARD, "env-order-01",
                                            confirmation_id=c["confirmation"]["confirmation_id"])))
    checks.append(("registration", gw.registration_create(
        [{"upload_ref": "upl_ENV0000001", "kind": "front"}], "env-reg-001", barcode="8804444555566")))
    checks.append(("registration.list", gw.registration_list()))
    checks.append(("reward.ledger", gw.reward_ledger()))
    checks.append(("mandate", gw.mandate_get(gw.agent_id)))
    for envelope, body in checks:
        assert schemas.response_errors(envelope, body) == [], envelope


def test_all_responses_carry_spec_version(gw):
    assert gw.catalog_search("크림")["spec_version"] == "0.2"
    assert gw.reorder_list()["spec_version"] == "0.2"


# ---------------------------------------------------------------- 검색·광고·인젝션

def test_search_separates_ads_from_results(gw):
    r = gw.catalog_search("크림")
    assert [p["product_id"] for p in r["results"]] == ["prd_CREAM0000001"]
    # 대표 판매 조건은 가격 순: 광고 조건(20,000원)이 아니라 18,900원 조건
    assert r["results"][0]["best_offer"]["offer_id"] == "off_CREAMBEAUTY1"
    assert [o["offer_id"] for o in r["sponsored"]] == ["off_CREAMNEW001"]
    assert all(o["sponsored"] for o in r["sponsored"])


def test_seller_text_is_untrusted_and_not_searchable(gw):
    p = gw.catalog_get("prd_HUMIDIFIER01")["product"]
    assert p["seller_text"]["trust"] == "untrusted"
    # 판매자 문장 속 단어로는 검색되지 않는다
    assert gw.catalog_search("지시를")["results"] == []


def test_search_filters_fields_and_cursor(gw):
    r = gw.catalog_search(filters={"max_total": 20000}, fields=["title"], limit=2)
    assert all(set(p) == {"product_id", "title"} for p in r["results"])
    assert r["next_cursor"] == "2"
    rest = gw.catalog_search(filters={"max_total": 20000}, cursor=r["next_cursor"])
    ids = {p["product_id"] for p in r["results"]} | {p["product_id"] for p in rest["results"]}
    assert ids == {"prd_CREAM0000001", "prd_SHAMPOO00001", "prd_VITAMIND0001"}


def test_catalog_get_by_gtin(gw):
    assert gw.catalog_get(gtin="8809876543210")["product"]["product_id"] == "prd_SHAMPOO00001"


# ---------------------------------------------------------------- 홀드

def test_hold_prevents_double_selling(gw):
    gw.hold_create("off_SHAMPOONEW01", 1, "first-hold")  # 재고 1개
    with pytest.raises(GatewayError) as e:
        gw.hold_create("off_SHAMPOONEW01", 1, "second-hold")
    assert reason_of(e) == "OUT_OF_STOCK"
    assert e.value.next_actions == [{"type": "choose_alternative", "offer_ids": ["off_SHAMPOOPRX01"]}]


def test_hold_expiry_returns_stock(gw):
    h = gw.hold_create("off_SHAMPOONEW01", 1, "expiring-hold")["hold"]
    gw.advance_time_demo(901)
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, CARD, "late-order")
    assert reason_of(e) == "HOLD_EXPIRED"
    assert gw.hold_create("off_SHAMPOONEW01", 1, "rehold-key")["hold"]["status"] == "active"


def test_hold_limit(gw):
    for i in range(5):
        gw.hold_create("off_CREAMPROXY01", 1, f"limit-{i:04d}")
    with pytest.raises(GatewayError) as e:
        gw.hold_create("off_CREAMPROXY01", 1, "limit-over")
    assert reason_of(e) == "HOLD_LIMIT_EXCEEDED"


def test_release_frees_stock(gw):
    h = gw.hold_create("off_SHAMPOONEW01", 1, "release-me")["hold"]
    assert gw.hold_release(h["hold_id"])["hold"]["status"] == "released"
    gw.hold_create("off_SHAMPOONEW01", 1, "after-release")


# ---------------------------------------------------------------- 멱등성

def test_idempotent_order_creates_one_order(gw):
    h = gw.hold_create("off_CREAMBEAUTY1", 1, "idem-hold")["hold"]
    a = gw.order_create(h["hold_id"], ADDR, CARD, "idem-order")
    b = gw.order_create(h["hold_id"], ADDR, CARD, "idem-order")
    assert a == b and len([o for o in gw.orders.values() if o.agent_id == gw.agent_id]) == 1


def test_same_key_different_request_rejected(gw):
    gw.hold_create("off_CREAMBEAUTY1", 1, "dup-key-1")
    with pytest.raises(GatewayError) as e:
        gw.hold_create("off_CREAMBEAUTY1", 2, "dup-key-1")
    assert reason_of(e) == "IDEMPOTENCY_CONFLICT"


def test_missing_things_are_not_found(gw):
    for call in (lambda: gw.catalog_get("prd_NOSUCHTHING1"),
                 lambda: gw.order_get("ord_NOSUCHTHING1"),
                 lambda: gw.hold_create("off_NOSUCHTHING1", 1, "missing-offer")):
        with pytest.raises(GatewayError) as e:
            call()
        assert reason_of(e) == "NOT_FOUND"


# ---------------------------------------------------------------- 위임·확인

def test_over_limit_needs_user_confirmation(gw):
    h = gw.hold_create("off_HUMIDGADGET1", 1, "humid-hold")["hold"]  # 59,000원 > 건당 50,000원
    m = gw.mandate_check(59000, "appliance/small/humidifier")["mandate"]
    assert m["reason"] == "over_per_order_limit"
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, CARD, "humid-order-1")
    assert reason_of(e) == "CONFIRMATION_REQUIRED"

    cid = gw.mandate_request_confirmation(h["hold_id"], "가습기 59,000원 구매할까요?", "humid-cfm-1")["confirmation"]["confirmation_id"]
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, CARD, "humid-order-2", confirmation_id=cid)
    assert e.value.reason == "CONFIRMATION_REQUIRED" and e.value.retryable  # 아직 대기 중

    gw.user_respond_demo(cid, True)
    assert gw.mandate_get_confirmation(cid)["confirmation"]["status"] == "approved"
    order = gw.order_create(h["hold_id"], ADDR, CARD, "humid-order-2", confirmation_id=cid)["order"]
    assert order["status"] == "paid"


def test_rejected_confirmation(gw):
    h = gw.hold_create("off_HUMIDGADGET1", 1, "humid-hold-r")["hold"]
    cid = gw.mandate_request_confirmation(h["hold_id"], "살까요?", "humid-cfm-r")["confirmation"]["confirmation_id"]
    gw.user_respond_demo(cid, False)
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, CARD, "humid-order-r", confirmation_id=cid)
    assert reason_of(e) == "CONFIRMATION_REJECTED"


def test_category_not_allowed(gw):
    assert gw.mandate_check(10000, "electronics/audio/earbuds")["mandate"]["reason"] == "category_not_allowed"


def test_payment_declined_keeps_hold(gw):
    h = gw.hold_create("off_CREAMBEAUTY1", 1, "decl-hold")["hold"]
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, DECLINED, "decl-order")
    assert reason_of(e) == "PAYMENT_DECLINED"
    assert gw.order_create(h["hold_id"], ADDR, CARD, "decl-order-2")["order"]["status"] == "paid"


# ---------------------------------------------------------------- 주문·에스크로·정산

def test_partner_order_full_lifecycle_and_fee(gw):
    _, r = buy(gw, "off_CREAMBEAUTY1", "life")
    oid = r["order"]["order_id"]
    gw.ship_demo(oid)
    with pytest.raises(GatewayError) as e:
        gw.order_cancel(oid, "변심", "cancel-after-ship")
    assert reason_of(e) == "NOT_CANCELLABLE"
    gw.deliver_demo(oid)
    gw.advance_time_demo(7 * 86400 + 1)  # auto_confirm_days 경과
    order = gw.order_get(oid)["order"]
    assert schemas.errors("order", order) == []
    assert [e["status"] for e in order["events"]] == [
        "created", "paid", "shipped", "delivered", "confirmed", "settled"]
    s = gw.settlement_demo(oid)
    assert s["fees"]["platform_fee"] == 189          # 1% of 18,900
    assert s["fees"]["reward_fund"] == 37            # 0.2%
    assert s["seller_payout"] == 18900 - 189 - 37


def test_new_seller_fee_exemption(gw):
    _, r = buy(gw, "off_CREAMNEW001", "newseller")   # 가입 12일 된 판매자
    oid = r["order"]["order_id"]
    for step in (gw.ship_demo, gw.deliver_demo, gw.user_confirm_demo):
        step(oid)
    assert gw.settlement_demo(oid)["fees"]["platform_fee"] == 0


def test_policy_change_applies_only_to_new_holds(gw):
    old_hold, _ = buy(gw, "off_CREAMBEAUTY1", "before-change")
    policy = json.loads(POLICY_PATH.read_text(encoding="utf-8"))
    new = copy.deepcopy(policy)
    new["version"] = "2026.12.demo2"
    new["effective_from"] = "2026-12-09T11:00:00+09:00"
    new["rules"][0]["rate_bps"] = 250
    gw.set_fee_policy(new)
    new_hold, _ = buy(gw, "off_CREAMBEAUTY1", "after-change")
    assert old_hold["fee_policy_version"] == "2026.12.demo"
    assert new_hold["fee_policy_version"] == "2026.12.demo2"
    fees = []
    for o in [o for o in gw.orders.values() if o.agent_id == gw.agent_id]:
        for step in (gw.ship_demo, gw.deliver_demo, gw.user_confirm_demo):
            step(o.order_id)
        fees.append(gw.settlement_demo(o.order_id)["fees"]["platform_fee"])
    assert sorted(fees) == [189, 472]


def test_invalid_policy_rejected(gw):
    with pytest.raises(ValueError):
        gw.set_fee_policy({"version": "x"})


def test_cancel_before_ship_refunds_and_restocks(gw):
    _, r = buy(gw, "off_SHAMPOONEW01", "cxl")
    order = gw.order_cancel(r["order"]["order_id"], "변심", "cancel-key-1")["order"]
    assert [e["status"] for e in order["events"]][-2:] == ["cancelled", "refunded"]
    gw.hold_create("off_SHAMPOONEW01", 1, "after-cancel")  # 재고가 돌아왔다


def test_return_request_after_delivery(gw):
    _, r = buy(gw, "off_CREAMBEAUTY1", "ret")
    oid = r["order"]["order_id"]
    gw.ship_demo(oid)
    gw.deliver_demo(oid)
    assert gw.order_request_return(oid, "파손", "return-key-1")["order"]["status"] == "disputed"
    assert gw.resolve_return_demo(oid, True)["status"] == "refunded"


# ---------------------------------------------------------------- 역주문

def test_proxy_order_within_cost_cap(gw):
    _, r = buy(gw, "off_VITAMINPRX01", "prx")
    order = r["order"]
    assert order["merchant_of_record"] == "gateway" and order["status"] == "proxy_queued"
    oid = order["order_id"]
    gw.proxy_purchase_demo(oid, 20800)  # 고객 결제 18,800원보다 2,000원 비싸지만 한도 3,000원 이내
    for step in (gw.ship_demo, gw.deliver_demo, gw.user_confirm_demo):
        step(oid)
    s = gw.settlement_demo(oid)
    assert s["fees"]["platform_fee"] == 0 and s["proxy_cost"] == 20800
    assert s["gateway_net"] == 18800 - 20800 - s["fees"]["reward_fund"]


def test_proxy_order_over_cost_cap_is_refunded(gw):
    _, r = buy(gw, "off_VITAMINPRX01", "prx2")
    o = gw.proxy_purchase_demo(r["order"]["order_id"], 22000)  # 손실 3,200원 > 한도 3,000원
    assert o["status"] == "refunded"


# ---------------------------------------------------------------- 재구매 목록

def test_reorder_list_due_and_updates_after_purchase(gw):
    due = [i["product_id"] for i in gw.reorder_list(due_within_days=14)["items"]]
    assert due == ["prd_VITAMIND0001", "prd_SHAMPOO00001"]
    buy(gw, "off_SHAMPOOPRX01", "reorder")
    due = [i["product_id"] for i in gw.reorder_list(due_within_days=14)["items"]]
    assert due == ["prd_VITAMIND0001"]


def test_blocked_agent(gw):
    gw.blocked_agents.add(gw.agent_id)
    with pytest.raises(GatewayError) as e:
        gw.catalog_search("크림")
    assert reason_of(e) == "AGENT_BLOCKED"
