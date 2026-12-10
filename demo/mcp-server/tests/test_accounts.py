"""운영자 OTP 로그인, 운영자 계정 관리, 판매자 API 키 발급·폐기, 실서비스에서 데모 고정 토큰 차단."""
import pytest
from starlette.testclient import TestClient

from aip_demo import accounts, seed
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

T0 = 1_800_000_000.0


@pytest.fixture
def clock(monkeypatch):
    now = {"t": T0}
    monkeypatch.setattr(accounts, "NOW", lambda: now["t"])
    return now


@pytest.fixture
def client(clock):
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False)) as c:
        yield gw, c


def rpc(c, path, token, method, params=None):
    r = c.post(path, json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}},
               headers={"authorization": f"Bearer {token}"} if token else {})
    return r.status_code, r.json()


def make_operator(c, roles=("reviewer",)):
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.operator.create",
                  {"name": "새 운영자", "roles": list(roles), "idempotency_key": "key-k1-0001"})
    assert st == 200, res
    return res["result"]


def test_totp_matches_rfc6238_vector():
    # RFC 6238 부록 B, SHA1, 시각 59 → 94287082 (8자리) → 6자리는 287082
    secret = "GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ"
    assert accounts.totp(secret, at=59) == "287082"


def test_operator_create_login_and_call(client, clock):
    gw, c = client
    out = make_operator(c)
    assert out["otpauth_uri"].startswith("otpauth://totp/")
    oid, secret = out["operator"]["operator_id"], out["otp_secret"]
    r = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)})
    assert r.status_code == 200, r.text
    token = r.json()["token"]
    assert token.startswith("nod_op_")
    st, res = rpc(c, "/admin/rpc", token, "admin.me")
    assert res["result"]["operator"]["operator_id"] == oid
    # 역할 없는 일은 못 한다
    st, res = rpc(c, "/admin/rpc", token, "admin.operator.create", {"name": "x", "roles": [], "idempotency_key": "key-k-0001"})
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    # 같은 코드 재사용 불가
    r = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)})
    assert r.status_code == 401
    # 세션은 저장소에 해시로만
    assert token not in str(gw.operator_sessions)
    # 로그아웃
    c.post("/auth/operator/logout", headers={"authorization": f"Bearer {token}"})
    st, _ = rpc(c, "/admin/rpc", token, "admin.me")
    assert st == 401


def test_session_expires_and_disable_kicks_out(client, clock):
    gw, c = client
    out = make_operator(c)
    oid, secret = out["operator"]["operator_id"], out["otp_secret"]
    token = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)}).json()["token"]
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.operator.update",
                  {"operator_id": oid, "status": "disabled", "reason": "퇴사", "idempotency_key": "key-d1-0001"})
    assert res["result"]["operator"]["status"] == "disabled"
    assert rpc(c, "/admin/rpc", token, "admin.me")[0] == 401
    rpc(c, "/admin/rpc", "demo-op-alice", "admin.operator.update",
        {"operator_id": oid, "status": "active", "reason": "복귀", "idempotency_key": "key-d2-0001"})
    clock["t"] += 60
    token = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)}).json()["token"]
    clock["t"] += accounts.SESSION_SECONDS + 1
    assert rpc(c, "/admin/rpc", token, "admin.me")[0] == 401


def test_lockout_after_five_wrong_codes(client, clock):
    gw, c = client
    out = make_operator(c)
    oid, secret = out["operator"]["operator_id"], out["otp_secret"]
    for _ in range(5):
        assert c.post("/auth/operator/login", json={"operator_id": oid, "code": "000000"}).status_code == 401
    r = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)})
    assert r.status_code == 429
    clock["t"] += accounts.LOCK_WINDOW + 1
    assert c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)}).status_code == 200


def test_cannot_disable_self_and_reset_otp(client, clock):
    gw, c = client
    out = make_operator(c, roles=("policy_admin",))
    oid, secret = out["operator"]["operator_id"], out["otp_secret"]
    token = c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)}).json()["token"]
    st, res = rpc(c, "/admin/rpc", token, "admin.operator.update",
                  {"operator_id": oid, "status": "disabled", "reason": "x", "idempotency_key": "key-s1-0001"})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.operator.reset_otp",
                  {"operator_id": oid, "reason": "폰 분실", "idempotency_key": "key-r1-0001"})
    new = res["result"]["otp_secret"]
    assert new != secret
    assert rpc(c, "/admin/rpc", token, "admin.me")[0] == 401  # 재설정하면 기존 세션 끊김
    clock["t"] += 60
    assert c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(secret)}).status_code == 401
    assert c.post("/auth/operator/login", json={"operator_id": oid, "code": accounts.totp(new)}).status_code == 200
    # 비밀값은 감사 로그·멱등 저장소에 남지 않는다
    assert new not in str(gw.admin_audit) and new not in str(getattr(gw, "idempotency", ""))


def test_seller_key_issue_use_revoke(client, clock):
    gw, c = client
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.seller.key.issue",
                  {"seller_id": "slr_NEWSHOP0001", "label": "사무실 PC", "idempotency_key": "key-i1-0001"})
    key, kid = res["result"]["key"], res["result"]["api_key"]["key_id"]
    assert key.startswith("nod_sk_") and key not in str(gw.seller_api_keys)
    st, res = rpc(c, "/seller/rpc", key, "seller.me")
    assert st == 200 and "error" not in res, res
    st, res = rpc(c, "/admin/rpc", "demo-op-viewer", "admin.seller.key.list", {"seller_id": "slr_NEWSHOP0001"})
    assert res["result"]["items"][0]["last_used_at"] is not None
    st, res = rpc(c, "/admin/rpc", "demo-op-viewer", "admin.seller.key.revoke",
                  {"key_id": kid, "reason": "x", "idempotency_key": "key-v1-0001"})
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.seller.key.revoke",
                  {"key_id": kid, "reason": "유출 의심", "idempotency_key": "key-v2-0001"})
    assert res["result"]["api_key"]["status"] == "revoked"
    assert rpc(c, "/seller/rpc", key, "seller.me")[0] == 401
    st, res = rpc(c, "/admin/rpc", "demo-op-alice", "admin.seller.list")
    assert any(s["seller_id"] == "slr_NEWSHOP0001" and s["active_keys"] == 0 for s in res["result"]["items"])


def test_production_rejects_demo_fixed_tokens(client, monkeypatch):
    gw, c = client
    monkeypatch.setenv("AIP_USER_AUTH", "required")
    monkeypatch.setattr(seed, "OPERATORS_FROM_ENV", False)
    monkeypatch.setattr(seed, "SELLER_KEYS_FROM_ENV", False)
    assert accounts.operator_for("demo-op-alice", gw) is None
    assert accounts.seller_for("demo-seller-newshop", gw) is None
    monkeypatch.setattr(seed, "OPERATORS_FROM_ENV", True)
    assert accounts.operator_for("demo-op-alice", gw) is not None  # 환경 변수로 넣은 고정 토큰은 받는다
