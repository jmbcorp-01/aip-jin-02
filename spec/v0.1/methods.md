# 메서드

모든 메서드는 JSON-RPC 2.0 `method` 이름으로 호출합니다. 스키마는 `schemas/v0.1/`에 있습니다.

## 에이전트 메서드

| 메서드 | 쓰기 | 설명 | 입력 → 출력 |
| --- | --- | --- | --- |
| `catalog.search` | 아니요 | 자연어·필터로 상품 검색 | `query`, `filters`, `fields`, `cursor` → `Product[]`(대표 판매 조건 포함), `sponsored[]`, `next_cursor` |
| `catalog.get` | 아니요 | 상품 상세 | `product_id` 또는 `gtin`, `fields` → `Product` |
| `offers.list` | 아니요 | 한 상품의 판매 조건 목록 | `product_id`, `ship_to_region` → `Offer[]` |
| `mandate.check` | 아니요 | 확인 없이 살 수 있는 범위 조회 | `amount`, `category` → `MandateCheckResult` |
| `mandate.requestConfirmation` | 예 | 사용자 앱으로 구매 확인 요청 | `hold_id`, `message`, `idempotency_key` → `confirmation_id`, `status` |
| `mandate.getConfirmation` | 아니요 | 확인 요청 결과 조회 | `confirmation_id` → `status`(pending, approved, rejected, expired) |
| `hold.create` | 예 | 재고와 가격을 잠시 잡음 | `offer_id`, `quantity`, `idempotency_key` → `Hold` |
| `hold.release` | 예 | 홀드 해제 | `hold_id` → `Hold` |
| `order.create` | 예 | 홀드를 주문으로 전환하고 결제 | `hold_id`, `shipping_address_ref`, `payment_ref`, `confirmation_id`(필요 시), `idempotency_key` → `Order` |
| `order.get` | 아니요 | 주문 상태 조회 | `order_id` → `Order` |
| `order.cancel` | 예 | 출고 전 취소 | `order_id`, `reason`, `idempotency_key` → `Order` |
| `order.requestReturn` | 예 | 반품 요청 | `order_id`, `reason`, `idempotency_key` → `Order` |
| `reorder.list` | 아니요 | 사용자의 재구매 목록 | `due_within_days` → `ReorderItem[]` |

### 흐름 예

1. `reorder.list` 또는 `catalog.search`로 후보를 찾는다.
2. `offers.list`로 총액·도착일·재고 확인 시각을 비교한다.
3. `hold.create`로 잡는다. 응답의 `expires_at` 안에 주문해야 한다.
4. `mandate.check`로 확인이 필요한지 본다. 필요하면 `mandate.requestConfirmation` 후 `mandate.getConfirmation`으로 결과를 확인한다.
5. `order.create`로 주문한다. 같은 `idempotency_key`로 다시 보내도 주문은 하나만 생긴다.
6. 이후 알림은 사용자 앱이 받는다. 에이전트는 필요할 때 `order.get`으로 조회한다.

## 판매자 메서드

판매자 API는 별도 인증을 쓰며 에이전트에게는 노출하지 않습니다.

| 메서드 | 설명 |
| --- | --- |
| `seller.offer.upsert` | 상품(GTIN)에 판매 조건(가격·재고·배송비·출고일)을 걸거나 수정 |
| `seller.offer.setStock` | 재고 수량만 빠르게 갱신 |
| `seller.order.list` | 받은 주문 목록 |
| `seller.order.ship` | 송장 등록 |
| `seller.return.respond` | 반품 요청 수락·거절 |

판매자는 상품 정보를 만들지 않습니다. 카탈로그에 없는 상품은 `seller.product.request`로 등록을 요청하고, 사용자 등록과 같은 검수를 거칩니다.

## 공통 규칙

- 금액은 정수 최소 단위(원화는 원)와 `currency`(ISO 4217)로 표현합니다.
- 시각은 RFC 3339(UTC 오프셋 포함)입니다.
- 모든 응답에는 `spec_version`이 들어갑니다.
