"""관제 콘솔 메서드 (POST /admin/rpc, spec/v0.2/admin.md)."""
import copy
import json

import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import POLICY_PATH, Clock, Gateway, GatewayError
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, BOB, VIEWER = "demo-op-alice", "demo-op-bob", "demo-op-viewer"


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def client(gw):
    return TestClient(build_app(gw))


@pytest.fixture
def admin(client):
    n = iter(range(1, 10_000))
    keys = iter(range(1, 10_000))

    def call(method, token=ALICE, **params):
        if method.split(".")[-1] in WRITES and "idempotency_key" not in params:
            params["idempotency_key"] = f"test-key-{next(keys):04d}"
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            errors = schemas.errors_def("admin", method, res["result"])
            assert not errors, errors
        elif "data" in res["error"]:
            assert not schemas.errors("error", res["error"]["data"])
        return res
    return call


WRITES = {"decide", "revoke", "resolve", "propose", "create", "lift"}


def reason(res):
    return res["error"]["data"]["reason"]


def test_requires_operator_token(client):
    res = client.post("/admin/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "admin.dashboard"})
    assert res.status_code == 401
    assert res.json()["error"]["data"]["reason"] == "PERMISSION_DENIED"
    # 사용자 앱 엔드포인트로는 관제 메서드를 부를 수 없다
    res = client.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "admin.dashboard"}).json()
    assert res["error"]["code"] == -32601


def test_dashboard_shows_seeded_work(admin):
    c = admin("admin.dashboard")["result"]["counts"]
    assert c["review_queue"] == 2          # 다계정 등록 1, 바코드 DB에 없는 상품 1
    assert c["claims_pending"] == 1        # 건강식품 판매 신청
    assert c["abuse_cases"] == 1           # 한 기기 세 계정
    assert c["disputes_open"] == 1
    assert c["policies_pending"] == 0 and c["blocks_active"] == 0
    assert admin("admin.me", token=VIEWER)["result"]["operator"]["roles"] == []
    assert admin("nope.method")["error"]["code"] == -32601


def test_review_unknown_gtin_needs_title_and_category(admin, gw):
    items = admin("admin.review.list")["result"]["items"]
    unknown = next(i for i in items if not i["signals"])
    rid = unknown["registration_id"]
    assert reason(admin("admin.review.decide", registration_id=rid, approve=True)) == "INVALID_REQUEST"
    assert gw.registrations[rid]["status"] == "pending_review"  # 실패는 상태를 바꾸지 않는다
    assert reason(admin("admin.review.decide", registration_id=rid, approve=True, title="예시 선크림 50ml",
                        category="nope/x")) == "INVALID_REQUEST"
    res = admin("admin.review.decide", registration_id=rid, approve=True, title="예시 선크림 50ml",
                brand="예시 브랜드", category="beauty/skincare/suncream", note="바코드 확인")["result"]["item"]
    assert res["status"] == "approved" and res["product_id"]
    assert gw.registrations[rid]["is_first_registrant"] is True
    # 검수 승인 → 최초 등록자 리워드 대기
    assert any(e["registration_id"] == rid and e["status"] == "pending" for e in gw.rewards)
    # 조회 전용 운영자는 결정할 수 없다
    other = next(i for i in items if i["signals"])["registration_id"]
    assert reason(admin("admin.review.decide", token=VIEWER, registration_id=other, approve=False)) == "PERMISSION_DENIED"
    res = admin("admin.review.decide", registration_id=other, approve=False, rejection_reason="fraud_suspected")
    assert res["result"]["item"]["status"] == "rejected"
    assert admin("admin.dashboard")["result"]["counts"]["review_queue"] == 0
    log = admin("admin.audit.list")["result"]["items"]
    assert [x["action"] for x in log] == ["review.reject", "review.approve"]
    assert log[1]["operator_id"] == "opr_ALICE00001" and log[1]["reason"] == "바코드 확인"


def test_claim_review_approve_creates_offer_and_bonus(admin, gw):
    claim = admin("admin.claim.list")["result"]["items"][0]
    assert claim["product"]["category"].startswith("health")
    assert any(o["fulfillment_type"] == "proxy" for o in claim["competing_offers"])
    # 거절에는 사유가 필요하다
    assert reason(admin("admin.claim.decide", claim_id=claim["claim_id"], approve=False)) == "INVALID_REQUEST"
    res = admin("admin.claim.decide", claim_id=claim["claim_id"], approve=True, note="판매업 신고증 확인")["result"]["item"]
    assert res["status"] == "approved" and res["offer_id"]
    offers = gw.offers_list("prd_VITAMIND0001")["offers"]
    assert offers[0]["offer_id"] == res["offer_id"]          # 14,900원 무료배송이 제일 싸다
    # 새 리워드 구성에서 판매자 연결 보너스는 0원(설정값)이라 적립 없음
    assert not any(e["type"] == "claim_bonus" for e in gw.rewards)


def test_claim_outside_review_categories_goes_live(gw):
    c = gw.claim_submit("slr_NEWSHOP0001", "prd_HUMIDIFIER01", 55000, 0, 5)
    assert c["status"] == "approved" and gw.offers[c["offer_id"]].status == "active"


def test_abuse_case_revoke_and_suspend(admin, gw):
    case = admin("admin.abuse.list")["result"]["items"][0]
    assert case["device_id"] == "dev_SHAREDDEV01"
    assert {s["code"] for s in case["signals"]} == {"duplicate_photo", "gtin_burst", "shared_device"}
    assert case["pending_reward"]["amount"] == 500
    uids = [u["user_id"] for u in case["users"]]
    pid = next(r["product_id"] for r in case["registrations"] if r["status"] == "approved")
    owners = gw.products[pid]["demand"]["verified_owners"]
    # 리워드 회수는 trust_safety 역할만
    assert reason(admin("admin.reward.revoke", token=BOB, user_ids=uids, reason="농장")) == "PERMISSION_DENIED"
    assert reason(admin("admin.reward.revoke", user_ids=uids, reason=" ")) == "INVALID_REQUEST"
    res = admin("admin.reward.revoke", user_ids=uids, reason="한 기기 세 계정, 같은 사진")["result"]
    assert [e["status"] for e in res["revoked"]] == ["revoked"] and res["demand_excluded"] == 1
    assert gw.products[pid]["demand"]["verified_owners"] == owners - 1
    for u in uids:
        admin("admin.block.create", target_type="user", target_id=u, reason="리워드 어뷰징")
    assert admin("admin.abuse.list")["result"]["items"] == []
    # 정지된 계정은 등록할 수 없다
    from aip_demo.gateway import GatewayError
    with pytest.raises(GatewayError) as e:
        gw._register(uids[0], [{"upload_ref": "upl_NEWPHOTO01", "kind": "front"}], "8804444555566", "yes")
    assert e.value.reason == "ACCOUNT_SUSPENDED"


def test_dispute_refund(admin, gw):
    d = admin("admin.dispute.list")["result"]["items"][0]
    assert "깨져" in d["dispute_reason"]
    assert reason(admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="refund", note="")) == "INVALID_REQUEST"
    res = admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="refund", note="파손 사진 확인")["result"]["item"]
    assert res["order"]["status"] == "refunded" and "파손 사진 확인" in res["order"]["events"][-1]["note"]


def test_dispute_reject_settles(admin, gw):
    d = admin("admin.dispute.list")["result"]["items"][0]
    res = admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="reject", note="단순 변심")["result"]["item"]
    assert res["order"]["status"] == "settled" and gw.orders[d["order"]["order_id"]].settlement["seller_payout"] > 0


def new_policy(version, effective_from, rate_bps=150):
    p = json.loads(POLICY_PATH.read_text(encoding="utf-8"))
    p = copy.deepcopy(p)
    p["version"] = version
    p["effective_from"] = effective_from
    p["rules"][0]["rate_bps"] = rate_bps
    p["operational"]["reward"]["first_registration"]["amount"] = 200
    return p


def test_policy_four_eyes(admin, gw):
    pol = new_policy("2026.12.v2", "2026-12-10T00:00:00+09:00")
    item = admin("admin.policy.propose", policy=pol, note="첫 등록 리워드 200원 시험")["result"]["item"]
    assert item["status"] == "pending_approval"
    paths = {c["path"] for c in item["changes"]}
    assert paths == {"rules[platform_fee#10].rate_bps", "operational.reward.first_registration.amount"}
    # 승인 전에는 적용되지 않는다
    assert gw.current_policy()["version"] == "2026.12.demo"
    # 제안한 사람은 승인할 수 없다
    assert reason(admin("admin.policy.decide", version="2026.12.v2", approve=True)) == "PERMISSION_DENIED"
    assert admin("admin.policy.decide", token=BOB, version="2026.12.v2", approve=True)["result"]["item"]["status"] == "scheduled"
    gw.advance_time_demo(86400)
    listed = {p["version"]: p["status"] for p in admin("admin.policy.list")["result"]["items"]}
    assert listed == {"2026.12.v2": "active", "2026.12.demo": "superseded"}
    assert gw.current_policy()["approved_by"] == "opr_BOB0000001"


def test_policy_rejects_past_and_invalid(admin):
    assert reason(admin("admin.policy.propose", policy=new_policy("old", "2026-01-01T00:00:00+09:00"))) == "INVALID_REQUEST"
    bad = new_policy("bad", "2027-01-01T00:00:00+09:00")
    bad["rules"][0]["rate_bps"] = 20000
    assert "스키마" in admin("admin.policy.propose", policy=bad)["error"]["data"]["message"]
    admin("admin.policy.propose", policy=new_policy("v3", "2027-01-01T00:00:00+09:00"))
    assert reason(admin("admin.policy.decide", token=BOB, version="v3", approve=False)) == "INVALID_REQUEST"
    assert admin("admin.policy.decide", token=BOB, version="v3", approve=False,
                 note="리워드 예산 초과")["result"]["item"]["status"] == "rejected"
    got = admin("admin.policy.get", version="v3")["result"]
    assert got["policy"]["version"] == "v3" and got["item"]["note"] == "리워드 예산 초과"


def test_block_seller_stops_sales_and_releases_holds(admin, gw):
    hold = gw.hold_create("off_CREAMBEAUTY1", 2, "hold-before-block")["hold"]
    blk = admin("admin.block.create", target_type="seller", target_id="slr_BEAUTYSHOP01",
                reason="가품 신고 3건")["result"]["item"]
    assert blk["suspended_offers"] == ["off_CREAMBEAUTY1"] and blk["released_holds"] == 1
    assert gw.holds[hold["hold_id"]].status == "released"
    offers = {o["offer_id"] for o in gw.offers_list("prd_CREAM0000001")["offers"]}
    assert "off_CREAMBEAUTY1" not in offers
    assert reason(admin("admin.block.create", target_type="seller", target_id="slr_BEAUTYSHOP01",
                        reason="중복")) == "INVALID_REQUEST"
    admin("admin.block.lift", block_id=blk["block_id"], reason="정품 확인")
    assert "off_CREAMBEAUTY1" in {o["offer_id"] for o in gw.offers_list("prd_CREAM0000001")["offers"]}


def test_block_agent_and_product(admin, gw):
    from aip_demo.gateway import GatewayError
    blk = admin("admin.block.create", target_type="agent", target_id=gw.agent_id, reason="홀드 남용")["result"]["item"]
    with pytest.raises(GatewayError) as e:
        gw.catalog_search("크림")
    assert e.value.reason == "AGENT_BLOCKED"
    admin("admin.block.lift", block_id=blk["block_id"], reason="해제")
    admin("admin.block.create", target_type="product", target_id="prd_HUMIDIFIER01", reason="리콜")
    assert all(p["product_id"] != "prd_HUMIDIFIER01" for p in gw.catalog_search()["results"])
    with pytest.raises(GatewayError):
        gw.hold_create("off_HUMIDGADGET1", 1, "hold-recalled")
    assert len(admin("admin.block.list", active_only=True)["result"]["items"]) == 1


def test_admin_writes_are_idempotent(admin, gw):
    d = admin("admin.dispute.list")["result"]["items"][0]
    a = admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="refund", note="파손", idempotency_key="same-key-01")
    b = admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="refund", note="파손", idempotency_key="same-key-01")
    assert a["result"] == b["result"]
    assert reason(admin("admin.dispute.resolve", order_id=d["order"]["order_id"], decision="reject", note="x",
                        idempotency_key="same-key-01")) == "IDEMPOTENCY_CONFLICT"


def test_console_samples_match_schema():
    """관제 콘솔 미리보기·화면 테스트가 쓰는 샘플 응답도 스키마를 지켜야 한다 (tool/make_samples.py로 다시 뽑음)."""
    from pathlib import Path
    path = Path(__file__).resolve().parents[3] / "apps" / "admin_console_flutter" / "assets" / "sample_responses.json"
    samples = json.loads(path.read_text(encoding="utf-8"))
    for key, body in samples.items():
        assert not schemas.errors_def("admin", key.split(":")[0], body), key


def test_other_users_registrations_stay_out_of_demo_reorder_list(gw):
    """시나리오의 다른 사용자 등록(마스크팩)이 데모 사용자의 재구매 목록에 섞이지 않는다."""
    titles = {i["title"] for i in gw.reorder_list()["items"]}
    assert titles == {"예시 약산성 샴푸 1L", "예시 브랜드 수분 크림 50ml", "예시 비타민D 1000IU 90정"}


def test_reward_periods_by_date(admin, gw):
    """기간별 리워드 금액: 겹치면 거절, 다른 운영자 승인, 기간 안 적립은 기간 금액과 정책 버전을 적는다."""
    pol = new_policy("2026.12.launch", "2026-12-10T00:00:00+09:00", rate_bps=100)
    pol["operational"]["reward"]["first_registration"]["amount"] = 500
    launch = {"name": "출시 첫 2주", "from": "2026-12-10T00:00:00+09:00", "until": "2026-12-24T00:00:00+09:00",
              "amounts": {"starter_bonus": 7000, "first_registration": 700}}
    pol["operational"]["reward"]["periods"] = [launch, {**launch, "name": "겹침", "from": "2026-12-20T00:00:00+09:00",
                                                         "until": "2027-01-01T00:00:00+09:00"}]
    res = admin("admin.policy.propose", policy=pol)
    assert reason(res) == "INVALID_REQUEST" and "겹칩니다" in res["error"]["data"]["message"]
    bad = copy.deepcopy(pol)
    bad["operational"]["reward"]["periods"] = [{**launch, "until": launch["from"]}]
    assert reason(admin("admin.policy.propose", policy=bad)) == "INVALID_REQUEST"

    pol["operational"]["reward"]["periods"] = [launch]
    item = admin("admin.policy.propose", policy=pol, note="출시 2주 첫 10개 7,000원")["result"]["item"]
    assert item["reward_periods"] == [{**launch, "state": "scheduled"}]
    assert reason(admin("admin.policy.decide", version="2026.12.launch", approve=True)) == "PERMISSION_DENIED"
    admin("admin.policy.decide", token=BOB, version="2026.12.launch", approve=True)
    gw.advance_time_demo(86400)  # 12-10 11:00 KST: 기간 안

    got = admin("admin.policy.get", version="2026.12.launch")["result"]["item"]
    assert got["reward_periods"][0]["state"] == "active"
    gw.registration_create([{"upload_ref": "upl_a00001", "kind": "front"}], "key-per-0001", barcode="8804444555566")
    e = [e for e in gw.rewards if e["type"] == "first_registration"][-1]
    assert (e["amount"], e["policy_version"], e["period"]) == (700, "2026.12.launch", "출시 첫 2주")
    assert gw.reward_ledger()["program"]["starter_bonus"]["amount"] == 7000

    gw.advance_time_demo(14 * 86400)  # 12-24 지나면 기본값
    assert gw.reward_ledger()["program"]["starter_bonus"]["amount"] == 5000
    now = gw.reward_policy()
    assert (now["first_registration"]["amount"], now["_period"]) == (500, None)
    assert admin("admin.policy.get", version="2026.12.launch")["result"]["item"]["reward_periods"][0]["state"] == "past"


def test_gallery_photo_goes_to_review_then_reward(admin, gw):
    """앨범에서 고른 사진은 아는 상품이어도 자동 승인하지 않고, 검수 승인 때 리워드가 생긴다."""
    old = gw.registration_create([{"upload_ref": "upl_GALLERY001", "kind": "front", "source": "gallery"}],
                                 "key-gal-0001", barcode="8802222333344")["registration"]
    assert old["status"] == "pending_review"
    new = gw.registration_create([{"upload_ref": "upl_GALLERY002", "kind": "front", "source": "gallery"}],
                                 "key-gal-0002", barcode="8804444555566")["registration"]
    assert new["status"] == "pending_review" and new["reward"] == {"status": "none"}
    assert not schemas.errors("registration", new)
    item = next(i for i in admin("admin.review.list")["result"]["items"]
                if i["registration_id"] == new["registration_id"])
    assert "gallery_photo" in str(item["signals"])
    # 앨범 사진만으로는 어뷰징 사건이 생기지 않는다
    assert all(new["registration_id"] not in str(c) for c in admin("admin.abuse.list")["result"]["items"])
    res = admin("admin.review.decide", registration_id=new["registration_id"], approve=True)["result"]["item"]
    assert res["status"] == "approved"
    assert any(e["registration_id"] == new["registration_id"] and e["status"] == "pending" for e in gw.rewards)
    # 카메라로 찍은 사진은 그대로 자동 처리
    cam = gw.registration_create([{"upload_ref": "upl_CAMERA0001", "kind": "front", "source": "camera"}],
                                 "key-gal-0003", barcode="8805555666677")["registration"]
    assert cam["status"] == "approved"


def test_assist_photo_review_limit_and_repeat(admin, gw):
    """찍기 도움(접근성): 앨범 사진은 검수로, 관제 표시, 하루 한도 따로, 내 사진 재사용은 중복 의심."""
    a = gw.registration_create([{"upload_ref": "upl_ASSIST0001", "kind": "front", "source": "assist"}],
                               "key-ast-0001", barcode="8804444555566")["registration"]
    assert a["status"] == "pending_review" and a["reward"] == {"status": "none"}
    sig = lambda r: set(gw.registrations[r["registration_id"]]["signals"])  # noqa: E731
    assert {"gallery_photo", "assist_photo"} <= sig(a) and "assist_repeat" not in sig(a)
    assert not schemas.errors("registration", a)
    item = next(i for i in admin("admin.review.list")["result"]["items"] if i["registration_id"] == a["registration_id"])
    assert "assist_photo" in str(item["signals"])
    # 같은 사진을 다시 쓰면 거절하지 않고 중복 의심
    b = gw.registration_create([{"upload_ref": "upl_ASSIST0001", "kind": "front", "source": "assist"}],
                               "key-ast-0002", barcode="8805555666677")["registration"]
    assert b["status"] == "pending_review" and "assist_repeat" in sig(b)
    # 관제 설정에서 하루 한도를 2로: 세 번째 앨범 등록은 막히고 카메라는 계속
    admin("admin.settings.update", values={"assist_daily_limit": 2}, reason="찍기 도움 한도 시험",
          idempotency_key="set-ast-0001")
    assert admin("admin.settings.get")["result"]["settings"]["values"]["assist_daily_limit"] == 2
    with pytest.raises(GatewayError) as e:
        gw.registration_create([{"upload_ref": "upl_ASSIST0003", "kind": "front", "source": "assist"}],
                               "key-ast-0003", barcode="8802222333344")
    assert e.value.reason == "REGISTRATION_LIMIT_EXCEEDED"
    cam = gw.registration_create([{"upload_ref": "upl_ASSIST0004", "kind": "front", "source": "camera"}],
                                 "key-ast-0004", barcode="8802222333344")["registration"]
    assert cam["status"] != "rejected"


def test_front_only_registration_review_notifies_and_groups_maker_by_brand(admin, gw):
    """바코드 없는 등록: 검수자가 앞면 사진을 보고 상품·브랜드를 확정 → 리워드·알림, 제조사 후보는 브랜드로 묶임."""
    from aip_demo import notify
    r = gw.registration_create([{"upload_ref": "upl_FRONTNB001", "kind": "front"}], "nobc-adm-0001",
                               repurchase_intent="yes")["registration"]
    rid = r["registration_id"]
    item = next(i for i in admin("admin.review.list")["result"]["items"] if i["registration_id"] == rid)
    assert "no_barcode" in item["signals"] and "gtin" not in item
    res = admin("admin.review.decide", registration_id=rid, approve=True, title="수제 비누 100g",
                brand="(주)예시공방", category="beauty/body/soap")["result"]["item"]
    assert res["status"] == "approved" and gw.registrations[rid]["is_first_registrant"]
    box = notify.inbox_list(gw, gw.user_id)["items"]
    assert box[0]["kind"] == "registration" and box[0]["registration_id"] == rid and "확인됐어요" in box[0]["title"]
    groups = admin("admin.maker.candidates")["result"]["groups"]
    g = next(x for x in groups if x["group_key"] == "brand:예시공방")
    assert g["products"][0]["product_id"] == res["product_id"] and g["repurchase_households"] == 1
    out = admin("admin.maker.confirm", group_key="brand:예시공방", company="예시공방 주식회사", role="manufacturer",
                reason="제품 뒷면 표기 확인", idempotency_key="maker-nobc-0001")["result"]["group"]
    assert out["status"] == "confirmed" and out["products"][0]["product_id"] == res["product_id"]


def test_reviewer_rejects_and_user_is_told(admin, gw):
    from aip_demo import notify
    rid = gw.registration_create([{"upload_ref": "upl_FRONTNB002", "kind": "front"}], "nobc-adm-0002")["registration"]["registration_id"]
    admin("admin.review.decide", registration_id=rid, approve=False, rejection_reason="not_a_product")
    assert "등록하지 못했어요" in notify.inbox_list(gw, gw.user_id)["items"][0]["title"]


def test_review_link_to_existing_product(admin, gw):
    pid = gw.catalog_get(gtin="8802222333344")["product"]["product_id"]
    rid = gw.registration_create([{"upload_ref": "upl_FRONTNB003", "kind": "front"}], "nobc-adm-0003")["registration"]["registration_id"]
    res = admin("admin.review.decide", registration_id=rid, approve=True, product_id=pid)["result"]["item"]
    assert res["status"] == "approved" and res["product_id"] == pid and not gw.registrations[rid]["is_first_registrant"]
    assert admin("admin.audit.list")["result"]["items"][0]["action"] == "review.approve"


def test_same_user_same_product_twice_gets_first_reward_once(admin, gw):
    """같은 사람이 같은 제품(바코드 없음)을 어제·오늘 올렸고 사진 AI가 이름을 조금 다르게 읽음:
    두 번째는 새 상품(최초 등록 500원)으로 승인할 수 없고, 비슷한 상품으로 보여 준다."""
    def upload(n, title):
        r = gw.registration_create([{"upload_ref": f"upl_DENTAL{n:04d}", "kind": "front"}], f"dental-key-{n:04d}")["registration"]
        gw.registrations[r["registration_id"]]["extracted"] = {"title": title, "brand": "메디안"}
        return r["registration_id"]
    first = upload(1, "메디안 덴탈 IQ 치석케어 WHITE 120g")
    res = admin("admin.review.decide", registration_id=first, approve=True, category="beauty/oral/toothpaste")["result"]["item"]
    assert gw.registrations[first]["is_first_registrant"]
    second = upload(2, "메디안 덴탈 IQ 치석케어 플러스 화이트 120g")
    # 앱에도 처음 보는 제품이 아니라고 바로 알린다
    assert gw.registration_view(gw.registrations[second])["novelty"] == "known"
    item = next(i for i in admin("admin.review.list")["result"]["items"] if i["registration_id"] == second)
    assert item["similar_products"][0] == {**item["similar_products"][0], "product_id": res["product_id"], "mine": True}
    out = admin("admin.review.decide", registration_id=second, approve=True, category="beauty/oral/toothpaste", confirm_new=True)
    assert reason(out) == "INVALID_REQUEST" and "이미 등록한 비슷한 상품" in str(out["error"])
    rewards = [e for e in gw.rewards if e["type"] == "first_registration" and e["user_id"] == gw.user_id]
    assert len(rewards) == 1
    # 중복으로 거절하거나, 같은 상품 연결은 이미 막혀 있다(같은 사람이 이미 등록한 상품)
    assert reason(admin("admin.review.decide", registration_id=second, approve=True, product_id=res["product_id"])) == "INVALID_REQUEST"


def test_similar_product_of_another_user_needs_confirm(admin, gw):
    pid = gw.catalog_get(gtin="8802222333344")["product"]["product_id"]
    title = gw.products[pid]["title"]
    r = gw.registration_create([{"upload_ref": "upl_SIMILAR001", "kind": "front"}], "similar-key-0001")["registration"]
    gw.registrations[r["registration_id"]]["extracted"] = {"title": title + " 새 버전", "brand": gw.products[pid].get("brand", "")}
    item = next(i for i in admin("admin.review.list")["result"]["items"] if i["registration_id"] == r["registration_id"])
    assert item["similar_products"][0]["product_id"] == pid and not item["similar_products"][0]["mine"]
    out = admin("admin.review.decide", registration_id=r["registration_id"], approve=True, category="appliance/humidifier")
    assert reason(out) == "INVALID_REQUEST" and "비슷한 상품" in str(out["error"])
    ok = admin("admin.review.decide", registration_id=r["registration_id"], approve=True, category="appliance/humidifier",
               confirm_new=True)["result"]["item"]
    assert ok["status"] == "approved" and gw.registrations[r["registration_id"]]["is_first_registrant"]


def test_name_similarity():
    sim = Gateway.name_similarity
    assert sim(("메디안", "덴탈 IQ 치석케어 WHITE 120g"), ("메디안", "덴탈 IQ 치석케어 플러스 화이트 120g")) >= Gateway.SIMILAR_AT
    assert sim(("메디안", "치약 120g"), ("페리오", "칫솔")) < Gateway.SIMILAR_AT
    assert sim((None, "수제 비누 100g"), (None, "핸드크림 50ml")) < Gateway.SIMILAR_AT


def test_operator_photo_endpoint_needs_operator(client):
    assert client.get("/admin/photo/upl_NOPE").status_code == 401
    assert client.get("/admin/photo/upl_NOPE", headers={"Authorization": f"Bearer {ALICE}"}).status_code in (404,)


def test_no_barcode_alone_is_not_an_abuse_case(admin, gw):
    before = admin("admin.dashboard")["result"]["counts"]["abuse_cases"]
    gw.registration_create([{"upload_ref": "upl_FRONTNB004", "kind": "front"}], "nobc-adm-0004")
    assert admin("admin.dashboard")["result"]["counts"]["abuse_cases"] == before


def test_settings_pending_days(admin, gw):
    s = admin("admin.settings.get", token=VIEWER)["result"]["settings"]
    assert s["pending_days"] == 7 and s["policy_version"] == "2026.12.demo"
    # 보기 전용은 못 바꾸고, 사유와 범위(0~30일)를 지켜야 한다
    assert reason(admin("admin.settings.update", token=VIEWER, pending_days=3, reason="빠른 지급",
                        idempotency_key="set-key-0001")) == "PERMISSION_DENIED"
    assert reason(admin("admin.settings.update", pending_days=3, reason="",
                        idempotency_key="set-key-0002")) == "INVALID_REQUEST"
    assert reason(admin("admin.settings.update", pending_days=31, reason="너무 김",
                        idempotency_key="set-key-0003")) == "INVALID_REQUEST"
    assert gw.current_policy()["version"] == "2026.12.demo"
    # 한 사람이 바로 적용: 새 정책 버전이 지금부터 쓰이고, 새 리워드는 3일 뒤 지급
    res = admin("admin.settings.update", pending_days=3, reason="초기 사용자 빠른 지급",
                idempotency_key="set-key-0004")["result"]
    assert res["settings"]["pending_days"] == 3 and res["rescheduled"] == 0
    cur = gw.current_policy()
    assert cur["version"] == "2026.12.demo-s1" and cur["operational"]["reward"]["pending_days"] == 3
    assert gw.reward_policy()["pending_days"] == 3
    log = admin("admin.audit.list")["result"]["items"][0]
    assert log["action"] == "settings.update" and log["reason"] == "초기 사용자 빠른 지급"
    # 같은 날 한 번 더 바꿔도 마지막 값이 적용된다
    admin("admin.settings.update", pending_days=5, reason="다시 조정", idempotency_key="set-key-0005")
    assert gw.current_policy()["version"] == "2026.12.demo-s2"
    assert admin("admin.settings.get")["result"]["settings"]["pending_days"] == 5


def test_settings_apply_to_pending_grants_past_due(admin, gw):
    from datetime import timedelta
    u = next(iter(gw.users))
    e = gw._grant(u, "first_registration", 500)
    assert e["status"] == "pending"
    gw.clock.advance(2 * 86400)  # 적립 2일 뒤
    res = admin("admin.settings.update", pending_days=1, reason="확인 기간 단축", apply_to_pending=True,
                idempotency_key="set-key-0101")["result"]
    assert res["rescheduled"] >= 1
    assert e["status"] == "granted"  # 새 지급일(적립 + 1일)이 이미 지나서 바로 확정
    assert res["settings"]["pending_rewards"] == sum(1 for x in gw.rewards if x["status"] == "pending")


def test_settings_reward_amounts(admin, gw):
    v = admin("admin.settings.get")["result"]["settings"]["values"]
    assert v["first_registration.amount"] == 500 and v["starter_bonus.amount"] == 5000
    res = admin("admin.settings.update", values={"first_registration.amount": 300, "referral_bonus.amount": 1000,
                                                  "sale_share_confirmed": True},
                reason="오픈 이벤트", idempotency_key="set-key-0201")["result"]
    assert res["settings"]["values"]["first_registration.amount"] == 300
    r = gw.reward_policy()
    assert r["first_registration"]["amount"] == 300 and r["referral_bonus"]["amount"] == 1000
    assert r["sale_share_confirmed"] is True and r["referral_bonus"]["max_referrals"] == 5  # 다른 값은 그대로
    assert "초대 보너스(원) 2000 → 1000" in gw.policy_meta[gw.current_policy()["version"]]["note"]
    bad = admin("admin.settings.update", values={"first_registration.amount": -1}, reason="x",
                idempotency_key="set-key-0202")
    assert reason(bad) == "INVALID_REQUEST"
    bad = admin("admin.settings.update", values={"payout.bank_withdraw": True}, reason="x",
                idempotency_key="set-key-0203")
    assert reason(bad) == "INVALID_REQUEST"  # 받는 방법은 여기서 못 켠다
    bad = admin("admin.settings.update", values={"extra_registration.from": 30}, reason="x",
                idempotency_key="set-key-0204")
    assert reason(bad) == "INVALID_REQUEST"


def test_fair_use_notice_and_repeat_review(admin, gw):
    """공정 이용: 남의 사진이면 콕 안내(photo_seen), 한 달 안 3번이면 그 뒤 등록은 모두 사람 확인(repeat_warning)."""
    other = next(u for u in gw.users if u != gw.user_id)
    for n in range(3):
        gw._register(other, [{"upload_ref": f"upl_THEIRS{n:04d}", "kind": "front"}], None, None)
        r = gw.registration_create([{"upload_ref": f"upl_THEIRS{n:04d}", "kind": "front"}], f"fair-{n:04d}",
                                   barcode="8801234567897")["registration"]
        assert r["status"] == "rejected" and r["notice"] == "photo_seen"
        assert not schemas.errors("registration", r)
    ok = gw.registration_create([{"upload_ref": "upl_MINEFRESH01", "kind": "front"}], "fair-0100",
                                barcode="8801234567897")["registration"]
    assert ok["status"] == "pending_review" and ok["notice"] == "repeat_warning"
    assert "repeat_suspect" in gw.registrations[ok["registration_id"]]["signals"]
    d = admin("admin.member.get", user_id=gw.user_id)["result"]
    assert [x["code"] for x in d["fair_notices"]][:2] == ["repeat_warning", "photo_seen"]
    # 관제에서 0 = 끔
    admin("admin.settings.update", values={"abuse_review_after": 0}, reason="반복 의심 끄기", idempotency_key="set-fair-0001")
    again = gw.registration_create([{"upload_ref": "upl_MINEFRESH02", "kind": "front"}], "fair-0101",
                                   barcode="8806666777788")["registration"]
    assert again.get("notice") is None


def test_similar_photo_of_same_product_goes_to_review_not_rejected(admin, gw):
    """같은 제품을 다른 사람이 비슷하게 찍은 사진(지문 거리 3~6)은 거절하지 않고 사람이 본다.
    거의 똑같은 사진(거리 2 이하)만 바로 거절. 비슷한 사진은 반복 의심 횟수에도 안 들어간다 (2026-12-19)."""
    other = next(u for u in gw.users if u != gw.user_id)
    base = "ffff0000ffff0000"
    gw.photo_received(other, "photos/o.jpg", base, 10, 10, upload_ref="upl_OTHERSHOT1")
    gw._register(other, [{"upload_ref": "upl_OTHERSHOT1", "kind": "front"}], None, None)
    similar = "fff00000ffff0000"  # 4비트 다름
    gw.photo_received(gw.user_id, "photos/m1.jpg", similar, 10, 10, upload_ref="upl_MINESHOT01")
    r = gw.registration_create([{"upload_ref": "upl_MINESHOT01", "kind": "front"}], "sim-0001",
                               barcode="8801234567897")["registration"]
    assert r["status"] == "pending_review" and r.get("notice") is None
    assert "similar_photo" in gw.registrations[r["registration_id"]]["signals"]
    assert not schemas.errors("registration", r)
    same = "ffff0000ffff0001"  # 1비트 다름 = 다시 올린 사진
    gw.photo_received(gw.user_id, "photos/m2.jpg", same, 10, 10, upload_ref="upl_MINESHOT02")
    r2 = gw.registration_create([{"upload_ref": "upl_MINESHOT02", "kind": "front"}], "sim-0002",
                                barcode="8806666777788")["registration"]
    assert r2["status"] == "rejected" and r2["notice"] == "photo_seen"


def test_space_map_view_and_update(admin, gw):
    v = admin("admin.space.get", token=VIEWER)["result"]
    assert v["custom"] == {"home": False, "office": False}
    assert v["map"]["home"]["beauty"] == "bath"
    assert {r["type"] for r in v["rooms"]["home"]} >= {"bath", "kitchen", "dress"}
    assert v["categories"] and all(c["home"]["room"] for c in v["categories"])
    before = gw.current_policy()["version"]

    # 보는 사람은 못 바꾼다, 사유 필수, 없는 방·이상한 분류는 거절
    assert reason(admin("admin.space.update", token=VIEWER, preset="home", map={"pets": "living"},
                        reason="x", idempotency_key="space-key-0001")) == "PERMISSION_DENIED"
    assert reason(admin("admin.space.update", preset="home", map={"pets": "living"}, reason="",
                        idempotency_key="space-key-0002")) == "INVALID_REQUEST"
    assert reason(admin("admin.space.update", preset="home", map={"pets": "desk"}, reason="반려",
                        idempotency_key="space-key-0003")) == "INVALID_REQUEST"
    assert reason(admin("admin.space.update", preset="home", map={"Pets Food!": "living"}, reason="반려",
                        idempotency_key="space-key-0004")) == "INVALID_REQUEST"
    assert gw.current_policy()["version"] == before

    new = {**v["defaults"]["home"], "pets": "veranda", "health": "bath"}
    r = admin("admin.space.update", preset="home", map=new, reason="반려용품 베란다", idempotency_key="space-key-0005")["result"]
    assert r["custom"]["home"] is True and r["map"]["home"]["pets"] == "veranda"
    assert gw.current_policy()["version"] == before + "-s1"
    assert gw.current_policy()["operational"]["space_map"]["home"]["health"] == "bath"
    log = admin("admin.audit.list")["result"]["items"][0]
    assert log["action"] == "space.update" and log["detail"]["changed"]["health"] == {"before": "kitchen", "after": "bath"}
    # 사용자 앱도 새 표를 받는다
    from aip_demo import space
    assert space.view(gw, gw.user_id)["map"]["home"]["pets"] == "veranda"
    assert space.room_for(gw, "home", "pets/snack", ["living", "veranda"]) == "veranda"

    # 기본 표로
    r = admin("admin.space.update", preset="home", reset=True, reason="되돌림", idempotency_key="space-key-0006")["result"]
    assert r["custom"]["home"] is False and r["map"]["home"] == r["defaults"]["home"]
    assert "space_map" not in gw.current_policy()["operational"]


def test_policy_with_bad_space_map_is_rejected(admin, gw):
    p = copy.deepcopy(gw.current_policy())
    p["version"] = "bad-space"
    p["effective_from"] = "2099-01-01T00:00:00+09:00"
    p["operational"]["space_map"] = {"home": {"pets": "desk"}}
    assert reason(admin("admin.policy.propose", policy=p)) == "INVALID_REQUEST"
