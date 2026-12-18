"""판매자 스스로 가입·로그인: 제안 링크 → 메일 링크 → 사업자 확인 → 인증 앱 → 관제 확인 후 판매."""
import pytest
from starlette.testclient import TestClient

from aip_demo import accounts, nts, schemas, seller_signup
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

T0 = 1_800_000_000.0
BRN = "1234567800"  # 검증 숫자가 맞는 예시 번호
GTIN = "8801234567893"  # 데모 사용자가 등록한 바코드


@pytest.fixture
def clock(monkeypatch):
    now = {"t": T0}
    monkeypatch.setattr(accounts, "NOW", lambda: now["t"])
    monkeypatch.setattr(seller_signup, "NOW", lambda: now["t"])
    monkeypatch.delenv("AIP_MAIL_FROM", raising=False)
    monkeypatch.delenv("NTS_SERVICE_KEY", raising=False)
    monkeypatch.setenv("AIP_SELLER_ORIGIN", "https://seller.example")
    return now


@pytest.fixture
def client(clock):
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=False)) as c:
        yield gw, c


def rpc(c, path, token, method, params=None):
    r = c.post(path, json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}},
               headers={"authorization": f"Bearer {token}"} if token else {})
    return r.status_code, r.json()


def invite(c) -> str:
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.maker.confirm",
                  {"group_key": "prefix:8801234", "company": "(주)예시화장품", "role": "brand_owner",
                   "reason": "라벨 확인", "idempotency_key": "key-mk-0001"})
    assert st == 200, res
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.maker.invite",
                  {"group_key": "company:예시화장품", "idempotency_key": "key-mk-0002"})
    assert st == 200, res
    assert not schemas.errors_def("admin", "admin.maker.invite", res["result"])
    url = res["result"]["invite_url"]
    assert url.startswith("https://seller.example/?invite=nod_inv_")
    return url.split("invite=")[1]


def mail_link(c, email, inv=None) -> str:
    r = c.post("/auth/seller/start", json={"email": email, **({"invite": inv} if inv else {})})
    assert r.status_code == 200, r.text
    link = r.json()["dev_link"]  # 메일 미설정(데모)이라 링크가 응답에 온다
    assert link.startswith("https://seller.example/?mail=nod_ml_")
    return link.split("mail=")[1]


def signup(c, email="sales@yesi.example", inv=None):
    r = c.post("/auth/seller/verify", json={"token": mail_link(c, email, inv)})
    assert r.status_code == 200, r.text
    v = r.json()
    assert v["stage"] == "business"
    r = c.post("/auth/seller/business", json={
        "ticket": v["ticket"], "brn": "123-45-67800", "company": "(주)예시화장품", "ceo": "홍길동",
        "cs_phone": "02-000-0000", "agree_terms": True, "agree_privacy": True})
    assert r.status_code == 200, r.text
    b = r.json()
    assert b["otpauth_uri"].startswith("otpauth://totp/nod.%20%ED%8C%90%EB%A7%A4%EC%9E%90")
    r = c.post("/auth/seller/otp", json={"ticket": b["ticket"], "code": accounts.totp(b["totp_secret"])})
    assert r.status_code == 200, r.text
    return v, b, r.json()


def test_invite_summary_shows_households_only(client):
    gw, c = client
    inv = invite(c)
    r = c.post("/auth/seller/invite", json={"invite": inv})
    assert r.status_code == 200, r.text
    s = r.json()
    assert s["company"] == "(주)예시화장품" and s["households"] == 1
    assert s["products"][0]["gtin"] == GTIN and s["products"][0]["title"]
    assert "user_id" not in str(s) and "usr_" not in str(s)
    assert c.post("/auth/seller/invite", json={"invite": "nod_inv_nope"}).status_code == 404


def test_signup_then_operator_approves_before_selling(client):
    gw, c = client
    inv = invite(c)
    v, b, done = signup(c, inv=inv)
    assert v["invite"]["company"] == "(주)예시화장품"
    assert len(done["recovery_codes"]) == 8 and done["token"].startswith("nod_ss_")
    tok = done["token"]
    st, res = rpc(c, "/seller/rpc", tok, "seller.me")
    me = res["result"]["seller"]
    assert not schemas.errors_def("seller", "seller.me", res["result"])
    assert me["status"] == "pending_review" and me["invited_gtins"] == [GTIN]
    sid = me["seller_id"]
    # 확인 전에도 가격은 넣을 수 있지만 손님에게는 안 보인다
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.dashboard")
    assert res["result"]["counts"]["sellers_pending"] == 1
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.seller.list", {"status": "pending_review"})
    assert not schemas.errors_def("admin", "admin.seller.list", res["result"])
    item = res["result"]["items"][0]
    assert item["seller_id"] == sid and item["business"]["brn"] == BRN and item["business"]["nts"] is None
    # 신뢰·안전 역할만 확인할 수 있고, 사유가 필요하다
    st, res = rpc(c, "/admin/rpc", "demo-op-bob", "admin.seller.approve",
                  {"seller_id": sid, "reason": "등록증 확인", "idempotency_key": "key-ap-0001"})
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.seller.approve",
                  {"seller_id": sid, "reason": "사업자등록증 확인", "idempotency_key": "key-ap-0002"})
    assert st == 200, res
    assert not schemas.errors_def("admin", "admin.seller.approve", res["result"])
    assert gw.sellers[sid]["status"] == "active"


def test_pending_seller_offer_is_not_buyable(client):
    gw, c = client
    _, _, done = signup(c)
    sid = done["seller"]["seller_id"]
    pid = gw._product_by_gtin(GTIN)
    from aip_demo.gateway import OfferState
    gw.offers["off_PENDINGTEST1"] = OfferState(offer_id="off_PENDINGTEST1", product_id=pid, fulfillment_type="partner",
                                               item=100, shipping=0, ship_days=(1, 2), stock=5, seller_id=sid)
    assert not gw._buyable(gw.offers["off_PENDINGTEST1"])
    gw.sellers[sid]["status"] = "active"
    assert gw._buyable(gw.offers["off_PENDINGTEST1"])


def test_login_with_otp_and_recovery_code(client, clock):
    gw, c = client
    _, b, done = signup(c)
    secret = b["totp_secret"]
    # 같은 메일로 다시 오면 로그인 단계
    clock["t"] += 120
    v = c.post("/auth/seller/verify", json={"token": mail_link(c, "SALES@yesi.example")}).json()
    assert v["stage"] == "otp" and "invite" not in v
    assert c.post("/auth/seller/otp", json={"ticket": v["ticket"], "code": "000000"}).status_code == 401
    r = c.post("/auth/seller/otp", json={"ticket": v["ticket"], "code": accounts.totp(secret)})
    assert r.status_code == 200 and r.json()["seller"]["seller_id"] == done["seller"]["seller_id"]
    # 복구 코드는 한 번만
    clock["t"] += 120
    code = done["recovery_codes"][0]
    for expect in (200, 401):
        v = c.post("/auth/seller/verify", json={"token": mail_link(c, "sales@yesi.example")}).json()
        assert c.post("/auth/seller/otp", json={"ticket": v["ticket"], "code": code}).status_code == expect
        clock["t"] += 120
    # 로그아웃하면 세션이 끊긴다
    tok = r.json()["token"]
    assert rpc(c, "/seller/rpc", tok, "seller.me")[0] == 200
    c.post("/auth/seller/logout", headers={"authorization": f"Bearer {tok}"})
    assert rpc(c, "/seller/rpc", tok, "seller.me")[0] == 401


def test_mail_link_is_single_use_and_expires(client, clock):
    gw, c = client
    t = mail_link(c, "a@b.example")
    assert c.post("/auth/seller/verify", json={"token": t}).status_code == 200
    assert c.post("/auth/seller/verify", json={"token": t}).status_code == 401
    clock["t"] += 120
    t = mail_link(c, "a@b.example")
    clock["t"] += 31 * 60
    assert c.post("/auth/seller/verify", json={"token": t}).status_code == 401
    # 1분 안에 다시 보내기는 막는다
    mail_link(c, "c@d.example")
    assert c.post("/auth/seller/start", json={"email": "c@d.example"}).status_code == 429
    assert c.post("/auth/seller/start", json={"email": "not-mail"}).status_code == 400


def test_business_checks(client, monkeypatch):
    gw, c = client
    def ticket(email):
        return c.post("/auth/seller/verify", json={"token": mail_link(c, email)}).json()["ticket"]
    base = {"company": "가게", "ceo": "김", "cs_phone": "010-0000-0000", "agree_terms": True, "agree_privacy": True}
    r = c.post("/auth/seller/business", json={"ticket": ticket("x1@e.example"), "brn": "1234567801", **base})
    assert r.status_code == 400 and "사업자등록번호" in r.json()["error"]["message"]
    r = c.post("/auth/seller/business", json={"ticket": ticket("x2@e.example"), "brn": BRN, **base, "agree_terms": False})
    assert r.status_code == 400
    # 국세청 조회: 폐업이면 가입 불가, 계속사업자면 결과를 남긴다
    monkeypatch.setattr(nts, "status", lambda brn: {"b_no": brn, "b_stt": "폐업자", "b_stt_cd": "03"})
    r = c.post("/auth/seller/business", json={"ticket": ticket("x3@e.example"), "brn": BRN, **base})
    assert r.status_code == 400 and "폐업" in r.json()["error"]["message"]
    monkeypatch.setattr(nts, "status", lambda brn: {"b_no": brn, "b_stt": "계속사업자", "b_stt_cd": "01",
                                                    "tax_type": "부가가치세 일반과세자"})
    r = c.post("/auth/seller/business", json={"ticket": ticket("x4@e.example"), "brn": BRN, **base})
    assert r.status_code == 200 and r.json()["nts"]["status"] == "계속사업자"


def test_same_business_cannot_join_twice(client):
    gw, c = client
    signup(c, "one@e.example")
    v = c.post("/auth/seller/verify", json={"token": mail_link(c, "two@e.example")}).json()
    r = c.post("/auth/seller/business", json={"ticket": v["ticket"], "brn": BRN, "company": "가게", "ceo": "김",
                                              "cs_phone": "010-0000-0000", "agree_terms": True, "agree_privacy": True})
    assert r.status_code == 409


def test_production_without_mail_refuses(client, monkeypatch):
    gw, c = client
    monkeypatch.setenv("AIP_USER_AUTH", "required")
    r = c.post("/auth/seller/start", json={"email": "a@b.example"})
    assert r.status_code == 503 and r.json()["error"]["reason"] == "MAIL_NOT_CONFIGURED"


def test_deployed_demo_server_never_returns_link(client, monkeypatch):
    """로그인을 켜기 전이라도 실제 도메인 서버는 메일 없이 링크를 주지 않는다."""
    gw, c = client
    monkeypatch.setenv("AIP_PUBLIC_API", "https://api.example")
    r = c.post("/auth/seller/start", json={"email": "a@b.example"})
    assert r.status_code == 503 and "dev_link" not in r.text


# ------------------------------------------------------------ 바코드 없는 제품(사진만으로 등록)도 판매자에게 이어진다

def _photo_only_product(gw, n=3):
    from datetime import datetime, timezone
    now = datetime(2026, 12, 18, tzinfo=timezone.utc)
    gw.products["prd_SYRUP01"] = {"product_id": "prd_SYRUP01", "gtins": [], "title": "한빛 핫케이크 시럽 200g",
                                "brand": "한빛", "category": {"internal": "food/sauce/syrup", "confidence": 0.9},
                                "attributes": {}, "demand": {"verified_owners": n}, "manufacturer_verified": False,
                                "catalog_status": "approved"}
    for i in range(n):
        gw.registrations[f"reg_SY{i}"] = {"registration_id": f"reg_SY{i}", "user_id": f"usr_SY{i}",
                                          "status": "approved", "product_id": "prd_SYRUP01", "images": [],
                                          "reward": {"status": "none"}, "created_at": now, "updated_at": now}


def test_barcode_less_product_reaches_seller(client):
    gw, c = client
    _photo_only_product(gw)
    # 관제: 브랜드 묶음 확정 → 제안 링크에 바코드 없는 제품이 상품 ID로 담긴다
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.maker.confirm",
                  {"group_key": "brand:한빛", "company": "(주)한빛식품", "role": "brand_owner",
                   "reason": "라벨 판매원 표기", "idempotency_key": "key-mk-1001"})
    assert st == 200, res
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.maker.invite",
                  {"group_key": "company:한빛식품", "idempotency_key": "key-mk-1002"})
    inv = res["result"]["invite_url"].split("invite=")[1]
    s = c.post("/auth/seller/invite", json={"invite": inv}).json()
    assert s["households"] == 3
    assert s["products"] == [{"gtin": "", "product_id": "prd_SYRUP01", "title": "한빛 핫케이크 시럽 200g",
                              "households": 3, "repurchase_households": 0}]
    assert "usr_" not in str(s)
    # 가입하면 홈에 제안 제품으로 이어진다
    _, _, done = signup(c, email="sales@hanbit.example", inv=inv)
    tok = done["token"]
    st, res = rpc(c, "/seller/rpc", tok, "seller.me")
    me = res["result"]["seller"]
    assert me["invited_gtins"] == [] and me["invited_product_ids"] == ["prd_SYRUP01"]
    # 이름으로 찾고, 상품 ID로 열어 가격을 건다
    st, res = rpc(c, "/seller/rpc", tok, "seller.catalog.search", {"query": "핫케이크 시럽"})
    assert not schemas.errors_def("seller", "seller.catalog.search", res["result"])
    item = res["result"]["items"][0]
    assert item["product_id"] == "prd_SYRUP01" and item["gtin"] == "" and item["verified_owners"] == 3
    assert item["my_offer"] is False
    st, res = rpc(c, "/seller/rpc", tok, "seller.catalog.lookup", {"product_id": "prd_SYRUP01"})
    assert not schemas.errors_def("seller", "seller.catalog.lookup", res["result"])
    assert res["result"]["found"] is True and res["result"]["gtin"] == ""
    st, res = rpc(c, "/seller/rpc", tok, "seller.offer.upsert",
                  {"product_id": "prd_SYRUP01", "item_price": 4900, "shipping": 3000, "stock": 50,
                   "ship_days": [1, 2], "idempotency_key": "slr-key-0001"})
    assert st == 200 and "result" in res, res
    st, res = rpc(c, "/seller/rpc", tok, "seller.catalog.search", {"query": "한빛"})
    assert res["result"]["items"][0]["my_offer"] is True


def test_catalog_search_validation(client):
    gw, c = client
    st, res = rpc(c, "/seller/rpc", "demo-seller-newshop", "seller.catalog.search", {"query": "a"})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    st, res = rpc(c, "/seller/rpc", "demo-seller-newshop", "seller.catalog.lookup", {})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    st, res = rpc(c, "/seller/rpc", "demo-seller-newshop", "seller.catalog.lookup", {"product_id": "prd_NOPE0001"})
    assert res["error"]["data"]["reason"] == "NOT_FOUND"
