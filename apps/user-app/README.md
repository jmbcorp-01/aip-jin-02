# 사용자 앱 프로토타입: 사진 등록 · 리워드 · 비서 권한

집에 있는 제품을 사진과 바코드로 등록하고 리워드를 받는 모바일 웹 프로토타입입니다.
빌드 없이 `index.html`을 브라우저로 열면 동작합니다. 서버 없이 `mock-api.js`가 게이트웨이 역할을 흉내 냅니다.

## 화면과 흐름

1. **본인인증** — 1인 1계정. 인증 전에는 등록할 수 없습니다 (스펙 밖, `app_only.account.verify`).
2. **제품 등록** — 앞면 사진(필수) + 바코드 숫자(앱이 읽으면 자동). 카테고리는 묻지 않습니다.
3. **"다 쓰면 다시 살 건가요?"** — 등록 중 묻는 유일한 질문. `registration.create`의 `repurchase_intent`로 함께 보냅니다.
4. **결과** — 서버 상태별 화면
   - `approved` + 최초 등록자: `first_registration` 적립, 분할 지급 3단계(등록 → 판매자 연결 → 첫 거래) 안내
   - `approved` + 기존 상품: 리워드 없음, 보유자 수만 +1, 재구매 목록에 추가
   - `pending_review`: 분류 신뢰도가 기준 미달 → 운영 검수. 승인되면 리워드
   - `needs_photo`: 요청된 사진(바코드)을 찍어 `registration.addPhotos`
   - `rejected`: 중복 사진 등 이유 표시
   - 오류 `ALREADY_REGISTERED`, `REGISTRATION_LIMIT_EXCEEDED`는 토스트로 표시
5. **재구매 목록** — 주기와 "떨어지면 비서가 주문"을 `reorder.setAuto`로 변경
6. **리워드** — `reward.ledger`의 잔액·대기액·내역 (`pending` → `pending_days` 뒤 `granted`)
7. **비서 권한** — 건당·월 한도, 허용 카테고리, 처음 거래하는 판매처 확인, 권한 끊기(`mandate.revoke`), 구매 확인 요청 승인·거절(`confirmation.respond`). 비서가 쓴 메모는 표시를 붙입니다.

## 샘플 시나리오 (`mock-api.js`의 `VISION`)

| 샘플 | 결과 |
| --- | --- |
| 수분 크림 (8804444555566) | 새 상품, 신뢰도 0.96 → 바로 승인, 최초 등록 리워드 |
| 무선 청소기 | 바코드 없음 → `needs_photo` → 바코드 사진 추가 후 승인 (8805555666677) |
| 유산균 (8806666777788) | 신뢰도 0.62 → `pending_review` (운영 패널에서 기준을 0.6으로 낮추면 바로 승인) |
| 주방세제 (8800000000048) | 이미 카탈로그에 있음 → 승인, 리워드 없음 |
| 내가 찍은 사진 | 같은 사진을 두 번 올리면 `rejected: duplicate_photo` |

## 운영 패널 (화면 옆)

- 정책 설정값(`operational.reward.*`, `category_auto_approve_confidence`)을 바꾸면 앱 문구와 판정이 바로 바뀝니다.
- 시뮬레이션: 운영 검수 승인, 판매자 판매 조건 등록(`claim_bonus`), 첫 거래(`first_order_bonus`), 지급 대기 기간 경과.
- API 호출 로그: 매 호출의 입력과 v0.2 응답 봉투(`spec_version`)·오류(`error.data.reason`)를 보여 줍니다.

## 실제 서버로 바꿀 때

`mock-api.js`의 `call()`을 `POST /rpc` JSON-RPC 호출로 바꾸면 됩니다. 화면 코드는 메서드 이름과 응답 봉투만 씁니다.
데모 서버(`demo/mcp-server`)의 게이트웨이와 같은 메서드 이름입니다.

## 스펙에 올릴 질문

- `mandate.update` 입력 목록에 `first_purchase_from_seller_requires_confirmation`이 없습니다. 위임 스키마에는 있으므로 앱에서 바꿀 수 있게 입력에 넣을지 정해야 합니다.
- 본인인증(1인 1계정)과 사진 업로드(`upload_ref` 발급) 메서드가 v0.2에 없습니다. 앱 전용 API로 둘지 스펙에 넣을지 정해야 합니다.
- `reorder-item`에 카테고리가 없어 목록 화면은 등록 정보에서 가져옵니다.
