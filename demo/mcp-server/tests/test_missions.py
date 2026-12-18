"""미션·레벨과 사용기(연구 감사 리워드) — aip_demo/missions.py."""
import copy
from datetime import timedelta

import pytest

from aip_demo import agent_oauth, missions, review_check
from aip_demo.admin import Admin
from aip_demo.gateway import GatewayError

ME = "usr_DEMOUSER01"
OTHER = "usr_OTHER000001"


def enable(gw, **kw):
    gw.current_policy()["operational"].setdefault("reward", {})["missions"] = {"enabled": True, "sample_pct": 0, **kw}


def products(gw, n):
    """테스트용 상품 n개 (seed 상품을 복사)."""
    base = next(iter(gw.products.values()))
    out = []
    for i in range(n):
        pid = f"prd_M{i:012d}"
        if pid not in gw.products:
            p = copy.deepcopy(base)
            p["product_id"], p["title"] = pid, f"시험 제품 {i}"
            gw.products[pid] = p
        out.append(pid)
    return out


def own(gw, uid, pids, status="approved", at=None):
    """uid가 pids를 등록해 승인된 상태를 흉내 낸다."""
    now = at or gw.clock.now() - timedelta(days=1)
    for i, pid in enumerate(pids):
        rid = f"reg_{uid[-5:]}{pid[-7:]}"
        gw.registrations[rid] = {"registration_id": rid, "user_id": uid, "status": status, "product_id": pid,
                                 "images": [], "reward": {"status": "none"},
                                 "created_at": now + timedelta(seconds=i), "updated_at": now}


def clear_regs(gw, uid):
    for k in [k for k, r in gw.registrations.items() if r["user_id"] == uid]:
        del gw.registrations[k]


WORDS = ["사과", "바다", "하늘", "구름", "연필", "마당", "고양이", "자전거", "도서관", "버스", "기차", "우산", "모자", "의자",
         "시계", "전화", "창문", "커피", "라면", "김치", "냉장고", "세탁기", "청소기", "베개"]


def _words(seed, k=7):
    import random
    r = random.Random(seed)
    return " ".join(r.sample(WORDS, k))


def answers(n=0, **kw):
    a = {"why_tags": ["가격", "늘 쓰던 것"], "why": _words(n * 3 + 1), "lacking_tags": ["양"],
         "lacking": _words(n * 3 + 2), "wish": _words(n * 3 + 3), "rebuy": "yes", "cycle": "1m"}
    a.update(kw)
    return a


def write(gw, uid, pid, n=0, **kw):
    return missions.review_create(gw, uid, pid, answers(n, **kw), f"key-review-{uid[-4:]}-{pid[-6:]}-{n}")


@pytest.fixture
def me(gw):
    clear_regs(gw, ME)
    enable(gw)
    return products(gw, 30)


def test_off_by_default_changes_nothing(gw):
    s = missions.state(gw, ME)
    assert s["enabled"] is False
    assert "mission" in gw.reward_ledger()


def test_slots_full_at_twenty_then_review_opens_five(gw, me):
    own(gw, ME, me[:20])
    s = missions.state(gw, ME)
    assert (s["level"], s["slots"], s["remaining"], s["to_write_count"]) == (2, 20, 0, 20)
    with pytest.raises(GatewayError) as e:
        gw.registration_create([{"upload_ref": "upl_a00001", "kind": "front"}], "key-slot-0001", barcode="8804444555566")
    assert e.value.reason == "REGISTRATION_SLOTS_FULL" and e.value.next_actions == [{"type": "write_review"}]
    out = write(gw, ME, me[0])
    assert out["review"]["status"] == "approved"
    assert out["mission"]["slots"] == 25 and out["review"]["slots_opened"] == 5
    assert out["review"]["reward"]["amount"]["amount"] == 500
    ent = [e for e in gw.rewards if e["user_id"] == ME and e["type"] == "research_thanks"]
    assert [(e["amount"], e["status"]) for e in ent] == [(500, "pending")]
    # 같은 제품은 한 번만
    with pytest.raises(GatewayError) as e:
        write(gw, ME, me[0], 1)
    assert e.value.reason == "ALREADY_REVIEWED"


def test_level_three_opens_hundred(gw, me):
    own(gw, ME, me[:20])
    for i, pid in enumerate(me[:19]):
        gw.clock.offset += timedelta(days=1)  # 하루 한도 10개
        write(gw, ME, pid, i)
    assert missions.state(gw, ME)["slots"] == 20 + 19 * 5
    out = write(gw, ME, me[19], 19)
    s = out["mission"]
    assert (s["level"], s["slots"]) == (3, 120)
    assert "레벨 3" in out["message"]
    # 레벨 3 뒤 제품: 쓸 수는 있지만 기본 0원, 칸은 그대로
    own(gw, ME, me[20:21])
    out = write(gw, ME, me[20], 20)
    assert out["review"]["reward"] == {"status": "none"} and out["mission"]["slots"] == 120


def test_level_one_cannot_review_and_other_products_blocked(gw, me):
    own(gw, ME, me[:5])
    with pytest.raises(GatewayError) as e:
        write(gw, ME, me[0])
    assert e.value.reason == "NOT_AVAILABLE"
    own(gw, ME, me[5:20])
    with pytest.raises(GatewayError):
        write(gw, ME, me[25])  # 내가 등록하지 않은 제품


def test_weak_and_copied_reviews(gw, me):
    own(gw, ME, me[:20])
    with pytest.raises(GatewayError) as e:
        write(gw, ME, me[0], why="좋아요 좋아요 좋아요 좋아요", lacking="괜찮아요 괜찮아요 괜찮아요", wish="없어요 없어요 없어요 없어요")
    assert e.value.reason == "REVIEW_TOO_WEAK" and e.value.next_actions[0]["type"] == "rewrite"
    with pytest.raises(GatewayError) as e:
        write(gw, ME, me[0], why="짧아요")
    assert e.value.reason == "INVALID_REQUEST"
    write(gw, ME, me[0], 3)
    with pytest.raises(GatewayError) as e:
        write(gw, ME, me[1], 3)  # 다른 제품에 같은 글
    assert e.value.reason == "REVIEW_TOO_WEAK"


def test_middle_score_goes_to_admin_and_reject_revokes(gw, me):
    own(gw, ME, me[:20])
    gw.review_checks = {}
    a = missions.clean_answers(answers(), 10)
    gw.review_checks[missions.check_key(me[0], a)] = {"score": 45, "reasons": ["지어낸 티"], "pii": False}
    out = missions.review_create(gw, ME, me[0], answers(), "key-review-mid-0001")
    assert out["review"]["status"] == "pending_review" and out["mission"]["slots"] == 20
    adm = Admin(gw, {"operator_id": "opr_T", "name": "검수", "roles": ["reviewer"]})
    q = adm.call("admin.mission.review.list", {})
    assert [x["review_id"] for x in q["items"]] == [out["review"]["review_id"]]
    adm.call("admin.mission.review.decide", {"review_id": out["review"]["review_id"], "approve": True,
                                             "idempotency_key": "key-adm-rv-0001"})
    assert missions.state(gw, ME)["slots"] == 25
    with pytest.raises(GatewayError):  # 반려는 사유 필수
        adm.call("admin.mission.review.decide", {"review_id": out["review"]["review_id"], "approve": False,
                                                 "idempotency_key": "key-adm-rv-0002"})
    adm.call("admin.mission.review.decide", {"review_id": out["review"]["review_id"], "approve": False,
                                             "note": "복사 의심", "idempotency_key": "key-adm-rv-0003"})
    assert missions.state(gw, ME)["slots"] == 20
    assert [e["status"] for e in gw.rewards if e["type"] == "research_thanks"] == ["revoked"]


def test_monthly_budget_defers_to_next_month(gw, me):
    enable(gw, monthly_budget=500)
    own(gw, ME, me[:20])
    write(gw, ME, me[0], 0)
    write(gw, ME, me[1], 1)
    first, second = [e for e in gw.rewards if e["type"] == "research_thanks"]
    assert "deferred" not in first and second["deferred"] == "monthly_budget"
    assert second["available_at"].day == 1 and second["available_at"] > first["available_at"] - timedelta(days=1)


def test_grandfathered_slots(gw, me):
    before = gw.clock.now()
    own(gw, ME, me[:25], at=before - timedelta(days=3))
    gw.missions_enabled_at = before
    s = missions.state(gw, ME)
    assert (s["slots"], s["grandfathered"], s["remaining"]) == (25, 5, 0)


def test_summary_needs_five_people_and_hides_pii(gw, me):
    pid = me[0]
    for i in range(5):
        uid = f"usr_SUM{i:09d}"
        gw.users[uid] = {"user_id": uid, "status": "active"}
        own(gw, uid, me[:20])
        if i == 4:
            assert missions.product_summary(gw, pid) ["available"] is False
            write(gw, uid, pid, i, wish=f"연락 주세요 010-1234-567{i} 리필도 꼭 나왔으면")
        else:
            write(gw, uid, pid, i)
    s = missions.product_summary(gw, pid)
    assert s["available"] is True and s["reviews"] == 5
    assert s["why"][0]["share"] == 1.0 and s["rebuy"]["yes"] == 1.0
    assert all("010" not in w for w in s["wishes"])


def test_agent_share_reviews_off_by_default():
    assert agent_oauth.share_of({})["reviews"] is False
    assert agent_oauth.share_of({"share": None}) == {"reorder": True, "reviews": False, "changed_at": None}
    with pytest.raises(GatewayError):
        agent_oauth.require_share({"share": {"reorder": True}}, "reviews")


def test_rules_scores():
    ok = review_check.rules(answers(), [], [])
    assert ok["score"] >= 70 and not ok["pii"]
    same = review_check.rules(answers(why="같은 글을 세 칸에", lacking="같은 글을 세 칸에", wish="같은 글을 세 칸에"), [], [])
    assert same["score"] < 70
    mixed = review_check.score(answers(), {}, [], [], {"score": 40, "reasons": ["일반론"], "pii": False})
    assert mixed["score"] == 50 and mixed["by"] == "ai"
