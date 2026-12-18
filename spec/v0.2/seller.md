# 판매자 메서드 (`seller.*`)

판매자는 상품 정보를 만들지 않고 **판매 조건(가격·재고·배송)만 소유**합니다. 판매자 콘솔과 판매자 시스템 연동이 부릅니다.
스키마: `schemas/v0.2/seller.schema.json` (`$defs`의 메서드 이름이 응답 봉투).

## 전송과 인증

- 엔드포인트: `POST /seller/rpc` (JSON-RPC 2.0). 판매자 API 키를 `Authorization: Bearer <key>`로. 실서비스는 판매자별 발급 키 + OAuth.
- 키가 없거나 틀리면 HTTP 401과 `PERMISSION_DENIED`. 다른 판매자의 판매 조건·주문은 `NOT_FOUND`.
- 모든 쓰기는 `idempotency_key`를 받습니다 (키 범위: 판매자, 메서드, 키).
- 관제에서 판매자를 차단하면 쓰기는 모두 `ACCOUNT_SUSPENDED`. 조회는 됩니다.

## 가입과 로그인 (비밀번호 없음)

판매자는 스스로 가입합니다. 서버 `aip_demo/seller_signup.py`, 판매자 콘솔 `screens/join.dart`.

1. **제안 링크** (선택): 관제가 확정한 회사에 `admin.maker.invite`로 만든 `https://seller.<도메인>/?invite=nod_inv_…`(30일). `POST /auth/seller/invite {invite}` → 회사, 등록 가구 수, 제품별 등록·다시 살 가구 수(바코드 없는 제품은 `gtin` 빈 문자열 + `product_id`). 개인 정보 없음. 가입하면 `seller.me`의 `invited_gtins`·`invited_product_ids`로 이어짐.
2. **메일 링크**: `POST /auth/seller/start {email, invite?}` → 업무용 메일로 `?mail=nod_ml_…`(30분, 한 번). 가입·로그인 같은 답, 같은 메일은 1분에 한 번. 메일 발송은 SES(`AIP_MAIL_FROM`, `deploy/ses-aws.sh`). 메일이 없으면 로컬 데모만 응답에 `dev_link`, 실제 도메인 서버는 `MAIL_NOT_CONFIGURED`(503).
3. `POST /auth/seller/verify {token}` → `{stage: business|otp, ticket, email, invite?}`. 가입한 메일이면 `otp`.
4. **사업자 정보**: `POST /auth/seller/business {ticket, brn, company, ceo, cs_phone, mail_order_no?, agree_terms, agree_privacy}`. 사업자번호 검증 숫자 확인, 국세청 상태 조회(`NTS_SERVICE_KEY`, 공공데이터포털): 휴업·폐업·미등록이면 거절, 키가 없으면 운영자가 확인. 같은 사업자번호는 `CONFLICT`. → 인증 앱 비밀값(`otpauth_uri`).
5. **인증 앱**: `POST /auth/seller/otp {ticket, code}`. 가입 마무리면 판매자(`status: pending_review`)와 복구 코드 8개(한 번씩), 로그인이면 6자리 또는 복구 코드. 5번 틀리면 15분 잠김. → 세션 `nod_ss_…`(12시간)을 `/seller/rpc`의 Bearer로. `POST /auth/seller/logout`.
6. **운영자 확인**: 관제 `admin.seller.approve`(trust_safety, 사유 필수) 전에는 판매 조건을 걸 수 있지만 주문이 되지 않습니다(에이전트 검색·홀드에서 빠짐). `seller.me`에 `email`, `invited_gtins`, `invite_company`.

## 메서드

| 메서드 | 쓰기 | 설명 |
| --- | --- | --- |
| `seller.me` | | 판매자 정보, 상태, 신뢰 지표 |
| `seller.catalog.search` | | 이름·브랜드로 상품 찾기(`query` 2자 이상, `limit` 최대 50). 바코드 없는 제품(사진만으로 등록)도 나옴. 실제로 가진 가구 많은 순, 내가 건 상품 표시 |
| `seller.catalog.lookup` | | GTIN 또는 `product_id`(이름 검색에서 고른 것)로 상품 찾기. 바코드 없는 제품은 `gtin`이 빈 문자열. 상품 정보, 실수요(`verified_owners`, 재구매 의향), 시장(다른 조건 수, 최저 총액, 역주문만 있는지), 심사 필요 여부, 내 조건, 심사 중 신청, `options`(분류별 항목 표, AI 옵션 초안, 수요 신호, 내 판매 단위). 없으면 `found: false` |
| `seller.offer.upsert` | 예 | GTIN 또는 `product_id`에 `item_price`·`shipping`·`stock`·`ship_days` 걸기. 처음이면 Claim 신청: 정책의 `claim_review_categories`면 `pending_review`(관제 심사), 아니면 `live`. 이미 걸었으면 `updated`. 잡힌 홀드의 가격은 바뀌지 않음 |
| `seller.offer.saveUnits` | 예 | 옵션별 판매 단위 저장. `units`=[{`options`: {항목: 값}, `item_price`, `stock`, 선택 `gtin`·`active`}], 공통 `shipping`·`ship_days`. 분류의 필수 항목을 채운 판매 단위가 1개 이상이어야 함. 값은 표준 모양으로 맞춤(`0.5L`→`500ml`, `검정`→`블랙`). 처음이면 판매 단위 모두가 한 Claim으로 가고, 이미 팔면 옵션이 같은 단위는 고치고 새 단위는 더하며 목록에 없는 단위는 `paused`. 옵션 없이 팔던 조건은 첫 판매 단위로 이어 씀 |
| `seller.offer.setStock` | 예 | 전체 재고. 진행 중 홀드 수량보다 적게 할 수 없음 |
| `seller.offer.setStatus` | 예 | `active` ↔ `paused`. 관제가 `suspended`로 만든 조건은 되살릴 수 없음 |
| `seller.offer.list` | | 내 판매 조건(재고·홀드·판매 수)과 심사 중·반려된 신청 |
| `seller.product.request` | 예 | 카탈로그에 없는 상품 등록 요청 (GTIN 체크 숫자 검사). 사용자 등록과 같은 관제 검수를 거치고, 승인돼도 보유자 수·리워드에는 넣지 않음 |
| `seller.order.list` | | 내 주문 (`status` 선택). 배송지는 참조(`ship_to_ref`)만 주고 주소 원문은 주지 않음. 출고 기한, 반품 사유 |
| `seller.order.ship` | 예 | 결제된 주문에 택배사·송장 번호 → `shipped` |
| `seller.return.respond` | 예 | 반품 요청 수락(→ 환불) 또는 거절(사유 필수 → 관제 분쟁에서 운영팀이 중재, `admin.dispute.list`의 `seller_response`) |
| `seller.settlement.list` | | 정산된 주문의 총액, 수수료(주문이 기록한 정책 버전), 받은 금액, 합계 |
| `seller.home` | | 첫 화면: 오늘 할 일(출고·오늘 마감·반품 답변·재고 3개 이하), 판매 중·중지·심사 중 수, 이번 주 주문, 정산 합계, 수요가 있는데 아직 안 건 상품 5개 |
| `seller.bulk.check` | | 대량 등록 검사(저장 안 함). `rows`는 열을 맞춘 행(`row`, `gtin`, `item_price`, `shipping`, `stock`, 선택 `ship_min`·`ship_max`), 최대 10,000행. 행마다 막는 문제(`errors`, 칸 이름과 이유)와 확인만 하는 경고(`warnings`, 다른 판매자 최저가의 절반 미만), 할 일(`new`·`review`·`update`) |
| `seller.bulk.apply` | 예 | 문제없는 행만 건다(새 상품은 Claim, 심사 카테고리는 관제 심사, 이미 건 상품은 조건 변경). 문제 있는 행은 건너뛰고 작업 기록(`failed`)에 남김 |
| `seller.job.list` | | 내 대량 등록 기록 (최근 순) |

## 판매 조건 흐름

```
seller.catalog.lookup ─▶ seller.offer.upsert ─┬─(심사 카테고리 아님)─▶ active
                                               └─(심사 카테고리)─▶ Claim pending ─(관제 승인)─▶ active
                                                                              └─(관제 반려, 사유)─▶ rejected
active ⇄ paused (판매자)        active ─(관제 차단)─▶ suspended ─(관제 해제)─▶ active
```

판매 조건이 처음 `active`가 되면 그 상품의 최초 등록자에게 `claim_bonus`가 적립됩니다 ([registration.md](registration.md)).

## 옵션(판매 단위)

사용자는 "이 제품이 우리 집에 있다"까지만 올리고, 팔 수 있는 형태는 판매자가 만듭니다.

- **판매 단위 = 판매 조건(offer) 하나.** 옵션은 offer의 `variant`(`label`, `options`, 선택 `gtin`, `unit_price`)에 있고, 홀드·주문·재고는 지금처럼 offer 단위입니다. AI 비서는 `offers.list`에서 단위마다 조건을 보고, 상품의 `options`로 고를 수 있는 규격을 봅니다. `unit_price`는 총량(매수 × 묶음 수 등)으로 나눈 매당·100ml당 가격입니다.
- **항목은 분류마다 정해져 있습니다.** 화장지·물티슈 = 매수·묶음 수(팩), 세제·샴푸 = 용량·묶음 수, 화장품 = 용량, 건강식품 = 개수·1회 분량, 의류 = 색상·사이즈, 신발 = 색상·사이즈(mm), 가전 = 모델·색상, 그 밖 = 규격. 관제 `admin.options.*`에서 고칩니다. 판매자가 새로 만든 항목은 3곳 넘게 쓰면 관제에 승인 대기로 올라옵니다.
- **AI 초안**: `seller.catalog.lookup`의 `options.values`는 카탈로그 상품명·속성과 사용자 사진에서 읽은 상품명에서 뽑은 후보 값입니다(`source`: `title`·`attribute`·`photos`). 판매자가 확인해 저장한 값만 AI 비서에게 갑니다.
- **수요 신호**: 가진 가구, 파는 곳 수, 사진에서 읽힌 규격 분포, AI 비서가 이 상품을 찾을 때 쓴 검색 말(최근 30일, 3번 이상 나온 말만).
- 옵션으로 파는 상품은 `seller.offer.upsert`로 바꿀 수 없습니다(`saveUnits`를 씁니다). 옵션 없는 예전 조건은 '단일' 판매 단위로 봅니다.

## 대량 등록

- 엑셀(.xlsx)·CSV·붙여넣기를 앱이 표로 읽고 열을 맞춘다. 맞춘 설정은 열 이름 줄이 같은 다음 파일에 다시 쓴다.
- 값은 엑셀 서식 그대로 받아도 된다: `12,900`, `12900원`, `12900.0`, 배송비 `무료`(=0).
- 옵션 열(선택): `option1_name`·`option1_value`·`option2_name`·`option2_value`·`option_gtin`. 한 줄이 판매 단위 하나이고, 대표 바코드(`gtin`)가 같은 줄끼리 한 상품으로 묶는다. 옵션 값이 비거나 표준이 아니면 막고 `suggestions`(사진에서 읽은 값, 표준 사이즈 후보)를 준다. 표준으로 바꾼 값은 `notes`.
- 옵션 열이 없는 예전 5열 파일도 그대로 받는다. 분류의 필수 항목을 상품명에서 읽을 수 있으면 그 옵션의 판매 단위로, 못 읽으면 '단일'로 걸고 경고한다. 옵션별로 파는 상품에 옵션 없는 줄이 오면 막는다.
- 같은 바코드·같은 옵션이 파일에 두 번 있으면 두 행 모두 막는다. 카탈로그에 없는 바코드는 체크 숫자가 맞으면 "등록 요청"으로, 틀리면 "체크 숫자"로 알린다.
- 한 파일 최대 10,000행. 데모 서버는 바로 처리하고, 실서비스는 큐에서 나눠 처리한 뒤 알린다.
