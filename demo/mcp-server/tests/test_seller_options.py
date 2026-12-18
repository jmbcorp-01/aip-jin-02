"""상품 옵션(판매 단위): seller.offer.saveUnits, 분류별 항목, AI 초안·수요 신호, 대량 등록 옵션 열, 관제 항목 표."""
import pytest
from starlette.testclient import TestClient

from aip_demo import options, schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

NEW, BEAUTY, GADGET = "demo-seller-newshop", "demo-seller-beauty", "demo-seller-gadget"
TISSUE = "prd_SYN000000019"  # 합성 카탈로그: 예시 ○○ 물티슈 100매 (household/paper/tissue)


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START), extra_products=40)


@pytest.fixture
def call(gw):
    client = TestClient(build_app(gw))
    n, keys = iter(range(1, 100_000)), iter(range(1, 100_000))

    def go(path, token, method, **params):
        if method.split(".")[-1] in {"saveUnits", "upsert", "apply", "decide", "save", "approve"} \
                and "idempotency_key" not in params:
            params["idempotency_key"] = f"opt-key-{next(keys):05d}"
        res = client.post(path, headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            schema = "seller" if path == "/seller/rpc" else "admin"
            assert not schemas.errors_def(schema, method, res["result"]), (method, schemas.errors_def(schema, method, res["result"]))
        return res
    return go


@pytest.fixture
def seller(call):
    return lambda method, token=NEW, **p: call("/seller/rpc", token, method, **p)


@pytest.fixture
def admin(call):
    return lambda method, **p: call("/admin/rpc", "demo-op-alice", method, **p)


def reason(res):
    return res["error"]["data"]["reason"]


def tissue_units(*packs, price=1900):
    return [{"options": {"매수": "100매", "묶음 수": f"{n}팩"}, "item_price": price * n, "stock": 10 * n} for n in packs]


def test_normalize_values_to_one_shape():
    spec = options.AXES
    assert options.normalize("용량", "0.5L", spec["용량"])[0] == "500ml"
    assert options.normalize("용량", "1kg", spec["용량"])[0] == "1000g"
    assert options.normalize("용량", "256기가", spec["용량"])[0] == "256GB"
    assert options.normalize("색상", "검정", spec["색상"])[0] == "블랙"
    assert options.normalize("색상", "오트밀", spec["색상"])[0] == "오트밀"  # 판매자 고유 색은 그대로
    assert options.normalize("사이즈", "95", spec["사이즈"])[0] == "M(95)"
    val, err, sug = options.normalize("사이즈", "대", spec["사이즈"])
    assert val is None and "표준 사이즈" in err and sug == ["L(100)", "XL(105)"]
    assert options.normalize("사이즈(mm)", "US 7", spec["사이즈(mm)"])[0] == "250"
    assert options.normalize("매수", "100매입", spec["매수"])[0] == "100매"
    assert options.normalize("묶음 수", "3", {**spec["묶음 수"], "unit": "팩"})[0] == "3팩"


def test_lookup_gives_template_draft_and_demand(seller, gw):
    r = seller("seller.catalog.lookup", product_id=TISSUE)["result"]
    o = r["options"]
    assert o["template"]["name"] == "생활용품 › 화장지·물티슈"
    axes = {a["name"]: a for a in o["template"]["axes"]}
    assert axes["매수"]["required"] and axes["묶음 수"]["required"] and not axes["형태"]["required"]
    assert axes["묶음 수"]["unit"] == "팩"
    assert o["values"]["매수"][0] == {"value": "100매", "source": "title", "count": 0}
    assert o["values"]["묶음 수"][0]["value"] == "1팩"
    assert o["demand"]["verified_owners"] == gw.products[TISSUE]["demand"]["verified_owners"]
    assert o["demand"]["sellers"] == 0 and o["units"] == []


def test_save_units_goes_live_and_agents_see_variants(seller, gw):
    r = seller("seller.offer.saveUnits", product_id=TISSUE, units=tissue_units(1, 3, 10),
               shipping=0, ship_days=[1, 2])["result"]
    assert r["result"] == "live" and len(r["units"]) == 3
    labels = sorted(u["label"] for u in r["units"])
    assert labels == ["100매 · 10팩", "100매 · 1팩", "100매 · 3팩"]
    # AI 비서: 판매 단위마다 offer, 옵션과 매당 가격
    offers = gw.offers_list(TISSUE)["offers"]
    assert len(offers) == 3
    one = next(o for o in offers if o["variant"]["label"] == "100매 · 1팩")
    assert one["variant"]["unit_price"] == {"per": "1매", "amount": 19, "currency": "KRW", "total_quantity": "100매"}
    ten = next(o for o in offers if o["variant"]["label"] == "100매 · 10팩")
    assert ten["variant"]["unit_price"]["total_quantity"] == "1000매"
    for o in offers:
        assert not schemas.errors("offer", o)
    p = gw.catalog_get(TISSUE)["product"]
    assert {"name": "묶음 수", "values": ["1팩", "3팩", "10팩"]} in p["options"]
    assert not schemas.errors("product", p)


def test_save_units_rules(seller):
    # 필수 항목(묶음 수) 빠짐
    bad = seller("seller.offer.saveUnits", product_id=TISSUE, shipping=0,
                 units=[{"options": {"매수": "100매"}, "item_price": 1900, "stock": 5}])
    assert reason(bad) == "INVALID_REQUEST" and "묶음 수" in bad["error"]["data"]["message"]
    # 옵션 없는 '단일'도 필수 항목을 채워야 한다
    assert reason(seller("seller.offer.saveUnits", product_id=TISSUE, shipping=0,
                         units=[{"options": {}, "item_price": 1900, "stock": 5}])) == "INVALID_REQUEST"
    # 같은 옵션 두 번 ('3팩'과 '3'은 같은 값으로 맞춰짐)
    dup = tissue_units(3) + [{"options": {"매수": "100매", "묶음 수": "3"}, "item_price": 5000, "stock": 1}]
    assert "두 번" in seller("seller.offer.saveUnits", product_id=TISSUE, shipping=0, units=dup)["error"]["data"]["message"]
    # 판매 단위 0개
    off = [{**u, "active": False} for u in tissue_units(1)]
    assert "1개 이상" in seller("seller.offer.saveUnits", product_id=TISSUE, shipping=0, units=off)["error"]["data"]["message"]
    # 같은 바코드를 두 판매 단위에
    two = [{**u, "gtin": "8800050002601"} for u in tissue_units(1, 3)]
    assert "같은 바코드" in seller("seller.offer.saveUnits", product_id=TISSUE, shipping=0, units=two)["error"]["data"]["message"]


def test_resave_updates_adds_and_pauses(seller, gw):
    first = seller("seller.offer.saveUnits", product_id=TISSUE, units=tissue_units(1, 3, 10), shipping=0)["result"]
    ids = {u["label"]: u["offer_id"] for u in first["units"]}
    units = tissue_units(1, 3) + [{"options": {"매수": "70매", "묶음 수": "1팩"}, "item_price": 1500, "stock": 9}]
    units[0]["item_price"] = 1800
    r = seller("seller.offer.saveUnits", product_id=TISSUE, units=units, shipping=0)["result"]
    by = {u["label"]: u for u in r["units"]}
    assert by["100매 · 1팩"]["offer_id"] == ids["100매 · 1팩"] and by["100매 · 1팩"]["item_price"] == 1800
    assert by["100매 · 10팩"]["status"] == "paused"          # 목록에서 빠진 단위는 멈춤 (주문 기록 때문에 지우지 않음)
    assert by["70매 · 1팩"]["status"] == "active"
    assert len(gw.offers_list(TISSUE)["offers"]) == 3        # 멈춘 단위는 비서에게 안 보임
    # 옵션으로 파는 상품은 예전 upsert로 바꿀 수 없다
    assert reason(seller("seller.offer.upsert", product_id=TISSUE, item_price=1000, shipping=0, stock=1)) == "INVALID_REQUEST"


def test_legacy_single_offer_becomes_first_unit(seller, gw):
    # 옵션 없이 팔던 수분 크림(off_CREAMNEW001)에 용량 옵션을 붙이면 같은 판매 조건을 이어 쓴다
    r = seller("seller.offer.saveUnits", product_id="prd_CREAM0000001", shipping=2500,
               units=[{"options": {"용량": "50ml"}, "item_price": 17500, "stock": 3},
                      {"options": {"용량": "100ml"}, "item_price": 29000, "stock": 5}])["result"]
    assert r["result"] == "updated"
    by = {u["label"]: u for u in r["units"]}
    assert by["50ml"]["offer_id"] == "off_CREAMNEW001"
    assert by["100ml"]["unit_price"]["per"] == "100ml" and by["100ml"]["unit_price"]["amount"] == 29000
    assert gw.offers["off_CREAMNEW001"].variant["label"] == "50ml"


def test_review_category_claims_all_units_together(seller, admin, gw):
    # 건강식품은 관제 심사. 판매 단위 모두가 한 신청으로 가고, 승인하면 함께 열린다.
    units = [{"options": {"개수": "90정", "1회 분량": "1정"}, "item_price": 15000, "stock": 10},
             {"options": {"개수": "180정", "1회 분량": "1정"}, "item_price": 27000, "stock": 4}]
    r = seller("seller.offer.saveUnits", token=BEAUTY, product_id="prd_VITAMIND0001", units=units, shipping=0)["result"]
    assert r["result"] == "pending_review" and r["units"] == []
    assert [u["label"] for u in r["claim"]["units"]] == ["90정 · 1정", "180정 · 1정"]
    claim = next(c for c in admin("admin.claim.list")["result"]["items"] if c["claim_id"] == r["claim"]["claim_id"])
    assert len(claim["units"]) == 2
    admin("admin.claim.decide", claim_id=claim["claim_id"], approve=True)
    mine = [o for o in gw.offers.values() if o.seller_id == "slr_BEAUTYSHOP01" and o.product_id == "prd_VITAMIND0001"]
    assert sorted(o.variant["label"] for o in mine) == ["180정 · 1정", "90정 · 1정"]
    assert all(o.status == "active" for o in mine)


def test_agent_search_words_become_demand_signal(seller, gw):
    for _ in range(3):
        gw.catalog_search("물티슈 100매")
    gw.catalog_search("물티슈 드문말")  # 3번 미만은 보여 주지 않는다
    o = seller("seller.catalog.lookup", product_id=TISSUE)["result"]["options"]
    assert {"query": "물티슈 100매", "count": 3} in o["demand"]["agent_queries"]
    assert all(q["query"] != "물티슈 드문말" for q in o["demand"]["agent_queries"])


def test_bulk_option_columns(seller, gw):
    g = gw.products[TISSUE]["gtins"][0]
    shirt_like = gw.products["prd_CREAM0000001"]["gtins"][0]
    rows = [
        {"row": 2, "gtin": g, "item_price": 1900, "shipping": "무료", "stock": 120,
         "option1_name": "매수", "option1_value": "100매", "option2_name": "묶음 수", "option2_value": "1팩"},
        {"row": 3, "gtin": g, "item_price": 5200, "shipping": "무료", "stock": 80,
         "option1_name": "매수", "option1_value": "100매", "option2_name": "묶음 수", "option2_value": "3팩",
         "option_gtin": "8800050002601"},
        {"row": 4, "gtin": shirt_like, "item_price": 3900, "shipping": 3000, "stock": 20,
         "option1_name": "용량", "option1_value": ""},
        {"row": 5, "gtin": g, "item_price": 5200, "shipping": 0, "stock": 1,
         "option1_name": "매수", "option1_value": "100매", "option2_name": "묶음 수", "option2_value": "3팩"},
    ]
    chk = seller("seller.bulk.check", rows=rows)["result"]
    by = {c["row"]: c for c in chk["rows"]}
    assert by[2]["variant"]["label"] == "100매 · 1팩" and not by[2]["errors"]
    assert by[3]["variant"]["gtin"] == "8800050002601"
    # 같은 바코드·옵션이 두 줄
    assert by[3]["errors"] and by[5]["errors"]
    # 필수 값이 비면 사진·상품명에서 읽은 값을 제안
    assert by[4]["errors"][0]["field"] == "option1_value"
    assert by[4]["suggestions"] == [{"field": "option1_value", "values": ["50ml"]}]
    rows = rows[:2] + [{**rows[2], "option1_value": "50ml"}]
    chk = seller("seller.bulk.check", rows=rows)["result"]
    assert chk["summary"]["errors"] == 0 and chk["summary"]["products"] == 2 and chk["summary"]["units"] == 3
    job = seller("seller.bulk.apply", rows=rows, idempotency_key="bulk-opt-1")["result"]["job"]
    assert job["failed"] == []
    mine = sorted(o.variant["label"] for o in gw.offers.values() if o.seller_id == "slr_NEWSHOP0001"
                  and o.product_id == TISSUE)
    assert mine == ["100매 · 1팩", "100매 · 3팩"]
    assert gw.offers["off_CREAMNEW001"].variant["label"] == "50ml"   # 예전 '단일'을 이어 씀


def test_bulk_size_suggestion_and_old_five_column_file(seller, gw):
    g = gw.products[TISSUE]["gtins"][0]
    rows = [{"row": 2, "gtin": g, "item_price": 1900, "shipping": 0, "stock": 5,
             "option1_name": "매수", "option1_value": "100매", "option2_name": "묶음 수", "option2_value": "대"}]
    c = seller("seller.bulk.check", rows=rows)["result"]["rows"][0]
    assert c["errors"][0]["field"] == "option2_value"
    # 지금 쓰는 5열 파일: 옵션 열이 없으면 상품명에서 필수 항목을 읽어 '단일'을 만든다
    c = seller("seller.bulk.check", rows=[{"row": 2, "gtin": g, "item_price": 1900, "shipping": 0, "stock": 5}])["result"]["rows"][0]
    assert not c["errors"] and c["notes"] == ["상품명에서 매수 100매, 묶음 수 1팩 읽음"]
    assert c["variant"]["label"] == "100매 · 1팩"


def test_admin_templates_and_seller_made_axes(seller, admin, gw):
    v = admin("admin.options.get")["result"]
    assert any(t["prefix"] == "household/paper" for t in v["templates"])
    # 세 판매자가 '향'을 물티슈에 붙이면 승인 대기로 올라온다
    for i, tok in enumerate((NEW, BEAUTY, GADGET)):
        units = [{"options": {"매수": "100매", "묶음 수": "1팩", "향": f"무향{i}"}, "item_price": 1900, "stock": 3}]
        assert "result" in seller("seller.offer.saveUnits", token=tok, product_id=TISSUE, units=units, shipping=0)
    props = admin("admin.options.get")["result"]["proposals"]
    p = next(x for x in props if x["name"] == "향")
    assert p["prefix"] == "household/paper" and p["sellers"] == 3 and p["ready"]
    assert reason(admin("admin.options.approve", prefix="household/paper", name="향", reason="")) == "INVALID_REQUEST"
    after = admin("admin.options.approve", prefix="household/paper", name="향", reason="판매자 3곳 사용")["result"]
    t = next(x for x in after["templates"] if x["prefix"] == "household/paper")
    assert "향" in t["optional"] and all(x["name"] != "향" for x in after["proposals"])
    # 표 고치기: 그 밖의 분류 줄은 지울 수 없다
    no_default = [x for x in after["templates"] if x["prefix"]]
    assert reason(admin("admin.options.save", templates=no_default, reason="정리")) == "INVALID_REQUEST"
    rows = after["templates"]
    rows[0] = {**rows[0], "optional": rows[0]["optional"] + ["엠보싱"]}
    saved = admin("admin.options.save", templates=rows, reason="엠보싱 추가")["result"]
    assert "엠보싱" in saved["templates"][0]["optional"]
    assert gw.admin_audit[-1]["action"] == "options.save"
