"""관제 콘솔의 상품 조회와 일괄 처리 (`admin.catalog.*`, `admin.job.list`, spec/v0.2/admin.md).

상품이 수십만 개가 되어도 화면이 버티도록:
- 조회는 필터로 먼저 좁히고, 한 번에 최대 200개씩 커서로 나눠 돌려준다. 총 개수와 카테고리별 개수도 준다.
- 일괄 처리는 고른 상품(product_ids) 또는 '지금 필터에 걸린 전부'(filter)를 받는다. 한 번에 최대 10,000개.
  결과는 작업(job)으로 남겨 몇 개가 처리·건너뜀·실패했는지와 이유를 보여 준다.
"""
from __future__ import annotations

import hashlib
from typing import Any

from .gateway import GatewayError, invalid, new_id, ts

SORTS = {"owners_desc", "price_asc", "title", "recent"}
STATUSES = {"approved", "pending", "suspended"}
BULK_ACTIONS = {"suspend": "trust_safety", "set_category": "reviewer"}
BULK_MAX = 10_000
PAGE_MAX = 200


class CatalogOps:
    """Admin에 섞어 쓰는 상품 조회·일괄 처리."""

    # ------------------------------------------------------------ 조회

    def _catalog_row(self, pid: str) -> dict:
        gw = self.gw
        p = gw.products[pid]
        offers = [o for o in gw.offers.values() if o.product_id == pid and o.status == "active"]
        sellers = {o.seller_id for o in offers if o.seller_id}
        totals = [o.item + o.shipping for o in offers]
        upd = gw.product_updated_at.get(pid)
        return {
            "product_id": pid,
            "gtin": (p.get("gtins") or [""])[0],
            "title": p["title"],
            "brand": p.get("brand", ""),
            "category": p["category"]["internal"],
            "catalog_status": p.get("catalog_status", "approved"),
            "seller_count": len(sellers),
            "best_total": min(totals) if totals else None,
            "verified_owners": p.get("demand", {}).get("verified_owners", 0),
            "updated_at": ts(upd) if upd else None,
        }

    def _catalog_match(self, query: str | None = None, category: str | None = None, status: str | None = None,
                       seller_count_max: int | None = None, min_owners: int | None = None) -> list[dict]:
        if status is not None and status not in STATUSES:
            raise invalid(f"status는 {sorted(STATUSES)} 중 하나입니다.")
        terms = [t.strip().lower() for t in (query or "").split(",") if t.strip()]
        rows = []
        for pid, p in self.gw.products.items():
            if category and not p["category"]["internal"].startswith(category):
                continue
            if status and p.get("catalog_status", "approved") != status:
                continue
            if terms:
                hay = " ".join([p["title"], p.get("brand", ""), *p.get("gtins", []), pid]).lower()
                if not any(t in hay for t in terms):
                    continue
            row = self._catalog_row(pid)
            if seller_count_max is not None and row["seller_count"] > seller_count_max:
                continue
            if min_owners is not None and row["verified_owners"] < min_owners:
                continue
            rows.append(row)
        return rows

    @staticmethod
    def _filter_args(f: dict | None) -> dict:
        f = dict(f or {})
        allowed = {"query", "category", "status", "seller_count_max", "min_owners"}
        extra = set(f) - allowed
        if extra:
            raise invalid(f"filter에 쓸 수 없는 항목: {sorted(extra)}")
        return f

    def m_catalog_search(self, query: str | None = None, category: str | None = None, status: str | None = None,
                         seller_count_max: int | None = None, min_owners: int | None = None,
                         sort: str = "owners_desc", cursor: str | None = None, limit: int = 50) -> dict:
        if sort not in SORTS:
            raise invalid(f"sort는 {sorted(SORTS)} 중 하나입니다.")
        if not 1 <= limit <= PAGE_MAX:
            raise invalid(f"limit은 1~{PAGE_MAX}입니다.")
        try:
            start = int(cursor or 0)
        except ValueError:
            raise invalid("cursor가 올바르지 않습니다. 앞 페이지의 next_cursor를 그대로 넘기세요.") from None
        rows = self._catalog_match(query, category, status, seller_count_max, min_owners)
        key = {
            "owners_desc": lambda r: (-r["verified_owners"], r["product_id"]),
            "price_asc": lambda r: (r["best_total"] is None, r["best_total"] or 0, r["product_id"]),
            "title": lambda r: (r["title"], r["product_id"]),
            "recent": lambda r: ("" if r["updated_at"] is None else r["updated_at"], r["product_id"]),
        }[sort]
        rows.sort(key=key, reverse=sort == "recent")
        cats: dict[str, int] = {}
        for r in rows:
            top = r["category"].split("/")[0]
            cats[top] = cats.get(top, 0) + 1
        page = rows[start:start + limit]
        nxt = start + limit if start + limit < len(rows) else None
        return self._env(total=len(rows), items=page, next_cursor=None if nxt is None else str(nxt),
                         categories=[{"category": c, "count": n} for c, n in sorted(cats.items())])

    # ------------------------------------------------------------ 일괄 처리

    def m_catalog_bulk(self, action: str, reason: str, idempotency_key: str, product_ids: list[str] | None = None,
                       filter: dict | None = None, category: str | None = None) -> dict:
        """판매 중지(suspend, trust_safety) 또는 카테고리 변경(set_category, reviewer)을 여러 상품에 한 번에."""
        def run():
            gw = self.gw
            if action not in BULK_ACTIONS:
                raise invalid(f"action은 {sorted(BULK_ACTIONS)} 중 하나입니다.")
            need = BULK_ACTIONS[action]
            if need not in self.op["roles"]:
                raise GatewayError("PERMISSION_DENIED", f"이 작업에는 '{need}' 역할이 필요합니다.")
            why = self._need_reason(reason)
            if (product_ids is None) == (filter is None):
                raise invalid("product_ids 또는 filter 중 하나만 보내세요.")
            if action == "set_category" and not (category and "/" in category):
                raise invalid("category를 'beauty/skincare/cream'처럼 적어 주세요.")
            if product_ids is not None:
                targets = list(dict.fromkeys(product_ids))
            else:
                targets = [r["product_id"] for r in self._catalog_match(**self._filter_args(filter))]
            if not targets:
                raise invalid("처리할 상품이 없습니다.")
            if len(targets) > BULK_MAX:
                raise invalid(f"한 번에 {BULK_MAX:,}개까지입니다. 필터로 더 좁혀 주세요.")
            done, skipped, failed = 0, 0, []
            for pid in targets:
                p = gw.products.get(pid)
                if p is None:
                    failed.append({"product_id": pid, "reason": "NOT_FOUND"})
                    continue
                if action == "suspend":
                    if p.get("catalog_status") == "suspended":
                        skipped += 1
                        continue
                    self.m_block_create("product", pid, why, "bulk-" + hashlib.sha256(f"{idempotency_key}:{pid}".encode()).hexdigest()[:32])
                else:
                    if p["category"]["internal"] == category:
                        skipped += 1
                        continue
                    before = p["category"]["internal"]
                    p["category"] = {"internal": category, "confidence": 1.0}
                    self._log("catalog.set_category", "product", pid, why, before=before, after=category)
                gw.product_updated_at[pid] = gw.clock.now()
                done += 1
            job = {"job_id": new_id("job"), "action": action, "requested": len(targets), "done": done,
                   "skipped": skipped, "failed": failed, "reason": why, "category": category,
                   "by_filter": filter is not None, "created_by": self.op["operator_id"],
                   "created_at": ts(gw.clock.now()), "status": "done"}
            gw.admin_jobs.append(job)
            self._log("catalog.bulk", "job", job["job_id"], why, bulk_action=action, requested=len(targets), done=done)
            return self._env(job=job)

        params: dict[str, Any] = {"action": action, "reason": reason, "product_ids": product_ids,
                                  "filter": filter, "category": category}
        return self._write("admin.catalog.bulk", idempotency_key, params, run)

    def m_job_list(self, limit: int = 20) -> dict:
        if not 1 <= limit <= 100:
            raise invalid("limit은 1~100입니다.")
        return self._env(items=list(reversed(self.gw.admin_jobs))[:limit])
