"""승인 축하 화면 — aip_demo/celebrate.py."""
from datetime import timedelta

from aip_demo import celebrate
from aip_demo.admin import Admin
from aip_demo.rpc_http import METHODS

from test_missions import clear_regs, enable, products

ME = "usr_DEMOUSER01"


def approve(gw, uid, pids, first=()):
    """uid가 pids를 등록했고 관제가 승인했다. first에 든 상품은 처음 올린 사람."""
    out = []
    for pid in pids:
        rid = f"reg_C{uid[-4:]}{pid[-8:]}"
        now = gw.clock.now()
        r = {"registration_id": rid, "user_id": uid, "status": "pending_review", "images": [],
             "reward": {"status": "none"}, "created_at": now, "updated_at": now}
        gw.registrations[rid] = r
        if pid in first:
            gw.first_registrant[pid] = uid
        gw._approve_registration(r, pid, pid in first)
        out.append(r)
    return out


def fresh(gw):
    clear_regs(gw, ME)
    gw.approved_counts = {ME: 0}
    gw.rewards = [e for e in gw.rewards if e["user_id"] != ME]
    celebrate._state(gw)
    gw.celebrate_seen[ME] = {"at": gw.clock.now() - timedelta(seconds=1), "level": 0}


def test_one_approval(gw):
    fresh(gw)
    pid = products(gw, 1)[0]
    approve(gw, ME, [pid], first={pid})
    p = celebrate.pending(gw, ME)
    assert p["show"] and p["kind"] == "one" and p["full"]
    assert p["count"] == 1 and p["first_count"] == 1
    it = p["items"][0]
    assert it["first"] and it["amount"]["amount"] == gw.reward_policy()["first_registration"]["amount"]
    assert p["total"]["amount"] == it["amount"]["amount"]
    assert p["available_from"]
    # 봤다고 적으면 다시 안 뜬다
    celebrate.seen(gw, ME, p["as_of"], full=True)
    assert celebrate.pending(gw, ME)["show"] is False


def test_not_first_has_zero_amount(gw):
    fresh(gw)
    pid = products(gw, 1)[0]
    approve(gw, ME, [pid])
    p = celebrate.pending(gw, ME)
    assert p["kind"] == "one" and p["items"][0]["first"] is False and p["items"][0]["amount"]["amount"] == 0


def test_many_grouped_and_rejected_left_out(gw):
    fresh(gw)
    pids = products(gw, 5)
    approve(gw, ME, pids[:4], first={pids[0], pids[2]})
    rid = "reg_REJECTED01"
    gw.registrations[rid] = {"registration_id": rid, "user_id": ME, "status": "rejected", "images": [],
                             "reward": {"status": "none"}, "created_at": gw.clock.now(), "updated_at": gw.clock.now()}
    p = celebrate.pending(gw, ME)
    assert p["kind"] == "many" and p["count"] == 4 and p["first_count"] == 2
    assert len(p["items"]) == 4


def test_starter_bonus_is_big_and_follows_settings(gw):
    fresh(gw)
    reward = gw.current_policy()["operational"].setdefault("reward", {})
    reward["starter_bonus"] = {"count": 3, "amount": 7000, "currency": "KRW"}
    pids = products(gw, 3)
    approve(gw, ME, pids)
    p = celebrate.pending(gw, ME)
    assert p["kind"] == "big" and p["full"]
    assert p["bonus"] == {"amount": {"amount": 7000, "currency": "KRW"}, "count": 3}
    assert p["total"]["amount"] >= 7000


def test_level_up_is_big(gw):
    fresh(gw)
    enable(gw, base_slots=2)
    gw.celebrate_seen[ME]["level"] = 1
    approve(gw, ME, products(gw, 2))
    p = celebrate.pending(gw, ME)
    assert p["level_up"]["level"] == 2 and p["kind"] == "big"


def test_full_screen_once_a_day_then_toast(gw):
    fresh(gw)
    pids = products(gw, 2)
    approve(gw, ME, pids[:1])
    p = celebrate.pending(gw, ME)
    assert p["full"]
    celebrate.seen(gw, ME, p["as_of"], full=True)
    gw.clock.advance(300)
    approve(gw, ME, pids[1:])
    p2 = celebrate.pending(gw, ME)
    assert p2["show"] and p2["full"] is False


def test_turn_off_in_settings(gw):
    fresh(gw)
    approve(gw, ME, products(gw, 1))
    adm = Admin(gw, {"operator_id": "op_policy", "name": "정책", "roles": ["policy_admin"]})
    adm.m_settings_update(reason="시험", idempotency_key="k-celebrate-off", values={"celebrate.enabled": False})
    assert celebrate.pending(gw, ME) == {"enabled": False, "show": False}
    view = adm._settings_view()["values"]
    assert view["celebrate.enabled"] is False and view["celebrate.daily_full"] == 1


def test_rpc_methods_exist():
    assert "celebrate.pending" in METHODS and "celebrate.seen" in METHODS
