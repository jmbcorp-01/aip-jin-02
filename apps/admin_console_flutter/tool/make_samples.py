"""미리보기·테스트용 샘플 응답을 데모 서버에서 뽑아 assets/sample_responses.json에 쓴다.

데모 서버의 관제 메서드가 바뀌면 다시 돌린다:
    python tool/make_samples.py        (저장소의 demo/mcp-server 를 씀)
"""
import copy
import json
import sys
from datetime import datetime, timezone
from pathlib import Path

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parents[2] / "demo" / "mcp-server"))

from aip_demo import seed  # noqa: E402
from aip_demo.admin import Admin  # noqa: E402
from aip_demo.gateway import Clock, Gateway  # noqa: E402

START = datetime(2026, 12, 9, 2, 0, tzinfo=timezone.utc)

gw = Gateway(clock=Clock(START), extra_products=300)  # 상품 조회 화면이 여러 페이지가 되도록 합성 상품을 더한다
alice = Admin(gw, seed.OPERATORS["demo-op-alice"])
bob = Admin(gw, seed.OPERATORS["demo-op-bob"])

# 감사 로그와 차단 이력이 보이도록 몇 가지를 처리해 둔다.
blk = alice.call("admin.block.create", {"target_type": "agent", "target_id": "agt_SPAMAGENT01",
                                        "reason": "홀드 대비 주문 비율 0.2% (홀드 남용)", "idempotency_key": "sample-0001"})
alice.call("admin.block.create", {"target_type": "offer", "target_id": "off_HUMIDGADGET1",
                                  "reason": "가품 신고 2건, 판매자 소명 대기", "idempotency_key": "sample-0002"})
alice.call("admin.block.lift", {"block_id": blk["item"]["block_id"], "reason": "에이전트 운영사 소명 확인",
                                "idempotency_key": "sample-0003"})
pol = copy.deepcopy(gw.current_policy())
pol.pop("approved_by", None)
pol["version"] = "2026.12.r2"
pol["effective_from"] = "2026-12-15T00:00:00+09:00"
pol["operational"]["reward"]["first_registration"]["amount"] = 200
pol["rules"][0]["rate_bps"] = 120
bob.call("admin.policy.propose", {"policy": pol, "note": "모두의 AI 확산 대비 등록 리워드 상향 시험",
                                  "idempotency_key": "sample-0004"})

alice.call("admin.catalog.bulk", {"action": "set_category", "category": "household/kitchen/cleaner",
                                  "product_ids": ["prd_SYN000000003", "prd_SYN000000007"],
                                  "reason": "주방 세제가 세탁 세제로 잘못 분류됨", "idempotency_key": "sample-0005"})

# 계정 화면: OTP 운영자 한 명과 판매자 키 하나 (비밀값은 샘플에 넣지 않는다)
alice.call("admin.operator.create", {"name": "검수 담당 C", "roles": ["reviewer"], "idempotency_key": "sample-0006"})
alice.call("admin.seller.key.issue", {"seller_id": "slr_NEWSHOP0001", "label": "사무실 PC", "idempotency_key": "sample-0007"})

out = {}
for m in ["admin.me", "admin.dashboard", "admin.review.list", "admin.claim.list", "admin.abuse.list",
          "admin.dispute.list", "admin.policy.list", "admin.block.list", "admin.audit.list",
          "admin.proxy.queue", "admin.proxy.stores", "admin.job.list", "admin.operator.list", "admin.seller.list",
          "admin.seller.key.list"]:
    out[m] = alice.call(m, {})
out["admin.proxy.queue:proxy_purchased"] = alice.call("admin.proxy.queue", {"status": "proxy_purchased"})
# 상품 조회는 앱이 샘플 행 전체를 받아 서버와 같은 규칙으로 거른다 (api/admin_api.dart sampleCatalogSearch).
out["admin.catalog.search"] = alice.call("admin.catalog.search", {"limit": 50})
rows, cur = [], None
while True:
    page = alice.call("admin.catalog.search", {"limit": 200, **({"cursor": cur} if cur else {})})
    rows += page["items"]
    cur = page["next_cursor"]
    if cur is None:
        break
out["admin.catalog.search:all"] = {**page, "total": len(rows), "items": rows}
for p in gw.policies:
    out["admin.policy.get:" + p["version"]] = alice.call("admin.policy.get", {"version": p["version"]})

dest = HERE.parent / "assets" / "sample_responses.json"
dest.write_text(json.dumps(out, ensure_ascii=False, indent=1) + "\n", encoding="utf-8")
print(f"{dest.relative_to(HERE.parents[2])}: {len(out)}개 응답")
