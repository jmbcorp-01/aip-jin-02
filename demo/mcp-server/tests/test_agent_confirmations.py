"""연결한 AI 비서(Claude·ChatGPT, "nod.로 로그인")의 구매 확인 요청이 앱에 뜨고, 앱에서 비서별 한도를 바꾼다."""
import pytest

from aip_demo import agent_oauth
from aip_demo.gateway import Gateway, GatewayError


@pytest.fixture
def gw():
    g = Gateway()
    agent_oauth._state(g)
    return g


def _grant(gw, uid=None):
    uid = uid or gw.user_id
    gid = "agc_TESTGRANT01"
    g = {"grant_id": gid, "user_id": uid, "client_id": "https://claude.ai/x", "client_name": "Claude",
         "client_host": "claude.ai", "agent_id": "agt_TESTGRANT01", "created_at": agent_oauth.NOW(),
         "last_used_at": agent_oauth.NOW(), "last_action": None, "revoked_at": None,
         "mandate": agent_oauth._mandate(gw, {"per_order": 10000, "monthly": 50000, "categories": ["beauty"]}),
         "share": {"reorder": True}}
    gw.agent_grants[gid] = g
    return g


def _as_agent(gw, g, fn):
    """server._result 와 같이: 그 연결의 비서 ID·위임으로 도구를 부른다."""
    saved = (gw.user_id, gw.agent_id, gw.mandate)
    try:
        gw.use_user(g["user_id"])
        gw.mandate, gw.agent_id = g["mandate"], g["agent_id"]
        return fn()
    finally:
        gw.use_user(saved[0])
        gw.agent_id, gw.mandate = saved[1], saved[2]


def test_connected_agent_confirmation_shows_in_app_and_can_be_answered(gw):
    g = _grant(gw)
    hold = _as_agent(gw, g, lambda: gw.hold_create("off_CREAMBEAUTY1", 1, "agent-hold-0001"))["hold"]
    cfm = _as_agent(gw, g, lambda: gw.mandate_request_confirmation(hold["hold_id"], "핸드크림 살까요?",
                                                                    "agent-cfm-0001"))["confirmation"]
    listed = gw.confirmation_list()["confirmations"]
    assert [c["confirmation_id"] for c in listed] == [cfm["confirmation_id"]]
    r = gw.confirmation_respond(cfm["confirmation_id"], True, "app-answer-0001")["confirmation"]
    assert r["status"] == "approved"


def test_other_users_agent_confirmations_stay_hidden(gw):
    gw.users["usr_OTHER00001"] = {"user_id": "usr_OTHER00001", "status": "active"}
    g = _grant(gw, uid="usr_OTHER00001")
    hold = _as_agent(gw, g, lambda: gw.hold_create("off_CREAMBEAUTY1", 1, "agent-hold-0002"))["hold"]
    cfm = _as_agent(gw, g, lambda: gw.mandate_request_confirmation(hold["hold_id"], "?", "agent-cfm-0002"))["confirmation"]
    assert gw.confirmation_list()["confirmations"] == []
    with pytest.raises(GatewayError):
        gw.confirmation_respond(cfm["confirmation_id"], True, "app-answer-0002")


def test_app_changes_agent_limits(gw):
    g = _grant(gw)
    a = agent_oauth.set_limits(gw, gw.user_id, g["grant_id"], 30000, 100000, ["beauty", "household"])
    assert a["limits"] == {"per_order": 30000, "monthly": 100000, "categories": ["beauty", "household"]}
    assert g["mandate"]["per_order"] == 30000  # 비서가 실제로 쓰는 한도가 바뀐다
    for bad in ((12345, None, None), (100000, 50000, None), (None, None, []), (None, None, ["food"])):
        with pytest.raises(GatewayError):
            agent_oauth.set_limits(gw, gw.user_id, g["grant_id"], *bad)
    with pytest.raises(GatewayError):
        agent_oauth.set_limits(gw, "usr_SOMEONEELSE", g["grant_id"], 30000, None, None)
