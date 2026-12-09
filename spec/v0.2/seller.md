# 판매자 메서드 (`seller.*`)

판매자는 상품 정보를 만들지 않고 **판매 조건(가격·재고·배송)만 소유**합니다. 판매자 콘솔과 판매자 시스템 연동이 부릅니다.
스키마: `schemas/v0.2/seller.schema.json` (`$defs`의 메서드 이름이 응답 봉투).

## 전송과 인증

- 엔드포인트: `POST /seller/rpc` (JSON-RPC 2.0). 판매자 API 키를 `Authorization: Bearer <key>`로. 실서비스는 판매자별 발급 키 + OAuth.
- 키가 없거나 틀리면 HTTP 401과 `PERMISSION_DENIED`. 다른 판매자의 판매 조건·주문은 `NOT_FOUND`.
- 모든 쓰기는 `idempotency_key`를 받습니다 (키 범위: 판매자, 메서드, 키).
- 관제에서 판매자를 차단하면 쓰기는 모두 `ACCOUNT_SUSPENDED`. 조회는 됩니다.

## 메서드

| 메서드 | 쓰기 | 설명 |
| --- | --- | --- |
| `seller.me` | | 판매자 정보, 상태, 신뢰 지표 |
| `seller.catalog.lookup` | | GTIN으로 상품 찾기. 상품 정보, 실수요(`verified_owners`, 재구매 의향), 시장(다른 조건 수, 최저 총액, 역주문만 있는지), 심사 필요 여부, 내 조건, 심사 중 신청. 없으면 `found: false` |
| `seller.offer.upsert` | 예 | GTIN 또는 `product_id`에 `item_price`·`shipping`·`stock`·`ship_days` 걸기. 처음이면 Claim 신청: 정책의 `claim_review_categories`면 `pending_review`(관제 심사), 아니면 `live`. 이미 걸었으면 `updated`. 잡힌 홀드의 가격은 바뀌지 않음 |
| `seller.offer.setStock` | 예 | 전체 재고. 진행 중 홀드 수량보다 적게 할 수 없음 |
| `seller.offer.setStatus` | 예 | `active` ↔ `paused`. 관제가 `suspended`로 만든 조건은 되살릴 수 없음 |
| `seller.offer.list` | | 내 판매 조건(재고·홀드·판매 수)과 심사 중·반려된 신청 |
| `seller.product.request` | 예 | 카탈로그에 없는 상품 등록 요청 (GTIN 체크 숫자 검사). 사용자 등록과 같은 관제 검수를 거치고, 승인돼도 보유자 수·리워드에는 넣지 않음 |
| `seller.order.list` | | 내 주문 (`status` 선택). 배송지는 참조(`ship_to_ref`)만 주고 주소 원문은 주지 않음. 출고 기한, 반품 사유 |
| `seller.order.ship` | 예 | 결제된 주문에 택배사·송장 번호 → `shipped` |
| `seller.return.respond` | 예 | 반품 요청 수락(→ 환불) 또는 거절(사유 필수 → 관제 분쟁에서 운영팀이 중재, `admin.dispute.list`의 `seller_response`) |
| `seller.settlement.list` | | 정산된 주문의 총액, 수수료(주문이 기록한 정책 버전), 받은 금액, 합계 |

## 판매 조건 흐름

```
seller.catalog.lookup ─▶ seller.offer.upsert ─┬─(심사 카테고리 아님)─▶ active
                                               └─(심사 카테고리)─▶ Claim pending ─(관제 승인)─▶ active
                                                                              └─(관제 반려, 사유)─▶ rejected
active ⇄ paused (판매자)        active ─(관제 차단)─▶ suspended ─(관제 해제)─▶ active
```

판매 조건이 처음 `active`가 되면 그 상품의 최초 등록자에게 `claim_bonus`가 적립됩니다 ([registration.md](registration.md)).
