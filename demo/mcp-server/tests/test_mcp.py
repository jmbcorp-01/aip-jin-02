"""MCP 바인딩: 실제 MCP 클라이언트로 도구를 부른다 (서버는 같은 프로세스)."""
import pytest
from mcp import Client

from aip_demo import schemas
from aip_demo.server import build_server

AGENT_TOOLS = {
    "catalog_search", "catalog_get", "offers_list", "mandate_check",
    "mandate_requestConfirmation", "mandate_getConfirmation", "hold_create", "hold_release",
    "order_create", "order_get", "order_cancel", "order_requestReturn", "reorder_list",
    "product_reviewSummary", "reviews_mine",
}

pytestmark = pytest.mark.anyio


async def call(client, name, **args):
    r = await client.call_tool(name, args)
    return r.structured_content, r.is_error


async def test_agent_tools_follow_spec_names(gw):
    async with Client(build_server(gw, demo_controls=False)) as c:
        names = {t.name for t in (await c.list_tools()).tools}
    assert names == AGENT_TOOLS


async def test_purchase_flow_over_mcp(gw):
    async with Client(build_server(gw)) as c:
        due, _ = await call(c, "reorder_list", due_within_days=14)
        pid = due["items"][0]["product_id"]                       # 비타민D, 역주문만 가능
        offers, _ = await call(c, "offers_list", product_id=pid)
        offer = offers["offers"][0]
        assert not schemas.errors("offer", offer)

        hold, err = await call(c, "hold_create", offer_id=offer["offer_id"], quantity=1,
                               idempotency_key="mcp-hold-0001")
        assert not err and not schemas.errors("hold", hold["hold"])
        product, _ = await call(c, "catalog_get", product_id=pid)
        m, _ = await call(c, "mandate_check", amount=hold["hold"]["price_locked"]["amount"],
                          category=product["product"]["category"]["internal"])
        assert m["mandate"]["allowed_without_confirmation"]

        order, err = await call(c, "order_create", hold_id=hold["hold"]["hold_id"],
                                shipping_address_ref="addr_DEMOHOME01", payment_ref="pm_DEMOCARD01",
                                idempotency_key="mcp-order-0001")
        assert not err and not schemas.errors("order", order["order"])
        assert order["order"]["status"] == "proxy_queued"
        assert not schemas.response_errors("order", order)


async def test_registration_over_mcp(gw):
    async with Client(build_server(gw)) as c:
        body, err = await call(c, "app_registration_create",
                               images=[{"upload_ref": "upl_MCPFRONT01", "kind": "front"}],
                               barcode="8805555666677", idempotency_key="mcp-reg-0001")
        assert not err and not schemas.response_errors("registration", body)
        assert body["registration"]["is_first_registrant"]
        ledger, _ = await call(c, "app_reward_ledger")
        assert ledger["pending"]["amount"] == 500


async def test_errors_are_machine_readable(gw):
    async with Client(build_server(gw)) as c:
        body, err = await call(c, "hold_create", offer_id="off_EARBUDSGDG01", quantity=1,
                               idempotency_key="mcp-oos-0001")
    assert err
    assert body["error"]["data"]["reason"] == "OUT_OF_STOCK"
    assert not schemas.errors("error", body["error"]["data"])


async def test_input_validation_rejects_short_key(gw):
    async with Client(build_server(gw)) as c:
        r = await c.call_tool("hold_create", {"offer_id": "off_CREAMBEAUTY1", "quantity": 1,
                                              "idempotency_key": "x"})
    assert r.is_error
