"""AI 비서 연결 (/mcp OAuth): 메타데이터 → 등록 → 연결 화면 → 토큰 → 사용자·비서별 한도로 도구 실행."""
import base64
import hashlib
import json
import re
import urllib.parse

import pytest
from starlette.testclient import TestClient

from aip_demo import agent_oauth, seed
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

H = {"accept": "application/json, text/event-stream", "content-type": "application/json"}
REDIRECT = "https://agent.example/callback"


@pytest.fixture
def client(monkeypatch):
    monkeypatch.setenv("AIP_AGENT_OAUTH", "1")
    monkeypatch.delenv("AIP_USER_AUTH", raising=False)
    monkeypatch.delenv("AIP_PUBLIC_API", raising=False)
    monkeypatch.delenv("AIP_ALLOWED_HOSTS", raising=False)
    gw = Gateway()
    with TestClient(build_app(gw, mcp=True, store=False, photo_store=False, maker_resolver=False),
                    follow_redirects=False) as c:
        yield gw, c


def mcp_session(c, token=None):
    h = {**H, **({"authorization": f"Bearer {token}"} if token else {})}
    r = c.post("/mcp", headers=h, json={"jsonrpc": "2.0", "id": 1, "method": "initialize", "params": {
        "protocolVersion": "2025-06-18", "capabilities": {}, "clientInfo": {"name": "t", "version": "0"}}})
    assert r.status_code == 200, r.text
    h = {**h, "mcp-session-id": r.headers["mcp-session-id"], "mcp-protocol-version": "2025-06-18"}
    c.post("/mcp", headers=h, json={"jsonrpc": "2.0", "method": "notifications/initialized"})
    return h


def call(c, h, name, args=None):
    r = c.post("/mcp", headers=h, json={"jsonrpc": "2.0", "id": 2, "method": "tools/call",
                                        "params": {"name": name, "arguments": args or {}}})
    if r.status_code != 200:
        return r.status_code, r
    data = [line[5:] for line in r.text.splitlines() if line.startswith("data:")]
    return 200, json.loads(data[-1] if data else r.text)["result"]


def pkce():
    verifier = "v" * 64
    challenge = base64.urlsafe_b64encode(hashlib.sha256(verifier.encode()).digest()).rstrip(b"=").decode()
    return verifier, challenge


def register(c) -> str:
    r = c.post("/register", json={"redirect_uris": [REDIRECT], "client_name": "테스트 비서",
                                  "token_endpoint_auth_method": "none",
                                  "grant_types": ["authorization_code", "refresh_token"], "response_types": ["code"]})
    assert r.status_code == 201, r.text
    return r.json()["client_id"]


def connect(c, client_id, per_order="30000", monthly="100000", cats=("household", "health"), share=("reorder",)):
    verifier, challenge = pkce()
    r = c.get("/authorize", params={"response_type": "code", "client_id": client_id, "redirect_uri": REDIRECT,
                                    "code_challenge": challenge, "code_challenge_method": "S256", "state": "st1",
                                    "scope": "shop", "resource": agent_oauth.resource_url()})
    assert r.status_code == 302, r.text
    consent = r.headers["location"]
    assert consent.startswith(agent_oauth.issuer() + "/oauth/consent?req=")
    rid = urllib.parse.parse_qs(urllib.parse.urlparse(consent).query)["req"][0]
    page = c.get(f"/oauth/consent?req={rid}")
    assert "연결하려고 해요" in page.text and "agent.example" in page.text
    page = c.get(f"/oauth/consent?req={rid}&demo=1")
    assert "맡길 일" in page.text
    # 제3자 제공 고지: 받는 곳·항목·목적·보관·거부, 선택 항목은 처음에 꺼져 있다
    assert "에게 주는 정보" in page.text and "목적" in page.text and "보관" in page.text and "켜지 않아도" in page.text
    assert 'name="share" value="reorder">' in page.text
    csrf = re.search(r'name="csrf" value="([^"]+)"', page.text).group(1)
    r = c.post("/oauth/consent", data={"req": rid, "csrf": csrf, "action": "allow", "per_order": per_order,
                                       "monthly": monthly, "categories": list(cats), "share": list(share)})
    assert r.status_code == 303, r.text
    back = urllib.parse.urlparse(r.headers["location"])
    q = urllib.parse.parse_qs(back.query)
    assert back.netloc == "agent.example" and q["state"] == ["st1"]
    r = c.post("/token", data={"grant_type": "authorization_code", "code": q["code"][0], "redirect_uri": REDIRECT,
                               "client_id": client_id, "code_verifier": verifier,
                               "resource": agent_oauth.resource_url()})
    assert r.status_code == 200, r.text
    return r.json()


def test_metadata(client):
    gw, c = client
    prm = c.get("/.well-known/oauth-protected-resource/mcp").json()
    assert prm["resource"] == agent_oauth.resource_url()
    assert [s.rstrip("/") for s in prm["authorization_servers"]] == [agent_oauth.issuer()]
    asm = c.get("/.well-known/oauth-authorization-server").json()
    assert asm["client_id_metadata_document_supported"] is True
    assert asm["code_challenge_methods_supported"] == ["S256"]
    assert asm["registration_endpoint"].endswith("/register")


def test_search_is_open_but_shopping_needs_connection(client):
    gw, c = client
    h = mcp_session(c)
    st, res = call(c, h, "catalog_search", {"query": "유산균"})
    assert st == 200 and not res.get("isError")
    st, r = call(c, h, "reorder_list")
    assert st == 401
    www = r.headers["www-authenticate"]
    assert 'resource_metadata="' + agent_oauth.resource_metadata_url() in www and 'scope="shop"' in www


def test_connect_and_act_as_user_with_agent_limits(client):
    gw, c = client
    tok = connect(c, register(c), per_order="10000")
    assert tok["token_type"].lower() == "bearer" and tok["refresh_token"].startswith("nod_rt_")
    h = mcp_session(c, tok["access_token"])
    st, res = call(c, h, "reorder_list")
    assert st == 200 and not res.get("isError"), res
    st, res = call(c, h, "mandate_check", {"amount": 20000, "category": "household/laundry"})
    m = res["structuredContent"]["mandate"]
    assert m["reason"] == "over_per_order_limit" and m["limits"]["per_order"]["amount"] == 10000
    st, res = call(c, h, "mandate_check", {"amount": 5000, "category": "beauty/skin"})
    assert res["structuredContent"]["mandate"]["reason"] == "category_not_allowed"
    # 데모 사용자 본인의 위임은 그대로
    assert gw.mandate["per_order"] == seed.MANDATE["per_order"]
    # 앱의 연결 목록과 끊기
    r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "auth.agents.list", "params": {}}).json()
    items = r["result"]["items"]
    assert len(items) == 1 and items[0]["client_name"] == "테스트 비서" and items[0]["limits"]["per_order"] == 10000
    r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "auth.agents.revoke",
                             "params": {"grant_id": items[0]["grant_id"]}}).json()
    assert r["result"]["revoked"] is True
    st, r = call(c, h, "reorder_list")
    assert st == 401 and 'error="invalid_token"' in r.headers["www-authenticate"]


def test_refresh_rotates_and_reconnect_keeps_one_grant(client):
    gw, c = client
    cid = register(c)
    tok = connect(c, cid)
    form = {"grant_type": "refresh_token", "refresh_token": tok["refresh_token"], "client_id": cid}
    r = c.post("/token", data=form)
    assert r.status_code == 200 and r.json()["refresh_token"] != tok["refresh_token"]
    assert c.post("/token", data=form).status_code == 400  # 쓴 갱신 토큰은 다시 못 씀
    connect(c, cid, per_order="50000")
    grants = agent_oauth.grants_for(gw, seed.USER_ID)
    assert len(grants) == 1 and grants[0]["limits"]["per_order"] == 50000


def test_deny_bad_csrf_and_limits(client):
    gw, c = client
    cid = register(c)
    _, challenge = pkce()
    r = c.get("/authorize", params={"response_type": "code", "client_id": cid, "redirect_uri": REDIRECT,
                                    "code_challenge": challenge, "code_challenge_method": "S256", "state": "s"})
    rid = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)["req"][0]
    page = c.get(f"/oauth/consent?req={rid}&demo=1").text
    csrf = re.search(r'name="csrf" value="([^"]+)"', page).group(1)
    r = c.post("/oauth/consent", data={"req": rid, "csrf": "wrong", "action": "allow", "per_order": "30000",
                                       "monthly": "100000", "categories": ["household"]})
    assert r.status_code == 400
    r = c.post("/oauth/consent", data={"req": rid, "csrf": csrf, "action": "allow", "per_order": "100000",
                                       "monthly": "50000", "categories": ["household"]})
    assert r.status_code == 400 and "한 달 한도" in r.text
    r = c.post("/oauth/consent", data={"req": rid, "csrf": csrf, "action": "deny"})
    q = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)
    assert q["error"] == ["access_denied"] and q["state"] == ["s"]
    assert c.get(f"/oauth/consent?req={rid}").status_code == 400  # 한 번 쓴 요청은 끝


def test_idle_grant_expires(client, monkeypatch):
    gw, c = client
    tok = connect(c, register(c))
    now = agent_oauth.NOW()
    monkeypatch.setattr(agent_oauth, "NOW", lambda: now + agent_oauth.IDLE_SECONDS + 10)
    assert agent_oauth.grant_for_token(gw, tok["access_token"]) is None
    assert agent_oauth.grants_for(gw, seed.USER_ID) == []


def test_client_id_metadata_document():
    import anyio
    anyio.run(_cimd)


async def _cimd():
    gw = Gateway()
    url = "https://agent.example/oauth/client.json"
    docs = {url: {"client_id": url, "client_name": "예시 비서", "redirect_uris": [REDIRECT]},
            "https://evil.example/c.json": {"client_id": "https://other.example/c.json", "redirect_uris": [REDIRECT]}}

    def fetch(u):
        if docs[u]["client_id"] != u:
            raise ValueError("mismatch")
        return docs[u]
    p = agent_oauth.NodOAuthProvider(gw, fetch=fetch)
    c = await p.get_client(url)
    assert c.client_name == "예시 비서" and [str(x) for x in c.redirect_uris] == [REDIRECT]
    assert await p.get_client("https://evil.example/c.json") is None
    with pytest.raises(ValueError):
        agent_oauth.fetch_cimd("http://agent.example/c.json")
    with pytest.raises(ValueError):
        agent_oauth.fetch_cimd("https://127.0.0.1/c.json")


def test_off_by_default(monkeypatch):
    monkeypatch.delenv("AIP_AGENT_OAUTH", raising=False)
    monkeypatch.delenv("AIP_USER_AUTH", raising=False)
    with TestClient(build_app(Gateway(), mcp=True, store=False, photo_store=False, maker_resolver=False)) as c:
        assert c.get("/.well-known/oauth-authorization-server").status_code == 404
        h = mcp_session(c)
        st, res = call(c, h, "reorder_list")
        assert st == 200  # 데모 서버는 지금처럼 데모 사용자


def test_reorder_list_needs_share_consent_and_app_can_toggle(client):
    gw, c = client
    connect(c, register(c), share=())
    grants = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "auth.agents.list", "params": {}}).json()
    g = grants["result"]["items"][0]
    assert g["share"]["reorder"] is False
    # 다시 연결해서 토큰 받기 (같은 비서면 같은 연결)
    cid = gw.agent_grants[g["grant_id"]]["client_id"]
    tok = connect(c, cid, share=())
    h = mcp_session(c, tok["access_token"])
    st, res = call(c, h, "reorder_list")
    assert res.get("isError") and "동의하지 않았습니다" in res["content"][0]["text"]
    # 주문에 필요한 도구는 그대로 된다
    st, res = call(c, h, "mandate_check", {"amount": 5000, "category": "household/laundry"})
    assert not res.get("isError")
    # 앱에서 켜면 바로 된다. 바꾼 시각이 남는다
    r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "auth.agents.share",
                             "params": {"grant_id": g["grant_id"], "changes": {"reorder": True}}}).json()
    assert r["result"]["share"]["reorder"] is True and r["result"]["share"]["changed_at"]
    st, res = call(c, h, "reorder_list")
    assert not res.get("isError"), res
    bad = c.post("/rpc", json={"jsonrpc": "2.0", "id": 3, "method": "auth.agents.share",
                               "params": {"grant_id": g["grant_id"], "changes": {"photos": True}}}).json()
    assert bad["error"]["data"]["reason"] == "INVALID_REQUEST"


def test_old_grants_without_share_keep_reorder():
    assert agent_oauth.share_of({})["reorder"] is True


def test_connected_calls_are_metered_for_billing(client):
    from aip_demo import billing
    gw, c = client
    h = mcp_session(c)
    call(c, h, "catalog_search", {"query": "유산균"})  # 로그인 없는 검색은 세지 않는다
    tok = connect(c, register(c))
    h = mcp_session(c, tok["access_token"])
    call(c, h, "reorder_list")
    call(c, h, "mandate_check", {"amount": 5000, "category": "household/laundry"})
    row = gw.billing["usage"][billing.current_month(gw)]["agent.example"]
    assert row["calls"] == 2 and len(row["households"]) == 1
    assert list(row["households"].values())[0]["shared"] is True
