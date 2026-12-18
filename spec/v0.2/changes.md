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

## 관제 메서드 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | 관제 메서드 `admin.*` 18개와 `POST /admin/rpc`, 운영자 역할 ([admin.md](admin.md)), 스키마 `admin` |
| 추가 | 오류 코드 `ACCOUNT_SUSPENDED`(정지된 계정·판매자), `PERMISSION_DENIED`(운영자 역할 없음, 정책 자기 승인) |
| 추가 | 상품 `catalog_status: suspended` (긴급 차단) |
| 추가 | 정책 설정값 `operational.abuse`(다계정·기기 기준), `operational.claim_review_categories`(Claim 심사 카테고리) |
| 명확화 | 정책 버전은 제안 → 다른 운영자 승인 뒤에만 적용 |

## 판매자 메서드 정리 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `POST /seller/rpc`와 판매자 메서드 11개 ([seller.md](seller.md)), 스키마 `seller` |
| 추가 | `seller.catalog.lookup`(바코드로 상품·실수요·시장 조회), `seller.offer.setStatus`, `seller.offer.list`, `seller.settlement.list` |
| 명확화 | 판매자의 상품 등록 요청은 관제 검수를 거치고 보유자 수·리워드에 넣지 않음 |
| 명확화 | 판매자가 반품을 거절하면 관제 분쟁에서 운영팀이 중재 |

## 역주문 운영 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | 관제 메서드 `admin.proxy.*` 8개와 역할 `proxy_ops` ([proxy.md](proxy.md)) |
| 추가 | 정책 설정값 `operational.proxy.purchase_sla_hours`, `operational.proxy.source_stale_hours` |
| 추가 | 대시보드 `counts.proxy_queue`, `counts.proxy_overdue` |
| 명확화 | 역주문 차액은 손실이 아니라 판매자 확보 비용(`acquisition_cost`). 한도를 넘으면 사지 않음 (`PRICE_CHANGED`) |
| 명확화 | 판매처 가격 확인과 주문은 운영자가 직접 함. 스크래핑·자동 주문 없음 |


## 관제 대량 조회·일괄 처리 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `admin.catalog.search`(필터·정렬·커서 페이지, 총 개수·대분류 개수), `admin.catalog.bulk`(판매 중지·카테고리 변경, 고른 것 또는 필터 전부, 최대 10,000개), `admin.job.list` |
| 추가 | 데모 서버 합성 상품 옵션 `AIP_DEMO_EXTRA_PRODUCTS` (기본 0) |

## 판매자 홈·대량 등록 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `seller.home`, `seller.bulk.check`, `seller.bulk.apply`(최대 10,000행, 문제 행은 건너뜀), `seller.job.list` |

## 관제 어뷰징 보내기·내보내기·되돌리기 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `admin.review.flag`(신호 `operator_flag`), `admin.catalog.export`(CSV, 최대 10,000행), `admin.job.undo` |
| 변경 | 일괄 작업 기록에 `undoable`·`undone_at`·`undone_by`, 상태 `undone`, 종류 `export` |

## 제조사(입점 제안) 후보 추가 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `admin.maker.candidates`(회사별 등록 가구 수), `admin.maker.lookup`(식약처·구글 검색 Gemini로 회사 찾기, 최대 20개), `admin.maker.confirm`(운영자 확정, 사유 필수) |
| 추가 | 대시보드 `counts.makers_ready`(기준 가구 수를 넘었는데 아직 확정하지 않은 회사 묶음 수) |

## 판매자 스스로 가입 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `/auth/seller/{invite,start,verify,business,otp,logout}`: 메일 링크 + 인증 앱, 비밀번호 없음 ([seller.md](seller.md)) |
| 추가 | `admin.maker.invite`, `admin.seller.approve`, `admin.seller.list`의 `status` 거르기, 대시보드 `counts.sellers_pending` |
| 추가 | 판매자 `status: pending_review` (확인 전에는 주문 안 됨), `seller.me`의 `email`·`invited_gtins`·`invite_company` |

## AI 비서 연결 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `/mcp` OAuth 2.1: 보호 자원·인가 서버 메타데이터, Client ID Metadata Document·동적 등록, PKCE, scope `shop` ([agent-auth.md](agent-auth.md)) |
| 추가 | 사용자 앱 메서드 `auth.agents.list`, `auth.agents.revoke` |
| 변경 | 연결이 켜진 서버에서는 검색·상세·판매 조건 외 도구가 연결을 요구(`401` + `WWW-Authenticate`). 연결마다 따로 `agent_id`·위임 한도 |

## 입점 제안 보내기 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `admin.maker.offer.preview`, `admin.maker.offer.send`, `admin.maker.offer.list` ([admin.md](admin.md)) |
| 추가 | `GET/POST /offer/optout?t=` 수신 거부(GET은 확인 화면만, POST가 거부). 회사·주소 모두 막고 열린 제안 링크도 닫음 |
| 추가 | 제목 (광고) 표시 `AIP_OFFER_AD_LABEL`(기본 켜짐). 메일 수수료 문구는 지금 수수료 정책 값 |


## 재구매 알림 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | 사용자 앱 메서드 `reorder.snooze`, `reorder.skipNext`, `reorder.stop`, `notify.prefs.get`, `notify.prefs.update`, `notify.device.register`, `notify.inbox.list`, `notify.inbox.read` ([methods.md](methods.md#재구매-알림-v02-안에서)) |
| 명확화 | `reorder.list`는 "이제 안 써요"로 뺀 제품을 보여 주지 않고, 미룬 날짜(`snooze_until`)가 있으면 `due_at`에 반영 |


## 앱 사용 기록·통계·비서 제공 항목 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `POST /events` 앱 사용 기록 (허용 목록, 가명 키, 180일 보관) ([methods.md](methods.md#앱-사용-기록-v02-안에서)) |
| 추가 | 사용자 앱 메서드 `profile.region.get`, `profile.region.set`, `auth.agents.share` |
| 추가 | 관제 `admin.stats.usage`, `admin.stats.data`, `admin.stats.regional`, `admin.stats.export` ([admin.md](admin.md)) |
| 변경 | 에이전트 `reorder_list`: 연결한 사용자가 `reorder` 제공을 켠 경우에만 (새 연결은 기본 꺼짐) |
| 추가 | 원본 사진 자동 삭제: 등록 승인·반려 뒤 `AIP_PHOTO_KEEP_DAYS`일(기본 1), 등록에 안 쓴 사진은 24시간. 지문·인식 결과는 남김 |


## 새 리워드 구성·가족 초대·기간별 금액 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | 정책 설정값 `reward.starter_bonus`, `reward.extra_registration`, `reward.referral_bonus`, `reward.sale_share_bps`, `reward.payout`, `reward.periods`(기간별 금액) |
| 추가 | 리워드 종류 `starter_bonus`, `extra_registration`, `referral_bonus`, `sale_share` |
| 추가 | 사용자 앱 메서드 `invite.get`, `invite.apply`, `family.list`, `family.items`, `family.setShare`, `family.remove`, `family.nudge`, 공개 `GET /invite/{code}` ([methods.md](methods.md#가족친구-초대-v02-안에서)) |
| 추가 | 관제 `admin.policy.list`·`admin.policy.get` 버전마다 `reward_periods`(지남·진행 중·예정), 리워드 내역에 `policy_version`·`period` |
| 변경 | 데모 기본 금액: 최초 등록 150 → 500원, `claim_bonus`·`first_order_bonus` 0. 운영 서버는 운영자가 새 버전을 승인하기 전까지 지금 값을 씁니다 |


## AI 비서 고객사 이용료 (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | 관제 `admin.billing.overview`, `admin.billing.settings.update`, `admin.billing.customer.save`, `admin.billing.invoice.issue`·`paid`·`void`·`get`, `admin.billing.export` ([admin.md](admin.md)) |
| 추가 | 로그인 연결로 부른 `/mcp` 도구마다 그 달 비서 도메인별 호출 수와 쓴 가구(가명)를 셈. 기본은 무료 기간(측정만, 청구 0원) |

## 바코드 없이 사진만으로 제조사 찾기 (v0.2 안에서)

| 종류 | 내용 |
|---|---|
| 추가 | `admin.maker.lookup`에 `brand_keys`(바코드 없는 브랜드 묶음 `brand:…`). `gtins`는 선택이 됨(둘 합쳐 1~20개) |
| 추가 | 사진 인식이 포장의 판매원·수입원·품목보고번호·고객센터 번호·주소를 읽음(`photo_ai.package`, 상품 `package_label`) |
| 추가 | `admin.maker.candidates` 제품에 `package`, 묶음에 `contact_hint`(검색 AI가 찾은 회사 연락처, 확인 전). 바코드 없는 묶음도 찾은 회사(`estimated`)를 보여 주고 기준을 넘으면 자동으로 찾음 |
| 바뀜 | `photo_label`은 판매원이 보이면 판매원(보통 브랜드 주인), 없으면 제조원 |
| 추가 | 판매자 `seller.catalog.search`(이름·브랜드 검색, 바코드 없는 제품 포함), `seller.catalog.lookup`에 `product_id` |
| 추가 | 입점 제안 링크가 바코드 없는 제품도 담음(`product_id`), `seller.me`·관제 판매자에 `invited_product_ids` |
| 추가 | 관제 회원 관리 `admin.member.search`·`get`·`hold`·`suspend`·`note`·`export`, 제조사 관리 `admin.company.list`·`get`·`owner`·`note`·`pause` ([admin.md](admin.md)). 리워드 보류·정지 회원은 대기 리워드가 지급되지 않음 |

## 상품 옵션(판매 단위) (v0.2 안에서)

| 구분 | 내용 |
| --- | --- |
| 추가 | `seller.offer.saveUnits`: 옵션별 판매 단위. offer에 `variant`(옵션, 단위 가격), 상품에 `options` ([seller.md](seller.md)) |
| 추가 | `seller.catalog.lookup`의 `options`: 분류별 항목 표, AI 옵션 초안, 수요 신호(사진 규격·비서 검색 말) |
| 추가 | 대량 등록 옵션 열 `option1_name`~`option_gtin`, 행의 `variant`·`notes`·`suggestions`, 요약 `products`·`units` |
| 추가 | 관제 `admin.options.get`·`save`·`approve` (분류별 항목 표, 판매자가 만든 항목 승인) |
