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
  AWS 권한은 GitHub OIDC 임시 역할(`noddot-github-deploy`), SSH는 Lightsail 임시 키, 토큰은 Secrets Manager(`noddot/alpha/app-tokens`). 저장해 둔 키가 없습니다.
- `bootstrap-aws.sh`: 처음 한 번, PC의 AWS SSO 로그인으로 역할·토큰 비밀·서버·고정 IP를 만듭니다.
- `domain-aws.sh`: noddot.app 가격 확인(`check`), 구매(`register`), DNS 연결(`dns`).
- `s3-aws.sh`: 사진 저장소(S3 버킷 + 사진 폴더만 쓰는 서버 전용 키)를 만들고 비밀에 넣습니다. 처음 한 번, PC에서.
- `db-aws.sh`: DB(Lightsail 관리형 PostgreSQL, 월 약 $15)를 만들고 접속 주소를 비밀에 넣습니다. 처음 한 번, PC에서.

## 저장

배포·재시작해도 데이터가 남습니다 (`demo/mcp-server/aip_demo/store.py`).

- DB가 있으면(비밀에 `AIP_DATABASE_URL`) PostgreSQL `gateway_snapshots` 표에 저장하고 최근 200개를 남깁니다. DB 자체는 매일 자동 백업.
- DB가 없으면 서버 디스크 볼륨의 `/data/state.pkl`에 저장합니다(직전 파일은 `.prev`).
- DB를 처음 붙이면, DB가 비어 있을 때 서버가 디스크 파일의 데이터를 DB로 옮깁니다.
- 바뀐 상태만 2초마다 저장하고, 멈추기 직전에 한 번 더 저장합니다.
- 저장된 상태를 읽을 수 없으면(코드가 상태 구조를 바꿨는데 변환이 없을 때) 서버가 뜨지 않습니다. 데이터를 덮어쓰지 않기 위해서입니다. 일부러 처음부터 시작하려면 `.env`에 `AIP_STATE_RESET=1`.
- 예전 상태로 되돌리기: DB에서 원하는 `gateway_snapshots` 행보다 새 행을 지우고 api를 다시 시작합니다.

## 사진

앱은 `POST https://api.noddot.app/upload`(본문=사진, JPEG·PNG·WebP, 최대 8MB)로 사진을 올리고 받은 `upload_ref`로 등록합니다.
서버는 위치정보(EXIF)를 지우고 긴 변 2000px JPEG로 다시 저장하며, 지각 해시로 다른 계정의 같은 사진을 잡습니다.
저장 위치는 비밀에 `AIP_PHOTO_BUCKET`이 있으면 S3, 없으면 서버 디스크 `/data/photos`. 사진을 받는 서버에서는 받지 않은 `upload_ref`로 등록할 수 없습니다.

## 사진 인식

`demo/mcp-server/aip_demo/vision.py`. 두 단계입니다.
1. **바코드 해독 (무료, 항상 켜짐)**: 서버가 사진 속 바코드를 zxing-cpp로 읽습니다. 이미 아는 상품이면 여기서 끝납니다.
2. **AI 글자 읽기 (유료, 키 있을 때)**: 처음 보는 제품이거나 바코드를 못 읽었을 때만 Claude가 상품명·브랜드·용량·카테고리를 읽습니다.
   비밀 `noddot/alpha/app-tokens-login`에 `ANTHROPIC_API_KEY`를 넣으면 다음 배포부터 켜집니다.

- 바코드 DB에 없는 새 상품은 읽은 값을 검수 화면에 채워 검수로 보냅니다. 사진만으로 자동 승인하지는 않습니다
  (정책 `photo_ai_auto_approve`, 기본 끔. `tools/gtin_eval`로 실제 사진 정확도를 잰 뒤에 켭니다).
- 키가 없거나 API가 실패하면 AI 없이 예전처럼 처리합니다. 켜졌는지는 `https://api.noddot.app/`의 `photo_ai`.
- 모델은 기본 `claude-haiku-5-5`(가장 쌈). 정확도가 모자라면 같은 비밀에 `AIP_VISION_MODEL=claude-sonnet-5-5`(또는 `claude-opus-5-5`). 끄려면 `AIP_VISION=off`.

## 로그인

사용자 앱은 네이버·카카오·애플·구글로 로그인합니다(`demo/mcp-server/aip_demo/auth.py`).
제공자 키는 AWS 콘솔에서 만든 비밀 `noddot/alpha/app-tokens-login`(키/값)에 넣습니다. 이 비밀에 키가 하나라도 있으면
배포할 때 `AIP_USER_AUTH=required`가 켜져 `/rpc`, `/upload`에 로그인이 필요해집니다(없으면 예전처럼 데모 사용자).
콜백 주소: `https://api.noddot.app/auth/{kakao,naver,google,apple}/callback`.
카카오 연결 끊기: 카카오 디벨로퍼스 콘솔의 연결 끊기 알림(웹훅) 주소에 `https://api.noddot.app/auth/kakao/unlink`.
웹훅(SET) 방식은 서명을 카카오 공개키로 검사하므로 추가 키가 필요 없고, 예전 콜백 방식이면 같은 비밀에 `KAKAO_ADMIN_KEY`(대표 어드민 키)를 넣습니다.
카카오가 유일한 로그인 방법이던 사용자는 탈퇴 처리되고, 다른 방법이 남아 있으면 카카오만 떼어 냅니다.
앱 "내 정보 > 탈퇴하기"(`auth.withdraw`)도 같은 탈퇴 처리를 하고, `KAKAO_ADMIN_KEY`가 있으면 카카오 연결도 끊습니다.
카카오·애플·구글 가입자는 문자 인증을 한 번 합니다(카카오 전화번호 동의항목은 쓰지 않음, 2026-12-15 결정). 문자는 솔라피(`SOLAPI_API_KEY`, `SOLAPI_API_SECRET`, `SOLAPI_SEND_NO`)를 먼저 쓰고, 없으면 NHN Cloud(`NHN_SMS_APP_KEY`, `NHN_SMS_SECRET_KEY`, `NHN_SMS_SEND_NO`)를 씁니다. 둘 다 없으면 문자를 보내지 않고 서버 로그에만 남깁니다.

## 토큰

운영자·판매자 토큰이 있으면 데모 고정 토큰(`demo-op-alice` 등)은 서버에서 쓸 수 없습니다.
값은 AWS 콘솔 Secrets Manager `noddot/alpha/app-tokens`에서 봅니다. 형식은 `demo/mcp-server/aip_demo/seed.py`의 `OPERATORS`, `SELLER_KEYS`와 같습니다.

## DNS

`noddot.app`, `api`, `app`, `admin`, `seller` A 레코드를 서버 고정 IP로. `.app`은 HTTPS만 열리므로 인증서가 붙어야 보입니다.

## 한계 (알파)

- 저장은 상태 전체를 한 덩어리로 쓰는 방식입니다. 서버 1대·베타 규모용이고, 데이터가 커지면(투자 후) 표 단위 저장으로 바꿉니다. 디스크에 저장한 사진은 S3로 자동으로 옮기지 않습니다(베타 전이라 데모 사진뿐).
- 지금 들어 있는 데이터는 데모 시나리오(데모 사용자·판매자·운영 사건)입니다. 실제 가입은 로그인 단계에서 붙습니다.
- 사용자 앱 `/rpc`는 아직 사용자 인증이 없습니다(데모 사용자 한 명). 외부 공개 전에 로그인이 필요합니다.
- 공개 `/mcp`에는 데모 조작 도구(`demo_*`)를 숨깁니다(`AIP_MCP_DEMO_CONTROLS=1`이면 노출).
