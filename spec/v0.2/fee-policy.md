# 수수료 정책 (설정값)

수익 구조는 코드에 고정하지 않고, 관제 콘솔에서 바꾸는 **버전 있는 정책**으로 둡니다. 스키마: `schemas/v0.2/fee-policy.schema.json`.

## 항목

| 항목 (`type`) | 설명 | 기본 상태 |
| --- | --- | --- |
| `platform_fee` | 거래액 대비 플랫폼 수수료 | 켜짐 |
| `payment_fee` | 결제 대행 수수료. PG 등록 전까지 사용 불가 | 꺼짐 |
| `reward_fund` | 거래액 일부를 리워드 재원으로 적립 | 선택 |
| `subscription` | 판매자 부가서비스 구독 | 선택 |
| `ad` | 광고 노출 과금. 검색 결과와 분리, 표시 필수 | 선택 |
| `proxy_cost_cap` | 역주문 1건당 게이트웨이가 부담할 최대 손실 | 켜짐 |

## 조건

각 항목은 조건으로 범위를 좁힐 수 있습니다: 카테고리, 판매자 등급, 유입 채널(`mcp`, `ucp`, `acp`, `partner_api`), 국가, 기간, 신규 판매자 면제 기간.
여러 규칙이 겹치면 `priority`가 높은 규칙을 적용합니다.

## 버전과 적용 시점

- 정책은 `version`을 가지며, 승인 후 예약 시각부터 적용됩니다.
- 홀드를 만들 때의 정책 버전이 주문에 기록되고, 정산은 그 버전으로 계산합니다. 나중에 정책이 바뀌어도 지난 주문의 정산은 바뀌지 않습니다.
- v0.2 추가 설정값: `reward.claim_bonus`(판매자가 내 등록 상품에 판매 조건을 걸면 최초 등록자에게), `reward.pending_days`(지급 확정 대기), `category_auto_approve_confidence`(자동 분류 승인 기준), `idempotency_ttl_hours`.
- 리워드 금액·일일 한도·홀드 유지 시간·자동 확정 기간도 같은 방식의 설정값입니다 (`operational` 블록).
- 리워드 금액은 기간별로 다르게 둘 수 있습니다: `operational.reward.periods` = `[{name, from, until, amounts}]`. `amounts`에 넣을 수 있는 키는 `starter_bonus`, `first_registration`, `extra_registration`, `referral_bonus`(원), `sale_share_bps`(bps), `daily_registration_limit`(개). 기간 밖에는 버전의 기본값을 씁니다. 기간이 겹치거나 끝이 시작보다 앞서면 정책 등록이 거절됩니다(`INVALID_REQUEST`). 관제 콘솔 정책 버전 화면에서 기간을 넣고 미리 볼 수 있습니다.
