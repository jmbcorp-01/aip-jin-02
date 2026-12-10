# 서버 배포 (알파, 최소 구성)

서울 리전 Lightsail 서버 1대에 Docker로 올립니다.

| 주소 | 내용 |
| --- | --- |
| `https://api.noddot.app` | 게이트웨이: `/rpc`(사용자 앱), `/admin/rpc`, `/seller/rpc`, `/mcp`(에이전트용 MCP) |
| `https://app.noddot.app` | 사용자 앱 웹 |
| `https://admin.noddot.app` | 관제 콘솔 |
| `https://seller.noddot.app` | 판매자 콘솔 |
| `https://noddot.app` | `app`으로 이동 |

- `compose.yaml`: `api`(파이썬 게이트웨이, 같은 프로세스에 `/mcp`) + `caddy`(Let's Encrypt 인증서 자동, 웹 정적 파일).
- `lightsail-user-data.sh`: 첫 부팅 때 Docker 설치, `/opt/noddot` 준비, 스왑 2GB.
- `.github/workflows/deploy.yml`: `main`에 병합되면 웹 3개를 빌드하고 서버에 rsync 후 `docker compose up -d --build`.

## 저장소 설정

- 변수: `DEPLOY_HOST`(서버 고정 IP), `DEPLOY_DOMAIN`(`noddot.app`)
- 비밀: `DEPLOY_SSH_KEY`(서버 접속용 개인 키), `AIP_OPERATORS_JSON`, `AIP_SELLER_KEYS_JSON`

`AIP_OPERATORS_JSON`·`AIP_SELLER_KEYS_JSON`이 있으면 데모 고정 토큰(`demo-op-alice` 등)은 서버에서 쓸 수 없습니다.
형식은 `demo/mcp-server/aip_demo/seed.py`의 `OPERATORS`, `SELLER_KEYS`와 같습니다.

## DNS

`noddot.app`, `api`, `app`, `admin`, `seller` A 레코드를 서버 고정 IP로. `.app`은 HTTPS만 열리므로 인증서가 붙어야 보입니다.

## 한계 (알파)

- 데이터는 메모리에만 있습니다. 재시작·배포하면 데모 시나리오로 초기화됩니다. DB(RDS)·사진 저장소(S3)는 저장 계층을 붙일 때 추가합니다.
- 사용자 앱 `/rpc`는 아직 사용자 인증이 없습니다(데모 사용자 한 명). 외부 공개 전에 로그인이 필요합니다.
- 공개 `/mcp`에는 데모 조작 도구(`demo_*`)를 숨깁니다(`AIP_MCP_DEMO_CONTROLS=1`이면 노출).
