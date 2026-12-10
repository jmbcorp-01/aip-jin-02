"""배포 구성: 환경 변수 토큰, 같은 프로세스의 /mcp."""
import importlib
import json

from starlette.testclient import TestClient

from aip_demo import seed


def test_env_tokens_replace_demo_tokens(monkeypatch):
    monkeypatch.setenv("AIP_OPERATORS_JSON", json.dumps(
        {"real-op-token": {"operator_id": "opr_ALICE00001", "name": "운영자 A", "roles": ["reviewer"]}}))
    monkeypatch.setenv("AIP_SELLER_KEYS_JSON", json.dumps({"real-seller-key": "slr_NEWSHOP0001"}))
    try:
        importlib.reload(seed)
        assert set(seed.OPERATORS) == {"real-op-token"}
        assert set(seed.SELLER_KEYS) == {"real-seller-key"}
    finally:
        monkeypatch.delenv("AIP_OPERATORS_JSON")
        monkeypatch.delenv("AIP_SELLER_KEYS_JSON")
        importlib.reload(seed)
    assert "demo-op-alice" in seed.OPERATORS


def test_mcp_mounted_on_same_app():
    from aip_demo.rpc_http import build_app
    with TestClient(build_app(mcp=True)) as c:
        assert c.get("/").json()["ok"] is True
        r = c.post("/mcp", headers={"accept": "application/json, text/event-stream", "content-type": "application/json"},
                   json={"jsonrpc": "2.0", "id": 1, "method": "initialize",
                         "params": {"protocolVersion": "2025-06-18", "capabilities": {},
                                    "clientInfo": {"name": "t", "version": "0"}}})
        assert r.status_code == 200, r.text
        assert "aip" in r.text.lower() or "serverInfo" in r.text
