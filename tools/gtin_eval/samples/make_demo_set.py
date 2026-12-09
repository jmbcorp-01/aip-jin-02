"""하네스 동작 확인용 합성 데이터를 만든다. 실제 사진이 아니므로 여기서 나온 수치는 인식 정확도가 아니다.

    python tools/gtin_eval/samples/make_demo_set.py

- demo-set.jsonl          정답이 달린 "사진 묶음" (사진 경로는 자리만 잡아 둠)
- demo-predictions.jsonl  가상의 인식 모델 결과 (replay 인식기로 채점)
- catalog.json            바코드 DB 예시 (lookup 인식기로 채점, 두 상품은 일부러 없음)
"""
import json
import random
import sys
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent))
from gtin_eval import with_check_digit  # noqa: E402

PRODUCTS = [
    ("880100000001", "예시 수분 크림 50ml", "예시 브랜드", "beauty/skincare/cream", "beauty/skincare/lotion"),
    ("880100000002", "예시 약산성 샴푸 1L", "예시 브랜드", "beauty/hair/shampoo", "beauty/hair/conditioner"),
    ("880100000003", "예시 핸드크림 50ml", "예시 브랜드", "beauty/body/handcream", "beauty/skincare/cream"),
    ("880100000004", "예시 마스크팩 10매", "예시 브랜드", "beauty/skincare/mask", "beauty/skincare/cream"),
    ("880200000001", "예시 주방세제 1L", "예시 리빙", "household/kitchen/detergent", "household/laundry/detergent"),
    ("880200000002", "예시 섬유유연제 2L", "예시 리빙", "household/laundry/softener", "household/laundry/detergent"),
    ("880200000003", "예시 물티슈 100매", "예시 리빙", "household/paper/wetwipe", "baby/care/wetwipe"),
    ("880300000001", "예시 비타민D 1000IU 90정", "예시 헬스", "health/supplement/vitamin", "health/supplement/mineral"),
    ("880300000002", "예시 유산균 30포", "예시 헬스", "health/supplement/probiotics", "food/snack/jelly"),
    ("880300000003", "예시 오메가3 60캡슐", "예시 헬스", "health/supplement/omega3", "health/supplement/vitamin"),
    ("880400000001", "예시 가습기 3L", "예시 가전", "appliance/air/humidifier", "appliance/air/purifier"),
    ("880400000002", "예시 전동칫솔 리필모 4개", "예시 가전", "appliance/oral/refill", "beauty/oral/toothbrush"),
]
NOT_IN_CATALOG = {"880200000003", "880400000002"}


def main() -> None:
    rng = random.Random(20261209)
    samples, preds, catalog = [], [], {}
    for body, title, brand, cat, confusable in PRODUCTS:
        gtin = with_check_digit(body)
        if body not in NOT_IN_CATALOG:
            catalog[gtin] = {"title": title, "brand": brand, "category": {"internal": cat, "confidence": 0.95}}
        for k in range(5):
            sid = f"s_{body[3]}{body[-2:]}_{k}"
            lighting = "low" if rng.random() < 0.3 else "good"
            angle = "tilted" if rng.random() < 0.3 else "front"
            barcode = rng.choices(["clear", "curved", "damaged", "missing"], [60, 20, 12, 8])[0]
            images = [{"path": f"photos/{sid}/front.jpg", "kind": "front"}]
            if barcode != "missing":
                images.append({"path": f"photos/{sid}/barcode.jpg", "kind": "barcode"})
            # 가상의 모델: 바코드 상태가 나쁘면 못 읽거나 잘못 읽고(체크 숫자로 걸러짐), 어두우면 카테고리 신뢰도가 떨어진다
            if barcode == "missing":
                read = None
            elif barcode == "damaged":
                x = rng.random()
                read = None if x < 0.5 else (gtin[:-1] + str((int(gtin[-1]) + 3) % 10) if x < 0.85 else gtin)
            elif barcode == "curved":
                read = gtin if rng.random() < 0.85 else None
            else:
                read = gtin
            right = rng.random() < (0.94 if lighting == "good" else 0.8)
            conf = rng.uniform(0.86, 0.99) if lighting == "good" else rng.uniform(0.7, 0.93)
            if not right:
                conf = rng.uniform(0.55, 0.84)
            pred = {"sample_id": sid, "gtin": read, "category": {"internal": cat if right else confusable, "confidence": round(conf, 2)},
                    "title": title, "brand": brand}
            samples.append({"sample_id": sid, "images": images, "device_barcode": read if read == gtin else None,
                            "tags": {"lighting": lighting, "angle": angle, "barcode": barcode},
                            "truth": {"gtin": gtin, "category": cat, "title": title, "brand": brand}})
            preds.append(pred)
    # 기준값 0.85 바로 위에서 자신 있게 틀리는 경우 하나 (비슷한 카테고리 혼동): 기준값 추천이 하는 일을 보여 준다
    p = next(p for p in preds if p["sample_id"] == "s_101_1")
    p["category"] = {"internal": "beauty/skincare/lotion", "confidence": 0.88}
    for name, rows in (("demo-set.jsonl", samples), ("demo-predictions.jsonl", preds)):
        (HERE / name).write_text("".join(json.dumps(r, ensure_ascii=False) + "\n" for r in rows), encoding="utf-8")
    (HERE / "catalog.json").write_text(json.dumps(catalog, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
    print(f"샘플 {len(samples)}개, 카탈로그 {len(catalog)}개")


if __name__ == "__main__":
    main()
