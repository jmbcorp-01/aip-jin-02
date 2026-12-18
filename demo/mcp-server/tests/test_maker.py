"""제조사 찾기(aip_demo/maker.py)와 관제 admin.maker.* (외부 API는 가짜 fetch)."""
import json

import pytest
from starlette.testclient import TestClient

from aip_demo import maker, schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, VIEWER = "demo-op-alice", "demo-op-viewer"
NONGSHIM = "8801043157766"
NONGSHIM2 = "8801043021883"
KLOOP = "8809495075485"


def gemini_reply(company, evidence=True, role="brand_owner"):
    out = {"company": company, "role": role, "manufacturer": company, "product": "제품", "confidence": 0.97}
    cand = {"content": {"parts": [{"text": "설명...\n" + json.dumps(out, ensure_ascii=False)}]}}
    if evidence:
        cand["groundingMetadata"] = {"groundingChunks": [{"web": {"uri": "https://redirect/x", "title": "example.com"}},
                                                          {"web": {"uri": "https://redirect/y", "title": "example.com"}}]}
    return {"candidates": [cand]}


def test_gtin_and_prefix():
    assert maker.gtin_ok(NONGSHIM) and not maker.gtin_ok("8801043157767")
    assert maker.company_prefix(NONGSHIM) == maker.company_prefix(NONGSHIM2) == "8801043"
    assert maker.company_prefix(KLOOP) == "880949507"
    assert maker.normalize_company("(주)농심") == maker.normalize_company("주식회사 농심") == "농심"
    assert maker.normalize_company("해태제과식품(주)청주공장") == maker.normalize_company("해태제과식품(주)") == "해태제과식품"


def test_foodsafety_first_then_gemini():
    calls = []

    def fetch(url, headers, body, timeout):
        calls.append(url)
        if "foodsafetykorea" in url and "/I2570/" in url and NONGSHIM in url:
            return {"I2570": {"total_count": "1", "row": [{"BRCD_NO": NONGSHIM, "CMPNY_NM": "(주)농심",
                                                          "PRDT_NM": "해물라면"}]}}
        if "foodsafetykorea" in url:
            return {url.split("/")[-5]: {"total_count": "0", "row": []}}
        return gemini_reply("주식회사 이그니스")

    r = maker.Resolver([maker.FoodSafetySource("k", fetch=fetch), maker.GeminiSearchSource("g", fetch=fetch)])
    a = r.resolve(NONGSHIM)
    assert a["company"] == "(주)농심" and a["source"] == "foodsafety:I2570" and a["status"] == "estimated"
    assert not any("googleapis" in u for u in calls)  # 식약처에서 찾으면 AI를 부르지 않는다
    b = r.resolve(KLOOP)
    assert b["company"] == "주식회사 이그니스" and b["source"].startswith("web_ai:") and b["evidence"] == ["example.com"]
    assert b["confidence"] <= 0.9  # 웹 AI는 확신도를 깎아 둔다


def test_gemini_without_evidence_is_dropped():
    src = maker.GeminiSearchSource("g", fetch=lambda *a: gemini_reply("하이트진로(주)", evidence=False))
    assert src.lookup(NONGSHIM) is None
    assert maker.Resolver([src]).resolve(NONGSHIM)["status"] == "not_found"


def test_source_failure_falls_through():
    def boom(*a):
        raise TimeoutError
    r = maker.Resolver([maker.FoodSafetySource("k", fetch=boom),
                        maker.GeminiSearchSource("g", fetch=lambda *a: gemini_reply("(주)농심"))])
    assert r.resolve(NONGSHIM)["company"] == "(주)농심"


def test_resolver_from_env(monkeypatch):
    for k in ("FOODSAFETY_API_KEY", "GEMINI_API_KEY", "AIP_MAKER"):
        monkeypatch.delenv(k, raising=False)
    assert maker.resolver_from_env() is None
    monkeypatch.setenv("GEMINI_API_KEY", "x")
    assert [s.name for s in maker.resolver_from_env().sources] == ["web_ai"]
    monkeypatch.setenv("FOODSAFETY_API_KEY", "y")
    assert [s.name for s in maker.resolver_from_env().sources] == ["foodsafety", "web_ai"]
    monkeypatch.setenv("AIP_MAKER", "off")
    assert maker.resolver_from_env() is None


class FakeResolver(maker.Resolver):
    def __init__(self):
        super().__init__([])
        self.seen = []

    def resolve(self, gtin):
        self.seen.append(gtin)
        return maker._result(gtin, company="(주)농심" if gtin.startswith("8801043") else None,
                             status="estimated" if gtin.startswith("8801043") else "not_found",
                             source="fake", confidence=0.9, evidence=["https://example.com"])


@pytest.fixture
def setup():
    gw = Gateway(clock=Clock(START))
    # 가구 3곳이 농심 2개·클룹 1개를 등록 (바코드만 있는 등록)
    for i, (uid, g) in enumerate([("u1", NONGSHIM), ("u2", NONGSHIM), ("u2", NONGSHIM2), ("u3", KLOOP)]):
        gw.registrations[f"reg_T{i}"] = {"registration_id": f"reg_T{i}", "user_id": uid, "status": "pending_review",
                                         "barcode": g, "images": [], "reward": {"status": "none"},
                                         "repurchase_intent": uid == "u1",
                                         "created_at": START, "updated_at": START}
    fake = FakeResolver()
    client = TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=fake))
    n = iter(range(1, 10_000))

    def call(method, token=ALICE, **params):
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            errors = schemas.errors_def("admin", method, res["result"])
            assert not errors, errors
        return res
    return gw, fake, call


def test_candidates_lookup_confirm(setup):
    gw, fake, call = setup
    res = call("admin.maker.candidates")["result"]
    assert res["lookup_enabled"] is True and res["threshold"] == maker.DEFAULT_MIN_HOUSEHOLDS
    keys = {g["group_key"]: g for g in res["groups"]}
    # 아직 회사를 모르면 바코드 앞자리로 묶인다: 농심 두 제품이 한 묶음, 가구 2곳
    assert keys["prefix:8801043"]["households"] == 2 and keys["prefix:8801043"]["repurchase_households"] == 1
    assert len(keys["prefix:8801043"]["products"]) == 2

    out = call("admin.maker.lookup", gtins=[NONGSHIM, NONGSHIM2, KLOOP], idempotency_key="k-lookup-1")["result"]
    assert [i["status"] for i in out["items"]] == ["estimated", "estimated", "not_found"]
    assert fake.seen == [NONGSHIM, NONGSHIM2, KLOOP]
    call("admin.maker.lookup", gtins=[NONGSHIM], idempotency_key="k-lookup-2")
    assert fake.seen == [NONGSHIM, NONGSHIM2, KLOOP]  # 이미 찾은 것은 다시 부르지 않는다

    keys = {g["group_key"]: g for g in call("admin.maker.candidates")["result"]["groups"]}
    assert keys["company:농심"]["status"] == "estimated" and keys["company:농심"]["households"] == 2

    res = call("admin.maker.confirm", group_key="company:농심", company="(주)농심", role="brand_owner",
               contact="고객센터 080-023-5181", reason="라벨과 GS1 확인", idempotency_key="k-confirm-1")["result"]
    assert res["group"]["status"] == "confirmed" and res["group"]["contact"] == "고객센터 080-023-5181"
    assert gw.admin_audit[-1]["action"] == "maker.confirm"
    # 확정한 것은 force여도 다시 찾지 않는다
    call("admin.maker.lookup", gtins=[NONGSHIM], force=True, idempotency_key="k-lookup-3")
    assert fake.seen.count(NONGSHIM) == 1
    # 확정은 원래 회사 묶음을 그대로 유지
    keys = {g["group_key"]: g for g in call("admin.maker.candidates")["result"]["groups"]}
    assert keys["company:농심"]["status"] == "confirmed"


def test_permissions_and_validation(setup):
    _, fake, call = setup
    res = call("admin.maker.lookup", token=VIEWER, gtins=[NONGSHIM], idempotency_key="k-viewer-1")
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    assert fake.seen == []  # 권한 없으면 외부 호출도 없다
    groups = call("admin.maker.candidates", token=VIEWER)["result"]["groups"]
    assert "prefix:8801043" in {g["group_key"] for g in groups}  # 조회는 누구나
    res = call("admin.maker.lookup", gtins=["8801043157767"], idempotency_key="k-bad-gtin")
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    res = call("admin.maker.confirm", group_key="prefix:8801043", company="농심", role="unknown",
               reason="x", idempotency_key="k-bad-role")
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    res = call("admin.maker.confirm", group_key="prefix:0000000", company="농심", role="brand_owner",
               reason="x", idempotency_key="k-notfound")
    assert res["error"]["data"]["reason"] == "NOT_FOUND"


def test_lookup_disabled_without_keys():
    gw = Gateway(clock=Clock(START))
    client = TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=False))
    res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {ALICE}"},
                      json={"jsonrpc": "2.0", "id": 1, "method": "admin.maker.lookup",
                            "params": {"gtins": [NONGSHIM], "idempotency_key": "k-disabled-1"}}).json()["result"]
    assert res["lookup_enabled"] is False and res["items"][0]["status"] == "unknown"


def test_photo_label_and_auto_lookup(setup, monkeypatch):
    gw, fake, call = setup
    monkeypatch.setenv("AIP_MAKER_MIN_HOUSEHOLDS", "2")
    # 사진 AI가 포장에서 읽은 제조원: 등록마다 남는다 (승인 전엔 읽은 값, 승인 뒤엔 상품의 manufacturer_label)
    gw.registrations["reg_T0"]["extracted"] = {"manufacturer": "농심"}
    gw.registrations["reg_T1"]["extracted"] = {"manufacturer": "(주)농심"}
    gw.registrations["reg_T2"]["extracted"] = {"manufacturer": "(주)농심"}
    res = call("admin.maker.candidates")["result"]
    keys = {g["group_key"]: g for g in res["groups"]}
    assert keys["prefix:8801043"]["photo_label"] == "(주)농심"
    assert {p["photo_label"] for p in keys["prefix:8801043"]["products"]} <= {"농심", "(주)농심"}
    assert "photo_label" not in keys["prefix:880949507"]
    # 조회 뒤 자동 회사 찾기: 기준(2가구)을 넘은 농심 묶음만, 클룹(1가구)은 사람이 누를 때만
    assert fake.seen == [NONGSHIM, NONGSHIM2]
    keys = {g["group_key"]: g for g in call("admin.maker.candidates")["result"]["groups"]}
    assert keys["company:농심"]["status"] == "estimated"
    assert fake.seen == [NONGSHIM, NONGSHIM2]  # 이미 찾은 것은 다시 부르지 않는다
    assert all(e["action"] != "maker.confirm" for e in gw.admin_audit)  # 확정은 여전히 사람이


def test_auto_lookup_runs_after_approval(setup, monkeypatch):
    gw, fake, call = setup
    monkeypatch.setenv("AIP_MAKER_MIN_HOUSEHOLDS", "3")
    call("admin.maker.candidates")
    assert fake.seen == []  # 아직 기준(3가구) 못 넘음
    gw.registrations["reg_T9"] = {**gw.registrations["reg_T0"], "registration_id": "reg_T9", "user_id": "u9"}
    call("admin.me")  # 다른 조회로는 돌지 않는다
    assert fake.seen == []
    call("admin.maker.candidates")
    assert fake.seen == [NONGSHIM, NONGSHIM2]


# ------------------------------------------------------------ 바코드 없이 사진만: 포장 글자로 회사 찾기

def test_product_lookup_report_no_then_name_match_then_gemini():
    calls = []

    def fetch(url, headers, body, timeout):
        calls.append(url)
        if "/I1250/" in url and "PRDLST_REPORT_NO=19870123456123" in url:
            return {"I1250": {"row": [{"PRDLST_REPORT_NO": "19870123456123", "BSSH_NM": "모리나가제과(주)",
                                       "PRDLST_NM": "핫케이크 시럽"}]}}
        if "/I1250/" in url and "PRDLST_NM=" in url:
            return {"I1250": {"row": [{"BSSH_NM": "다른식품(주)", "PRDLST_NM": "핫케이크 시럽"},
                                      {"BSSH_NM": "(주)한빛식품 제2공장", "PRDLST_NM": "핫케이크 시럽"}]}}
        if "foodsafetykorea" in url:
            return {}
        return gemini_reply("주식회사 이그니스")

    r = maker.Resolver([maker.FoodSafetySource("k", fetch=fetch), maker.GeminiSearchSource("g", fetch=fetch)])
    # 1) 품목보고번호가 보이면 그 번호로 (바코드만큼 정확)
    a = r.resolve_product("brand:모리나가", {"title": "핫케이크 시럽 200g", "report_no": "19870123456123"})
    assert a["company"] == "모리나가제과(주)" and a["source"] == "foodsafety:I1250" and a["key"] == "brand:모리나가"
    assert a["gtin"] == "" and a["confidence"] == 0.95
    # 2) 제품명 검색은 포장의 회사명과 맞는 줄만 쓴다
    b = r.resolve_product("brand:한빛", {"title": "핫케이크 시럽 200g", "seller": "한빛식품"})
    assert b["company"] == "(주)한빛식품 제2공장" and "포장 표기와 일치" in b["evidence"][0]
    assert any("PRDLST_NM=" in u and "200g" not in u for u in calls)  # 용량은 떼고 검색
    # 3) 식약처에 없으면 검색 AI: 사진·사용자 정보 없이 포장 글자만 보낸다
    calls.clear()
    c = r.resolve_product("brand:클룹", {"title": "클룹 물티슈 100매", "brand": "클룹", "seller": "이그니스",
                                         "contact_phone": "1588-0000", "user_id": "u1"})
    assert c["company"] == "주식회사 이그니스" and c["source"].startswith("web_ai:")
    sent = [u for u in calls if "googleapis" in u]
    assert sent  # Gemini를 불렀다
    # 포장 글자가 하나도 없으면 아무것도 부르지 않는다
    calls.clear()
    assert r.resolve_product("brand:x", {})["status"] == "not_found" and calls == []


def test_product_lookup_prompt_has_package_text_only():
    seen = {}

    def fetch(url, headers, body, timeout):
        seen["body"] = json.loads(body)
        return gemini_reply("(주)한빛식품")
    src = maker.GeminiSearchSource("g", fetch=fetch)
    out = src.lookup_product("brand:한빛", maker.clean_clues({"title": "시럽", "seller": "한빛식품",
                                                             "contact_phone": "080-000-0000", "user_id": "u1"}))
    text = seen["body"]["contents"][0]["parts"][0]["text"]
    assert "판매원: 한빛식품" in text and "고객센터: 080-000-0000" in text and "u1" not in text
    assert seen["body"]["tools"] == [{"google_search": {}}]
    assert out["company"] == "(주)한빛식품"


class FakeProductResolver(FakeResolver):
    def resolve_product(self, key, clues):
        self.seen.append((key, clues))
        return maker._product_result(key, company="(주)한빛식품", role="brand_owner", status="estimated",
                                     source="web_ai:fake", confidence=0.8, evidence=["hanbit.co.kr"],
                                     contact_hint="고객센터 080-000-0000")


def _photo_only(gw, n_households):
    """바코드 없는 같은 상품을 n가구가 등록하고 검수 승인한 상태."""
    gw.products["prd_SYRUP"] = {"product_id": "prd_SYRUP", "gtins": [], "title": "핫케이크 시럽 200g", "brand": "한빛",
                                "category": {"internal": "food/sauce/syrup", "confidence": 0.9}, "attributes": {},
                                "demand": {"verified_owners": n_households}, "manufacturer_verified": False,
                                "catalog_status": "approved", "manufacturer_label": "(주)한빛식품 제2공장",
                                "package_label": {"seller": "(주)한빛식품", "contact_phone": "080-000-0000"}}
    for i in range(n_households):
        gw.registrations[f"reg_P{i}"] = {"registration_id": f"reg_P{i}", "user_id": f"p{i}", "status": "approved",
                                         "product_id": "prd_SYRUP", "images": [], "reward": {"status": "none"},
                                         "created_at": START, "updated_at": START}


def test_photo_only_group_is_found_automatically_and_confirmed_by_person(monkeypatch):
    monkeypatch.setenv("AIP_MAKER_MIN_HOUSEHOLDS", "2")
    gw = Gateway(clock=Clock(START))
    _photo_only(gw, 2)
    fake = FakeProductResolver()
    client = TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=fake))
    n = iter(range(1, 1000))

    def call(method, **params):
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {ALICE}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            assert not schemas.errors_def("admin", method, res["result"])
        return res

    g = {x["group_key"]: x for x in call("admin.maker.candidates")["result"]["groups"]}["brand:한빛"]
    assert g["photo_label"] == "(주)한빛식품"  # 판매원이 보이면 판매원(브랜드 주인)
    assert g["products"][0]["package"]["contact_phone"] == "080-000-0000"
    # 조회 뒤 자동 찾기: 바코드 없는 묶음도 포장 글자로
    key, clues = fake.seen[0]
    assert key == "brand:한빛" and clues["title"] == "핫케이크 시럽 200g" and clues["seller"] == "(주)한빛식품"
    assert "user_id" not in clues
    g = {x["group_key"]: x for x in call("admin.maker.candidates")["result"]["groups"]}["brand:한빛"]
    assert g["status"] == "estimated" and g["company"] == "(주)한빛식품"
    assert g["contact_hint"] == "고객센터 080-000-0000" and g["products"][0]["maker"]["source"] == "web_ai:fake"
    assert len(fake.seen) == 1  # 이미 찾은 묶음은 다시 부르지 않는다
    # 사람이 누르는 다시 찾기 (force)
    out = call("admin.maker.lookup", brand_keys=["brand:한빛"], force=True, idempotency_key="k-brand-1")["result"]
    assert out["items"][0]["brand_key"] == "brand:한빛" and out["items"][0]["company"] == "(주)한빛식품"
    assert len(fake.seen) == 2
    bad = call("admin.maker.lookup", brand_keys=["한빛"], idempotency_key="k-brand-2")
    assert bad["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert call("admin.maker.lookup", idempotency_key="k-brand-3")["error"]["data"]["reason"] == "INVALID_REQUEST"
    # 확정은 사람이: 바코드 없는 묶음도 회사 묶음으로
    res = call("admin.maker.confirm", group_key="brand:한빛", company="(주)한빛식품", role="brand_owner",
               reason="라벨 판매원 표기와 일치", idempotency_key="k-brand-confirm")["result"]
    assert res["group"]["status"] == "confirmed" and res["group"]["group_key"] == "company:한빛식품"
