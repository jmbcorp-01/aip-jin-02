"""미리보기·테스트용 샘플 응답을 데모 서버에서 뽑아 assets/sample_responses.json에 쓴다.

데모 서버의 판매자 메서드가 바뀌면 다시 돌린다:
    python tool/make_samples.py
"""
import csv
import io
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "demo" / "mcp-server"))

from aip_demo.gateway import Clock, Gateway  # noqa: E402
from aip_demo.seller import Seller  # noqa: E402

START = datetime(2026, 12, 9, 2, 0, tzinfo=timezone.utc)

gw = Gateway(clock=Clock(START), extra_products=300)  # 대량 등록 미리보기에 쓸 카탈로그
me = Seller(gw, "slr_NEWSHOP0001")
gw.hold_create("off_CREAMNEW001", 1, "sample-agent-hold-01")  # 비서가 잡아 둔 수량이 보이도록

out = {m: me.call(m, {}) for m in ["seller.me", "seller.home", "seller.offer.list", "seller.order.list", "seller.settlement.list"]}
for status in ("paid", "shipped", "disputed"):
    out[f"seller.order.list:{status}"] = me.call("seller.order.list", {"status": status})
demand = [d["gtin"] for d in out["seller.home"]["demand"]]  # 홈의 '판매 시작'에서 바로 찾을 수 있게
for gtin in ("8801111222233", "8802222333344", "8801234567893", "8809999000013", *demand):
    out[f"seller.catalog.lookup:{gtin}"] = me.call("seller.catalog.lookup", {"gtin": gtin})

# 대량 등록 미리보기 ------------------------------------------------------------
# 1) 판매자가 올릴 법한 파일 (열 이름·순서가 판매자마다 다르다). 일부 행에 흔한 실수를 넣는다.
syn = sorted(p["gtins"][0] for pid, p in gw.products.items() if pid.startswith("prd_SYN"))
title = {p["gtins"][0]: p["title"] for p in gw.products.values()}
lines = [["바코드", "상품명", "판매가", "수량", "배송비"]]
for i, g in enumerate(syn[:240]):
    lines.append([g, title[g], f"{3900 + (i * 700) % 21000:,}", str(20 + (i * 13) % 180), "무료" if i % 3 else "3,000"])
mistakes = {  # 파일 안 위치(0부터): 바꿀 칸
    12: {0: syn[12][:-1] + str((int(syn[12][-1]) + 1) % 10)},  # 체크 숫자 틀림
    35: {2: ""},                     # 가격 비어 있음
    50: {3: "열개"},                 # 재고 글자
    86: {0: "8801111222234", 1: "예시 섬유탈취제 400ml"},  # 형식은 맞는데 체크 숫자 틀림
    101: {3: "-3"},
    150: {0: syn[30]},               # 31번째 행과 같은 바코드
    200: {0: syn[200][:12]},         # 자릿수 모자람
    220: {4: ""},                    # 배송비 비어 있음
}
for at, cells in mistakes.items():
    for c, v in cells.items():
        lines[at + 1][c] = v
lines.append(["8809876543210", "예시 약산성 샴푸 1L", "11,900", "40", "무료"])  # 이미 건 상품 → 조건 변경
lines.append(["8801111222233", "예시 비타민D 1000IU 90정", "15,000", "30", "무료"])  # 이미 심사 중
buf = io.StringIO()
csv.writer(buf, lineterminator="\n").writerows(lines)
(HERE.parent / "assets" / "sample_bulk.csv").write_text(buf.getvalue(), encoding="utf-8")
rows = [{"row": n + 2, "gtin": r[0], "item_price": r[2], "stock": r[3], "shipping": r[4]} for n, r in enumerate(lines[1:])]
out["seller.bulk.check:sample"] = me.call("seller.bulk.check", {"rows": rows})
# 2) 미리보기는 서버 없이 검사를 흉내 낸다(api/bulk.dart sampleBulkCheck). 카탈로그 상품마다 서버가 판단한 결과를 넣어 둔다.
cat = sorted(g for p in gw.products.values() if p["catalog_status"] == "approved" for g in p["gtins"])
out["seller.bulk.check:catalog"] = me.call("seller.bulk.check", {
    "rows": [{"row": n + 2, "gtin": g, "item_price": 10000, "shipping": 0, "stock": 999} for n, g in enumerate(cat)]})
me.call("seller.bulk.apply", {"rows": rows[:60], "file_name": "상품목록_1205.xlsx", "idempotency_key": "sample-bulk-1"})
out["seller.job.list"] = me.call("seller.job.list", {})

dest = HERE.parent / "assets" / "sample_responses.json"
dest.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{dest.relative_to(HERE.parents[2])}: {len(out)}개 응답")
