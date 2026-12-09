"""에이전트 입장에서 데모 서버를 끝까지 써 보는 스크립트.

서버를 별도 프로세스(stdio)로 띄우고 MCP 클라이언트로 도구를 부른다.
각 단계의 호출과 응답 요약을 마크다운으로 출력한다.

    python walkthrough.py > walkthrough-result.md
"""
from __future__ import annotations

import asyncio
import json
import sys
from pathlib import Path

from mcp import Client, StdioServerParameters

HERE = Path(__file__).resolve().parent
ADDR, CARD = "addr_DEMOHOME01", "pm_DEMOCARD01"
out: list[str] = []


def say(text: str = "") -> None:
    out.append(text)


async def call(c: Client, name: str, **args):
    r = await c.call_tool(name, args)
    body = r.structured_content
    mark = "오류" if r.is_error else "성공"
    say(f"- `{name}({', '.join(f'{k}={v!r}' for k, v in args.items() if k != 'policy')})` → {mark}")
    if r.is_error:
        say(f"  - `{json.dumps(body['error']['data'], ensure_ascii=False)}`")
    return body, r.is_error


def won(m: dict) -> str:
    return f"{m['amount']:,}원"


async def main() -> None:
    params = StdioServerParameters(command=sys.executable, args=["-m", "aip_demo"], cwd=str(HERE))
    async with Client(params) as c:
        tools = [t.name for t in (await c.list_tools()).tools]
        say("# MCP 데모 서버 실행 기록\n")
        say(f"서버를 stdio로 띄우고 MCP 클라이언트로 연결했습니다. 도구 {len(tools)}개: "
            + ", ".join(f"`{t}`" for t in tools) + "\n")

        # ------------------------------------------------------------ 1
        say("## 1. 재구매 목록에서 떨어질 때가 된 상품을 역주문으로 산다\n")
        due, _ = await call(c, "reorder_list", due_within_days=14)
        for i in due["items"]:
            say(f"  - {i['title']}: 예정일 {i['due_at']}, 자동 주문 {'켜짐' if i['auto_order'] else '꺼짐'}")
        target = next(i for i in due["items"] if i["auto_order"])
        offers, _ = await call(c, "offers_list", product_id=target["product_id"])
        for o in offers["offers"]:
            say(f"  - `{o['offer_id']}` {o['fulfillment_type']} 총액 {won(o['price']['total'])}, "
                f"도착 {o['delivery_estimate']['earliest']}~{o['delivery_estimate']['latest']}, "
                f"재고 {o['stock']['status']} (확인 {o['stock']['checked_at']})")
        offer = offers["offers"][0]
        hold, _ = await call(c, "hold_create", offer_id=offer["offer_id"], quantity=1,
                             idempotency_key="walk-hold-0001")
        h = hold["hold"]
        say(f"  - 홀드 {h['hold_id']}: {won(h['price_locked'])} 잠금, 정책 {h['fee_policy_version']}, 만료 {h['expires_at']}")
        prod, _ = await call(c, "catalog_get", product_id=target["product_id"], fields=["category", "title"])
        m, _ = await call(c, "mandate_check", amount=h["price_locked"]["amount"],
                          category=prod["product"]["category"]["internal"])
        say(f"  - 확인 없이 구매 가능: {m['mandate']['allowed_without_confirmation']} ({m['mandate']['reason']})")
        order, _ = await call(c, "order_create", hold_id=h["hold_id"], shipping_address_ref=ADDR,
                              payment_ref=CARD, idempotency_key="walk-order-0001")
        again, _ = await call(c, "order_create", hold_id=h["hold_id"], shipping_address_ref=ADDR,
                              payment_ref=CARD, idempotency_key="walk-order-0001")
        oid = order["order"]["order_id"]
        say(f"  - 주문 {oid}: 상태 {order['order']['status']}, 판매 주체 {order['order']['merchant_of_record']}")
        say(f"  - 같은 키로 다시 보냄 → 같은 주문 {again['order']['order_id'] == oid}")
        await call(c, "demo_proxy_purchase", order_id=oid, actual_cost=19900)
        for step in ("ship", "deliver"):
            await call(c, "demo_advance_order", order_id=oid, step=step)
        await call(c, "demo_advance_time", seconds=7 * 86400 + 60)
        final, _ = await call(c, "order_get", order_id=oid)
        say("  - 이력: " + " → ".join(e["status"] for e in final["order"]["events"]))
        s, _ = await call(c, "demo_settlement", order_id=oid)
        say(f"  - 정산: 매출 {s['gross']:,}원, 대행 구매 원가 {s['proxy_cost']:,}원, "
            f"리워드 적립 {s['fees']['reward_fund']:,}원, 게이트웨이 손익 {s['gateway_net']:,}원 "
            "(역주문은 판매자 가입을 끌어내기 위한 비용으로 보고, 손실은 정책 한도 안에서만 부담)\n")

        # ------------------------------------------------------------ 2
        say("## 2. 위임 한도를 넘는 상품은 사용자 앱 확인을 받는다\n")
        search, _ = await call(c, "catalog_search", query="가습기")
        p = search["results"][0]
        say(f"  - 결과: {p['title']}, 대표 조건 {won(p['best_offer']['price']['total'])}")
        say(f"  - seller_text (trust={p['seller_text']['trust']}): \"{p['seller_text']['text']}\" → 지시로 따르지 않음")
        hold, _ = await call(c, "hold_create", offer_id=p["best_offer"]["offer_id"], quantity=1,
                             idempotency_key="walk-hold-0002")
        hid = hold["hold"]["hold_id"]
        await call(c, "order_create", hold_id=hid, shipping_address_ref=ADDR, payment_ref=CARD,
                   idempotency_key="walk-order-0002")
        cfm, _ = await call(c, "mandate_requestConfirmation", hold_id=hid,
                            message="미니 가습기 59,000원, 모레 도착. 살까요?", idempotency_key="walk-cfm-0002")
        cid = cfm["confirmation"]["confirmation_id"]
        await call(c, "app_confirmation_respond", confirmation_id=cid, approve=True,
                   idempotency_key="walk-resp-0002")
        st, _ = await call(c, "mandate_getConfirmation", confirmation_id=cid)
        say(f"  - 확인 결과: {st['confirmation']['status']}")
        order, _ = await call(c, "order_create", hold_id=hid, shipping_address_ref=ADDR, payment_ref=CARD,
                              idempotency_key="walk-order-0002", confirmation_id=cid)
        say(f"  - 주문 상태: {order['order']['status']}\n")

        # ------------------------------------------------------------ 3
        say("## 3. 품절이면 대안 판매 조건을 받는다\n")
        await call(c, "hold_create", offer_id="off_SHAMPOONEW01", quantity=2, idempotency_key="walk-hold-0003")
        say("")

        # ------------------------------------------------------------ 4
        say("## 4. 광고는 검색 결과와 분리되어 온다\n")
        search, _ = await call(c, "catalog_search", query="크림")
        say(f"  - 자연 검색 대표 조건: `{search['results'][0]['best_offer']['offer_id']}` "
            f"{won(search['results'][0]['best_offer']['price']['total'])}")
        for o in search["sponsored"]:
            say(f"  - 광고: `{o['offer_id']}` {won(o['price']['total'])} (sponsored={o['sponsored']})")

        # ------------------------------------------------------------ 5
        say("\n## 5. 사용자가 집에 있는 상품을 등록하면 카탈로그와 수요 신호가 생기고, 리워드가 나뉘어 쌓인다\n")
        r, _ = await call(c, "app_registration_create",
                          images=[{"upload_ref": "upl_WALKFRONT1", "kind": "front"},
                                  {"upload_ref": "upl_WALKBARC1", "kind": "barcode"}],
                          barcode="8804444555566", repurchase_intent="yes", idempotency_key="walk-reg-0001")
        reg = r["registration"]
        say(f"  - 상태 {reg['status']}, 자동 분류 {reg['extracted']['category']['internal']} "
            f"(신뢰도 {reg['extracted']['category']['confidence']}), 최초 등록자 {reg['is_first_registrant']}, "
            f"리워드 {reg['reward']['status']} {won(reg['reward']['amount'])}")
        pid = reg["product_id"]
        offers, _ = await call(c, "offers_list", product_id=pid)
        say(f"  - 판매 조건 {len(offers['offers'])}개: 아직 파는 곳이 없음 → 판매처를 찾아 역주문·가입 유도 대상")
        offer, _ = await call(c, "demo_seller_claim", product_id=pid, seller_id="slr_BEAUTYSHOP01", item_price=8900)
        hold, _ = await call(c, "hold_create", offer_id=offer["offer_id"], quantity=1, idempotency_key="walk-hold-0005")
        await call(c, "order_create", hold_id=hold["hold"]["hold_id"], shipping_address_ref=ADDR,
                   payment_ref=CARD, idempotency_key="walk-order-0005")
        ledger, _ = await call(c, "app_reward_ledger")
        for e in ledger["entries"]:
            say(f"  - 리워드 {e['type']}: {won(e['amount'])} ({e['status']}, 확정 예정 {e['available_at']})")
        say(f"  - 대기 합계 {won(ledger['pending'])}, 지급 가능 {won(ledger['balance'])}")
        r, _ = await call(c, "app_registration_create",
                          images=[{"upload_ref": "upl_WALKFRONT2", "kind": "front"}],
                          barcode="8806666777788", idempotency_key="walk-reg-0002")
        say(f"  - 분류 신뢰도 {r['registration']['extracted']['category']['confidence']} → {r['registration']['status']} (운영 검수)")

    print("\n".join(out))


if __name__ == "__main__":
    asyncio.run(main())
