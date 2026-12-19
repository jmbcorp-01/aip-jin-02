# 메서드

모든 메서드는 JSON-RPC 2.0 `method` 이름으로 호출합니다. 스키마는 `schemas/v0.2/`에 있습니다.

## 에이전트 메서드

| 메서드 | 쓰기 | 설명 | 입력 → 출력 |
| --- | --- | --- | --- |
| `catalog.search` | 아니요 | 자연어·필터로 상품 검색 | `query`, `filters`, `fields`, `cursor` → `Product[]`(대표 판매 조건 포함), `sponsored[]`, `next_cursor` |
| `catalog.get` | 아니요 | 상품 상세 | `product_id` 또는 `gtin`, `fields` → `Product` |
| `offers.list` | 아니요 | 한 상품의 판매 조건 목록 | `product_id`, `ship_to_region` → `Offer[]` |
| `mandate.check` | 아니요 | 확인 없이 살 수 있는 범위 조회 | `amount`, `category` → `MandateCheckResult` |
| `mandate.requestConfirmation` | 예 | 사용자 앱으로 구매 확인 요청 | `hold_id`, `message`, `idempotency_key` → `confirmation_id`, `status` |
| `mandate.getConfirmation` | 아니요 | 확인 요청 결과 조회 | `confirmation_id` → `status`(pending, approved, rejected, expired) |
| `hold.create` | 예 | 재고와 가격을 잠시 잡음 | `offer_id`, `quantity`, `idempotency_key` → `Hold` |
| `hold.release` | 예 | 홀드 해제 | `hold_id` → `Hold` |
| `order.create` | 예 | 홀드를 주문으로 전환하고 결제. 결제가 거절되면 주문을 만들지 않고 홀드를 유지 | `hold_id`, `shipping_address_ref`, `payment_ref`, `confirmation_id`(필요 시), `idempotency_key` → `Order` |
| `order.get` | 아니요 | 주문 상태 조회 | `order_id` → `Order` |
| `order.cancel` | 예 | 출고 전 취소 | `order_id`, `reason`, `idempotency_key` → `Order` |
| `order.requestReturn` | 예 | 반품 요청 | `order_id`, `reason`, `idempotency_key` → `Order` |
| `reorder.list` | 아니요 | 사용자의 재구매 목록 | `due_within_days` → `ReorderItem[]` |

### 흐름 예

1. `reorder.list` 또는 `catalog.search`로 후보를 찾는다.
2. `offers.list`로 총액·도착일·재고 확인 시각을 비교한다.
3. `hold.create`로 잡는다. 응답의 `expires_at` 안에 주문해야 한다.
4. `mandate.check`로 확인이 필요한지 본다. 필요하면 `mandate.requestConfirmation` 후 `mandate.getConfirmation`으로 결과를 확인한다.
5. `order.create`로 주문한다. 같은 `idempotency_key`로 다시 보내도 주문은 하나만 생긴다.
6. 이후 알림은 사용자 앱이 받는다. 에이전트는 필요할 때 `order.get`으로 조회한다.

## 판매자 메서드

판매자 API는 별도 인증을 쓰며 에이전트에게는 노출하지 않습니다.

| 메서드 | 설명 |
| --- | --- |
| `seller.offer.upsert` | 상품(GTIN)에 판매 조건(가격·재고·배송비·출고일)을 걸거나 수정 |
| `seller.offer.setStock` | 재고 수량만 빠르게 갱신 |
| `seller.order.list` | 받은 주문 목록 |
| `seller.order.ship` | 송장 등록 |
| `seller.return.respond` | 반품 요청 수락·거절 |

판매자는 상품 정보를 만들지 않습니다. 카탈로그에 없는 상품은 `seller.product.request`로 등록을 요청하고, 사용자 등록과 같은 검수를 거칩니다.

전체 판매자 메서드와 응답은 [seller.md](seller.md)에 있습니다 (조회 `seller.catalog.lookup`, 상태 `seller.offer.setStatus`, 정산 `seller.settlement.list` 추가).

## 사용자 앱 메서드 (v0.2 추가)

사용자 본인 토큰으로만 부릅니다. 에이전트에게는 노출하지 않습니다. 자세한 흐름은 [registration.md](registration.md).

| 메서드 | 쓰기 | 설명 | 입력 → 응답 봉투 |
| --- | --- | --- | --- |
| `registration.create` | 예 | 사진(앞면·바코드·라벨)과 바코드 번호로 상품 등록 | `images[]`, `barcode`(선택), `repurchase_intent`(선택), `idempotency_key` → `registration` |
| `registration.addPhotos` | 예 | `needs_photo`일 때 사진 추가 | `registration_id`, `images[]`, `idempotency_key` → `registration` |
| `registration.setIntent` | 예 | 등록한 뒤 "다 쓰면 다시 살지" 바꾸기. 승인된 등록이면 상품의 재구매 의향 비율도 고침. `rejected`는 불가 | `registration_id`, `repurchase_intent`(`yes`·`no`·`unknown`), `idempotency_key` → `registration` |
| `registration.get` | 아니요 | 등록 상태 | `registration_id` → `registration` |
| `registration.list` | 아니요 | 내 등록 목록 | `status`(선택), `cursor` → `registration.list` |
| `reward.ledger` | 아니요 | 리워드 잔액·대기액·내역 | `cursor` → `reward.ledger` |
| `reorder.setAuto` | 예 | 재구매 주기와 "떨어지면 비서가 주문" 켜기·끄기 | `product_id`, `auto_order`, `cycle_days`(선택) → `reorder.list` |
| `reorder.snooze` | 예 | "아직 남았어요": 오늘부터 `days`일 뒤로 미룸 (기본 7) | `product_id`, `days`(1~60) → `reorder.list` |
| `reorder.skipNext` | 예 | 비서 자동 주문 "이번엔 건너뛰기": 이번 떨어질 날에서 한 주기 뒤로 | `product_id` → `reorder.list` |
| `reorder.stop` | 예 | "이제 안 써요": 재구매 목록·알림에서 뺌, 자동 주문도 끔. 다시 사면 목록에 다시 들어옴 | `product_id` → `reorder.list` |
| `notify.prefs.get` | 아니요 | 알림 설정 (재구매·비서 주문 전·리워드·주문·광고, 알림 시간) | → `prefs`, `hours`, `quiet`, `push` |
| `notify.prefs.update` | 예 | 알림 설정 바꾸기. 광고(`marketing`)는 동의·철회 시각을 `marketing_agreed_at`에 남김 | `changes` → `notify.prefs.get`과 같음 |
| `notify.device.register` | 예 | 푸시 토큰 등록 (한 토큰은 한 계정, 계정당 5대) | `token`, `platform`(`ios`·`android`·`web`) → `registered`, `devices` |
| `notify.inbox.list` | 아니요 | 앱 알림함 (최근 100개, 새것 먼저) | → `items`, `unread` |
| `notify.inbox.read` | 예 | 읽음 표시. `ids`가 없으면 모두 | `ids`(선택) → `notify.inbox.list`와 같음 |
| `content.get` | 아니요 | 관제에서 고치는 안내 글: 자주 묻는 질문(답변의 `{pending_days}` 같은 자리는 지금 정책 값으로 채움), 공지사항(고정 글 먼저), 사업자 정보, 약관·방침 최신 버전 요약 | → `faq`, `notices`, `company`, `docs` |
| `legal.pending` | 아니요 | 알림을 켜고 개정한 약관·방침 중 가입 뒤에 나와 아직 확인하지 않은 최신 버전. 앱이 열릴 때 팝업으로 한 번 | → `items[]`(`doc`, `title`, `version`, `effective_at`, `summary`, `url`) |
| `legal.ack` | 예 | 팝업 확인 기록. 같은 문서의 그 버전 이하는 다시 안 뜸 | `doc`(terms\|privacy), `version` → `acked` |
| `celebrate.pending` | 아니요 | 승인 축하: 마지막으로 축하를 본 뒤 승인된 내 등록 묶음과 그 사이 쌓인 리워드(대기 포함). 처음 등록 보너스·레벨업이 끼면 `kind`=big. 오늘 전체 화면을 관제 설정 횟수만큼 봤으면 `full`=false(앱은 토스트). 관제에서 끄면 `enabled`=false | → `show`, `kind`(one\|many\|big), `full`, `count`, `first_count`, `items[]`(`registration_id`, `title`, `category`, `first`, `amount`), `more`, `total`, `available_from`, `bonus`, `level_up`, `as_of` |
| `celebrate.seen` | 예 | 축하를 봤다고 적음. `as_of`(pending이 준 시각) 뒤에 승인된 것은 다음에 보여 줌 | `as_of`, `full` → `seen` |
| `space.get` | 아니요 | 우리 집 3D 공간: 고른 공간(집·사무실), 방 배치, 제품을 옮긴 자리, 분류→방 표(관제 설정 `operational.space_map`이 기본값을 덮음) | → `space`(`preset`, `home`·`office`: `rooms[]`(`type`, `name`, `c`, `r`, `w`), `moves`{product_id: type}), `map`, `fallback` |
| `space.set` | 아니요 | 3D 화면에서 바꾼 공간 저장. 넘어온 것만 바꾼다. 공간 2~8개, 이름 1~8자, 겹침 금지 | `space`(`preset`, `home`, `office` 중 바꿀 것) → `space.get`과 같음 |
| `profile.region.get` | 아니요 | 내 동네(시·도, 시·군·구). 선택 항목, GPS 없음 | → `region`(없으면 null), `sido_list` |
| `profile.region.set` | 예 | 내 동네 고르기. `sido`가 없으면 지움. `sigungu`는 "강남구", "고양시 일산동구" 꼴만 | `sido`, `sigungu`(선택) → `profile.region.get`과 같음 |
| `auth.agents.share` | 예 | 연결한 AI 비서에게 주는 정보 항목별 켜고 끄기. 바꾼 시각(`changed_at`)을 동의·철회 기록으로 남김. 지금 항목: `reorder`(내 집 제품과 재구매 주기) | `grant_id`, `changes` → `grant_id`, `share` |
| `auth.agents.limits` | 예 | 연결한 AI 비서 하나의 한도 바꾸기(다시 연결하지 않아도 바로 적용). 선택지는 연결 화면과 같음: 한 번에 1·3·5·10만원, 한 달 5·10·30·50만원, 살 수 있는 것 household·health·beauty·appliance 중 1개 이상, 한 번에 ≤ 한 달 | `grant_id`, `per_order`?, `monthly`?, `categories`? → `agent` |
| `mandate.get` | 아니요 | 에이전트에게 준 위임 | `agent_id` → `mandate` |
| `mandate.update` | 예 | 건당·월 한도, 허용 카테고리, 만료일 변경 | `agent_id`, `per_order`, `monthly`, `allowed_categories`, `expires_at`, `idempotency_key` → `mandate` |
| `mandate.revoke` | 예 | 위임 철회. 이후 에이전트 호출은 `MANDATE_INVALID` | `agent_id` → `mandate` |
| `confirmation.list` | 아니요 | 대기 중인 구매 확인 요청 (기본 위임과 "nod.로 로그인"으로 연결한 모든 비서의 요청) | → `confirmation.list` |
| `confirmation.respond` | 예 | 구매 확인 승인·거절 | `confirmation_id`, `approve`, `idempotency_key` → `mandate.confirmation` |
| `order.confirmPurchase` | 예 | 구매 확정 (자동 확정 전) | `order_id`, `idempotency_key` → `order` |

## 응답 봉투 (v0.2 추가)

모든 성공 응답은 `{ "spec_version": "0.2", <키>: ... }` 모양입니다. 메서드별 키와 스키마는 `schemas/v0.2/responses.schema.json`의 `$defs`에 있습니다.

| 메서드 | 봉투 (`$defs` 이름) | 키 |
| --- | --- | --- |
| `catalog.search` | `catalog.search` | `results`, `sponsored`(모두 `sponsored: true`), `next_cursor`(없으면 `null`) |
| `catalog.get` | `catalog.get` | `product` |
| `offers.list` | `offers.list` | `offers` |
| `mandate.check` | `mandate.check` | `mandate` |
| `mandate.requestConfirmation`, `mandate.getConfirmation`, `confirmation.respond` | `mandate.confirmation` | `confirmation` |
| `hold.create`, `hold.release` | `hold` | `hold` |
| `order.*` | `order` | `order` |
| `reorder.list`, `reorder.setAuto`, `reorder.snooze`, `reorder.skipNext`, `reorder.stop` | `reorder.list` | `items` |

## 멱등성 (v0.2 명확화)

- 키 범위는 (호출자, 메서드, `idempotency_key`)입니다. 보관 기간은 정책의 `idempotency_ttl_hours`입니다.
- **성공한 응답만 저장합니다.** 같은 키로 다시 보내면 저장된 응답을 그대로 돌려줍니다.
- 실패한 요청은 아무 상태도 바꾸지 않았으므로 저장하지 않습니다. 같은 키로 입력을 고쳐 다시 보낼 수 있습니다. 예: `CONFIRMATION_REQUIRED`를 받은 뒤 같은 키에 `confirmation_id`를 붙여 `order.create`.
- 저장된 성공 응답이 있는 키로 다른 입력을 보내면 `IDEMPOTENCY_CONFLICT`입니다.

## 공통 규칙

- 금액은 정수 최소 단위(원화는 원)와 `currency`(ISO 4217)로 표현합니다.
- 시각은 RFC 3339(UTC 오프셋 포함)입니다.
- 모든 응답에는 `spec_version`이 들어갑니다.

## 재구매 알림 (v0.2 안에서)

- 서버가 사용자마다 하루 한 번, 정한 시간(기본 오전 9시, 8~20시 중 선택)에 모아서 보냅니다. 밤 9시부터 아침 8시(한국 시각)에는 보내지 않습니다.
- "곧 떨어져요": 자동 주문을 켜지 않은 제품이 떨어지기 3일 전부터, 그 주기에 한 번.
- "내일 비서가 주문해요": 자동 주문을 켠 제품이 내일 떨어질 때 한 번. 끄면 묻지 않고 주문합니다.
- 보내는 길: 앱 알림함(항상) + 푸시(서버에 `FIREBASE_SERVICE_ACCOUNT`가 있고 기기가 등록돼 있을 때). 푸시가 실패해도 알림함에는 남습니다.
- 할인·이벤트(광고)는 기본 꺼짐이고 따로 동의를 받습니다. 재구매·주문·리워드 알림은 서비스 안내라 기본 켜짐입니다.
- 탈퇴하면 알림 설정·기기·알림함을 지웁니다.

## 가족·친구 초대 (v0.2 안에서)

| 메서드 | 설명 |
| --- | --- |
| `invite.get` | 내 추천인 번호(6자리)·초대 링크(`https://app.noddot.app/i/{code}`)·초대한 사람 목록·남은 초대 수·추천인 번호를 넣을 수 있는지(`entry_open`, 가입 7일 안) |
| `invite.apply` | `{code, mode, share}`: 나를 초대한 사람과 연결. `mode`는 `parents`(부모님 집 같이 챙기기), `household`(같이 사는 가족 같은 목록), `reward_only`. 한 번만, 내 번호·서로 초대는 안 됨 |
| `family.list` | 연결된 가족과 서로 목록을 보여 주는지 (`they_share`, `i_share`) |
| `family.items` | `{link_id}`: 상대가 보여 주기로 한 재구매 목록. 제품 이름·주기·떨어질 날짜만 (주문·결제·리워드 없음) |
| `family.setShare` · `family.remove` | 내 목록 보여 주기 켜고 끄기, 연결 끊기 |
| `family.nudge` | `{link_id, product_id}`: "다시 살까요?"를 상대 알림함·푸시로 (제품마다 하루 한 번) |

`GET /invite/{code}`(로그인 없음): 초대 링크로 들어온 사람에게 보여 줄 초대한 사람 이름과 보상 금액. 없는 번호는 404.
`reward.ledger` 응답에 `program`(지금 적용되는 리워드 구성)과 `progress`(확인된 등록 수, 확인 중 수)가 더해졌습니다.

## 앱 사용 기록 (v0.2 안에서)

`POST /events` 본문 `{context, events: [{name, props}]}` (한 번에 50개까지). 응답 `{accepted, dropped}`.

- 허용 목록(`aip_demo/analytics.py`의 `EVENTS`, `CONTEXT`)에 있는 이벤트·속성만 저장하고 나머지는 버린다. 속성은 정해진 값·숫자·짧은 코드뿐이라 자유 입력 글자·사진·좌표를 넣을 자리가 없다.
- 시각은 서버 시계. 로그인 토큰이 있으면 서버가 만든 가명 키(`p_…`)를 붙이고, 없으면 앱을 켤 때마다 바뀌는 `context.session`만 남는다. 회원 번호·전화번호·기기 고유번호·광고 ID·IP·User-Agent는 저장하지 않는다.
- 탈퇴하면 가명 키와 회원의 연결을 지운다. 원본 기록은 `AIP_EVENTS_KEEP_DAYS`일(기본 180) 뒤 지운다.
- 이벤트: `app_open`, `app_background`, `screen_view`, `scan_start`, `photo_taken`, `barcode_read`, `registration_submit`, `registration_result`, `scan_abandon`, `reward_view`, `reorder_action`, `notify_open`, `region_set`, `api_call`, `app_error`.

에이전트(MCP) 쪽: 연결(OAuth)한 비서의 `reorder_list`는 사용자가 `reorder` 제공을 켠 경우에만 답하고, 꺼져 있으면 `PERMISSION_DENIED`. 이 기능 전에 맺은 연결은 그때 동의 화면에 "재구매 목록 보기"가 있었으므로 켜진 것으로 본다.
