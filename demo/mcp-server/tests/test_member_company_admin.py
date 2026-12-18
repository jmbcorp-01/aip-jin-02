"""관제 '회원 관리'(admin.member.*)·'제조사 관리'(admin.company.*)."""
from datetime import timedelta

import pytest
from starlette.testclient import TestClient

from aip_demo import schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, BOB, VIEWER = "demo-op-alice", "demo-op-bob", "demo-op-viewer"


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def call(gw):
    client = TestClient(build_app(gw))
    n = iter(range(1, 10_000))

    def go(method, token=ALICE, **params):
        res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                          json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        if "result" in res:
            errors = schemas.errors_def("admin", method, res["result"])
            assert not errors, errors
        return res
    return go


def reason(res):
    return res["error"]["data"]["reason"]


def test_member_search_filters_and_signals(call, gw):
    res = call("admin.member.search")["result"]
    assert res["total"] == sum(1 for u in gw.users.values() if u.get("status", "active") == "active")
    shared = call("admin.member.search", signal="shared_device")["result"]["items"]
    assert len(shared) >= 2  # 데모: 한 기기 세 계정
    uid = shared[0]["user_id"]
    assert call("admin.member.search", q=uid[-4:])["result"]["items"][0]["user_id"] == uid
    assert reason(call("admin.member.search", status="nope")) == "INVALID_REQUEST"
    page = call("admin.member.search", limit=1, offset=1)["result"]
    assert len(page["items"]) == 1 and page["offset"] == 1


def test_member_detail_groups_rewards_by_product(call, gw):
    uid = next(iter(gw.users))
    now = gw.clock.now()
    pid = next(iter(gw.products))
    for kind, amount in (("first_registration", 500), ("extra_registration", 50)):
        gw.rewards.append({"entry_id": f"rwd_T{kind}", "user_id": uid, "type": kind, "amount": amount,
                           "status": "pending", "product_id": pid, "registration_id": None,
                           "available_at": now + timedelta(days=7), "created_at": now})
    d = call("admin.member.get", user_id=uid)["result"]
    row = next(g for g in d["rewards"] if g["product_id"] == pid)
    assert row["total"] == 550 and [p["type"] for p in row["parts"]] == ["first_registration", "extra_registration"]
    assert reason(call("admin.member.get", user_id="usr_nope")) == "NOT_FOUND"


def test_reward_hold_stops_payout_until_released(call, gw):
    uid = next(iter(gw.users))
    now = gw.clock.now()
    gw.rewards.append({"entry_id": "rwd_HOLD", "user_id": uid, "type": "first_registration", "amount": 500,
                       "status": "pending", "product_id": None, "registration_id": None,
                       "available_at": now + timedelta(days=1), "created_at": now})
    assert reason(call("admin.member.hold", token=BOB, user_ids=[uid], hold=True, reason="x",
                       idempotency_key="k-hold-00")) == "PERMISSION_DENIED"
    assert reason(call("admin.member.hold", user_ids=[uid], hold=True, reason=" ",
                       idempotency_key="k-hold-01")) == "INVALID_REQUEST"
    res = call("admin.member.hold", user_ids=[uid], hold=True, reason="같은 기기 의심",
               idempotency_key="k-hold-02")["result"]
    assert res["items"][0]["reward_hold"] and "reward_hold" in res["items"][0]["signals"]
    gw.clock.advance(2 * 86400)
    gw._sweep()
    assert next(e for e in gw.rewards if e["entry_id"] == "rwd_HOLD")["status"] == "pending"
    call("admin.member.hold", user_ids=[uid], hold=False, reason="확인 끝", idempotency_key="k-hold-03")
    gw._sweep()
    assert next(e for e in gw.rewards if e["entry_id"] == "rwd_HOLD")["status"] == "granted"
    assert [a["action"] for a in gw.admin_audit[-2:]] == ["member.hold", "member.unhold"]


def test_suspend_uses_block_and_lifts(call, gw):
    uids = [u for u, v in gw.users.items() if v.get("status", "active") == "active"][:2]
    res = call("admin.member.suspend", user_ids=uids, suspend=True, reason="다계정", idempotency_key="k-sus-01")
    assert sorted(res["result"]["changed"]) == sorted(uids)
    assert all(gw.users[u]["status"] == "suspended" for u in uids)
    assert sum(1 for b in gw.blocks if b["target_type"] == "user" and b["lifted_at"] is None) == 2
    call("admin.member.suspend", user_ids=uids, suspend=False, reason="소명 확인", idempotency_key="k-sus-02")
    assert all(gw.users[u]["status"] == "active" for u in uids)


def test_member_note_and_export(call, gw):
    uid = next(iter(gw.users))
    assert reason(call("admin.member.note", token=VIEWER, user_id=uid, text="a",
                       idempotency_key="k-note-00")) == "PERMISSION_DENIED"
    notes = call("admin.member.note", user_id=uid, text="고객센터 문의함", idempotency_key="k-note-01")["result"]["notes"]
    assert notes[-1]["text"] == "고객센터 문의함"
    assert call("admin.member.get", user_id=uid)["result"]["notes"][-1]["text"] == "고객센터 문의함"
    out = call("admin.member.export", reason="월간 점검", status="all")["result"]
    assert out["rows"] == len(gw.users) and out["csv"].startswith("\ufeff회원 키")
    assert gw.admin_audit[-1]["action"] == "member.export"


def test_company_list_follows_confirmed_group_and_sellers(call, gw):
    base = call("admin.company.list")["result"]
    assert all(r["key"].startswith("seller:") for r in base["items"])  # 확정 전: 데모 판매자만
    grp = call("admin.maker.candidates")["result"]["groups"][0]
    call("admin.maker.confirm", group_key=grp["group_key"], company="(주)예시제조", role="brand_owner",
         reason="라벨 확인", idempotency_key="k-conf-01")
    res = call("admin.company.list", stage="confirmed")["result"]
    row = next(r for r in res["items"] if r["company"] == "(주)예시제조")
    assert row["next_action"] == "제안서 보내기" and res["stage_counts"]["confirmed"] >= 1
    key = row["key"]
    out = call("admin.company.owner", key=key, operator_id="opr_BOB0000001", idempotency_key="k-own-01")["result"]
    assert out["company"]["owner_name"] == "운영자 B"
    call("admin.company.note", key=key, text="전화로 담당자 확인", idempotency_key="k-note-c01")
    d = call("admin.company.get", key=key)["result"]
    assert d["notes"][-1]["text"] == "전화로 담당자 확인" and d["products"]
    assert reason(call("admin.company.pause", key=key, pause=True, reason="분쟁",
                       idempotency_key="k-pause-01")) == "INVALID_REQUEST"  # 아직 판매자 없음


def test_company_pause_blocks_seller(call, gw):
    row = next(r for r in call("admin.company.list")["result"]["items"] if r["stage"] == "selling")
    call("admin.company.pause", key=row["key"], pause=True, reason="분쟁 확인 중", idempotency_key="k-pause-02")
    after = call("admin.company.get", key=row["key"])["result"]["company"]
    assert after["stage"] == "stopped"
    call("admin.company.pause", key=row["key"], pause=False, reason="해결", idempotency_key="k-pause-03")
    assert call("admin.company.get", key=row["key"])["result"]["company"]["stage"] == "selling"
