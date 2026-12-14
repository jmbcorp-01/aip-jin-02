# AI 비서 연결 (MCP OAuth)

Claude·ChatGPT 같은 AI 비서가 사용자 대신 `/mcp`에서 장을 보려면 사용자가 "nod.로 로그인"해서 그 비서를 연결해야 합니다. MCP 인증 규격(2026-07-28 개정, OAuth 2.1)을 따릅니다.

켜는 조건: 환경 변수 `AIP_AGENT_OAUTH=1`, 또는 사용자 로그인이 켜진 서버(`AIP_USER_AUTH=required`). 꺼져 있으면 지금처럼 인증 없이 데모 사용자로 동작합니다.

## 로그인 없이 쓰는 도구

`catalog_search`, `catalog_get`, `offers_list`. 나머지 도구(위임 확인·확인 요청·홀드·주문·재구매 목록)는 연결이 있어야 합니다.

## 흐름

1. 비서가 토큰 없이 연결 필요 도구를 부르면 `401`과
   `WWW-Authenticate: Bearer resource_metadata="{API}/.well-known/oauth-protected-resource/mcp", scope="shop"`.
2. 비서가 보호 자원 메타데이터(RFC 9728) → 인가 서버 메타데이터(`/.well-known/oauth-authorization-server`)를 읽습니다.
3. 클라이언트 등록: Client ID Metadata Document(https 주소 자체가 client_id, 서버가 그 JSON을 받아 이름·redirect_uris 확인) 또는 동적 등록 `POST /register`.
4. `GET /authorize` (PKCE S256 필수, `resource={API}/mcp`, scope `shop`) → nod. 동의 화면 `/oauth/consent`.
5. 사용자가 네이버·카카오·애플·구글로 로그인(휴대폰 확인 끝난 계정만)하고 이 비서의 한도를 정해 "허락"합니다.
   - 한 번에: 1만·3만(기본)·5만·10만 원
   - 한 달: 5만·10만(기본)·30만·50만 원
   - 살 수 있는 분류: 생활용품·건강식품(기본)·화장품·소형가전
6. `POST /token`으로 코드 교환. 액세스 토큰 1시간, 리프레시 토큰 30일이며 쓸 때마다 새로 발급(이전 것은 무효). 30일 동안 안 쓰면 연결이 만료됩니다.

## 연결마다 따로

연결(grant) 하나마다 자기 `agent_id`와 위임 한도(mandate)를 가집니다. 같은 사용자가 같은 비서를 다시 연결하면 새 연결을 만들지 않고 한도만 바꿉니다. 한도를 넘는 구매는 기존처럼 사용자 앱 확인 요청으로 갑니다.

## 사용자 앱 메서드

| 메서드 | 내용 |
| --- | --- |
| `auth.agents.list` | 연결된 비서 목록: `grant_id`, `client_name`, `client_host`, `connected_at`, `last_used_at`, `limits{per_order, monthly, categories}`, `spent_this_month`, `orders` |
| `auth.agents.revoke` | `grant_id`의 연결을 끊습니다. 그 연결의 모든 토큰이 바로 `invalid_token` |

탈퇴(`auth.withdraw`)하면 연결된 비서도 모두 끊깁니다.

## 보안

- 토큰은 해시만 저장. 동의 화면은 CSRF 값 확인, `X-Frame-Options: DENY`, CSP, `no-store`.
- Client ID 메타데이터 문서를 받을 때: https만, 사설·루프백·링크로컬 주소 차단(SSRF), 64KB·5초 제한, 문서의 `client_id`가 주소와 같아야 함.
- `/authorize`·`/token`·`/register`·`/revoke`·`/oauth/*`는 로그인과 같은 IP별 요청 한도.
