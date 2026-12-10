"""판매자 홈과 대량 등록 (seller.home / seller.bulk.check / seller.bulk.apply / seller.job.list)."""
import time

import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

NEW, GADGET = "demo-seller-newshop", "demo-seller-gadget"


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START), extra_products=12_000)


@pytest.fixture
def seller(gw):
    client = TestClient(build_app(gw))
    n = iter(range(1, 100_000))

    def call(method, key=NEW, **params):
        res = client.post("/seller/rpc", headers={"Authorization": f"Bearer {key}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            assert not schemas.errors_def("seller", method, res["result"]), method
        return res
    return call


def syn(gw, i):
    return gw.products[f"prd_SYN{i:09d}"]["gtins"][0]


def row(n, gtin, price=9900, shipping=0, stock=10, **kw):
    return {"row": n, "gtin": gtin, "item_price": price, "shipping": shipping, "stock": stock, **kw}


def test_home_shows_todo_and_demand(seller):
    h = seller("seller.home")["result"]
    assert h["todo"]["to_ship"] == len(h["ship_queue"]) >= 1
    assert h["todo"]["returns_waiting"] >= 1
    # 샴푸는 재고 1개 → 재고 부족
    assert any(o["offer"]["offer_id"] == "off_SHAMPOONEW01" for o in h["low_stock"])
    owners = [d["verified_owners"] for d in h["demand"]]
    assert owners == sorted(owners, reverse=True) and len(owners) == 5
    # 이미 판매 조건을 건 상품은 수요 목록에 없다
    assert "prd_CREAM0000001" not in {d["product_id"] for d in h["demand"]}


def test_check_marks_only_cells_to_fix(seller, gw):
    rows = [
        row(2, syn(gw, 1), price="12,900", shipping="무료"),  # 엑셀 서식 그대로
        row(3, "8809876543210", price=12000),                 # 이미 건 샴푸 → 조건 변경
        row(4, syn(gw, 8)),                                   # 건강식품 → 심사
        row(5, "880123456789"),                               # 12자리, 체크 숫자 틀림
        row(6, syn(gw, 2), price="", stock="열개"),
        row(7, syn(gw, 3)), row(8, syn(gw, 3)),               # 같은 바코드 두 번
        row(9, "8806666777780"),                              # 형식은 맞고 카탈로그에 없음
        row(10, "8801234567893", price=1000),                 # 이미 건 크림, 최저가보다 많이 낮음
        row(11, syn(gw, 4), ship_min=5, ship_max=2),
    ]
    r = seller("seller.bulk.check", rows=rows)["result"]
    by = {x["row"]: x for x in r["rows"]}
    assert by[2]["action"] == "new" and by[2]["values"]["item_price"] == 12900 and by[2]["values"]["shipping"] == 0
    assert by[3]["action"] == "update"
    assert by[4]["action"] == "review"
    assert by[5]["errors"][0]["message"] == "바코드 체크 숫자가 맞지 않음"
    assert {e["field"] for e in by[6]["errors"]} == {"item_price", "stock"}
    assert "8행" in by[7]["errors"][0]["message"] and "7행" in by[8]["errors"][0]["message"]
    assert by[9]["errors"][0]["message"].startswith("카탈로그에 없음")
    assert by[10]["action"] == "update" and by[10]["warnings"][0]["message"].startswith("최저가보다")
    assert by[11]["errors"][0]["field"] == "ship_min"
    s = r["summary"]
    assert (s["rows"], s["ready"], s["review"], s["update"], s["errors"]) == (10, 3, 1, 2, 6)
    assert s["by_field"]["gtin"] == 4


def test_apply_registers_good_rows_first_and_records_job(seller, gw):
    rows = [row(2, syn(gw, 5)), row(3, syn(gw, 11), stock=0), row(4, syn(gw, 8)),
            row(5, "8809876543210", price=11900, stock=40), row(6, "123")]
    r = seller("seller.bulk.apply", rows=rows, idempotency_key="bulk-0001", file_name="상품목록.xlsx")["result"]
    job = r["job"]
    assert (job["requested"], job["live"], job["pending_review"], job["updated"]) == (5, 2, 1, 1)
    assert job["failed"] == [{"row": 6, "gtin": "123", "message": "바코드 자릿수 3자리 (8·12·13·14자리)"}]
    shampoo = gw.offers["off_SHAMPOONEW01"]
    assert (shampoo.item, shampoo.stock) == (11900, 40)
    lists = seller("seller.offer.list")["result"]
    assert {o["gtin"] for o in lists["offers"]} >= {syn(gw, 5), syn(gw, 11)}
    assert any(c["product_id"] == "prd_SYN000000008" and c["status"] == "pending" for c in lists["claims"])
    # 같은 키로 다시 보내도 두 번 걸리지 않는다
    again = seller("seller.bulk.apply", rows=rows, idempotency_key="bulk-0001", file_name="상품목록.xlsx")["result"]
    assert again["job"]["job_id"] == job["job_id"]
    jobs = seller("seller.job.list")["result"]["items"]
    assert [j["job_id"] for j in jobs] == [job["job_id"]]
    # 다른 판매자에게는 안 보인다
    assert seller("seller.job.list", key=GADGET)["result"]["items"] == []


def test_ten_thousand_rows_in_one_file(seller, gw):
    rows = [row(i + 2, syn(gw, i)) for i in range(10_000)]
    t = time.monotonic()
    r = seller("seller.bulk.check", rows=rows)["result"]
    assert r["summary"]["ready"] + r["summary"]["review"] == 10_000
    assert time.monotonic() - t < 10
    too_many = seller("seller.bulk.check", rows=rows + [row(10_002, syn(gw, 10_001))])
    assert too_many["error"]["data"]["reason"] == "INVALID_REQUEST"


def test_bad_input_and_suspended_seller(seller, gw):
    assert seller("seller.bulk.check", rows=[])["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert seller("seller.bulk.check", rows=[{"gtin": "1"}])["error"]["data"]["reason"] == "INVALID_REQUEST"
    gw.sellers["slr_NEWSHOP0001"]["status"] = "suspended"
    res = seller("seller.bulk.apply", rows=[row(2, syn(gw, 1))], idempotency_key="bulk-0002")
    assert res["error"]["data"]["reason"] == "ACCOUNT_SUSPENDED"
