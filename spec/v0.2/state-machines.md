# 상태 전환

## 홀드 (Hold)

```
active ──(order.create)──▶ converted
  │
  ├──(hold.release)──▶ released
  └──(expires_at 경과)──▶ expired
```

- 홀드가 `active`인 동안 해당 수량은 다른 주문에 팔리지 않습니다. 재고의 유일한 원장은 게이트웨이입니다.
- 홀드는 가격과 수수료 정책 버전(`fee_policy_version`)을 함께 잠급니다.
- 유지 시간 기본값은 정책 설정값(`hold_ttl_seconds`)입니다. 에이전트·사용자별 동시 홀드 수에 한도가 있습니다.

## 주문과 에스크로 (Order)

```
created ─▶ paid ─▶ shipped ─▶ delivered ─▶ confirmed ─▶ settled
   │         │        │            │
   │         │        │            └──(반품·분쟁 신청)──▶ disputed ─▶ refunded 또는 settled
   │         └────────┴──(출고 전 취소)──▶ cancelled ─▶ refunded
   └──(결제 실패)──▶ failed
```

- `order.create` 안에서 결제가 바로 거절되면 주문을 만들지 않고 `PAYMENT_DECLINED`를 돌려주며, 홀드는 만료 전까지 유지됩니다 (v0.2 명확화).
- `failed`는 주문 생성 뒤 PG가 비동기로 실패를 알릴 때만 씁니다.

| 전환 | 조건 |
| --- | --- |
| created → paid | PG가 결제 승인과 에스크로 예치를 알림 |
| paid → shipped | 판매자가 송장 등록, 또는 역주문 시 운영팀이 송장 입력 |
| shipped → delivered | 택배사 배송 완료 |
| delivered → confirmed | 배송 완료 후 `auto_confirm_days` 동안 반품·분쟁 신청 없음, 또는 사용자 앱에서 구매 확정 |
| confirmed → settled | 게이트웨이가 PG에 정산 지시, 수수료 정책 버전대로 차감 |
| delivered → disputed | 사용자가 반품·분쟁 신청 |
| disputed → refunded / settled | 반품 입고 확인 또는 중재 결과 |

- 대금은 제휴 PG 에스크로가 보관합니다. 게이트웨이는 확정·환불 지시만 보냅니다.
- 모든 전환은 이벤트로 기록되고, 사용자 앱 알림으로 이어집니다.

## 역주문 (대행 구매)

판매 조건의 `fulfillment_type`이 `proxy`이면 다음 하위 상태를 거칩니다.

```
paid ─▶ proxy_queued ─▶ proxy_purchased ─▶ shipped ...
              │
              └──(판매처 품절·가격 변동)──▶ cancelled ─▶ refunded
```

- `proxy_queued`: 운영팀 대행 주문 대기. 운영자가 판매처에서 직접 주문합니다 (자동 주문 없음, [proxy.md](proxy.md)).
- 차액 = 판매처에 실제로 낸 금액(배송비 포함) − 고객이 낸 총액. 차액이 정책의 `proxy_cost_cap` 이내면 게이트웨이가 부담해 판매자 확보 비용(`acquisition_cost`)으로 집계하고, 넘으면 사지 않고 다른 판매처를 찾거나 취소·환불합니다.
- 역주문 주문의 판매 주체(`merchant_of_record`)는 게이트웨이입니다.

## 판매 조건 (Offer)

```
draft ─▶ active ─▶ paused
           │
           └──(가품 신고·심사 반려)──▶ suspended
```

- 판매 조건을 걸 권리는 판매자 자격 심사로 얻습니다. 한 상품에 여러 판매자가 걸 수 있습니다.
- 제조사는 공식 정보 확인 표시를 신청할 수 있으며, 이는 판매 조건과 별개입니다.

## 상품 등록 (Registration, v0.2)

```
processing ─▶ approved
    │   ├──▶ pending_review ─▶ approved 또는 rejected
    │   │        (바코드 없는 등록은 여기서 사람이 앞면 사진으로 확정. addPhotos로 바코드를 더하면 다시 processing)
    │   └──▶ needs_photo ─(registration.addPhotos)─▶ processing   (앞면 사진이 없을 때만)
    └──▶ rejected
```

자세한 규칙은 [registration.md](registration.md).

## 리워드 (RewardEntry, v0.2)

```
pending ─(pending_days 경과)─▶ granted
   └──(어뷰징 판정)──▶ revoked
```
