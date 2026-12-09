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

## 구조

- `lib/api/aip_api.dart` — 스펙 v0.2 사용자 앱 메서드 인터페이스. 응답은 v0.2 응답 봉투 모양
- `lib/api/mock_gateway.dart` — 앱 안에서 도는 가짜 게이트웨이 (spec/v0.2/registration.md 판정 규칙, 정책 설정값)
- `lib/screens/` — 화면, `lib/ui/kit.dart` — 단계 화면 틀(`StepPage`)과 색
- `test/gateway_test.dart` — 판정 규칙과 첫 화면 테스트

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

- 바코드 실시간 스캔 (예: mobile_scanner), 사진 업로드와 `upload_ref` 발급
- 실제 게이트웨이용 JSON-RPC 클라이언트 (`AipApi` 구현 하나 추가)
- 플랫폼 폴더 커밋, 본인인증 연동
