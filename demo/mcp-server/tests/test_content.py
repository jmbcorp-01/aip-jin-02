"""관제에서 고치는 앱 안내 글 (aip_demo/content.py): FAQ·공지·사업자 정보·약관 개정과 앱 팝업."""
import pytest
from starlette.testclient import TestClient

from aip_demo import content, schemas
from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ALICE, VIEWER = "demo-op-alice", "demo-op-viewer"


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def client(gw):
    return TestClient(build_app(gw))


def admin(client, method, token=ALICE, **params):
    res = client.post("/admin/rpc", headers={"Authorization": f"Bearer {token}"},
                      json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).json()
    if "result" in res:
        assert not schemas.errors_def("admin", method, res["result"]), method
    return res


def app(client, method, **params):
    res = client.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params}).json()
    assert "result" in res, res
    return res["result"]


def test_faq_from_admin_reaches_app_with_policy_values(client, gw):
    faq = app(client, "content.get")["faq"]
    assert "{" not in faq[0]["a"] and "5,000원" in faq[0]["a"]  # 자리에 지금 정책 값
    items = admin(client, "admin.content.get")["result"]["content"]["faq"]
    items = [{"faq_id": items[0]["faq_id"], "q": "리워드는 언제?", "a": "{pending_days}일 뒤예요."}] + items[1:2]
    r = admin(client, "admin.content.faq.save", items=items, reason="문구 정리")
    assert len(r["result"]["content"]["faq"]) == 2
    faq = app(client, "content.get")["faq"]
    assert faq[0] == {"faq_id": items[0]["faq_id"], "q": "리워드는 언제?", "a": "7일 뒤예요."}
    assert admin(client, "admin.content.faq.save", items=[{"q": "", "a": "x"}], reason="r")["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert admin(client, "admin.content.faq.save", items=[], reason="r", token=VIEWER)["error"]["data"]["reason"] == "PERMISSION_DENIED"
    assert any(a["action"] == "content.faq.save" for a in gw.admin_audit)


def test_notice_and_company(client):
    r = admin(client, "admin.content.notice.save", title="설 연휴 안내", body="배송이 늦어요", pinned=True, reason="공지")
    nid = r["result"]["notice"]["notice_id"]
    got = app(client, "content.get")
    assert got["notices"][0]["title"] == "설 연휴 안내"  # 고정 글이 맨 위
    admin(client, "admin.content.notice.save", notice_id=nid, title="설 연휴 배송 안내", body="배송이 늦어요", pinned=True, reason="제목")
    assert app(client, "content.get")["notices"][0]["title"] == "설 연휴 배송 안내"
    admin(client, "admin.content.notice.delete", notice_id=nid, reason="지남")
    assert all(n["notice_id"] != nid for n in app(client, "content.get")["notices"])

    r = admin(client, "admin.content.company.save", values={"address": "서울시 어딘가 1"}, reason="이전")
    assert "result" in r
    co = {c["key"]: c["value"] for c in app(client, "content.get")["company"]}
    assert co["address"] == "서울시 어딘가 1" and co["name"].startswith("주식회사")
    assert admin(client, "admin.content.company.save", values={"address": "서울시 어딘가 1"}, reason="x")["error"]
    assert "서울시 어딘가 1" in client.get("/legal/terms").text  # 약관 페이지 아래 사업자 정보


def test_revision_popup_and_web_page(client, gw):
    assert app(client, "legal.pending")["items"] == []
    page = client.get("/legal/privacy")
    assert page.status_code == 200 and "개인정보처리방침" in page.text and "<table>" in page.text

    body = "<h2>1. 수집</h2><p>바뀐 내용</p><script>alert(1)</script><a href=\"javascript:x\" onclick=\"y\">링크</a>"
    r = admin(client, "admin.content.doc.publish", doc="privacy", body=body, summary="수집 항목 정리",
              effective_at="2030-01-01T00:00:00+09:00", notify=True, reason="개정")["result"]
    assert r["published"]["version"] == 2 and r["notice"]["title"].startswith("개인정보처리방침 개정 안내")
    v2 = gw.content["docs"]["privacy"][-1]["body"]
    assert "script" not in v2 and "javascript" not in v2 and "onclick" not in v2 and "<p>바뀐 내용</p>" in v2

    pending = app(client, "legal.pending")["items"]
    assert [(p["doc"], p["version"], p["summary"]) for p in pending] == [("privacy", 2, "수집 항목 정리")]
    # 시행일 전에는 웹에 지금 버전 + 개정 예정 안내, ?v=2로 미리 보기
    assert "개정 예정" in client.get("/legal/privacy").text
    assert "바뀐 내용" in client.get("/legal/privacy?v=2").text
    assert "바뀐 내용" not in client.get("/legal/privacy").text

    app(client, "legal.ack", doc="privacy", version=2)
    assert app(client, "legal.pending")["items"] == []

    # 개정 뒤에 가입한 사람은 팝업 없음
    uid = gw.user_id
    gw.legal_acks.pop(uid)
    gw.clock.advance(1)
    gw.users[uid]["joined_at"] = gw.clock.now()
    assert content.legal_pending(gw, uid)["items"] == []


def test_publish_rejects_bad_input(client):
    e = admin(client, "admin.content.doc.publish", doc="terms", body="<p>x</p>", summary="", reason="r")
    assert e["error"]["data"]["reason"] == "INVALID_REQUEST"
    e = admin(client, "admin.content.doc.publish", doc="terms", body="<p>x</p>", summary="s",
              effective_at="2030-01-01", reason="r")
    assert e["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert client.get("/legal/nothing").status_code == 404
