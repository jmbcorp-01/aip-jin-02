# 오류 모델

JSON-RPC `error` 객체의 `data`에 다음을 넣습니다. 스키마: `schemas/v0.2/error.schema.json`.

```json
{
  "reason": "OUT_OF_STOCK",
  "retryable": false,
  "message": "선택한 판매 조건의 재고가 없습니다.",
  "next_actions": [
    { "type": "choose_alternative", "offer_ids": ["off_01H...", "off_01J..."] }
  ]
}
```

## 이유 코드

| 코드 | 의미 | 다음 행동 예 |
| --- | --- | --- |
| `OUT_OF_STOCK` | 재고 없음 | `choose_alternative` |
| `PRICE_CHANGED` | 홀드 이후 가격 변동 (역주문 등) | `re_hold` |
| `HOLD_EXPIRED` | 홀드 만료 | `re_hold` |
| `HOLD_LIMIT_EXCEEDED` | 동시 홀드 한도 초과 | `release_holds` |
| `CONFIRMATION_REQUIRED` | 위임 범위를 넘음 | `request_user_confirmation` |
| `CONFIRMATION_REJECTED` | 사용자가 거절 | 없음 |
| `MANDATE_INVALID` | 위임 만료·철회 | `reconnect_user` |
| `PAYMENT_DECLINED` | 결제 거절 | `request_user_confirmation` |
| `NOT_CANCELLABLE` | 이미 출고됨 | `request_return` |
| `RATE_LIMITED` | 호출 한도 초과 | `retry_after` (초) |
| `AGENT_BLOCKED` | 관제에서 차단된 에이전트 | 없음 |
| `INVALID_REQUEST` | 입력 오류, 또는 현재 상태에서 할 수 없는 요청 | 없음 |
| `NOT_FOUND` | 상품·판매 조건·홀드·주문 등이 없거나 호출자 것이 아님 (v0.2) | 없음 |
| `IDEMPOTENCY_CONFLICT` | 같은 키로 이미 성공한 다른 요청이 있음 (v0.2) | 새 키로 다시 |
| `ALREADY_REGISTERED` | 같은 사용자가 같은 상품을 이미 등록함 (v0.2, 사용자 앱) | 없음 |
| `REGISTRATION_LIMIT_EXCEEDED` | 일일 등록 한도 초과 (v0.2, 사용자 앱) | `retry_after` |

- 사진을 읽지 못한 등록은 오류가 아니라 `needs_photo` 상태로 돌려주고, 필요한 사진 종류를 `requested_photos`에 담습니다. 바코드는 선택이라 앞면 사진만 있으면 `needs_photo`가 아니라 검수(`pending_review`)로 갑니다.
- `retryable`이 `true`면 같은 `idempotency_key`로 다시 보내도 안전합니다.
