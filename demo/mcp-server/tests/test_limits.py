"""기본 보호: 요청 횟수 제한, 본문 크기 제한, 실서비스에서 데모 조작 차단."""
from starlette.testclient import TestClient

from aip_demo.gateway import Gateway
from aip_demo.limits import RateLimiter
from aip_demo.rpc_http import build_app


def _rpc(c, method="registration.list", headers=None):
    return c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": method, "params": {}}, headers=headers or {})


def test_rate_limit_per_ip_and_token():
    lim = RateLimiter({"rpc": 3})
    with TestClient(build_app(Gateway(), store=False, photo_store=False, limiter=lim)) as c:
        for _ in range(3):
            assert _rpc(c, headers={"x-forwarded-for": "1.1.1.1"}).status_code == 200
        r = _rpc(c, headers={"x-forwarded-for": "1.1.1.1"})
        assert r.status_code == 429 and r.headers["retry-after"]
        assert r.json()["error"]["data"]["reason"] == "RATE_LIMITED"
        assert _rpc(c, headers={"x-forwarded-for": "2.2.2.2"}).status_code == 200  # 다른 사람은 그대로


def test_rate_limit_window_moves():
    now = [0.0]
    lim = RateLimiter({"auth": 1}, clock=lambda: now[0])
    assert lim.check("auth", "ip:x") is None
    assert lim.check("auth", "ip:x") is not None
    now[0] = 61
    assert lim.check("auth", "ip:x") is None


def test_large_body_refused():
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        r = c.post("/rpc", content=b"{" + b" " * (1024 * 1024 + 10) + b"}", headers={"content-type": "application/json"})
        assert r.status_code == 413


def test_demo_methods_off_when_login_required(monkeypatch):
    monkeypatch.setenv("AIP_USER_AUTH", "required")
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False)) as c:
        from aip_demo import auth
        uid = auth.sign_in(gw, auth.Identity("kakao", "1", phone="01012345678"))
        tok = auth.exchange(gw, auth.issue_login_code(gw, uid))["token"]
        r = _rpc(c, "demo.advanceTime", {"authorization": f"Bearer {tok}"}).json()
        assert r["error"]["message"] == "Method not found"
    monkeypatch.delenv("AIP_USER_AUTH")
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        assert "result" in _rpc(c, "demo.policy").json()  # 데모 서버에선 그대로


def test_preflight_not_limited():
    lim = RateLimiter({"rpc": 1})
    with TestClient(build_app(Gateway(), store=False, photo_store=False, limiter=lim)) as c:
        for _ in range(3):
            r = c.options("/rpc", headers={"origin": "https://app.noddot.app", "access-control-request-method": "POST"})
            assert r.status_code == 200
