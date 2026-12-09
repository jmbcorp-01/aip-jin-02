# 관제 콘솔 (Flutter 웹)

운영팀이 쓰는 화면입니다. 데모 서버의 `POST /admin/rpc`(spec/v0.2/admin.md)를 부릅니다.

| 메뉴 | 하는 일 | 필요한 역할 |
| --- | --- | --- |
| 대시보드 | 처리할 일 개수, 지금 적용 중인 정책 | 누구나 |
| 등록 검수 | 바코드 DB에 없거나 분류 신뢰도가 낮거나 어뷰징 신호가 있는 등록을 승인(이름·카테고리 수정)·거절 | reviewer |
| Claim 심사 | 판매자가 심사 카테고리(정책의 `claim_review_categories`) 상품에 판매 조건을 걸겠다는 신청. 서류·판매자 지표·경쟁 조건을 보고 승인하면 바로 판매 시작, 최초 등록자에게 Claim 보너스 | reviewer |
| 리워드 어뷰징 | 같은 기기·같은 사진·단시간 다계정 등록을 한 사건으로 묶어 보여 줌. 대기 리워드 회수(실수요 신호에서도 제외), 계정 정지 | trust_safety |
| 분쟁 | 반품·분쟁 주문을 환불(PG 에스크로 환불 지시) 또는 거절 후 정산 | reviewer |
| 역주문 | 가입하지 않은 판매처 상품의 대행 구매. 주문을 맡고, 판매처에서 직접 산 뒤 금액·주문 번호·영수증 기록(부담 한도 넘으면 거부), 송장 입력, 못 사면 취소·환불. 판매처별 대신 판 실적과 가입 권유 단계 (spec/v0.2/proxy.md). 가격 확인과 주문은 사람이 함 | proxy_ops |
| 정책 버전 | 수수료·리워드·운영 설정값을 새 버전으로 제안 → **다른 운영자**가 승인 → 예약 시각부터 새 홀드에 적용. 지금 정책과 다른 점을 보여 줌 | policy_admin |
| 긴급 차단 | 에이전트·판매자·판매 조건·상품·사용자 계정을 즉시 차단·해제. 판매 중지 시 진행 중 홀드 해제 | trust_safety |
| 감사 로그 | 관제에서 한 모든 쓰기 (누가, 언제, 무엇을, 왜) | 누구나 |

결정에는 사유를 받고, 모든 쓰기는 `idempotency_key`로 보냅니다.

## 실행

```bash
# 1) 데모 서버 (저장소 루트에서)
cd demo/mcp-server && pip install -r requirements.txt
python -m aip_demo --transport rpc-http          # http://127.0.0.1:8080 (사용자 앱 /rpc, 관제 /admin/rpc)
# 2) 콘솔
cd apps/admin_console_flutter
flutter create --platforms=web --project-name aip_admin_console --org dev.aip .   # 처음 한 번 (web 폴더는 커밋하지 않음)
flutter run -d chrome                             # 다른 주소: --dart-define=AIP_ADMIN_URL=http://.../admin/rpc
```

데모 운영자 (실서비스는 사내 SSO): 운영자 A `demo-op-alice`(모든 역할), 운영자 B `demo-op-bob`(검수·정책·역주문), 조회 전용 `demo-op-viewer`.
정책 승인은 제안한 사람이 할 수 없으니 A로 제안하고 B로 로그인해 승인해 보세요.

서버가 처음 뜰 때 운영 시나리오가 깔려 있습니다: 한 기기를 쓰는 세 계정의 같은 상품 등록(어뷰징 사건, 검수 1건),
바코드 DB에 없는 상품 등록(검수 1건), 건강식품 판매 신청(Claim 1건), 깨진 크림 반품 요청(분쟁 1건).

## 서버 없이 보기

로그인 화면의 "서버 없이 샘플 데이터로 둘러보기"는 `assets/sample_responses.json`을 보여 줍니다. 저장은 되지 않습니다.
관제 메서드 응답이 바뀌면 `python tool/make_samples.py`로 다시 뽑습니다 (화면 테스트도 이 파일을 씁니다).

## 테스트

```bash
flutter test      # API 클라이언트, 화면 (샘플 데이터)
```
