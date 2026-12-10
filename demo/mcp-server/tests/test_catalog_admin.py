"""관제 상품 조회와 일괄 처리 (admin.catalog.search / admin.catalog.bulk / admin.job.list)."""
import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, BOB, VIEWER = "demo-op-alice", "demo-op-bob", "demo-op-viewer"


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START), extra_products=1200)


@pytest.fixture
def admin(gw):
    client = TestClient(build_app(gw))
    n = iter(range(1, 100_000))

    def call(method, token=ALICE, **params):
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            assert not schemas.errors_def("admin", method, res["result"])
        return res
    return call


def reason(res):
    return res["error"]["data"]["reason"]


def test_search_pages_through_everything_without_overlap(admin, gw):
    seen, cursor, pages = [], None, 0
    while True:
        r = admin("admin.catalog.search", limit=200, cursor=cursor)["result"]
        assert r["total"] == len(gw.products)
        seen += [i["product_id"] for i in r["items"]]
        pages += 1
        cursor = r["next_cursor"]
        if cursor is None:
            break
    assert len(seen) == len(set(seen)) == len(gw.products)
    assert pages == -(-len(gw.products) // 200)


def test_search_filters_and_sort(admin):
    r = admin("admin.catalog.search", category="health", min_owners=1000, sort="owners_desc", limit=20)["result"]
    assert r["total"] > 0
    assert all(i["category"].startswith("health") and i["verified_owners"] >= 1000 for i in r["items"])
    owners = [i["verified_owners"] for i in r["items"]]
    assert owners == sorted(owners, reverse=True)
    assert [c["category"] for c in r["categories"]] == ["health"]
    # 쉼표로 여러 개 찾기, 바코드로 찾기
    r = admin("admin.catalog.search", query="8809876543210, 수분 크림", limit=200)["result"]
    titles = {i["title"] for i in r["items"]}
    assert "예시 약산성 샴푸 1L" in titles and any("수분 크림" in t for t in titles)
    # 판매자 0명이지만 보유자가 많은 상품 (판매자 모셔 올 후보)
    r = admin("admin.catalog.search", seller_count_max=0, min_owners=100)["result"]
    assert all(i["seller_count"] == 0 and i["best_total"] is None for i in r["items"])
    # 판매 중인 상품의 최저가
    r = admin("admin.catalog.search", query="8809876543210")["result"]
    assert r["items"][0]["seller_count"] >= 1 and r["items"][0]["best_total"] > 0


def test_search_rejects_bad_args(admin):
    assert reason(admin("admin.catalog.search", limit=500)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.search", sort="random")) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.search", cursor="abc")) == "INVALID_REQUEST"


def test_bulk_set_category_by_filter_and_job_record(admin, gw):
    n = admin("admin.catalog.search", query="물티슈", limit=1)["result"]["total"]
    r = admin("admin.catalog.bulk", action="set_category", category="household/paper/wipes", reason="물티슈 분류 정리",
              filter={"query": "물티슈"}, idempotency_key="bulk-cat-0001")["result"]["job"]
    assert r["requested"] == n and r["done"] == n and r["skipped"] == 0 and r["by_filter"]
    assert admin("admin.catalog.search", category="household/paper/wipes")["result"]["total"] == n
    # 같은 키로 다시 보내면 같은 결과, 이미 바뀐 건 다음 작업에서 건너뜀
    again = admin("admin.catalog.bulk", action="set_category", category="household/paper/wipes", reason="물티슈 분류 정리",
                  filter={"query": "물티슈"}, idempotency_key="bulk-cat-0001")["result"]["job"]
    assert again == r
    r2 = admin("admin.catalog.bulk", action="set_category", category="household/paper/wipes", reason="다시",
               filter={"query": "물티슈"}, idempotency_key="bulk-cat-0002")["result"]["job"]
    assert r2["done"] == 0 and r2["skipped"] == n
    jobs = admin("admin.job.list")["result"]["items"]
    assert [j["job_id"] for j in jobs[:2]] == [r2["job_id"], r["job_id"]]
    assert sum(a["action"] == "catalog.set_category" for a in gw.admin_audit) == n


def test_bulk_suspend_needs_trust_safety_and_blocks_products(admin, gw):
    ids = [i["product_id"] for i in admin("admin.catalog.search", query="선크림", limit=3)["result"]["items"]]
    # 운영자 B는 reviewer지만 trust_safety가 아니다
    assert reason(admin("admin.catalog.bulk", token=BOB, action="suspend", reason="가품 신고", product_ids=ids,
                        idempotency_key="bulk-sus-0001")) == "PERMISSION_DENIED"
    assert reason(admin("admin.catalog.bulk", token=VIEWER, action="set_category", category="a/b", reason="x",
                        product_ids=ids, idempotency_key="bulk-sus-0002")) == "PERMISSION_DENIED"
    job = admin("admin.catalog.bulk", action="suspend", reason="가품 신고 묶음", product_ids=ids + ["prd_NOPE00000001"],
                idempotency_key="bulk-sus-0003")["result"]["job"]
    assert job["done"] == 3 and job["failed"] == [{"product_id": "prd_NOPE00000001", "reason": "NOT_FOUND"}]
    assert all(gw.products[p]["catalog_status"] == "suspended" for p in ids)
    assert {b["target_id"] for b in gw.blocks if b["target_type"] == "product"} >= set(ids)
    r = admin("admin.catalog.search", status="suspended")["result"]
    assert {i["product_id"] for i in r["items"]} >= set(ids)


def test_bulk_validation(admin):
    base = {"reason": "x", "idempotency_key": "bulk-val-0001"}
    assert reason(admin("admin.catalog.bulk", action="delete", product_ids=["prd_SYN000000001"], **base)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.bulk", action="set_category", category="flat", product_ids=["prd_SYN000000001"],
                        **base)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.bulk", action="set_category", category="a/b", **base)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.bulk", action="set_category", category="a/b", product_ids=["prd_SYN000000001"],
                        filter={"query": "x"}, **base)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.bulk", action="set_category", category="a/b", filter={"color": "red"},
                        **base)) == "INVALID_REQUEST"
    assert reason(admin("admin.catalog.bulk", action="set_category", category="a/b", reason=" ",
                        product_ids=["prd_SYN000000001"], idempotency_key="bulk-val-0002")) == "INVALID_REQUEST"


def test_synthetic_catalog_is_valid_and_off_by_default():
    from aip_demo import seed
    base = len(Gateway(clock=Clock(START)).products)
    assert len(Gateway(clock=Clock(START), extra_products=50).products) == base + 50
    assert not any(p.startswith("prd_SYN") for p in Gateway(clock=Clock(START)).products)
    for p in seed.synthetic_products(50):
        g = p["gtins"][0]
        s = sum(int(d) * (3 if i % 2 else 1) for i, d in enumerate(g[:12]))
        assert (10 - s % 10) % 10 == int(g[12])


def test_synthetic_products_pass_product_schema():
    g = Gateway(clock=Clock(START), extra_products=30)
    for pid in [p for p in g.products if p.startswith("prd_SYN")]:
        assert not schemas.errors("product", g.product_view(pid)), pid
