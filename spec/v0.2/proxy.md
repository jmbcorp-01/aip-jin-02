# 역주문 (대행 구매) 운영 (`admin.proxy.*`)

가입하지 않은 판매처에서 팔리는 상품도 고객의 AI 비서가 살 수 있게, 게이트웨이가 판매 주체(`merchant_of_record`)가 되어 운영팀이 그 판매처에서 대신 삽니다.
목적은 두 가지입니다. 사용자가 등록한 상품을 바로 살 수 있게 하고, 대신 판 실적으로 그 판매처를 찾아가 가입을 권합니다.
스키마: `schemas/v0.2/admin.schema.json` (`proxy_order`, `proxy_source`, `proxy_store`, `admin.proxy.*`). 전송·인증·감사 로그는 [admin.md](admin.md)와 같습니다.

## 원칙

- **사람이 합니다.** 판매처 가격은 운영자가 판매처 페이지에서 직접 확인해 적고, 주문도 운영자가 판매처에서 직접 넣습니다.
  판매처 페이지를 자동으로 긁어 오거나(스크래핑) 자동으로 결제·주문하는 기능은 두지 않습니다. 판매처 약관과 법률 검토가 끝나기 전까지의 원칙입니다.
- **한 주문은 한 운영자가 맡습니다.** `assign` 한 운영자만 구매·취소·송장 입력을 할 수 있어 이중 구매를 막습니다.
- **증빙이 있어야 합니다.** 구매 기록에는 판매처 주문 번호와 영수증 참조(`receipt_ref`, 실서비스는 업로드한 파일 ID)가 필수입니다. 정산·세무 증빙입니다.
- **차액은 판매자 확보 비용입니다.** 판매처에 낸 금액(배송비 포함)이 고객 결제액보다 크면, 그 차액이 정책의 `proxy_cost_cap` 이내일 때만 게이트웨이가 부담하고 정산에서 `acquisition_cost`로 집계합니다. 한도를 넘으면 사지 않고(`PRICE_CHANGED`) 다른 판매처를 찾거나 취소합니다.

## 흐름

```
고객 결제(paid) ─▶ proxy_queued ──assign──▶ (운영자가 판매처에서 직접 구매) ──purchase──▶ proxy_purchased ──ship──▶ shipped ...
                        │
                        └──cancel(품절·가격 초과·주문 불가)──▶ cancelled ─▶ refunded (PG 에스크로 환불)
```

- `purchase_due` = 주문 시각 + `operational.proxy.purchase_sla_hours`(기본 24). 넘기면 대기열과 대시보드에 지연으로 표시합니다.
- 구매 후보(`candidates`)는 그 상품의 판매처 가격 기록 중 `available`인 것을 예상 구매비가 싼 순으로 보여 줍니다. 확인한 지 `operational.proxy.source_stale_hours`(기본 24)가 지나면 `stale`로 표시해 다시 확인하게 합니다.
- 구매하면 산 가격이 그 판매처의 최신 확인 가격이 되고, 에이전트가 보는 역주문 판매 조건의 재고 확인 시각(`stock.checked_at`)도 갱신됩니다.

## 메서드

| 메서드 | 역할 | 설명 |
| --- | --- | --- |
| `admin.proxy.queue` | | `status`가 `proxy_queued`(기본, 구매할 주문) 또는 `proxy_purchased`(송장 입력할 주문). 먼저 들어온 순. 구매 후보, 예상 차액, 부담 한도, 마감, 담당자 |
| `admin.proxy.assign` | proxy_ops | 주문을 맡음. 다른 운영자가 맡은 주문은 `PERMISSION_DENIED` |
| `admin.proxy.purchase` | proxy_ops | 판매처에서 산 결과: `source_id`, `actual_cost`(배송비 포함), `external_order_ref`, `receipt_ref`. 차액이 한도를 넘으면 `PRICE_CHANGED` |
| `admin.proxy.cancel` | proxy_ops | 대행 구매 불가로 취소·환불. `reason_code`: `out_of_stock`, `price_over_cap`, `store_unreachable`, `other` (+ `note`) |
| `admin.proxy.ship` | proxy_ops | 판매처에서 받은 송장 번호를 고객 주문에 넣음 → `shipped` |
| `admin.proxy.stores` | | 가입하지 않은 판매처 목록. 대신 판 건수·금액·확보 비용·상품 수·실수요(보유자 수). 대신 판 금액이 큰 곳부터 (가입 권유 우선순위) |
| `admin.proxy.source.upsert` | proxy_ops | 운영자가 확인한 판매처 가격(`item_price`, `shipping`, `available`). 새 판매처면 `store={name, url, contact}` |
| `admin.proxy.store.update` | proxy_ops | 가입 권유 진행: `lead_status`(`new` → `contacted` → `onboarding` → `joined`/`declined`), `note`. `joined`에는 가입한 `seller_id`가 필요 |

## 가입 권유로 이어지는 방법

1. 대신 판 실적이 쌓인 판매처부터 연락합니다 (`admin.proxy.stores`의 순서). "이 상품을 우리 사용자 N명이 갖고 있고, 지난달 M건을 대신 샀다"가 영업 자료입니다.
2. 가입하면 `joined`와 판매자 ID를 연결합니다. 그 판매자가 판매자 콘솔에서 판매 조건을 걸면 그 상품은 제휴 판매(`partner`)로 팔리고, 역주문 판매 조건은 운영팀이 내립니다.
3. 판매처별 `acquisition_cost` 합계가 그 판매자를 데려오는 데 든 비용입니다.

## 사람이 정해야 할 것 (구현 밖)

- 판매처 약관상 재판매·대행 구매 허용 여부, 통신판매업자로서 판매 책임, 표시 의무 (법률 검토).
- 운영팀 구매용 결제 수단(법인카드)과 증빙 보관 방법.
- `proxy_cost_cap`과 상품별·월별 확보 비용 예산.
