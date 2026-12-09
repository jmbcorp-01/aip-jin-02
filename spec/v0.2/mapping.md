# MCP·UCP·ACP 대응

## MCP (우선 지원)

메서드 이름의 `.`을 `_`로 바꿔 같은 이름의 도구로 노출합니다. 입력·출력은 JSON Schema 그대로입니다.

| 이 규약 | MCP 도구 |
| --- | --- |
| `catalog.search` | `catalog_search` |
| `offers.list` | `offers_list` |
| `mandate.check` | `mandate_check` |
| `hold.create` | `hold_create` |
| `order.create` | `order_create` |
| `order.get` | `order_get` |
| `reorder.list` | `reorder_list` |

사용자 앱 메서드(`registration.*`, `reward.*`, `mandate.update` 등)는 MCP 도구로 노출하지 않습니다. 사용자 본인 토큰으로 부르는 앱 API입니다.

## UCP·ACP (지원 지역이 열리면)

2026년 12월 기준 두 표준의 체크아웃은 한국에서 열려 있지 않으므로, 역직구(해외 구매자)부터 적용합니다. 아래는 개념 대응이며 필드 단위 대응은 각 표준의 최신 스펙을 확인해 v0.2에서 정합니다.

| 이 규약의 개념 | UCP | ACP |
| --- | --- | --- |
| 카탈로그·판매 조건 | 탐색 매니페스트와 상품 피드 | 상품 피드 |
| 홀드 + 주문 | 체크아웃 세션 (홀드는 확장 제안 대상) | 체크아웃 세션 (홀드는 게이트웨이 내부 처리) |
| 위임 | AP2 호환 동의 증명 | 결제 위임 토큰 |
| 주문 조회 | 주문 관리 | 주문 웹훅 |
| 에스크로·역주문·실수요 신호 | 없음 (확장 제안 대상) | 없음 |
