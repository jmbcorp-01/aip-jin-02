"""새 리워드 구성(첫 10개·최초 등록·11~20번째·초대·판매 적립)과 가족 목록 공유."""
from datetime import timedelta

import pytest
from starlette.testclient import TestClient

from aip_demo import referral
from aip_demo.gateway import GatewayError
from aip_demo.rpc_http import build_app

ME = "usr_DEMOUSER01"


def add_user(gw, uid, name, device=None, phone=None):
    gw.users[uid] = {"user_id": uid, "status": "active", "display": name, "device_id": device or f"dev_{uid}",
                     "phone_hash": phone, "joined_at": gw.clock.now()}


def approve_n(gw, uid, n, start=0):
    """승인된 등록 n개를 흉내 낸다 (몇 번째인지로 보상을 정하는 부분만)."""
    for i in range(start, start + n):
        referral.on_approved(gw, {"user_id": uid, "registration_id": f"reg_{uid[-6:]}{i:06d}"}, f"prd_T{i:012d}")


def entries(gw, uid, kind=None):
    return [e for e in gw.rewards if e["user_id"] == uid and (kind is None or e["type"] == kind)]


def test_starter_then_extra_until_twenty(gw):
    approve_n(gw, ME, 9)
    assert entries(gw, ME, "starter_bonus") == []
    approve_n(gw, ME, 1, 9)
    assert [e["amount"] for e in entries(gw, ME, "starter_bonus")] == [5000]
    approve_n(gw, ME, 12, 10)  # 11~22번째
    assert [e["amount"] for e in entries(gw, ME, "extra_registration")] == [50] * 10  # 21·22번째는 없음
    prog = gw.reward_ledger()["progress"]
    assert prog["approved"] == 22 and prog["starter_count"] == 10 and prog["extra_until"] == 20
    assert gw.reward_ledger()["program"]["payout"] == {"bank_withdraw": False, "in_app_spend": False, "min_withdraw": 5000}


def test_real_registration_counts(gw):
    gw.registration_create([{"upload_ref": "upl_a00001", "kind": "front"}], "key-ref-0001", barcode="8804444555566")
    assert gw.approved_counts[ME] == 1
    assert [e["amount"] for e in entries(gw, ME, "first_registration")] == [500]


def test_referral_both_get_bonus_once_one_level(gw):
    add_user(gw, "usr_FRIEND000001", "민수")
    add_user(gw, "usr_GRANDKID0001", "지우")
    code = referral.code_of(gw, ME)
    out = referral.invite_apply(gw, "usr_FRIEND000001", code.lower())  # 소문자도 됨
    assert out["referred_by"] is not None and out["entry_open"] is False
    with pytest.raises(GatewayError):
        referral.invite_apply(gw, "usr_FRIEND000001", code)  # 두 번은 안 됨
    # 친구가 또 초대 → 나에게는 아무것도 없음 (한 단계만)
    referral.invite_apply(gw, "usr_GRANDKID0001", referral.code_of(gw, "usr_FRIEND000001"))
    approve_n(gw, "usr_FRIEND000001", 10)
    approve_n(gw, "usr_GRANDKID0001", 10)
    assert [e["amount"] for e in entries(gw, ME, "referral_bonus")] == [2000]
    assert len(entries(gw, "usr_FRIEND000001", "referral_bonus")) == 2  # 받은 것 + 초대한 것
    assert len(entries(gw, "usr_GRANDKID0001", "referral_bonus")) == 1
    inv = referral.invite_get(gw, ME)
    assert inv["remaining"] == 4 and inv["invited"][0]["rewarded"] is True
    assert inv["link"].endswith(code)


def test_referral_same_device_or_phone_gets_nothing(gw):
    add_user(gw, "usr_SAMEDEV0001", "같은폰", device=gw.users[ME].get("device_id") or "dev_X")
    gw.users[ME]["device_id"] = gw.users["usr_SAMEDEV0001"]["device_id"]
    referral.invite_apply(gw, "usr_SAMEDEV0001", referral.code_of(gw, ME))
    approve_n(gw, "usr_SAMEDEV0001", 10)
    assert entries(gw, ME, "referral_bonus") == [] and entries(gw, "usr_SAMEDEV0001", "referral_bonus") == []
    assert referral.invite_get(gw, ME)["invited"][0]["blocked"] == "same_device_or_phone"


def test_entry_window_and_self_code(gw):
    add_user(gw, "usr_LATE00000001", "늦게")
    with pytest.raises(GatewayError):
        referral.invite_apply(gw, ME, referral.code_of(gw, ME))
    gw.clock.offset += timedelta(days=8)
    with pytest.raises(GatewayError, match="7일"):
        referral.invite_apply(gw, "usr_LATE00000001", referral.code_of(gw, ME))


def test_sale_share_on_settle(gw):
    r = gw.registration_create([{"upload_ref": "upl_b00001", "kind": "front"}], "key-ref-0002", barcode="8804444555566")
    pid = r["registration"]["product_id"]
    offer = gw.seller_claim_demo(pid, "slr_BEAUTYSHOP01", 10000, 0, 10)
    hold = gw.hold_create(offer["offer_id"], 1, "ref-hold-001")["hold"]
    order = gw.order_create(hold["hold_id"], "addr_DEMOHOME01", "pm_DEMOCARD01", "ref-order-01")["order"]
    o = gw.orders[order["order_id"]]
    gw._settle(o)
    share = entries(gw, ME, "sale_share")
    assert [e["amount"] for e in share] == [50]  # 10,000원의 0.5%


def test_family_parents_mode_share_and_nudge(gw):
    add_user(gw, "usr_MOM00000001", "엄마")
    gw.reorders["usr_MOM00000001"] = [{"product_id": "prd_SHAMPOO00001", "source": "user_registered",
                                       "last_purchased_at": gw.clock.now() - timedelta(days=28), "cycle_days": 30,
                                       "auto_order": False}]
    out = referral.invite_apply(gw, "usr_MOM00000001", referral.code_of(gw, ME), "parents", True)
    lid = out["family_link_id"]
    mine = referral.family_list(gw, ME)["items"][0]
    assert mine["name"] == "엄마" and mine["they_share"] is True and mine["i_share"] is False and mine["count"] == 1
    items = referral.family_items(gw, ME, lid)["items"]
    assert items[0]["product_id"] == "prd_SHAMPOO00001" and "due_at" in items[0]
    assert "auto_order" not in items[0]  # 주문 정보는 안 보임
    # 엄마는 내 목록을 못 봄 (부모님 집 방식)
    with pytest.raises(GatewayError):
        referral.family_items(gw, "usr_MOM00000001", lid)
    # 알려 주기 → 엄마 알림함, 같은 날 두 번은 한 번만
    referral.family_nudge(gw, ME, lid, "prd_SHAMPOO00001")
    referral.family_nudge(gw, ME, lid, "prd_SHAMPOO00001")
    assert len(gw.inbox["usr_MOM00000001"]) == 1 and "알려 줬어요" in gw.inbox["usr_MOM00000001"][0]["body"]
    # 엄마가 보여주기를 끄면 안 보임
    referral.family_set_share(gw, "usr_MOM00000001", lid, False)
    with pytest.raises(GatewayError):
        referral.family_items(gw, ME, lid)
    referral.forget_user(gw, "usr_MOM00000001")
    assert referral.family_list(gw, ME)["items"] == []


def test_household_code_alone_does_not_open_inviters_list(gw):
    """추천인 번호만 아는 사람이 household로 연결해도 초대한 사람 목록은 안 보인다. 초대한 사람이 직접 켜야 보임."""
    add_user(gw, "usr_STRANGER001", "모르는 사람")
    gw.reorders[ME] = [{"product_id": "prd_SHAMPOO00001", "source": "user_registered",
                        "last_purchased_at": gw.clock.now(), "cycle_days": 30, "auto_order": False}]
    lid = referral.invite_apply(gw, "usr_STRANGER001", referral.code_of(gw, ME), "household", True)["family_link_id"]
    assert referral.family_list(gw, ME)["items"][0]["i_share"] is False
    with pytest.raises(GatewayError):
        referral.family_items(gw, "usr_STRANGER001", lid)
    referral.family_set_share(gw, ME, lid, True)  # 초대한 사람이 직접 켜면 보임
    assert referral.family_items(gw, "usr_STRANGER001", lid)["items"][0]["product_id"] == "prd_SHAMPOO00001"
    referral.family_remove(gw, ME, lid)  # 연결 끊기
    assert referral.family_list(gw, "usr_STRANGER001")["items"] == []


def test_rpc_invite_and_demo_family(gw):
    c = TestClient(build_app(gw))

    def rpc(method, **params):
        return c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).json()

    inv = rpc("invite.get")["result"]
    assert len(inv["code"]) == 6 and inv["amount"] == 2000
    peek = c.get(f"/invite/{inv['code']}").json()
    assert peek["amount"] == 2000 and peek["starter_count"] == 10
    assert c.get("/invite/ZZZZZZ").status_code == 404
    fam = rpc("demo.inviteFamily")["result"]["items"]
    assert fam[0]["name"] == "엄마" and fam[0]["count"] == 3
    items = rpc("family.items", link_id=fam[0]["link_id"])["result"]["items"]
    assert len(items) == 3
    assert rpc("family.nudge", link_id=fam[0]["link_id"], product_id=items[0]["product_id"])["result"]["sent"] is True
    led = rpc("reward.ledger")["result"]
    assert led["program"]["starter_bonus"]["amount"] == 5000 and led["program"]["first_registration"] == 500
