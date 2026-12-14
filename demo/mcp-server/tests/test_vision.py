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


def test_unread_barcode_still_asks_for_barcode_photo_but_shows_title(make):
    _, c, _ = make(reading(gtin=None))
    with c:
        reg = register(c)
    assert reg["status"] == "needs_photo" and reg["requested_photos"] == ["barcode"]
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
        assert register(c)["status"] == "needs_photo"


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
                category="household/kitchen/detergent", confidence=1.3)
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


# ------------------------------------------------ 뒷면 라벨의 회사 → 제조사 후보

def _co(role, name, phone=None, address=None, country=None):
    return vision.LabelCompany(role=role, name=name, phone=phone, address=address, country=country)


def test_label_target_follows_korean_label_roles():
    imported = vision.normalize(_reading_model(companies=[
        _co("제조원", "C. Hedenkamp GmbH & Co. KG", country="독일"),
        _co("수입원", "(주)네이처스토리", "02-470-1512", "서울시 광진구 천호대로 611, 4층")]), "m")
    assert imported["label_target"]["name"] == "(주)네이처스토리"
    assert imported["label_target"]["maker_role"] == "importer"
    cosmetic = vision.normalize(_reading_model(companies=[
        _co("화장품책임판매업자", "(주)스킨푸드"), _co("화장품제조업자", "(주)아이피어리스")]), "m")
    assert cosmetic["label_target"]["name"] == "(주)스킨푸드"  # OEM 제조업자가 아니라 판매 주체
    only_maker = vision.normalize(_reading_model(companies=[_co("제조원", "(주)농심")]), "m")
    assert only_maker["label_target"]["maker_role"] == "manufacturer"
    none = vision.normalize(_reading_model(label_hidden=True), "m")
    assert none["label_target"] is None and none["companies"] == [] and none["label_hidden"] is True


def _label_reading():
    return reading(companies=[
        {"label_role": "제조원", "maker_role": "manufacturer", "name": "C. Hedenkamp GmbH & Co. KG",
         "address": None, "phone": None, "country": "독일"},
        {"label_role": "수입원", "maker_role": "importer", "name": "(주)네이처스토리",
         "address": "서울시 광진구 천호대로 611, 4층", "phone": "02-470-1512", "country": None}],
        label_target={"label_role": "수입원", "maker_role": "importer", "name": "(주)네이처스토리",
                      "address": "서울시 광진구 천호대로 611, 4층", "phone": "02-470-1512", "country": None},
        label_hidden=False)


def test_label_company_becomes_maker_candidate(make):
    from aip_demo import maker_admin
    gw, c, _ = make(_label_reading())
    gw.__dict__["makers"] = {NEW: {**vision_free_result(NEW), "company": "엉뚱한회사", "source": "web_ai:x",
                                   "status": "estimated"}}
    with c:
        register(c, barcode=NEW)
    m = gw.makers[NEW]
    assert m["company"] == "(주)네이처스토리" and m["role"] == "importer" and m["source"] == "photo_label"
    assert m["manufacturer"] == "C. Hedenkamp GmbH & Co. KG"
    assert m["contact"] == "02-470-1512 · 서울시 광진구 천호대로 611, 4층"
    assert "web_ai:x: 엉뚱한회사" in m["evidence"]
    admin = Admin(gw, {"operator_id": "op", "roles": ["reviewer"]})
    grp = next(g for g in admin.m_maker_candidates()["groups"] if g["company"] == "(주)네이처스토리")
    assert grp["status"] == "estimated" and grp["contact"].startswith("02-470-1512")
    # 웹 검색 결과는 라벨 값을 덮지 않는다
    assert maker_admin.lookup_targets(gw, [NEW], force=True) == []
    maker_admin.maker_put(gw, [{**vision_free_result(NEW), "company": "다른회사", "status": "estimated"}])
    assert gw.makers[NEW]["company"] == "(주)네이처스토리"


def vision_free_result(g):
    from aip_demo import maker
    return maker._result(g)
