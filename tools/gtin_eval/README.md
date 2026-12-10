# 사진 → GTIN 인식 정확도 하네스

사용자가 집에서 찍은 상품 사진으로 GTIN(바코드 번호)과 카테고리를 맞히는 인식기를, 정답이 달린 사진 묶음으로 채점합니다.
등록이 자동 승인되면 그 GTIN의 상품에 실수요(`verified_owners`)와 최초 등록 리워드가 붙으므로, **잘못 맞힌 채 자동 승인되는 것**이 가장 비싼 실수입니다. 하네스는 그것을 중심으로 잽니다.

```bash
# 합성 예시 데이터로 돌려 보기 (실제 정확도 아님)
python tools/gtin_eval/gtin_eval.py \
  --manifest tools/gtin_eval/samples/demo-set.jsonl \
  --recognizer replay:tools/gtin_eval/samples/demo-predictions.jsonl \
  --out /tmp/gtin-report          # report.md, report.json
```

출시 기준(`gates.json`)을 못 넘으면 종료 코드가 1이라 CI에서 막을 수 있습니다.

## 보고서에 나오는 것

| 항목 | 뜻 |
| --- | --- |
| 바코드 읽힘률 | 체크 숫자까지 맞는 번호를 읽은 비율. 못 읽으면 앱이 바코드 사진을 다시 요청 (`needs_photo`) |
| 체크 숫자로 걸러낸 오독 | 잘못 읽었지만 체크 숫자가 틀려 걸러진 번호. 읽지 못한 것으로 셈 |
| 잘못 읽은 GTIN | 체크 숫자는 맞는데 다른 상품 번호. 엉뚱한 상품에 수요·리워드가 붙음 |
| 카테고리 정확도 | 전체 경로(`beauty/skincare/cream`)와 최상위(`beauty`). 최상위가 틀리면 재구매 주기·Claim 심사 대상이 틀어짐 |
| 지금 기준값에서 | 정책 `operational.category_auto_approve_confidence`로 자동 승인했을 때의 자동 승인률, 정밀도, 틀린 자동 승인 샘플, 검수 대기 비율과 1만 건당 검수 시간 |
| 기준값 추천 | 0.50~0.99를 훑어, 목표 정밀도(`min_auto_precision`)를 지키는 가장 낮은 기준값. 검수 비율 기준과 부딪히면 그렇다고 알려 줌 |
| 조건별 | 조명, 각도, 바코드 상태, 카테고리별로 같은 지표. 어디서 약한지 보고 촬영 안내나 모델을 고침 |
| 틀린 샘플 | 사진을 열어 볼 샘플 목록 |

## 인식기 바꿔 끼우기

| `--recognizer` | 언제 |
| --- | --- |
| `replay:<예측.jsonl>` | 다른 시스템(자체 모델, 외부 비전 API)을 미리 돌려 둔 결과를 채점. 한 줄에 `{"sample_id", "gtin", "category": {"internal", "confidence"}, "title", "brand"}` |
| `lookup:<카탈로그.json>` | 앱이 기기에서 읽은 바코드(`device_barcode`)로 바코드 DB를 찾는 경로 (데모 서버와 같음). 바코드 DB 품질을 잴 때 |
| `<모듈>:<함수>` | 파이썬 함수 `함수(sample) -> 위와 같은 dict`. 모델을 직접 붙일 때 |
| `aip_demo.vision:eval_recognizer` | 서버가 실제로 쓰는 사진 인식(Claude API). `PYTHONPATH=demo/mcp-server`, `ANTHROPIC_API_KEY`, 사진 경로 기준 폴더 `GTIN_EVAL_ROOT`가 필요하고 사진마다 API 비용이 듭니다 |

외부 API를 쓸 때는 사진을 보내기 전에 그 서비스의 데이터 보관·학습 사용 조건을 확인하세요.

## 사진 묶음 (manifest) 형식

한 줄에 한 등록(사진 1~6장):

```json
{"sample_id": "s_0001",
 "images": [{"path": "photos/s_0001/front.jpg", "kind": "front"}, {"path": "photos/s_0001/barcode.jpg", "kind": "barcode"}],
 "device_barcode": "8801000000012",
 "tags": {"lighting": "good|low", "angle": "front|tilted", "barcode": "clear|curved|damaged|missing"},
 "truth": {"gtin": "8801000000012", "category": "beauty/skincare/cream", "title": "…", "brand": "…"}}
```

- `truth.gtin`은 체크 숫자를 검사합니다. 틀리면 묶음을 읽지 않습니다.
- `truth.category`는 데모 서버 카탈로그와 같은 내부 카테고리 경로입니다.
- `tags`는 자유롭게 늘릴 수 있지만 보고서는 `lighting`, `angle`, `barcode`와 최상위 카테고리로 나눕니다.

## 실제 평가 묶음 만들기 (사람이 할 일)

`samples/`의 데이터는 하네스가 도는지 확인하는 합성 데이터라 수치가 의미 없습니다. 알파 전에 실제 사진 묶음이 필요합니다.

1. **규모**: 카테고리(최상위)마다 100장 이상, 전체 500~1,000건. 출시할 카테고리부터.
2. **조건**: 실제 사용처럼 집 조명, 비스듬한 각도, 곡면 용기, 손상·가려진 바코드를 일부러 섞습니다. 조건을 `tags`에 적습니다.
3. **정답**: 포장의 바코드 번호를 사람이 직접 읽어 적고(체크 숫자 검사로 오타를 잡음), 카테고리는 검수자 두 명이 따로 달아 다르면 협의합니다.
4. **개인정보**: 사진의 위치 정보(EXIF)를 지우고, 사람 얼굴·주소·처방전 같은 것이 찍힌 사진은 빼거나 가립니다. 촬영자 동의를 받습니다.
5. **나누기**: 기준값을 고르는 묶음과 최종 확인 묶음을 나눕니다. 같은 묶음으로 고르고 확인하면 정확도가 부풀려집니다.
6. 사진은 저장소에 넣지 않습니다 (나중에 S3 같은 저장소). 저장소에는 manifest와 보고서만.

## 출시 기준 (`gates.json`)

| 키 | 기본값 | 뜻 |
| --- | --- | --- |
| `min_read_rate` | 0.85 | 바코드 읽힘률 하한 |
| `max_wrong_gtin_rate` | 0.005 | 잘못 읽은 GTIN 비율 상한 (200건에 1건) |
| `min_auto_precision` | 0.98 | 자동 승인 정밀도 하한. 기준값 추천의 목표 |
| `max_review_rate` | 0.35 | 검수 대기 비율 상한 (검수 인력 한도) |
| `review_seconds_per_item` | 40 | 검수 한 건에 드는 시간 (검수 시간 추정용) |

기본값은 출발점입니다. 실제 사진 묶음과 검수 인력이 정해지면 다시 정하세요.

합성 데이터는 `python tools/gtin_eval/samples/make_demo_set.py`로 다시 만듭니다. 테스트: `pytest tools/gtin_eval/tests`.
