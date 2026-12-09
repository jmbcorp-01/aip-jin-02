# 사용자 앱 (Flutter)

집에 있는 제품을 찍어 등록하고 리워드를 받는 앱의 프로토타입입니다. 한 화면에 한 가지 동작만 둡니다.

## 흐름

| 화면 | 사용자가 하는 일 |
| --- | --- |
| 시작 | "시작하기" |
| 휴대폰 번호 | 번호 입력 → 인증 (1인 1계정) |
| 홈 | 받은 리워드 확인, "제품 찍고 150원 받기" |
| 등록 1/2 | 제품 앞면 찍기 |
| 등록 2/2 | "다 쓰면 다시 살 건가요?" 네 / 아니요 |
| 확인 중 | 기다림 (서버가 중복·카테고리 판정) |
| 결과 | 적립됨 / 등록됨(리워드 없음) / 확인 중 / 바코드 사진 추가 / 거절 중 하나, 버튼 하나 |
| 재구매 | 목록 → 제품 하나 눌러 주기와 "떨어지면 비서가 주문" |
| 내 정보 | 리워드 내역, 비서 결제 한도(한 번에·한 달, 더 보기에 카테고리·권한 끊기), 데모 도구 |
| 비서 확인 요청 | 홈 카드 → "사도 돼요" / "안 살래요" |

카테고리는 사용자에게 묻지 않습니다 (스펙 v0.2: 신뢰도 미달이면 운영 검수).

## 서버에 연결하기

앱은 두 방식으로 돕니다.

- **앱 안 데모 (기본)**: 서버 없이 `MockGateway`가 판정합니다.
- **실제 서버**: 주소를 주면 `RpcGateway`가 JSON-RPC `POST /rpc`를 부릅니다.

```bash
# 1) 데모 서버 (저장소 루트에서)
cd demo/mcp-server && pip install -r requirements.txt
python -m aip_demo --transport rpc-http          # http://127.0.0.1:8080/rpc
# 2) 앱
cd apps/user_app_flutter
flutter run -d chrome --dart-define=AIP_GATEWAY_URL=http://127.0.0.1:8080/rpc
# 안드로이드 에뮬레이터에서는 http://10.0.2.2:8080/rpc
```

샘플 사진 4개는 데모 서버의 바코드와 맞춰 두었습니다: 핸드크림(새 상품, 바로 승인), 주방세제(바코드 사진 필요),
유산균(검수행), 미니 가습기(다른 사람이 먼저 등록). 내 정보 → 데모 도구에서 운영 검수 승인, 판매자 연결,
첫 거래, 비서 확인 요청, 시간 경과를 서버에 실제로 일으킬 수 있습니다.

## 바코드 읽기

- 앞면 사진을 찍으면 휴대폰에서 바로 사진 속 바코드를 읽어 함께 보냅니다 (안드로이드·iOS, `mobile_scanner`). 웹에서는 사진 속 바코드를 읽지 않습니다.
- 서버가 바코드를 더 달라고 하면(`needs_photo`) 카메라로 비추는 화면이 열리고, 읽히는 순간 닫힙니다. 카메라를 못 쓰면 "숫자로 적을게요".
- 읽힌 번호는 GTIN 체크 숫자를 검사해 잘못 읽힌 값은 버립니다. (데모 서버의 가짜 바코드 일부는 체크 숫자가 맞지 않아 직접 적을 때만 씁니다.)
- iOS에서는 `ios/Runner/Info.plist`에 `NSCameraUsageDescription`(예: "제품과 바코드를 찍으려고 카메라를 써요")를 넣어야 합니다.

## 구조

- `lib/api/aip_api.dart` — 스펙 v0.2 사용자 앱 메서드 인터페이스(비동기). 응답은 v0.2 응답 봉투 모양
- `lib/api/rpc_gateway.dart` — 서버용 JSON-RPC 클라이언트
- `lib/api/mock_gateway.dart` — 앱 안 가짜 게이트웨이 (데모 서버와 같은 판정 규칙·바코드)
- `lib/barcode.dart` — 바코드 읽기(사진·실시간)와 GTIN 체크 숫자 검사
- `lib/samples.dart` — 데모 샘플 사진과 그 사진에서 읽히는 바코드
- `lib/screens/` — 화면, `lib/ui/kit.dart` — 단계 화면 틀(`StepPage`)과 색
- `test/gateway_test.dart` — 판정 규칙, JSON-RPC 클라이언트, 첫 화면 테스트

## 실행

```bash
cd apps/user_app_flutter
flutter create --platforms=web,android,ios --project-name aip_user_app --org dev.aip .   # 처음 한 번 (플랫폼 폴더 생성)
rm -f test/widget_test.dart                                                           # 기본 예제 테스트 제거
flutter run            # 연결된 휴대폰 또는 크롬
flutter test
```

CI(`user-app-flutter` 작업)는 분석, 테스트, 웹 빌드를 하고 빌드 결과를 `user-app-web` 아티팩트로 올립니다.

## 다음에 할 일

- 사진 업로드와 `upload_ref` 발급 메서드 (스펙에 없음)
- 사용자 토큰 인증, 본인인증 연동 (지금은 앱 안에서만 확인)
- 플랫폼 폴더 커밋
