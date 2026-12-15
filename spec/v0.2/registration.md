# 사용자 상품 등록과 리워드 (v0.2)

사용자가 집에 있는 상품을 사진으로 등록하면 카탈로그가 만들어지고, 등록 자체가 "실제로 산 사람이 있다"는 수요 신호가 됩니다. 등록한 상품은 그대로 그 사용자의 AI 비서 재구매 목록이 됩니다.

## 흐름

1. 사용자 앱이 앞면·바코드 사진을 찍습니다. 바코드는 앱에서 바로 읽어 `barcode`로 함께 보냅니다 (온디바이스).
2. `registration.create` → 상태 `processing`.
3. 서버가 바코드 DB와 카탈로그를 조회하고, 사진에서 상품명·브랜드·용량을 뽑고, 카테고리를 자동 분류합니다. 사용자는 카테고리를 고르지 않습니다.
   앱이 바코드를 못 보내면 서버가 사진 속 바코드를 먼저 해독합니다. AI 사진 인식(서버에 켜져 있을 때)은 처음 보는 제품이거나 바코드를 끝내 못 읽었을 때만 돕니다. 사진에서 읽은 바코드는 체크 숫자가 맞아야 쓰고,
   앱이 보낸 번호와 다르면 검수로 보냅니다. 사진에서 읽은 값만으로 만든 새 상품은 정책 `photo_ai_auto_approve`(기본 false)가 켜져야 자동 승인합니다.
4. 결과에 따라 상태가 바뀝니다.

| 경우 | 상태 | 리워드 |
| --- | --- | --- |
| GTIN이 승인된 카탈로그에 이미 있음 | `approved` (기존 상품에 연결) | 없음 (보유자 수만 +1) |
| 새 상품, 분류 신뢰도 ≥ `category_auto_approve_confidence` | `approved` (새 상품 생성, 최초 등록자) | `first_registration` 대기 |
| 새 상품, 신뢰도 미달 또는 속성 충돌 | `pending_review` (운영 검수) | 승인되면 `first_registration` 대기 |
| 바코드·앞면을 읽지 못함 | `needs_photo` + `requested_photos` | 없음 |
| 상품이 아님, 금지 카테고리, 중복 사진, 어뷰징 의심 | `rejected` + `rejection_reason` | 없음 |
| 처리 전에 회원 탈퇴 | `rejected` + `rejection_reason: account_withdrawn` | 없음 |

5. 승인되면 해당 상품의 `demand.verified_owners`가 1 늘고, 등록 시 받은 `repurchase_intent`가 재구매 의향 비율에 반영됩니다.
6. 상품이 사용자 재구매 목록에 `source: user_registered`로 들어갑니다. 주기는 카테고리 기본값에서 시작하고 `reorder.setAuto`로 바꿉니다.

## 리워드 규칙 (금액·한도는 모두 정책 설정값)

- **최초 등록자 한정.** 같은 GTIN을 처음 승인받은 사용자만 `first_registration`을 받습니다. 검수 대기 중인 같은 GTIN 등록이 여럿이면 먼저 제출한 등록이 우선합니다.
- **새 리워드 구성 (2026-12).** 기본값은 아래와 같고 모두 `operational.reward` 설정값입니다.
  - `starter_bonus`: 확인(승인)된 내 등록이 첫 10개를 채우면 한 번 5,000원.
  - `first_registration`: 아무도 안 올린 바코드를 처음 올린 사람에게 500원.
  - `extra_registration`: 11~20번째 등록 개당 50원. 20개 넘으면 등록만 됩니다.
  - `referral_bonus`: 초대받은 사람이 첫 10개를 마치면 두 사람 모두 2,000원. 한 단계만, 같은 기기·같은 휴대폰 번호는 제외, 한 사람당 5명까지, 추천인 번호는 가입 7일 안에만.
  - `sale_share_bps`: 내가 처음 올린 제품이 nod.에서 팔리면(구매 확정) 판매액의 0.5%.
  - `payout.bank_withdraw`(본인 확인 후 계좌 출금)와 `payout.in_app_spend`(앱 결제 차감)는 따로 켜는 스위치이고 기본 꺼짐입니다.
- **기간별 금액.** `reward.periods`에 `{name, from, until, amounts}`를 두면 그 기간에 생긴 적립은 `amounts` 값을 씁니다 (예: 출시 첫 2주 첫 10개 7,000원). 기간은 겹칠 수 없고, 정책 버전과 같이 제안 → 다른 운영자 승인 뒤에만 적용됩니다. 적립 한 건마다 그때의 `policy_version`과 `period`를 기록합니다.
- **옛 분할 지급.** `claim_bonus`(판매자가 그 상품에 판매 조건을 걸었을 때)와 `first_order_bonus`(그 상품이 처음 팔렸을 때)는 남아 있지만 새 구성에서는 0입니다.
- **지급 대기.** 모든 항목은 `pending`으로 생기고 `pending_days` 뒤 `granted`가 됩니다. 그 사이 어뷰징이 확인되면 `revoked`.
- **일일 한도.** 사용자별 하루 등록 수는 `daily_registration_limit`. 넘으면 `REGISTRATION_LIMIT_EXCEEDED`.
- 같은 사용자가 같은 상품을 다시 등록하면 `ALREADY_REGISTERED`.

## 어뷰징 대응

- 1인 1계정, 기기 식별, 사진 지각 해시로 중복·도용 사진 검사
- 같은 GTIN을 짧은 시간에 여러 계정이 등록하면 검수로 보냄
- 이상 패턴 등록은 수요 신호(`verified_owners`)에서도 뺍니다

## 인식 정확도 검증

자동 승인 기준값(`category_auto_approve_confidence`)은 감으로 정하지 않습니다. 정답이 달린 실제 사진 묶음으로 인식기를 채점해
틀린 자동 승인 비율과 검수 부담을 보고 정합니다. 하네스와 사진 묶음 만드는 방법: [tools/gtin_eval](../../tools/gtin_eval/README.md).

