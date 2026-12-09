# MCP 데모 서버 (스펙 v0.1)

스펙 v0.1의 에이전트 메서드 13개를 MCP 도구로 노출하는 게이트웨이 데모입니다.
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

서버를 별도 프로세스로 띄우고 MCP 클라이언트로 네 가지 흐름을 실행해 결과를 마크다운으로 출력합니다.

1. 재구매 목록 → 역주문(가입 판매자가 없는 상품) → 운영팀 대행 구매 → 배송 → 자동 구매 확정 → 정산
2. 위임 한도(건당 5만 원)를 넘는 상품 → `CONFIRMATION_REQUIRED` → 사용자 앱 확인 → 주문
3. 재고 부족 → `OUT_OF_STOCK`과 대안 판매 조건
4. 광고(`sponsored`)가 자연 검색 결과와 분리되어 오는지

## 도구

| 도구 | 스펙 메서드 | 쓰기 |
| --- | --- | --- |
| `catalog_search`, `catalog_get` | `catalog.search`, `catalog.get` | |
| `offers_list` | `offers.list` | |
| `mandate_check`, `mandate_requestConfirmation`, `mandate_getConfirmation` | `mandate.*` | 확인 요청만 |
| `hold_create`, `hold_release` | `hold.*` | 예 |
| `order_create`, `order_get`, `order_cancel`, `order_requestReturn` | `order.*` | 조회 빼고 예 |
| `reorder_list` | `reorder.list` | |

데모 전용 도구(`demo_*`)는 사용자 앱, 판매자, 운영팀, 관제 콘솔이 할 일을 흉내 냅니다. 실제 서비스에서는 에이전트에게 노출하지 않습니다.

| 도구 | 흉내 내는 쪽 |
| --- | --- |
| `demo_user_respond` | 사용자 앱의 구매 확인 승인·거절 |
| `demo_proxy_purchase` | 운영팀의 역주문 대행 구매 (원가 상승 시 정책 한도 안에서만 부담) |
| `demo_advance_order` | 송장 등록, 배송 완료, 구매 확정, 반품 처리 |
| `demo_advance_time` | 시간 경과 (홀드 만료, 자동 구매 확정) |
| `demo_settlement` | 정산 내역 (주문에 기록된 정책 버전으로 계산) |
| `demo_admin_set_fee_policy` | 관제 콘솔의 수수료·운영 정책 변경 |

## 응답과 오류

- 성공: `structured_content`에 `{ "spec_version": "0.1", ... }`. 객체는 `schemas/v0.1/`을 따릅니다 (`hold`, `order`, `product`, `offers`, `mandate`, `items` 등으로 감쌈).
- 실패: `is_error: true`, `structured_content.error`에 JSON-RPC 오류 객체 `{code, message, data}`. `data`는 `error.schema.json`을 따르며 `reason`, `retryable`, `next_actions`가 들어 있습니다.

## 데모 데이터 (`aip_demo/seed.py`)

| 상품 | 판매 조건 | 보여 주는 것 |
| --- | --- | --- |
| 수분 크림 | 제휴 2곳(1곳은 광고) + 역주문 | 가격 비교, 광고 분리, 신규 판매자 수수료 면제 |
| 약산성 샴푸 | 제휴(재고 1개) + 역주문 | 홀드로 이중 판매 방지, 품절 시 대안 |
| 비타민D | 역주문만 | 가입 판매자 없는 상품의 대행 구매 |
| 미니 가습기 | 제휴 59,000원 | 위임 한도 초과 확인, `seller_text` 프롬프트 인젝션 |
| 무선 이어폰 | 제휴(품절) | 위임 밖 카테고리 |

수수료·운영 정책은 코드가 아니라 `aip_demo/fee-policy.demo.json`에 있고, 시작할 때 `fee-policy` 스키마로 검증합니다.

## 테스트

```bash
pip install -r requirements-dev.txt
pytest
```

모든 응답 객체를 저장소의 JSON Schema로 검증합니다.

## 구현하며 찾은 스펙 보완점 (v0.2 후보)

1. 오류 코드에 `NOT_FOUND`가 없습니다. 데모는 `INVALID_REQUEST`로 대신합니다.
2. "모든 응답에 `spec_version`" 규칙은 있지만 응답 봉투 모양(`{spec_version, hold}` 등)과 `mandate.requestConfirmation`·`getConfirmation`·`catalog.search`의 응답 스키마가 없습니다.
3. 멱등성 범위: 데모는 성공한 결과만 저장합니다. 그래서 `CONFIRMATION_REQUIRED` 뒤에 같은 키로 `confirmation_id`를 붙여 다시 보낼 수 있습니다. 스펙에 명시가 필요합니다.
4. 결제 거절 시 주문을 `failed`로 남길지, 홀드만 유지할지 정해야 합니다. 데모는 주문을 만들지 않고 홀드를 유지합니다.
5. 역주문 가격 변동의 기준: 데모는 "고객 결제 총액 대비 실제 구매 원가(배송비 포함)의 손실"을 `proxy_cost_cap`과 비교합니다.
