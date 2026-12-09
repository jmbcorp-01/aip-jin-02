"""미리보기·테스트용 샘플 응답을 데모 서버에서 뽑아 assets/sample_responses.json에 쓴다.

데모 서버의 판매자 메서드가 바뀌면 다시 돌린다:
    python tool/make_samples.py
"""
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "demo" / "mcp-server"))

from aip_demo.gateway import Clock, Gateway  # noqa: E402
from aip_demo.seller import Seller  # noqa: E402

START = datetime(2026, 12, 9, 2, 0, tzinfo=timezone.utc)

gw = Gateway(clock=Clock(START))
me = Seller(gw, "slr_NEWSHOP0001")
gw.hold_create("off_CREAMNEW001", 1, "sample-agent-hold-01")  # 비서가 잡아 둔 수량이 보이도록

out = {m: me.call(m, {}) for m in ["seller.me", "seller.offer.list", "seller.order.list", "seller.settlement.list"]}
for status in ("paid", "shipped", "disputed"):
    out[f"seller.order.list:{status}"] = me.call("seller.order.list", {"status": status})
for gtin in ("8801111222233", "8802222333344", "8801234567893", "8809999000013"):
    out[f"seller.catalog.lookup:{gtin}"] = me.call("seller.catalog.lookup", {"gtin": gtin})

dest = HERE.parent / "assets" / "sample_responses.json"
dest.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{dest.relative_to(HERE.parents[2])}: {len(out)}개 응답")
