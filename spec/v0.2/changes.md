# v0.1 → v0.2 바뀐 점

MCP 데모 서버를 만들며 찾은 빈 곳과, 사용자 앱이 쓸 메서드를 반영했습니다.

| 구분 | 내용 |
| --- | --- |
| 추가 | 사용자 앱 메서드 12개: 상품 등록, 리워드 원장, 재구매 설정, 위임 관리, 구매 확인 응답, 구매 확정 ([methods.md](methods.md)) |
| 추가 | 스키마 `registration`, `reward-entry`, `mandate`, `confirmation`, `responses`(메서드별 응답 봉투) |
| 추가 | 오류 코드 `NOT_FOUND`, `IDEMPOTENCY_CONFLICT`, `ALREADY_REGISTERED`, `REGISTRATION_LIMIT_EXCEEDED`, 다음 행동 `retake_photo` |
| 추가 | 정책 설정값 `reward.claim_bonus`, `reward.pending_days`, `category_auto_approve_confidence`, `idempotency_ttl_hours` |
| 명확화 | 멱등성: 성공 응답만 저장, 실패 뒤 같은 키로 고쳐 재전송 가능 |
| 명확화 | 결제 즉시 거절 시 주문을 만들지 않고 홀드 유지. `failed`는 비동기 실패에만 |
| 명확화 | 역주문 손실 기준 = 실제 구매 금액(배송비 포함) − 고객 결제 총액 |
| 명확화 | 상품·주문 등이 없거나 남의 것이면 `NOT_FOUND` (v0.1은 `INVALID_REQUEST`) |
