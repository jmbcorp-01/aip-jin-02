# 판매자 콘솔 (Flutter 웹)

판매자는 상품 정보를 만들지 않습니다. 산 사람들이 등록한 카탈로그에서 **바코드로 상품을 찾아 가격·재고·배송만** 겁니다.
데모 서버의 `POST /seller/rpc`(spec/v0.2/seller.md)를 판매자 API 키로 부릅니다. 넓은 화면은 왼쪽 메뉴, 휴대폰은 아래 탭입니다.

| 메뉴 | 하는 일 |
| --- | --- |
| 상품 걸기 | 바코드 입력 → 상품 정보, 실제로 가진 사람 수와 재구매 의향, 지금 파는 곳과 최저 총액 → 가격·배송비·재고·도착일 입력. 심사 카테고리(건강식품 등)는 운영팀 확인 뒤 판매. 카탈로그에 없으면 등록 요청 |
| 내 판매 조건 | 재고 수정(비서가 잡아 둔 수량보다 적게는 불가), 잠시 멈춤·다시 판매, 심사 신청 상태 |
| 주문·출고 | 결제된 주문에 송장 등록. 배송지는 참조만 보임(개인정보 최소화) |
| 반품 | 수락하면 환불, 거절하면 사유와 함께 운영팀 중재 |
| 정산 | 주문마다 결제 총액, 수수료(주문 때 정책 버전 기준), 받은 금액 |

## 실행

```bash
cd demo/mcp-server && python -m aip_demo --transport rpc-http     # http://127.0.0.1:8080
cd apps/seller_console_flutter
flutter create --platforms=web --project-name aip_seller_console --org dev.aip .   # 처음 한 번 (web 폴더는 커밋하지 않음)
flutter run -d chrome          # 다른 주소: --dart-define=AIP_SELLER_URL=http://.../seller/rpc
```

데모 판매자 키: `demo-seller-newshop`(새로 온 생활용품점: 출고 대기·반품·정산 시나리오), `demo-seller-beauty`, `demo-seller-gadget`.

## 서버 없이 보기

로그인 화면의 "서버 없이 샘플 데이터로 둘러보기"는 `assets/sample_responses.json`을 보여 줍니다 (저장 안 됨).
판매자 메서드 응답이 바뀌면 `python tool/make_samples.py`로 다시 뽑습니다.

## 테스트

```bash
flutter test
```
