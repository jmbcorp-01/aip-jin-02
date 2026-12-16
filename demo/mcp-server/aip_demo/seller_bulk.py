"""판매자 홈과 대량 등록 (`seller.home`, `seller.bulk.*`, `seller.job.list`, spec/v0.2/seller.md).

대량 등록은 엑셀·CSV의 행을 받아 (1) 행마다 검사해 고칠 칸만 알려 주고 (2) 문제없는 행만 먼저 건다.
열 맞추기(어느 열이 바코드·가격인지)는 앱이 하고, 서버는 이미 맞춰진 행만 받는다.
"""
from __future__ import annotations

from datetime import timedelta

from .gateway import KST, GatewayError, invalid, money, new_id, ts

BULK_MAX = 10_000
LOW_STOCK = 3  # 남은 수량이 이 값 이하면 재고 부족
FIELDS = ("gtin", "item_price", "shipping", "stock", "ship_min", "ship_max")
CHEAP_WARN = 0.5  # 다른 판매자 최저가의 절반 미만이면 확인 요청 (막지는 않음)


def _gtin_checksum_ok(g: str) -> bool:
    d = [int(c) for c in g]
    return (10 - sum(x * (3 if i % 2 == 0 else 1) for i, x in enumerate(reversed(d[:-1]))) % 10) % 10 == d[-1]


def _as_int(v) -> int | None:
    """엑셀에서 온 값: 정수, '12,900', '12900.0', '무료'(배송비 0)를 받아 준다. 못 읽으면 None."""
    if isinstance(v, bool):
        return None
    if isinstance(v, int):
        return v
    if isinstance(v, float):
        return int(v) if v.is_integer() else None
    if isinstance(v, str):
        s = v.strip().replace(",", "").replace("원", "")
        if s in ("무료", "free"):
            return 0
        if s.endswith(".0"):
            s = s[:-2]
        if s.lstrip("-").isdigit():
            return int(s)
    return None


class SellerBulkOps:
    """Seller에 섞어 쓰는 메서드 모음. self.gw, self.sid, self._env, self._write, self._offer_view를 쓴다."""

    # ------------------------------------------------------------ 홈

    def m_home(self) -> dict:
        """첫 화면: 오늘 할 일(출고·반품·재고), 판매 현황, 정산, 수요가 있는데 아직 안 건 상품."""
        gw, now = self.gw, self.gw.clock.now()
        today = now.astimezone(KST).date()
        mine = [o for o in gw.offers.values() if o.seller_id == self.sid]
        orders = [o for o in gw.orders.values() if o.seller_id == self.sid]
        to_ship = [self._order_view(o) for o in sorted(orders, key=lambda o: o.created_at) if o.status == "paid"]
        due_today = sum(1 for v in to_ship if v.get("ship_by", "9999") <= today.isoformat())
        returns = [o for o in orders if o.status == "disputed" and not o.seller_response]
        low = sorted((o for o in mine if o.status == "active" and o.stock is not None and o.available <= LOW_STOCK),
                     key=lambda o: o.available)
        week = [o for o in orders if o.created_at >= now - timedelta(days=7)]
        settled = [o for o in orders if o.settlement]
        listed = {o.product_id for o in mine} | {c["product_id"] for c in gw.claims.values()
                                                  if c["seller_id"] == self.sid and c["status"] == "pending"}
        demand = sorted((p for pid, p in gw.products.items() if pid not in listed and p["catalog_status"] == "approved"),
                        key=lambda p: (-p["demand"].get("verified_owners", 0), p["product_id"]))[:5]
        return self._env(
            todo={"to_ship": len(to_ship), "ship_due_today": due_today, "returns_waiting": len(returns),
                  "low_stock": len(low)},
            ship_queue=to_ship[:5],
            low_stock=[self._offer_view(o) for o in low[:5]],
            offers={"active": sum(o.status == "active" for o in mine), "paused": sum(o.status == "paused" for o in mine),
                    "pending_review": sum(1 for c in gw.claims.values()
                                          if c["seller_id"] == self.sid and c["status"] == "pending")},
            orders_week=len(week),
            settlement={"orders": len(settled),
                        "payout": money(sum(o.settlement.get("seller_payout", 0) for o in settled)),
                        "fees": money(sum(sum(o.settlement["fees"].values()) for o in settled))},
            demand=[{"product_id": p["product_id"], "gtin": (p["gtins"] or [""])[0], "title": p["title"],
                     "category": p["category"]["internal"],
                     "verified_owners": p["demand"].get("verified_owners", 0),
                     "sellers": len({o.seller_id for o in gw.offers.values()
                                     if o.product_id == p["product_id"] and o.seller_id and gw._buyable(o)})}
                    for p in demand],
        )

    # ------------------------------------------------------------ 대량 등록: 검사

    def _bulk_rows(self, rows) -> list[dict]:
        if not isinstance(rows, list) or not rows:
            raise invalid("rows에 한 행 이상 넣어 주세요.")
        if len(rows) > BULK_MAX:
            raise invalid(f"한 번에 {BULK_MAX:,}행까지입니다. 파일을 나눠 올려 주세요.")
        for r in rows:
            if not isinstance(r, dict) or not isinstance(r.get("row"), int):
                raise invalid("행마다 원본 행 번호(row)가 필요합니다.")
        return rows

    def _check_rows(self, rows: list[dict]) -> list[dict]:
        """행마다 errors(막음)·warnings(확인만)를 붙인다. 같은 바코드가 파일에 두 번 있으면 둘 다 막는다."""
        gw = self.gw
        by_gtin = {g: pid for pid, p in gw.products.items() if p["catalog_status"] == "approved" for g in p["gtins"]}
        mine = {o.product_id: o for o in gw.offers.values() if o.seller_id == self.sid}
        pending = {c["product_id"] for c in gw.claims.values() if c["seller_id"] == self.sid and c["status"] == "pending"}
        review_tops = set(gw.current_policy()["operational"].get("claim_review_categories", []))
        lowest: dict[str, int] = {}
        for o in gw.offers.values():
            if o.seller_id != self.sid and gw._buyable(o):
                lowest[o.product_id] = min(lowest.get(o.product_id, 1 << 62), o.item + o.shipping)
        seen: dict[str, list[int]] = {}
        for r in rows:
            g = str(r.get("gtin") or "").strip()
            seen.setdefault(g, []).append(r["row"])

        out = []
        for r in rows:
            errs, warns = [], []

            def err(field, msg):
                errs.append({"field": field, "message": msg})

            g = str(r.get("gtin") or "").strip()
            pid = None
            if not g:
                err("gtin", "바코드가 비어 있음")
            elif not g.isdigit():
                err("gtin", "바코드는 숫자만")
            elif len(g) not in (8, 12, 13, 14):
                err("gtin", f"바코드 자릿수 {len(g)}자리 (8·12·13·14자리)")
            else:
                pid = by_gtin.get(g)
                if pid is None:
                    err("gtin", "카탈로그에 없음 · 상품 걸기에서 등록 요청" if _gtin_checksum_ok(g)
                        else "바코드 체크 숫자가 맞지 않음")
            if g and len(seen.get(g, [])) > 1:
                others = [str(x) for x in seen[g] if x != r["row"]]
                err("gtin", f"같은 바코드가 {', '.join(others[:3])}행에도 있음")

            vals = {}
            for f, empty, nan, neg, low in (
                    ("item_price", "가격이 비어 있음", "가격은 숫자로", "가격은 0원보다 커야 함", 1),
                    ("shipping", "배송비가 비어 있음 (무료면 0)", "배송비는 숫자로", "배송비가 0보다 작음", 0),
                    ("stock", "재고가 비어 있음", "재고는 숫자로", "재고가 0보다 작음", 0)):
                raw = r.get(f)
                if raw is None or (isinstance(raw, str) and not raw.strip()):
                    err(f, empty)
                    continue
                v = _as_int(raw)
                if v is None:
                    err(f, nan)
                elif v < low:
                    err(f, neg)
                else:
                    vals[f] = v
            d0 = _as_int(r.get("ship_min")) if r.get("ship_min") not in (None, "") else 2
            d1 = _as_int(r.get("ship_max")) if r.get("ship_max") not in (None, "") else max(d0 or 0, 3)
            if d0 is None or d1 is None or not 0 <= d0 <= d1 <= 30:
                err("ship_min", "도착일은 0~30일, 빠른 날 ≤ 늦은 날")
            else:
                vals["ship_days"] = [d0, d1]

            action, title = None, None
            if pid:
                p = gw.products[pid]
                title = p["title"]
                o = mine.get(pid)
                if o and o.status == "suspended":
                    err("gtin", "관제에서 중지한 판매 조건 · 운영팀 문의")
                elif o and "stock" in vals and vals["stock"] < o.reserved:
                    err("stock", f"비서들이 잡아 둔 {o.reserved}개보다 적음")
                elif not o and pid in pending:
                    err("gtin", "이미 심사 중인 신청이 있음")
                action = "update" if o else ("review" if p["category"]["internal"].split("/")[0] in review_tops
                                             else "new")
                if "item_price" in vals and "shipping" in vals and pid in lowest:
                    mine_total = vals["item_price"] + vals["shipping"]
                    if mine_total < lowest[pid] * CHEAP_WARN:
                        pct = round(100 - mine_total * 100 / lowest[pid])
                        warns.append({"field": "item_price", "message": f"최저가보다 {pct}% 낮음 · 확인"})
            out.append({"row": r["row"], "gtin": g, "product_id": pid, "product_title": title,
                        "action": None if errs else action, "values": vals, "errors": errs, "warnings": warns})
        return out

    @staticmethod
    def _summary(checked: list[dict]) -> dict:
        s = {"rows": len(checked), "ready": 0, "review": 0, "update": 0, "errors": 0, "by_field": {}}
        for c in checked:
            if c["errors"]:
                s["errors"] += 1
                for f in {e["field"] for e in c["errors"]}:
                    s["by_field"][f] = s["by_field"].get(f, 0) + 1
            elif c["action"] == "review":
                s["review"] += 1
            else:
                s["ready"] += 1
                if c["action"] == "update":
                    s["update"] += 1
        return s

    def m_bulk_check(self, rows: list[dict]) -> dict:
        """저장하지 않고 검사만. 앱은 고칠 행을 보여 주고, 고치면 다시 부른다."""
        checked = self._check_rows(self._bulk_rows(rows))
        return self._env(summary=self._summary(checked), rows=checked)

    # ------------------------------------------------------------ 대량 등록: 적용

    def m_bulk_apply(self, rows: list[dict], idempotency_key: str, file_name: str | None = None) -> dict:
        """문제없는 행만 건다(새 상품은 Claim, 심사 카테고리는 관제 심사, 이미 건 상품은 조건 변경).
        문제 있는 행은 건너뛰고 작업 기록에 이유를 남긴다. 실서비스는 큐에서 나눠 처리하고 끝나면 알린다."""
        def run():
            gw = self.gw
            checked = self._check_rows(self._bulk_rows(rows))
            live = updated = review = 0
            failed = []
            for c in checked:
                if c["errors"]:
                    failed.append({"row": c["row"], "gtin": c["gtin"], "message": c["errors"][0]["message"]})
                    continue
                v, pid = c["values"], c["product_id"]
                mine = next((o for o in gw.offers.values() if o.product_id == pid and o.seller_id == self.sid), None)
                try:
                    if mine:
                        mine.item, mine.shipping, mine.stock = v["item_price"], v["shipping"], v["stock"]
                        mine.ship_days = tuple(v["ship_days"])
                        updated += 1
                    else:
                        cl = gw.claim_submit(self.sid, pid, v["item_price"], v["shipping"], v["stock"],
                                             tuple(v["ship_days"]))
                        if cl["status"] == "approved":
                            live += 1
                        else:
                            review += 1
                except GatewayError as e:
                    failed.append({"row": c["row"], "gtin": c["gtin"], "message": e.message})
            job = {"job_id": new_id("job"), "kind": "bulk_listing", "file_name": (file_name or "")[:120],
                   "requested": len(checked), "live": live, "updated": updated, "pending_review": review,
                   "failed": failed, "created_at": ts(gw.clock.now()), "status": "done"}
            gw.seller_jobs.setdefault(self.sid, []).append(job)
            return self._env(job=job)

        return self._write("seller.bulk.apply", idempotency_key, {"rows": rows, "file_name": file_name}, run)

    def m_job_list(self, limit: int = 20) -> dict:
        if not isinstance(limit, int) or not 1 <= limit <= 100:
            raise invalid("limit은 1~100입니다.")
        jobs = self.gw.seller_jobs.get(self.sid, [])
        return self._env(items=list(reversed(jobs))[:limit])
