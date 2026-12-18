"""사진 인식(aip_demo/vision.py): 실제 API는 부르지 않고 가짜 인식기·가짜 클라이언트로 확인한다."""
import copy
import io
import types

import anthropic
import httpx2 as httpx
import pytest
from starlette.testclient import TestClient

from aip_demo import photos, vision
from aip_demo.admin import Admin
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

from test_photos import _jpeg, _upload

def gtin(body: str) -> str:
    return next(body + d for d in "0123456789" if vision.gtin_check_ok(body + d))


KNOWN = gtin("880123400009")  # 테스트에서 카탈로그에 넣는 상품 (데모 사용자는 아직 등록 안 함)


NEW = gtin("880123400001")  # 카탈로그·바코드 DB에 없는 새 상품
OTHER = gtin("880123400002")


def reading(**kw) -> dict:
    base = {"is_product": True, "gtin": None, "gtin_unreadable": False, "title": "테스트 섬유유연제 2.5L",
            "brand": "테스트", "category": {"internal": "household/laundry/softener", "confidence": 0.95},
            "attributes": {"volume": {"value": 2500, "unit": "ml", "source": "photo_ai", "verified": False}},
            "model": "claude-haiku-5-5"}
    return {**base, **kw}


class FakeRecognizer:
    def __init__(self, result):
        self.result, self.calls = result, []

    def recognize(self, images):
        self.calls.append(images)
        return self.result


@pytest.fixture
def make(tmp_path):
    def _make(result):
        gw, store, rec = Gateway(), photos.DirPhotoStore(tmp_path), FakeRecognizer(result)
        p = copy.deepcopy(next(iter(gw.products.values())))
        gw.products["prd_VISIONTEST1"] = {**p, "product_id": "prd_VISIONTEST1", "gtins": [KNOWN],
                                          "demand": {"verified_owners": 0}}
        client = TestClient(build_app(gw, store=False, photo_store=store, recognizer=rec))
        return gw, client, rec
    return _make


def barcode_jpeg(code: str) -> bytes:
    """사진 속 EAN-13 바코드 (흰 여백을 두른 JPEG)."""
    import zxingcpp
    from PIL import Image
    img = zxingcpp.create_barcode(code, zxingcpp.BarcodeFormat.EAN13).to_image(scale=4)
    bars = Image.frombytes("L", (img.shape[1], img.shape[0]), bytes(memoryview(img)))
    page = Image.new("RGB", (bars.width + 200, bars.height + 200), "white")
    page.paste(bars.convert("RGB"), (100, 100))
    out = io.BytesIO()
    page.save(out, "JPEG", quality=90)
    return out.getvalue()


def register(c, barcode=None, key="vision-reg-0001", seed=11, photo=None):
    ref = _upload(c, photo or _jpeg(seed=seed)).json()["upload_ref"]
    params = {"images": [{"upload_ref": ref, "kind": "front"}], "idempotency_key": key}
    if barcode:
        params["barcode"] = barcode
    body = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.create", "params": params}).json()
    assert "result" in body, body
    return body["result"]["registration"]


def test_reads_barcode_from_photo_and_links_known_product(make):
    gw, c, rec = make(reading(gtin=KNOWN))
    with c:
        reg = register(c)
    assert reg["status"] == "approved" and reg["product_id"]
    assert gw.registrations[reg["registration_id"]]["barcode_source"] == "photo_ai"
    kind, data = rec.calls[0][0]
    assert kind == "front" and data[:2] == b"\xff\xd8"  # 저장된 JPEG 바이트를 넘긴다


def test_free_decoder_reads_known_barcode_without_the_api(make):
    gw, c, rec = make(reading(gtin=None))
    with c:
        reg = register(c, photo=barcode_jpeg(KNOWN))
    assert reg["status"] == "approved" and rec.calls == []
    r = gw.registrations[reg["registration_id"]]
    assert r["barcode"] == KNOWN and r["vision"]["gtin_source"] == "decoder"


def test_decoder_number_wins_over_ai_for_new_product(make):
    gw, c, rec = make(reading(gtin=OTHER))
    with c:
        reg = register(c, photo=barcode_jpeg(NEW))
    assert len(rec.calls) == 1  # 처음 보는 제품이라 글자는 AI가 읽는다
    assert reg["status"] == "pending_review" and reg["extracted"]["gtin"] == NEW
    assert reg["extracted"]["title"] == "테스트 섬유유연제 2.5L"


def test_decoder_works_without_api_key(tmp_path):
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=photos.DirPhotoStore(tmp_path), recognizer=False)) as c:
        p = copy.deepcopy(next(iter(gw.products.values())))
        gw.products["prd_VISIONTEST1"] = {**p, "product_id": "prd_VISIONTEST1", "gtins": [KNOWN],
                                          "demand": {"verified_owners": 0}}
        assert register(c, photo=barcode_jpeg(KNOWN))["status"] == "approved"
        assert c.get("/").json()["photo_ai"] is False


def test_known_barcode_from_app_skips_the_api(make):
    _, c, rec = make(reading(gtin=KNOWN))
    with c:
        assert register(c, barcode=KNOWN)["status"] == "approved"
    assert rec.calls == []


def test_new_product_goes_to_review_with_fields_filled(make):
    gw, c, _ = make(reading())
    with c:
        reg = register(c, barcode=NEW)
    assert reg["status"] == "pending_review"
    ex = reg["extracted"]
    assert ex["gtin"] == NEW and ex["title"] == "테스트 섬유유연제 2.5L" and ex["source"] == "photo_ai"
    assert ex["attributes"]["volume"]["verified"] is False
    view = Admin(gw, {"operator_id": "op", "roles": ["reviewer"]})._review_view(gw.registrations[reg["registration_id"]])
    assert view["photo_ai"]["model"] == "claude-haiku-5-5"


def test_auto_approve_only_when_policy_allows(make):
    gw, c, _ = make(reading())
    gw.current_policy()["operational"]["photo_ai_auto_approve"] = True
    with c:
        reg = register(c, barcode=NEW)
    assert reg["status"] == "approved" and reg["is_first_registrant"] is True


def test_unread_barcode_goes_to_review_and_shows_title(make):
    """바코드는 선택: 못 읽어도 앞면 사진이 있으면 검수로 (사진에서 읽은 상품명을 검수 화면에 채움)."""
    _, c, _ = make(reading(gtin=None))
    with c:
        reg = register(c)
    assert reg["status"] == "pending_review" and "requested_photos" not in reg
    assert reg["extracted"]["title"] == "테스트 섬유유연제 2.5L" and "gtin" not in reg["extracted"]


def test_barcode_mismatch_goes_to_review(make):
    _, c, _ = make(reading(gtin=OTHER))
    with c:
        reg = register(c, barcode=NEW)
    assert reg["status"] == "pending_review"


def test_not_a_product_goes_to_review_not_auto_reject(make):
    gw, c, _ = make(reading(is_product=False, gtin=KNOWN))
    with c:
        reg = register(c)
    assert reg["status"] == "pending_review"
    assert "photo_not_product" in gw.registrations[reg["registration_id"]]["signals"]


def test_recognizer_failure_keeps_old_behaviour(make):
    _, c, _ = make(None)
    with c:
        assert register(c)["status"] == "pending_review"


def test_photo_gtin_counts_for_already_registered(make):
    _, c, _ = make(reading(gtin=KNOWN))
    with c:
        register(c, key="vision-reg-0001", seed=11)
        ref = _upload(c, _jpeg(seed=12)).json()["upload_ref"]
        body = c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "registration.create", "params": {
            "images": [{"upload_ref": ref, "kind": "front"}], "idempotency_key": "vision-reg-0002"}}).json()
    assert body["error"]["data"]["reason"] == "ALREADY_REGISTERED"


def test_health_reports_photo_ai(make):
    _, c, _ = make(None)
    with c:
        assert c.get("/").json()["photo_ai"] is True


# ------------------------------------------------------------ Claude API 호출 모양

def _reading_model(**kw):
    base = dict(is_product=True, gtin="880-1234-56789-3", title=" 예시 세제 1L ", brand="예시", volume_value=1,
                volume_unit="l", count_value=None, count_unit=None, category_top="household",
                category="household/kitchen/detergent", confidence=1.3, manufacturer=None, category_names=[])
    return vision.Reading(**{**base, **kw})


class FakeMessages:
    def __init__(self, response=None, error=None):
        self.response, self.error, self.kwargs = response, error, None

    def parse(self, **kwargs):
        self.kwargs = kwargs
        if self.error:
            raise self.error
        return self.response


def _rec(response=None, error=None):
    msgs = FakeMessages(response, error)
    return vision.ClaudeRecognizer(client=types.SimpleNamespace(messages=msgs)), msgs


def test_claude_request_and_normalisation():
    resp = types.SimpleNamespace(stop_reason="end_turn", parsed_output=_reading_model(), model="claude-haiku-5-5")
    rec, msgs = _rec(resp)
    out = rec.recognize([("front", b"\xff\xd8abc"), ("barcode", b"\xff\xd8def")])
    assert out["gtin"] == "8801234567893"  # 하이픈 제거, 체크 숫자 통과
    assert out["title"] == "예시 세제 1L"
    assert out["attributes"]["volume"] == {"value": 1000, "unit": "ml", "source": "photo_ai", "verified": False}
    assert out["category"] == {"internal": "household/kitchen/detergent", "confidence": 1.0}
    assert msgs.kwargs["model"] == "claude-haiku-5-5" and msgs.kwargs["output_format"] is vision.Reading
    assert msgs.kwargs["output_config"] == {"effort": "low"}
    blocks = msgs.kwargs["messages"][0]["content"]
    assert [b["type"] for b in blocks].count("image") == 2


def test_bad_check_digit_is_dropped_and_category_top_enforced():
    out = vision.normalize(_reading_model(gtin="8801234567890", category="kitchen/detergent"), "m")
    assert out["gtin"] is None and out["gtin_unreadable"] is True
    assert out["category"]["internal"] == "household/detergent"


def test_refusal_and_api_error_return_none():
    rec, _ = _rec(types.SimpleNamespace(stop_reason="refusal", parsed_output=None, model="m"))
    assert rec.recognize([("front", b"x")]) is None
    err = anthropic.APIConnectionError(request=httpx.Request("POST", "https://api.anthropic.com/v1/messages"))
    rec, _ = _rec(error=err)
    assert rec.recognize([("front", b"x")]) is None


def test_recognizer_from_env(monkeypatch):
    assert vision.recognizer_from_env() is None  # 키 없음
    monkeypatch.setenv("ANTHROPIC_API_KEY", "test-key-not-real")
    assert isinstance(vision.recognizer_from_env(), vision.ClaudeRecognizer)
    monkeypatch.setenv("AIP_VISION", "off")
    assert vision.recognizer_from_env() is None


# ------------------------------------------------------------ 새 분류 만들기 · 다시 읽기 · 두 단계 모델

SYRUP = {"category": {"internal": "food/sauce/syrup", "confidence": 0.9},
         "category_names": ["식품", "소스·시럽", "시럽"], "title": "핫케이크 시럽 200g", "brand": "모리나가",
         "manufacturer": "모리나가제과", "package": {"seller": "모리나가코리아", "report_no": "19870123456123"}}


def _op(gw, roles=("reviewer",)):
    return Admin(gw, {"operator_id": "opr_TEST00001", "name": "테스트", "roles": list(roles)})


def test_new_category_is_created_on_approval_with_ai_names(make):
    from aip_demo import categories
    gw, c, _ = make(reading(**SYRUP))
    with c:
        reg = register(c, barcode=NEW)
    rid = reg["registration_id"]
    view = _op(gw)._review_view(gw.registrations[rid])
    assert view["category_new"] is True and view["category_names"] == ["식품", "소스·시럽", "시럽"]
    assert view["photo_ai"]["manufacturer"] == "모리나가제과"
    # 검수자는 아무것도 안 쳐도 AI 값으로 승인된다
    item = _op(gw).m_review_decide(rid, True, "key-000001")["item"]
    assert item["status"] == "approved" and item["categories_created"] == ["food/sauce", "food/sauce/syrup"]
    reg_ = categories.registry(gw)
    assert reg_["food/sauce/syrup"]["name"] == "시럽" and reg_["food/sauce/syrup"]["created_by"] == "photo_ai"
    p = gw.products[item["product_id"]]
    assert p["title"] == "핫케이크 시럽 200g" and p["manufacturer_label"] == "모리나가제과"
    assert p["package_label"] == {"seller": "모리나가코리아", "report_no": "19870123456123"}  # 바코드 없이 찾는 실마리
    assert gw.reorders[gw.registrations[rid]["user_id"]][-1]["cycle_days"] == 30  # 식품 주기
    assert "food/sauce/syrup" in categories.known_paths(gw)


def test_operator_can_make_a_new_top_category(make):
    from aip_demo import categories
    gw, c, _ = make(reading(**SYRUP))
    with c:
        rid = register(c, barcode=NEW)["registration_id"]
    op = _op(gw)
    with pytest.raises(Exception):
        op.m_review_decide(rid, True, "key-000002", category="Not A/Path!!")
    item = op.m_review_decide(rid, True, "key-000003", category="pet/food/treat", category_names=["반려동물", "사료", "간식"])["item"]
    assert item["categories_created"] == ["pet", "pet/food", "pet/food/treat"]
    assert categories.registry(gw)["pet"] == {**categories.registry(gw)["pet"], "name": "반려동물",
                                              "created_by": "operator:opr_TEST00001"}


def test_changed_path_keeps_only_matching_ai_names(make):
    from aip_demo import categories
    gw, c, _ = make(reading(**SYRUP))
    with c:
        rid = register(c, barcode=NEW)["registration_id"]
    _op(gw).m_review_decide(rid, True, "key-000004", category="food/dessert/syrup")
    reg_ = categories.registry(gw)
    assert reg_["food"]["name"] == "식품" and reg_["food/dessert"]["name"] == "dessert"


def test_review_recognize_fills_registrations_made_before_the_key(tmp_path):
    gw = Gateway()
    store = photos.DirPhotoStore(tmp_path)
    with TestClient(build_app(gw, store=False, photo_store=store, recognizer=False)) as c:
        rid = register(c, barcode=NEW)["registration_id"]
    assert not gw.registrations[rid].get("extracted", {}).get("title")
    rec = FakeRecognizer(reading(**SYRUP))
    with TestClient(build_app(gw, store=False, photo_store=store, recognizer=rec)) as c:
        res = c.post("/admin/rpc", headers={"Authorization": "Bearer demo-op-alice"},
                     json={"jsonrpc": "2.0", "id": 1, "method": "admin.review.recognize",
                           "params": {"registration_id": rid}}).json()["result"]
    assert res["filled"] is True and res["photo_ai"] is True and len(rec.calls) == 1
    assert res["item"]["extracted"]["title"] == "핫케이크 시럽 200g"
    assert res["item"]["extracted"]["gtin"] == NEW and res["item"]["category_new"] is True


def test_weak_reading_is_retried_with_better_model(monkeypatch):
    weak = types.SimpleNamespace(stop_reason="end_turn", model="claude-haiku-5-5",
                                 parsed_output=_reading_model(title=None, confidence=0.3))
    good = types.SimpleNamespace(stop_reason="end_turn", model="claude-sonnet-5-5",
                                 parsed_output=_reading_model(category="food/sauce/syrup", category_top="food",
                                                              category_names=["식품", "소스", "시럽"], confidence=0.9))
    calls = []

    class Msgs:
        def parse(self, **kw):
            calls.append(kw["model"])
            return weak if kw["model"] == "claude-haiku-5-5" else good

    rec = vision.ClaudeRecognizer(client=types.SimpleNamespace(messages=Msgs()))
    out = rec.recognize([("front", b"x")], ["household"])
    assert calls == ["claude-haiku-5-5", "claude-sonnet-5-5"]
    assert out["model"] == "claude-sonnet-5-5" and out["category"]["internal"] == "food/sauce/syrup"
    assert out["category_names"] == ["식품", "소스", "시럽"]
    # 잘 읽었으면 다시 읽지 않는다, 끌 수도 있다
    calls.clear()
    weak.parsed_output = _reading_model()
    rec.recognize([("front", b"x")])
    assert calls == ["claude-haiku-5-5"]
    monkeypatch.setenv("AIP_VISION_RETRY_MODEL", "off")
    assert vision.ClaudeRecognizer(client=types.SimpleNamespace(messages=Msgs())).retry_model is None


# ---------------------------------------------------------------- 찍자마자 '처음 보는 제품' 판단

def test_novelty_front_only_new_name_is_likely_first(make):
    """바코드 없이 앞면만: 카탈로그·다른 등록에 같은 이름이 없으면 likely_first + 확인되면 받을 금액."""
    gw, c, _ = make(reading(title="처음 보는 수제 비누 100g", brand="숲공방"))
    with c:
        reg = register(c)
    assert reg["status"] == "pending_review" and reg["novelty"] == "likely_first"
    assert reg["expected_reward"] == {"amount": 500, "currency": "KRW"}


def test_novelty_same_name_in_catalog_is_known(make):
    gw, c, _ = make(reading())
    p = gw.products["prd_VISIONTEST1"]
    p["title"], p["brand"] = "테스트 섬유유연제 2.5 L", "테스트"  # 띄어쓰기가 달라도 같은 제품
    with c:
        reg = register(c)
    assert reg["novelty"] == "known" and "expected_reward" not in reg


def test_novelty_someone_else_waiting_with_same_name_is_known(make):
    gw, c, _ = make(reading(title="처음 보는 수제 비누 100g", brand="숲공방"))
    with c:
        first = register(c, key="vision-nov-0001", seed=21)
    other = next(u for u in gw.users if u != gw.registrations[first["registration_id"]]["user_id"])
    gw.registrations[first["registration_id"]]["user_id"] = other  # 다른 사람이 먼저 올린 것으로
    with c:
        second = register(c, key="vision-nov-0002", seed=22)
    assert second["novelty"] == "known"


def test_novelty_unread_photo_is_checking(make):
    gw, c, _ = make(reading(title="", brand=""))
    with c:
        reg = register(c)
    assert reg["novelty"] == "checking"


def test_novelty_known_barcode_and_new_barcode(gw):
    from aip_demo import schemas
    front = [{"upload_ref": "upl_FRONT00001", "kind": "front"}]
    new = gw.registration_create(front, "nov-gw-0001", barcode="8804444555566")["registration"]
    assert new["status"] == "approved" and new["novelty"] == "first"
    old = gw.registration_create([{"upload_ref": "upl_FRONT00002", "kind": "front"}], "nov-gw-0002",
                                 barcode="8802222333344")["registration"]
    assert old["novelty"] == "known"
    assert schemas.errors("registration", new) == [] and schemas.errors("registration", old) == []


def test_package_label_is_read_for_maker_lookup():
    out = vision.normalize(_reading_model(seller=" (주)한빛식품 ", importer="", report_no="품목보고 1987-0123456-123",
                                          contact_phone="080-000-0000", company_address="서울 어딘가"), "m")
    assert out["package"] == {"seller": "(주)한빛식품", "contact_phone": "080-000-0000",
                              "company_address": "서울 어딘가", "report_no": "19870123456123"}
    assert vision.normalize(_reading_model(report_no="12"), "m")["package"] == {}  # 너무 짧은 번호는 버린다
