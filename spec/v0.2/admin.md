# 관제 메서드 (`admin.*`)

운영팀이 관제 콘솔에서 부르는 메서드입니다. 에이전트·사용자·판매자에게는 노출하지 않습니다.
스키마: `schemas/v0.2/admin.schema.json` (`$defs`의 메서드 이름이 응답 봉투).

## 전송과 인증

- 엔드포인트: `POST /admin/rpc` (JSON-RPC 2.0). 사용자 앱의 `/rpc`와 나눕니다.
- 운영자 토큰: `Authorization: Bearer <token>`. 토큰이 없거나 틀리면 HTTP 401과 `PERMISSION_DENIED`.
- 운영자 로그인: `POST /auth/operator/login {operator_id, code}` (인증 앱 TOTP 6자리, RFC 6238 SHA1·30초, 앞뒤 30초 허용) → `{token: "nod_op_…", expires_in: 43200, operator}`. 같은 코드 재사용 불가, 15분에 5번 틀리면 15분 잠금(429). 메일·비밀번호는 쓰지 않음. `POST /auth/operator/logout`으로 끊음.
- 고정 토큰: 환경 변수 `AIP_OPERATORS_JSON`으로 넣은 토큰도 받음(처음 운영자를 만들 때, 다 옮긴 뒤 지움). 실서비스(`AIP_USER_AUTH=required`)에서는 데모 고정 토큰(`demo-op-*`, `demo-seller-*`)을 받지 않음.
- 역할: `reviewer`(검수·Claim·분쟁), `trust_safety`(어뷰징·긴급 차단), `policy_admin`(정책 제안·승인), `proxy_ops`(역주문 대행 구매, [proxy.md](proxy.md)). 조회는 로그인한 운영자 누구나.
- 모든 쓰기는 `idempotency_key`를 받고(키 범위: 운영자, 메서드, 키), 관제 감사 로그에 운영자·시각·대상·사유를 남깁니다.
- 거절·회수·차단·해제·분쟁 결정에는 사유(`reason` 또는 `note`)가 필수입니다.

## 메서드

| 메서드 | 역할 | 설명 |
| --- | --- | --- |
| `admin.me` | | 로그인한 운영자와 역할 |
| `admin.dashboard` | | 처리할 일 개수(검수, Claim, 어뷰징 사건, 분쟁, 승인 대기 정책, 차단, 지급 대기 리워드, 역주문 대기·지연, 확정할 제조사 후보)와 적용 중인 정책 |
| `admin.review.list` | | 등록 검수 대기열 (`status`, 기본 `pending_review`). 어뷰징 신호, 같은 GTIN 등록 수, 카탈로그 존재 여부 |
| `admin.review.decide` | reviewer | 승인(`title`·`brand`·`category` 수정 가능, 바코드 DB에 없는 상품·바코드 없는 상품은 필수) 또는 거절(`rejection_reason`). 바코드 없는 등록이 이미 있는 상품이면 `product_id`로 그 상품에 연결(리워드 없음). 바코드 없는 등록엔 이름이 비슷한 상품 `similar_products`를 보여 주고, 비슷한 상품이 있으면 새 상품 승인에 `confirm_new: true`가 필요. 등록자가 이미 등록한 비슷한 상품(`mine`)이 있으면 새 상품으로 승인할 수 없음(같은 제품 리워드 두 번 방지). 결과는 등록한 사람의 알림함으로 |
| `admin.review.flag` | reviewer | 검수 중 어뷰징이 의심되는 등록을 사건으로 보냄(`operator_flag` 신호, 사유 필수). 등록은 검수 대기로 남고 같은 기기 계정과 한 사건으로 묶임. 판매자 등록 요청은 안 됨 |
| `GET /admin/photo/{upload_ref}` | (운영자 토큰) | 검수할 때 사용자가 올린 사진 원본(EXIF 지운 JPEG)을 본다. 사진 저장소가 없는 데모 서버는 404 |
| `admin.claim.list` | | 판매 조건 신청(Claim) 목록. 판매자 지표, 서류, 신청 조건, 이미 걸린 조건 |
| `admin.claim.decide` | reviewer | 승인하면 판매 조건이 `active`가 되고 최초 등록자에게 `claim_bonus`. 거절은 사유 필수 |
| `admin.abuse.list` | | 어뷰징 사건: 신호가 있는 등록을 기기 단위로 묶음. 계정, 등록, 리워드, 대기 금액 |
| `admin.reward.revoke` | trust_safety | 계정들의 `pending` 리워드를 `revoked`로. 기본으로 그 계정들의 승인 등록을 실수요 신호(`verified_owners`)에서 뺌. 확정(`granted`)된 리워드는 대상 아님 |
| `admin.dispute.list` | | 분쟁 중 주문 |
| `admin.dispute.resolve` | reviewer | `refund`(PG 에스크로 환불 지시) 또는 `reject`(반품 거절, 정산 진행) |
| `admin.policy.list`, `admin.policy.get` | | 정책 버전과 상태, 지금 적용 중인 정책과의 차이(`changes`), 기간별 리워드 금액과 상태(`reward_periods`: past·active·scheduled) |
| `admin.policy.propose` | policy_admin | 새 버전 제안. 스키마 검증, 지난 시각 적용 금지, 리워드 기간 겹침 금지. 상태 `pending_approval` |
| `admin.policy.decide` | policy_admin | **제안자와 다른 운영자**만 승인·반려. 승인되면 `effective_from`부터 새 홀드에 적용 |
| `admin.settings.get` | | 관제 설정 값: 리워드 금액(`values`: 처음 등록 보너스 금액·개수, 최초 등록, 추가 등록 금액·구간, 초대 금액·최대 인원, 판매 나눔 bp·앱 표시 여부), 확인 기간(`pending_days`), 하루 등록 한도, 지금 정책 버전, 확인 중 리워드 건수·금액, 받는 방법(`payout`, 읽기 전용) |
| `admin.settings.update` | policy_admin | 위 값(`values`, `pending_days`)을 **한 사람이 바로** 바꿈(사유 필수, 범위 검사, 추가 등록 구간은 from ≤ to). 지금 정책을 복사한 새 버전(`…-sN`)이 지금부터 적용되고, 바꾼 항목마다 이전 → 이후가 감사 로그와 정책 메모에 남음. 이미 쌓인 리워드 금액은 그대로. `apply_to_pending`이면 확인 중 리워드의 지급일도 (적립일 + 새 기간)으로 다시 잡고, 이미 지났으면 바로 확정. 받는 방법(`payout`)·수수료는 여기서 못 바꾸고 정책 제안·승인으로만 |
| `admin.space.get` | | 우리 집 3D 공간의 분류→방 표: 지금 표(`map`), 서버 기본 표(`defaults`), 공간별로 고친 표인지(`custom`), 방 종류와 이름(`rooms`), 표에 없을 때 가는 방(`fallback`), 카탈로그에 있는 분류마다 제품 수와 집·사무실에서 들어가는 방(`categories[].home/office.room`, 맞은 키 `by`, null이면 기본 방) |
| `admin.space.update` | policy_admin | 한 공간(`preset`: home·office)의 표 전체(`map`: 분류 앞부분 → 방 종류)를 **한 사람이 바로** 바꿈. 가장 길게 맞는 분류가 이김. `reset`이면 기본 표로. 사유 필수, 새 정책 버전(`…-sN`) + 감사 로그 `space.update`(바뀐 줄 이전 → 이후). 사용자가 직접 옮긴 제품은 그대로 |
| `admin.content.get` | | 안내 글 전체: FAQ(+ 쓸 수 있는 자리 `faq_tokens`), 공지, 사업자 정보, 약관·방침 버전 목록과 최신 본문 |
| `admin.content.faq.save` | policy_admin | FAQ 목록을 통째로 바꿈(순서 그대로, 100개까지, 사유 필수) |
| `admin.content.notice.save` | policy_admin | 공지 쓰기(`notice_id` 없음) 또는 고치기. `pinned`면 앱에서 맨 위 "중요" |
| `admin.content.notice.delete` | policy_admin | 공지 내리기 |
| `admin.content.company.save` | policy_admin | 사업자 정보(상호·대표자·사업자등록번호·통신판매업 신고·주소·문의 메일) 바꾸기. 앱과 약관 웹 페이지 아래에 나옴 |
| `admin.content.doc.publish` | policy_admin | 이용약관·개인정보처리방침 새 버전(본문 HTML은 허용 태그만 남김, 바뀌는 내용 한 줄, 시행일). `notify`면 공지를 자동으로 올리고, 개정 전에 가입한 회원에게 앱 팝업(`legal.pending`). 지난 버전은 남고 웹(`/legal/<doc>?v=N`)에서 볼 수 있음 |
| `admin.block.list` | | 차단 기록 |
| `admin.block.create` | trust_safety | 긴급 차단 (아래 표). 즉시 효력 |
| `admin.block.lift` | trust_safety | 차단 해제. 차단 때 멈춘 판매 조건만 되살림 |
| `admin.audit.list` | | 관제 감사 로그 (최근 순, `limit` 최대 500) |
| `admin.catalog.search` | | 상품 조회. 필터(`query` 쉼표로 여러 개·바코드·이름·브랜드, `category` 앞부분 일치, `status`, `seller_count_max`, `min_owners`)와 정렬(`owners_desc`·`price_asc`·`title`·`recent`). `limit` 최대 200, `next_cursor`로 다음 페이지. 총 개수와 대분류별 개수(`categories`) |
| `admin.catalog.bulk` | reviewer (+ `suspend`는 trust_safety) | 여러 상품에 한 번에: `suspend`(상품 차단과 같음) 또는 `set_category`. 대상은 `product_ids` 또는 `filter`(조회와 같은 조건, 지금 걸린 전부) 중 하나, 최대 10,000개, 사유 필수. 결과는 작업(`job`): 요청·처리·건너뜀·실패와 이유 |
| `admin.job.list` | | 최근 일괄 작업 (`undoable`, 되돌렸으면 `status: undone`과 시각·운영자) |
| `admin.job.undo` | 원래 작업과 같은 역할 | 일괄 작업을 한 번 되돌림(사유 필수). 판매 중지는 그 작업이 건 차단만 풀고, 카테고리 변경은 그 뒤 또 바뀐 상품은 건너뜀. 결과 `restored`·`skipped` |
| `admin.catalog.export` | | 지금 필터에 걸린 상품을 CSV로(최대 10,000행, 사유 필수, 감사 로그 `catalog.export`). 데모는 CSV를 바로 돌려주고 실서비스는 백그라운드 작업이 내려받기 링크를 줌 |
| `admin.operator.list` | | OTP 운영자 목록(역할, 상태, 마지막 로그인) |
| `admin.operator.create` | policy_admin | 운영자 추가. 응답에 OTP 비밀값과 `otpauth_uri`(QR용)가 **한 번만** 나옴. 멱등 저장소에 남기지 않음 |
| `admin.operator.update` | policy_admin | 역할 변경·끄기(`status: disabled`, 세션 끊김)·켜기, 사유 필수. 자기 계정은 끄거나 관리 역할을 뺄 수 없음 |
| `admin.operator.reset_otp` | policy_admin | 새 OTP 비밀값 발급(휴대폰 교체 등), 기존 세션 끊김, 사유 필수 |
| `admin.seller.list` | | 판매자와 쓸 수 있는 API 키 수. `status`로 거르기(확인 대기 먼저). 스스로 가입한 판매자는 메일·사업자 정보·국세청 조회 결과 |
| `admin.seller.key.list` | | 판매자 API 키(앞자리, 이름표, 발급·마지막 사용·폐기 시각). 원문은 없음 |
| `admin.seller.key.issue` | policy_admin | 판매자 API 키(`nod_sk_…`) 발급. 원문은 응답에 한 번만, 서버는 해시만 저장 |
| `admin.seller.key.revoke` | policy_admin | 키 폐기(사유 필수). 즉시 그 키로 `/seller/rpc` 불가 |
| `admin.maker.candidates` | | 등록된 바코드를 회사별로 묶은 입점 제안 후보(가구 수 많은 순). 회사를 모르면 바코드 앞자리(GS1 회사 코드 추정, `prefix:`)로 묶음. `threshold`(환경 `AIP_MAKER_MIN_HOUSEHOLDS`, 기본 30) 이상이면 `threshold_met`. 사진 AI가 포장에서 읽은 제조원은 제품·묶음의 `photo_label`(확인 전 실마리, 묶음은 가장 많이 읽힌 회사). 이 메서드 자체는 외부를 부르지 않지만, **응답을 보낸 뒤** 기준을 넘었고 아직 안 찾아본 바코드(최대 20개)의 회사 찾기를 자동으로 돌린다(`admin.review.decide` 뒤에도). 확정·입점 제안은 사람이 |
| `admin.maker.lookup` | reviewer | 바코드(`gtins`)와 바코드 없는 브랜드 묶음(`brand_keys`, `brand:…`) 합쳐 1~20개의 회사 찾기: 저장된 결과 → 식약처(바코드는 I2570·C005, 바코드 없으면 I1250 품목보고번호, 또는 제품명 검색 결과가 포장의 제조원·판매원과 맞을 때만) → 구글 검색 Gemini(바코드 없으면 포장의 제품명·브랜드·판매원·제조원·고객센터·주소). 결과는 `estimated`, 근거(`evidence`) 없는 AI 답은 버림. 이미 찾은 것은 `force` 없이 다시 부르지 않음. 키가 없으면 `lookup_enabled: false` |
| `admin.maker.confirm` | reviewer | 묶음(`group_key`)의 회사·역할(`brand_owner`·`manufacturer`·`importer`·`distributor`)·연락처 확정, 사유 필수, 감사 로그 `maker.confirm`. 입점 제안 발송은 운영자가 직접(자동 발송 없음) |
| `admin.maker.invite` | reviewer | 확정한 묶음의 입점 제안 링크(30일)만 만들기(따라가기 없음). 관제 화면은 아래 `offer.*`를 씀 |
| `admin.maker.offer.preview` | — | 확정한 묶음의 제안 메일 자동 작성(제목·본문·통화 안내문·문자 문구, 가구 수·제품만), 연락처에서 뽑은 메일·전화, 보낼 수 있는지(`can_send`, `blocked_reason`), 지난 제안 |
| `admin.maker.offer.send` | reviewer | 운영자가 확인하고 누른 보내기. `channel: email`은 SES로 보냄, `manual`은 링크·안내문을 한 번만 돌려주고 "보냄"으로 기록(전화·업무폰 문자). 감사 로그 `maker.offer.send`. 수신 거부한 회사·주소는 `CONFLICT`, 링크가 살아 있는 동안 안 열렸고 7일 지났을 때만 한 번 더(최대 2번) |
| `admin.stats.usage` | — | 앱 사용 기록 통계 (`days` 1~90): 하루 사용자(가명 키), 등록 단계 전환(촬영 시작→사진→보냄→완료), 그만둔 곳, 바코드 인식 성공·실패, 화면별 본 횟수·머문 시간, 서버 응답 p50·p95와 실패 이유, 앱 오류 종류, OS·앱 버전. `retention`에 보관 기간·사진 현황 |
| `admin.stats.data` | — | 서버 데이터 통계 (`days` 1~365): 등록(상태·카테고리·가구별 등록 수·다시 살지), 상품, 리워드(종류·상태별 금액), 재구매, 주문, 연결된 비서, 판매자 |
| `admin.stats.regional` | — | 지역(`level` sido·sigungu)×카테고리 등록 수, 보유 가구 많은 제품, 요일·시간대. 사용자 `AIP_STATS_MIN_USERS`명(기본 5) 미만인 칸은 빼고 `hidden_cells`로 개수만 |
| `admin.stats.export` | policy_admin | 외부 제공용 CSV (지역·제품 단위, `admin.stats.regional`과 같은 기준). `reason` 필수, 감사 로그 `stats.export` |
| `admin.maker.offer.list` | — | 보낸 제안과 단계: `sent`(안 열림) → `opened`(링크 연 것만, 열람 픽셀 없음) → `joining` → `joined` → `selling`, 또는 `expired`·`opted_out`. 이번 달 보냄·열림·가입·판매 수 |
| `admin.seller.approve` | trust_safety | 스스로 가입한 판매자(`pending_review`) 확인 → `active`. 사유 필수, 감사 로그 `seller.approve` |
| `admin.billing.overview` | — | AI 비서 고객사 이용료: 그 달(`month` YYYY-MM, 기본 이번 달 KST) 고객사별 측정값과 청구서(이번 달·미확정은 `preview`, 확정본은 그대로), 고객사에 묶지 않은 비서 도메인(`unassigned`), 요금 설정. 과금 가구 = `reorder` 제공을 켠 채로 그 달 비서가 한 번 이상 도구를 부른 가구(가명, 수만). 호출 수 = 로그인 연결로 부른 도구 수 |
| `admin.billing.settings.update` | policy_admin | 요금 설정(`free_period`, `price_per_household`, `included_calls_per_household`, `overage_per_1000_calls`, `vat_bps`, `payment_days`). 무료 기간이 켜져 있으면 청구 0원(측정만). 사유 필수, 감사 로그 `billing.settings.update`. 확정한 청구서는 바뀌지 않음 |
| `admin.billing.customer.save` | policy_admin | 고객사 만들기·고치기(`customer_id` 없으면 새로): 상호, 사업자번호, 대표자, 주소, 담당 메일, 비서 도메인 목록(하위 도메인 포함, 다른 고객사와 겹치면 안 됨), 기업 계약 월 고정액·메모, 고객사별 무료 끝나는 날, `active`·`paused`. 사유 필수 |
| `admin.billing.invoice.issue` | policy_admin | 끝난 달의 청구서 확정: 숫자 고정, 번호 `NOD-YYYYMM-NNN`, 지급 기한. 고객사·달마다 하나(취소하면 다시). 사업자번호·대표자·메일 필요 |
| `admin.billing.invoice.paid` · `.void` · `.get` | policy_admin(조회는 누구나) | 입금 확인(입금일·메모), 취소(사유), 한 장 보기. 실결제·PG 없음 |
| `admin.billing.export` | policy_admin | 그 달 확정·입금 청구서(0원 제외) CSV, 세금계산서 발행 준비용. 감사 로그 `billing.export` |
| `admin.member.search` | — | 회원 목록: `q`(회원 키·전화 뒤 4자리), `status`(active·suspended·withdrawn·all, 기본 active), `provider`, `joined_days`, `signal`(any·shared_device·phone_unverified·many_rejected·reward_hold), `region`, `sort`(joined·active·approved·reward), `offset`·`limit`(최대 200). 전화는 뒤 4자리만, 이름·주소 없음 |
| `admin.member.get` | — | 회원 상세: 같은 기기 다른 계정(`related`), 리워드(한 제품 한 줄 합계 `rewards[].parts`), 등록, 로그인 수단·세션 수, 초대, 메모, 조치 기록 |
| `admin.member.hold` | trust_safety | 리워드 보류/해제(`hold`), 사유 필수. 보류 중·정지된 회원의 대기 리워드는 날짜가 지나도 지급 안 됨. 감사 로그 `member.hold`·`member.unhold` |
| `admin.member.suspend` | trust_safety | 여러 명 정지/해제. 한 명씩 긴급 차단(`user`)과 같은 기록 |
| `admin.member.note` | reviewer | 회원 메모 |
| `admin.member.export` | policy_admin | 지금 조건의 회원 CSV(최대 1만), 사유 필수, 감사 로그 `member.export` |
| `admin.company.list` | — | 제조사 관리: 확정한 회사(`company:…`)와 제안 없이 들어온 판매자(`seller:…`). 단계 `confirmed`→`sent`→`opened`→`joining`→`pending`(가입 확인 대기)→`selling`, `stopped`·`opted_out`. 다음 할 일·담당·마지막 연락. `stale_days`로 오래 연락 없는 곳 |
| `admin.company.get` | — | 회사 상세: 연결 제품(가구·판매가), 보낸 제안, 판매자(가입 확인은 `admin.seller.approve`), API 키, 메모, 기록 |
| `admin.company.owner` | reviewer | 담당 운영자 정하기 |
| `admin.company.note` | reviewer | 회사 메모 |
| `admin.company.pause` | trust_safety | 판매 멈춤/다시 켜기(사유 필수). 그 회사 판매자를 긴급 차단(`seller`)과 같은 기록으로 |
| `admin.proxy.*` | proxy_ops | 역주문 대기열, 맡기, 구매 기록, 취소, 송장, 판매처와 가입 권유 ([proxy.md](proxy.md)) |

## 긴급 차단 대상

| `target_type` | 효과 |
| --- | --- |
| `agent` | 그 에이전트의 모든 호출이 `AGENT_BLOCKED` |
| `seller` | 판매자의 `active` 판매 조건을 모두 `suspended`, 진행 중 홀드 해제, 새 Claim 신청은 `ACCOUNT_SUSPENDED` |
| `offer` | 그 판매 조건만 `suspended`, 진행 중 홀드 해제 |
| `product` | 상품 `catalog_status`가 `suspended`: 검색·조회에서 빠지고 살 수 없음 (리콜 등). 진행 중 홀드 해제 |
| `user` | 사용자 계정 정지: `registration.create`가 `ACCOUNT_SUSPENDED` |

이미 들어온 주문은 차단으로 바꾸지 않습니다. 취소·분쟁 절차로 처리합니다.

## 정책 버전 상태

```
pending_approval ─(다른 운영자 승인)─▶ scheduled ─(effective_from 도달)─▶ active ─(다음 버전 적용)─▶ superseded
        └─(반려, 사유 필수)─▶ rejected
```

- 승인되지 않은 버전은 어디에도 적용되지 않습니다.
- 주문은 홀드 때의 버전을 기록하므로, 정책이 바뀌어도 지난 주문의 정산은 바뀌지 않습니다 ([fee-policy.md](fee-policy.md)).

## 어뷰징 신호 (등록 처리 때 서버가 붙임)

| 신호 | 판정 | 결과 |
| --- | --- | --- |
| `duplicate_photo` | 다른 계정의 등록에 쓰인 사진과 사실상 같음 (지각 해시 거리 2 이하, 다시 올린 사진) | `rejected` (`duplicate_photo`) |
| `similar_photo` | 다른 계정 사진과 비슷하기만 함 (거리 3~6). 같은 제품을 비슷한 각도로 찍은 정직한 사진일 수 있음 | 거절하지 않고 `pending_review`. 반복 의심 횟수에 넣지 않고 콕 안내도 없음 |
| `gtin_burst` | 같은 GTIN을 `abuse.gtin_burst_window_hours` 안에 `abuse.gtin_burst_users` 이상의 계정이 등록 | `pending_review` |
| `shared_device` | 한 기기에 `abuse.shared_device_accounts` 이상의 계정 | 신호만 붙이고 처리는 계속 (사건으로 묶여 관제에 보임) |
| `gallery_photo` | 사진 중 `source: "gallery"`(앨범에서 고름)가 있음. 로그인 앱은 카메라가 안 되는 기기만 앨범을 연다 | 자동 승인하지 않고 `pending_review` (승인될 때 리워드). 사건은 만들지 않음 |
| `assist_photo` | 사진 중 `source: "assist"`가 있음. 사용자가 내 정보 › 접근성에서 "찍기 도움"을 켜고 앨범 사진으로 등록함 | `gallery_photo`와 같이 검수로. 하루 한도 `assist_daily_limit`(기본 20)를 따로 셈. 찍은 지 `assist_max_age_minutes`(기본 5분) 넘은 사진은 등록 단계에서 거절 |
| `assist_repeat` | 찍기 도움 사진이 이 회원이 전에 쓴 사진과 같음(사진 지문) | 거절하지 않고 "중복 의심"으로 표시해 검수자가 봄 |
| `repeat_suspect` | 이 회원의 최근 30일 등록 중 의심 신호(`duplicate_photo`·`assist_repeat`·`photo_not_product`)가 붙은 것이 `abuse_review_after`(기본 3, 0이면 끔)개 이상 | 자동 승인하지 않고 `pending_review`. 등록 결과에 `notice: "repeat_warning"`을 실어 앱에서 콕이 "리워드가 잠시 멈출 수 있어요"라고 안내. 계속되면 관제가 회원 관리에서 이용 제한 |
| `no_barcode` | 바코드 없이 앞면 사진만 (박스 없는 제품) | 자동 승인하지 않고 `pending_review`. 검수자가 사진을 보고 상품·브랜드를 확정하거나 기존 상품에 연결 (새 상품이면 승인될 때 리워드). 사건은 만들지 않음 |
| `operator_flag` | 검수자가 `admin.review.flag`로 보냄 | 사건으로 묶여 관제에 보임 |

기준값은 정책의 `operational.abuse`에 있고, 관제 콘솔에서 새 정책 버전으로 바꿉니다.
리워드는 `pending_days` 동안 대기하므로 그 사이에 회수할 수 있습니다.

## 대량 데이터

- 상품 조회는 필터로 먼저 좁히고 페이지로 나눠 받는다. 화면은 한 번에 50개를 그린다.
- 일괄 처리는 같은 `idempotency_key`로 다시 보내면 같은 작업 결과를 돌려준다. 이미 같은 상태인 상품은 건너뛴다(`skipped`).
- 상품마다 감사 로그가 남고, 작업 자체도 `catalog.bulk`로 남는다.
- 데모 서버에서 많은 상품으로 시험하려면 `AIP_DEMO_EXTRA_PRODUCTS=5000`처럼 합성 상품을 더한다(기본 0).
