"""사용자 앱: 상품 등록, 자동 분류, 분할 리워드, 위임 관리 (스펙 v0.2)."""
import pytest

from aip_demo import schemas
from aip_demo.gateway import GatewayError

FRONT = {"upload_ref": "upl_FRONT00001", "kind": "front"}
BARCODE = {"upload_ref": "upl_BARCODE001", "kind": "barcode"}
ADDR, CARD = "addr_DEMOHOME01", "pm_DEMOCARD01"


def reg(gw, key, barcode=None, intent=None, images=(FRONT, BARCODE)):
    r = gw.registration_create(list(images), key, barcode=barcode, repurchase_intent=intent)["registration"]
    assert schemas.errors("registration", r) == []
    return r


def test_new_product_first_registrant_gets_pending_reward(gw):
    r = reg(gw, "reg-new-0001", barcode="8804444555566", intent="yes")
    assert r["status"] == "approved" and r["is_first_registrant"]
    assert r["extracted"]["category"]["internal"] == "beauty/body/handcream"   # 사용자가 고르지 않음
    assert r["reward"] == {"status": "pending", "amount": {"amount": 500, "currency": "KRW"}}
    p = gw.catalog_get(r["product_id"])["product"]
    assert schemas.errors("product", p) == []
    assert p["demand"]["verified_owners"] == 1 and p["demand"]["repurchase_intent_ratio"] == 1.0
    # 등록한 상품은 비서의 재구매 목록에 들어간다
    assert r["product_id"] in [i["product_id"] for i in gw.reorder_list()["items"]]

    ledger = gw.reward_ledger()
    assert ledger["pending"]["amount"] == 500 and ledger["balance"]["amount"] == 0
    gw.advance_time_demo(7 * 86400 + 1)  # pending_days 경과
    assert gw.reward_ledger()["balance"]["amount"] == 500


def test_existing_product_counts_demand_without_reward(gw):
    before = gw.catalog_get(gtin="8802222333344")["product"]["demand"]["verified_owners"]
    r = reg(gw, "reg-old-0001", barcode="8802222333344")
    assert r["status"] == "approved" and not r["is_first_registrant"]
    assert r["reward"] == {"status": "none"}
    assert gw.catalog_get(gtin="8802222333344")["product"]["demand"]["verified_owners"] == before + 1


def test_same_user_cannot_register_twice(gw):
    with pytest.raises(GatewayError) as e:
        reg(gw, "reg-dup-0001", barcode="8801234567893")  # 데모 사용자가 이미 등록한 크림
    assert e.value.reason == "ALREADY_REGISTERED"


def test_low_confidence_goes_to_review_then_reward(gw):
    r = reg(gw, "reg-low-0001", barcode="8806666777788")
    assert r["status"] == "pending_review" and r["reward"]["status"] == "none"
    r = gw.review_registration_demo(r["registration_id"], True)
    assert r["status"] == "approved" and r["is_first_registrant"] and r["reward"]["status"] == "pending"


def test_unknown_barcode_review_reject(gw):
    r = reg(gw, "reg-unk-0001", barcode="8800000000017")
    assert r["status"] == "pending_review"
    r = gw.review_registration_demo(r["registration_id"], False, rejection_reason="not_a_product")
    assert r["status"] == "rejected"
    assert schemas.errors("registration", r) == []


def test_front_photo_only_goes_to_review_and_can_add_barcode_later(gw):
    """바코드는 선택: 앞면 사진만 있으면 사람 검수로 간다. 나중에 바코드를 더하면 바로 다시 판정한다."""
    r = reg(gw, "reg-pho-0001", images=(FRONT,))
    assert r["status"] == "pending_review" and "requested_photos" not in r
    assert "no_barcode" in gw.registrations[r["registration_id"]]["signals"]
    gw.advance_time_demo(30 * 86400)  # 시간이 지나도 멈춰 있지 않다 (검수 대기열에 있음)
    assert gw.registration_get(r["registration_id"])["registration"]["status"] == "pending_review"
    r = gw.registration_add_photos(r["registration_id"], [BARCODE], "reg-pho-0002",
                                   barcode="8805555666677")["registration"]
    assert r["status"] == "approved" and r["is_first_registrant"]


def test_no_front_photo_asks_for_front(gw):
    r = reg(gw, "reg-pho-0101", images=({"upload_ref": "upl_LABEL00001", "kind": "label"},))
    assert r["status"] == "needs_photo" and r["requested_photos"] == ["front"]


def test_front_only_approved_by_reviewer_makes_product_without_barcode_and_rewards(gw):
    r = reg(gw, "reg-nobc-0001", images=(FRONT,), intent="yes")
    r = gw.review_registration_demo(r["registration_id"], True, title="수제 비누 100g", category="beauty/body/soap")
    assert r["status"] == "approved" and r["is_first_registrant"]
    assert r["reward"]["status"] == "pending"  # 검수 승인 뒤 최초 등록 리워드
    p = gw.catalog_get(r["product_id"])["product"]
    assert p["gtins"] == [] and schemas.errors("product", p) == []
    assert schemas.errors("registration", r) == []


def test_reviewer_links_front_only_registration_to_existing_product(gw):
    pid = gw.catalog_get(gtin="8802222333344")["product"]["product_id"]
    before = gw.catalog_get(pid)["product"]["demand"]["verified_owners"]
    r = reg(gw, "reg-link-0001", images=(FRONT,))
    r = gw.review_registration_demo(r["registration_id"], True, product_id=pid)
    assert r["status"] == "approved" and not r["is_first_registrant"] and r["reward"] == {"status": "none"}
    assert gw.catalog_get(pid)["product"]["demand"]["verified_owners"] == before + 1
    # 같은 사람이 같은 제품을 또 올려 기존 상품에 연결하려 하면 막는다
    r2 = reg(gw, "reg-link-0002", images=({"upload_ref": "upl_FRONT00002", "kind": "front"},))
    with pytest.raises(GatewayError):
        gw.review_registration_demo(r2["registration_id"], True, product_id=pid)


def test_adding_same_barcode_to_second_registration_is_rejected(gw):
    """바코드를 나중에 붙이는 길로 같은 제품을 두 번 승인받지 못한다 (첫 10개 보너스 부풀리기 방지)."""
    a = reg(gw, "reg-dup-0001", images=(FRONT,))
    b = reg(gw, "reg-dup-0002", images=({"upload_ref": "upl_FRONT00003", "kind": "front"},))
    gw.registration_add_photos(a["registration_id"], [], "reg-dup-a001", barcode="8807777888899")
    with pytest.raises(GatewayError) as e:
        gw.registration_add_photos(b["registration_id"], [], "reg-dup-b001", barcode="8807777888899")
    assert e.value.reason == "ALREADY_REGISTERED"


def test_old_needs_barcode_registrations_move_to_review(gw):
    """예전 규칙으로 "바코드 필요"에 멈춘 등록은 서버가 새로 뜰 때 검수 대기로 옮긴다."""
    r = reg(gw, "reg-old-nb-01", images=(FRONT,))
    x = gw.registrations[r["registration_id"]]
    x.update(status="needs_photo", requested_photos=["barcode"], signals=[])
    gw._barcode_optional_migrated = False
    gw.registration_list()
    assert x["status"] == "pending_review" and "requested_photos" not in x and "no_barcode" in x["signals"]


def test_daily_limit(gw):
    policy_limit = gw.current_policy()["operational"]["reward"]["daily_registration_limit"]
    for i in range(policy_limit):
        reg(gw, f"reg-lim-{i:04d}", images=(FRONT,))
    with pytest.raises(GatewayError) as e:
        reg(gw, "reg-lim-over", images=(FRONT,))
    assert e.value.reason == "REGISTRATION_LIMIT_EXCEEDED"


def test_split_reward_registration_claim_first_order(gw):
    r = reg(gw, "reg-split-01", barcode="8804444555566")
    pid = r["product_id"]
    # 판매 조건이 없으니 아직 살 수 없다: 역주문 대상 데이터
    assert gw.offers_list(pid)["offers"] == []
    offer = gw.seller_claim_demo(pid, "slr_BEAUTYSHOP01", 8900, 0, 10)
    hold = gw.hold_create(offer["offer_id"], 1, "split-hold-1")["hold"]
    gw.order_create(hold["hold_id"], ADDR, CARD, "split-order-1")
    kinds = [(e["type"], e["amount"]["amount"]) for e in gw.reward_ledger()["entries"]]
    assert sorted(kinds) == [("first_registration", 500)]  # 판매자 연결·첫 거래 보너스는 새 구성에서 0원
    for e in gw.reward_ledger()["entries"]:
        assert schemas.errors("reward-entry", e) == []


def test_mandate_update_and_revoke(gw):
    m = gw.mandate_update(gw.agent_id, "mdt-upd-0001", per_order=70000)["mandate"]
    assert schemas.errors("mandate", m) == [] and m["per_order"]["amount"] == 70000
    assert gw.mandate_check(59000, "appliance/small/humidifier")["mandate"]["allowed_without_confirmation"]
    gw.mandate_revoke(gw.agent_id)
    with pytest.raises(GatewayError) as e:
        gw.mandate_check(1000, "beauty")
    assert e.value.reason == "MANDATE_INVALID"


def test_first_purchase_from_seller_rule(gw):
    gw.mandate_update(gw.agent_id, "mdt-upd-0002", first_purchase_from_seller_requires_confirmation=True)
    h = gw.hold_create("off_CREAMBEAUTY1", 1, "fp-hold-001")["hold"]
    with pytest.raises(GatewayError) as e:
        gw.order_create(h["hold_id"], ADDR, CARD, "fp-order-001")
    assert e.value.reason == "CONFIRMATION_REQUIRED"


def test_reorder_set_auto(gw):
    items = gw.reorder_set_auto("prd_CREAM0000001", True, cycle_days=30)["items"]
    cream = next(i for i in items if i["product_id"] == "prd_CREAM0000001")
    assert cream["auto_order"] and cream["cycle_days"] == 30


def test_set_intent_after_registration_updates_demand(gw):
    r = reg(gw, "reg-intent-0001", barcode="8804444555566", intent="yes")
    d = lambda: gw.products[r["product_id"]]["demand"]
    assert (d()["repurchase_intent_responses"], d()["repurchase_intent_ratio"]) == (1, 1.0)
    out = gw.registration_set_intent(r["registration_id"], "no", "intent-key-0001")["registration"]
    assert out["repurchase_intent"] == "no" and schemas.errors("registration", out) == []
    assert (d()["repurchase_intent_responses"], d()["repurchase_intent_ratio"]) == (1, 0.0)
    # 같은 키로 다시 보내도 한 번만 반영, 같은 값으로 바꾸면 그대로
    gw.registration_set_intent(r["registration_id"], "no", "intent-key-0001")
    gw.registration_set_intent(r["registration_id"], "no", "intent-key-0002")
    assert (d()["repurchase_intent_responses"], d()["repurchase_intent_ratio"]) == (1, 0.0)
    gw.registration_set_intent(r["registration_id"], "unknown", "intent-key-0003")
    assert d()["repurchase_intent_responses"] == 0


def test_set_intent_before_approval_is_applied_at_approval(gw):
    r = reg(gw, "reg-intent-0002", barcode="8806666777788", intent="no")  # 검수행
    assert r["status"] == "pending_review"
    gw.registration_set_intent(r["registration_id"], "yes", "intent-key-0004")
    gw.review_registration_demo(r["registration_id"], True)
    p = gw.products[gw.registrations[r["registration_id"]]["product_id"]]
    assert p["demand"]["repurchase_intent_ratio"] == 1.0


def test_set_intent_rejects_bad_value_and_others_registration(gw):
    r = reg(gw, "reg-intent-0003", barcode="8804444555566", intent="yes")
    with pytest.raises(GatewayError):
        gw.registration_set_intent(r["registration_id"], "maybe", "intent-key-0005")
    with pytest.raises(GatewayError) as e:
        gw.registration_set_intent("reg_NOPE", "no", "intent-key-0006")
    assert e.value.reason == "NOT_FOUND"
