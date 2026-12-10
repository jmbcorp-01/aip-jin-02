# MCP 데모 서버 (스펙 v0.2)

스펙 v0.2의 에이전트 메서드 13개와 사용자 앱 메서드(상품 등록·리워드·위임 관리)를 MCP 도구로 노출하는 게이트웨이 데모입니다.
Claude 같은 AI 비서를 붙여 상품 검색부터 홀드, 주문, 역주문, 정산까지 끝까지 써 볼 수 있습니다.
데이터는 메모리에만 있고, 실제 결제·배송은 일어나지 않습니다.

## 실행

```bash
cd demo/mcp-server
pip install -r requirements.txt

python -m aip_demo                                  # stdio (Claude Desktop 등)
python -m aip_demo --transport streamable-http      # http://127.0.0.1:8000/mcp
python -m aip_demo --no-demo-controls               # 스펙 도구 13개만 노출
```

Claude Desktop 설정 (`claude_desktop_config.json`):

```json
{
  "mcpServers": {
    "aip-demo": {
      "command": "python",
      "args": ["-m", "aip_demo"],
      "cwd": "<저장소 경로>/demo/mcp-server"
    }
  }
}
```

Claude Code: `claude mcp add aip-demo -- python -m aip_demo` (이 폴더에서 실행).

연결한 뒤 "재구매할 때 된 거 있으면 알아서 주문해 줘", "가습기 하나 사 줘" 처럼 말해 보면 됩니다.

## 끝까지 실행해 보기

```bash
python walkthrough.py
```

서버를 별도 프로세스로 띄우고 MCP 클라이언트로 다섯 가지 흐름을 실행해 결과를 마크다운으로 출력합니다.

1. 재구매 목록 → 역주문(가입 판매자가 없는 상품) → 운영팀 대행 구매 → 배송 → 자동 구매 확정 → 정산
2. 위임 한도(건당 5만 원)를 넘는 상품 → `CONFIRMATION_REQUIRED` → 사용자 앱 확인 → 주문
3. 재고 부족 → `OUT_OF_STOCK`과 대안 판매 조건
4. 광고(`sponsored`)가 자연 검색 결과와 분리되어 오는지
5. 사용자 상품 등록 → 자동 분류 → 최초 등록자 리워드 → 판매자 Claim 보너스 → 첫 판매 보너스, 신뢰도 낮으면 검수

## 도구

| 도구 | 스펙 메서드 | 쓰기 |
| --- | --- | --- |
| `catalog_search`, `catalog_get` | `catalog.search`, `catalog.get` | |
| `offers_list` | `offers.list` | |
| `mandate_check`, `mandate_requestConfirmation`, `mandate_getConfirmation` | `mandate.*` | 확인 요청만 |
| `hold_create`, `hold_release` | `hold.*` | 예 |
| `order_create`, `order_get`, `order_cancel`, `order_requestReturn` | `order.*` | 조회 빼고 예 |
| `reorder_list` | `reorder.list` | |

사용자 앱 메서드는 `app_*` 도구로 붙어 있습니다. 실제 서비스에서는 사용자 본인 토큰으로만 부르고 에이전트에게 노출하지 않습니다.

| 도구 | 스펙 메서드 |
| --- | --- |
| `app_registration_create`, `app_registration_addPhotos`, `app_registration_setIntent`, `app_registration_list` | `registration.*` |
| `app_reward_ledger` | `reward.ledger` |
| `app_reorder_setAuto` | `reorder.setAuto` |
| `app_mandate_get`, `app_mandate_update` | `mandate.get`, `mandate.update` |
| `app_confirmation_list`, `app_confirmation_respond` | `confirmation.*` |

데모 전용 도구(`demo_*`)는 판매자, 운영팀, 관제 콘솔이 할 일을 흉내 냅니다.

| 도구 | 흉내 내는 쪽 |
| --- | --- |
| `demo_review_registration` | 운영 검수 (분류 신뢰도가 낮은 등록 승인·거절) |
| `demo_seller_claim` | 판매자가 등록 상품에 판매 조건을 검 (`seller.offer.upsert`) |
| `demo_proxy_purchase` | 운영팀의 역주문 대행 구매 (손실은 정책 한도 안에서만 부담) |
| `demo_advance_order` | 송장 등록, 배송 완료, 구매 확정, 반품 처리 |
| `demo_advance_time` | 시간 경과 (홀드 만료, 자동 구매 확정, 리워드 지급 확정) |
| `demo_settlement` | 정산 내역 (주문에 기록된 정책 버전으로 계산) |
| `demo_admin_set_fee_policy` | 관제 콘솔의 수수료·운영 정책 변경 |

데모에는 사진 인식이 없습니다. 바코드 번호가 없으면 `needs_photo`가 되고, 바코드 DB(`seed.BARCODE_DB`)에 있는 새 상품만 자동 분류됩니다. 새 상품 바코드: `8804444555566`(핸드크림), `8805555666677`(주방세제), `8806666777788`(유산균, 신뢰도 낮아 검수행).

## 사용자 앱용 HTTP JSON-RPC

사용자 앱(apps/user_app_flutter)은 MCP가 아니라 스펙 그대로의 JSON-RPC `POST /rpc`를 부릅니다.

```bash
python -m aip_demo --transport rpc-http   # http://127.0.0.1:8080/rpc (HOST, PORT 환경 변수로 변경)
curl -s localhost:8080/rpc -d '{"jsonrpc":"2.0","id":1,"method":"reward.ledger"}'
```

- 메서드: spec/v0.2/methods.md "사용자 앱 메서드" 이름 그대로 (`registration.create`, `reward.ledger` 등)
- 오류: JSON-RPC `error` 객체, `error.data`에 이유 코드(`reason`)·재시도 여부·메시지
- 데모 전용: `demo.reviewRegistration`(검수 승인), `demo.sellerClaim`(판매 조건 걸기 → claim_bonus),
  `demo.firstOrder`(첫 거래 → first_order_bonus), `demo.agentAsksConfirmation`(비서의 구매 확인 요청),
  `demo.advanceTime`, `demo.policy`
- 데모라 사용자는 한 명이고 토큰 검사를 하지 않습니다. 웹 빌드에서 부를 수 있게 CORS를 모두 허용합니다.

## 관제 콘솔용 HTTP JSON-RPC

관제 콘솔(apps/admin_console_flutter)은 같은 서버의 `POST /admin/rpc`를 운영자 토큰과 함께 부릅니다 ([spec/v0.2/admin.md](../../spec/v0.2/admin.md)).

```bash
curl -s localhost:8080/admin/rpc -H 'Authorization: Bearer demo-op-alice' \
  -d '{"jsonrpc":"2.0","id":1,"method":"admin.dashboard"}'
```

- 데모 운영자: `demo-op-alice`(reviewer, trust_safety, policy_admin, proxy_ops), `demo-op-bob`(reviewer, policy_admin, proxy_ops), `demo-op-viewer`(조회만)
- 서버가 뜰 때 운영 시나리오(`seed.SCENARIO_*`)를 깔아 둡니다: 한 기기 세 계정의 같은 상품 등록, 바코드 DB에 없는 상품 등록,
  건강식품 판매 신청(Claim 심사), 깨진 크림 반품 요청(분쟁), 대행 구매를 기다리는 비타민D 역주문과 판매처 3곳의 확인 가격. 에이전트 데모 흐름에는 영향이 없습니다.
- 등록 때 어뷰징 신호(중복 사진, 단시간 다계정, 한 기기 다계정)를 붙이고, 판매 조건 신청은 정책의 `claim_review_categories`면 심사로 보냅니다.
- 역주문 대행 구매(`admin.proxy.*`, [spec/v0.2/proxy.md](../../spec/v0.2/proxy.md)): 운영자가 주문을 맡고 판매처에서 직접 산 뒤 금액·주문 번호·영수증을 기록합니다. 판매처 가격 자동 수집과 자동 주문은 없습니다.

## 판매자 콘솔용 HTTP JSON-RPC

판매자 콘솔(apps/seller_console_flutter)은 `POST /seller/rpc`를 판매자 API 키와 함께 부릅니다 ([spec/v0.2/seller.md](../../spec/v0.2/seller.md)).

```bash
curl -s localhost:8080/seller/rpc -H 'Authorization: Bearer demo-seller-newshop' \
  -d '{"jsonrpc":"2.0","id":1,"method":"seller.catalog.lookup","params":{"gtin":"8801111222233"}}'
```

데모 판매자 키: `demo-seller-newshop`, `demo-seller-beauty`, `demo-seller-gadget`. 시나리오 주문: 출고 대기 1건, 반품 요청 1건, 정산 완료 1건(모두 새로 온 생활용품점).

## 응답과 오류

- 성공: `structured_content`에 `{ "spec_version": "0.2", ... }`. 봉투 모양은 `schemas/v0.2/responses.schema.json`을 따릅니다.
- 실패: `is_error: true`, `structured_content.error`에 JSON-RPC 오류 객체 `{code, message, data}`. `data`는 `error.schema.json`을 따르며 `reason`, `retryable`, `next_actions`가 들어 있습니다.

## 데모 데이터 (`aip_demo/seed.py`)

| 상품 | 판매 조건 | 보여 주는 것 |
| --- | --- | --- |
| 수분 크림 | 제휴 2곳(1곳은 광고) + 역주문 | 가격 비교, 광고 분리, 신규 판매자 수수료 면제 |
| 약산성 샴푸 | 제휴(재고 1개) + 역주문 | 홀드로 이중 판매 방지, 품절 시 대안 |
| 비타민D | 역주문만 | 가입 판매자 없는 상품의 대행 구매 |
| 미니 가습기 | 제휴 59,000원 | 위임 한도 초과 확인, `seller_text` 프롬프트 인젝션 |
| 무선 이어폰 | 제휴(품절) | 위임 밖 카테고리 |

데모 사용자는 크림·샴푸·비타민D를 이미 등록해 두었고, 이 세 상품이 재구매 목록입니다.

수수료·운영 정책은 코드가 아니라 `aip_demo/fee-policy.demo.json`에 있고, 시작할 때 `fee-policy` 스키마로 검증합니다.

## 테스트

```bash
pip install -r requirements-dev.txt
pytest
```

모든 응답 객체를 저장소의 JSON Schema로 검증합니다.

## 스펙 반영

v0.1 데모에서 찾은 빈 곳 5개는 스펙 v0.2에 반영했습니다 ([spec/v0.2/changes.md](../../spec/v0.2/changes.md)).
