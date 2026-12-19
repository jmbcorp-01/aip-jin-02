"""사용자 앱용 HTTP JSON-RPC 바인딩 (POST /rpc)."""
import pytest
from starlette.testclient import TestClient

from aip_demo.gateway import Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START

ENVELOPE = {
    "registration.create": "registration", "registration.addPhotos": "registration", "registration.setIntent": "registration",
    "registration.get": "registration",
    "registration.list": "registration.list", "reward.ledger": "reward.ledger", "reorder.list": "reorder.list",
    "reorder.setAuto": "reorder.list", "mandate.get": "mandate", "mandate.update": "mandate", "mandate.revoke": "mandate",
    "confirmation.list": "confirmation.list", "confirmation.respond": "mandate.confirmation",
}


@pytest.fixture
def rpc():
    client = TestClient(build_app(Gateway(clock=Clock(START))))
    n = iter(range(1, 10_000))

    def call(method, **params):
        res = client.post("/rpc", json={"jsonrpc": "2.0", "id": next(n), "method": method, "params": params}).json()
        assert res["jsonrpc"] == "2.0"
        if "result" in res and method in ENVELOPE:
            from aip_demo import schemas
            errors = schemas.response_errors(ENVELOPE[method], res["result"])
            assert not errors, errors
        return res
    return call


def front(ref="upl_front001"):
    return [{"upload_ref": ref, "kind": "front"}]


def test_new_product_first_registrant_and_reward(rpc):
    r = rpc("registration.create", images=front(), barcode="8804444555566", repurchase_intent="yes",
            idempotency_key="key-create-1")["result"]["registration"]
    assert r["status"] == "approved" and r["is_first_registrant"] is True
    assert r["reward"]["status"] == "pending"
    ledger = rpc("reward.ledger")["result"]
    assert ledger["pending"]["amount"] == 500


def test_front_only_then_add_barcode(rpc):
    r = rpc("registration.create", images=front(), repurchase_intent="no", idempotency_key="key-create-2")["result"]["registration"]
    assert r["status"] == "pending_review" and "requested_photos" not in r
    r2 = rpc("registration.addPhotos", registration_id=r["registration_id"], barcode="8805555666677",
             images=[{"upload_ref": "upl_bc0001", "kind": "barcode"}], idempotency_key="key-add-0001")["result"]["registration"]
    assert r2["status"] == "approved"


def test_review_claim_first_order_bonuses(rpc):
    r = rpc("registration.create", images=front(), barcode="8806666777788", idempotency_key="key-create-3")["result"]["registration"]
    assert r["status"] == "pending_review"
    assert rpc("demo.reviewRegistration")["result"]["registration"]["status"] == "approved"
    assert "result" in rpc("demo.sellerClaim")
    assert "result" in rpc("demo.firstOrder")
    types = {e["type"] for e in rpc("reward.ledger")["result"]["entries"]}
    assert types == {"first_registration", "sale_share"}  # 구매 확정되면 판매 적립


def test_errors_are_jsonrpc_with_reason(rpc):
    rpc("registration.create", images=front(), barcode="8804444555566", idempotency_key="key-create-4")
    err = rpc("registration.create", images=front("upl_x"), barcode="8804444555566", idempotency_key="key-create-5")["error"]
    assert err["data"]["reason"] == "ALREADY_REGISTERED"
    assert rpc("nope.method")["error"]["code"] == -32601
    assert rpc("registration.create")["error"]["data"]["reason"] == "INVALID_REQUEST"


def test_confirmation_and_mandate(rpc):
    rpc("demo.agentAsksConfirmation")
    pending = rpc("confirmation.list")["result"]["confirmations"]
    assert len(pending) == 1
    c = rpc("confirmation.respond", confirmation_id=pending[0]["confirmation_id"], approve=False,
            idempotency_key="key-conf-01")["result"]["confirmation"]
    assert c["status"] == "rejected"
    m = rpc("mandate.update", per_order=70000, idempotency_key="key-mand-01")["result"]["mandate"]
    assert m["per_order"]["amount"] == 70000
    assert rpc("mandate.revoke")["result"]["mandate"]["status"] == "revoked"
    rpc("reorder.list")
    rpc("registration.list")
    rpc("mandate.get")


def test_cors_preflight():
    client = TestClient(build_app(Gateway(clock=Clock(START))))
    res = client.options("/rpc", headers={"Origin": "http://localhost:5000", "Access-Control-Request-Method": "POST",
                                          "Access-Control-Request-Headers": "content-type"})
    assert res.status_code == 200
    assert res.headers["access-control-allow-origin"] == "*"


def test_space_get_and_set(rpc):
    r = rpc("space.get")["result"]
    assert r["space"]["preset"] == "home" and r["map"]["home"]["food"] == "kitchen"
    home = r["space"]["home"]
    home["moves"] = {"prd_X": "study"}
    r = rpc("space.set", space={"preset": "office", "home": home})["result"]
    assert r["space"]["preset"] == "office" and r["space"]["home"]["moves"] == {"prd_X": "study"}
    bad = rpc("space.set", space={"home": {"rooms": []}})
    assert "error" in bad
