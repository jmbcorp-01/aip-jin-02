"""관제 '제조사 관리': '제조사 후보'에서 확정한 회사를 제안 → 가입 → 판매까지 따라간다 (시안 AdminMakers·AdminMakerDetail).

회사 한 곳 = 확정한 제조사 묶음(company:…) 하나. 제안 링크로 가입한 판매자는 invite_company로 이 회사에 붙는다.
제안 없이 들어온 판매자도 회사 한 줄(seller:…)로 보인다. 판매자 가입 확인·API 키는 이 회사 상세에서 한다
(2026-12-18 사용자 결정, 예전 '계정' 화면에서 옮김).
"""
from __future__ import annotations

from datetime import datetime
from typing import Any

from . import accounts, maker, maker_offer, seed
from .gateway import KST, invalid, not_found, ts

STAGES = ("confirmed", "sent", "opened", "joining", "pending", "selling", "stopped", "opted_out")
STAGE_TEXT = {"confirmed": "확정", "sent": "제안 보냄", "opened": "열어 봄", "joining": "가입 중",
              "pending": "가입 확인 대기", "selling": "판매 중", "stopped": "멈춤", "opted_out": "수신 거부"}
NEXT = {"confirmed": "제안서 보내기", "sent": "열기 기다리기 · 7일 지나면 다시 보내기", "opened": "가입 기다리기",
        "joining": "가입 마치기 기다리기", "pending": "사업자·국세청 확인 뒤 가입 확인", "selling": "",
        "stopped": "멈춘 까닭 해결 뒤 다시 켜기", "opted_out": "보내지 않기"}


def _epoch(v: Any) -> str | None:
    if isinstance(v, (int, float)):
        return datetime.fromtimestamp(v, KST).isoformat(timespec="seconds")
    if isinstance(v, datetime):
        return ts(v)
    return v if isinstance(v, str) else None


def _norm(name: str | None) -> str:
    return maker.normalize_company(name or "") or ""


def _meta(gw, key: str) -> dict:
    if not hasattr(gw, "company_meta"):
        gw.company_meta = {}  # key -> {owner, owner_name, notes: []}
    return gw.company_meta.setdefault(key, {"owner": None, "owner_name": None, "notes": []})


def _sellers_for(gw, company: str | None) -> list[str]:
    ck = _norm(company)
    if not ck:
        return []
    return [sid for sid, s in gw.sellers.items() if _norm(s.get("invite_company")) == ck]


class CompanyOps:
    """Admin에 섞어 쓰는 제조사 관리. MakerOps(_maker_groups)와 함께 쓴다."""

    def _company_rows(self) -> list[dict]:
        gw = self.gw
        maker_offer._state(gw)
        rows = []
        used_sellers: set[str] = set()
        for g in self._maker_groups():
            if g["status"] != "confirmed":
                continue
            offers = maker_offer._offers_for(gw, g["group_key"], g["company"])
            sids = _sellers_for(gw, g["company"])
            for o in offers:
                st = maker_offer.stage(gw, o)
                if st.get("seller_id") and st["seller_id"] in gw.sellers and st["seller_id"] not in sids:
                    sids.append(st["seller_id"])
            used_sellers |= set(sids)
            rows.append(self._company_row(g["group_key"], g["company"], g, offers, sids))
        for sid, s in gw.sellers.items():  # 제안 없이 들어온 판매자 (데모 판매자, 직접 가입)
            if sid in used_sellers:
                continue
            rows.append(self._company_row(f"seller:{sid}", s.get("name") or sid, None, [], [sid]))
        return rows

    def _company_row(self, key: str, company: str | None, g: dict | None, offers: list[dict], sids: list[str]) -> dict:
        gw = self.gw
        seller = gw.sellers.get(sids[0]) if sids else None
        last_offer = offers[-1] if offers else None
        ost = maker_offer.stage(gw, last_offer) if last_offer else {}
        if seller and seller.get("status", "active") == "suspended":
            stage = "stopped"
        elif seller and seller.get("status", "active") == "active":
            stage = "selling"
        elif seller:
            stage = "pending"
        elif last_offer:
            stage = {"opted_out": "opted_out", "joining": "joining", "opened": "opened",
                     "joined": "pending", "selling": "selling"}.get(ost.get("stage"), "sent")
            if ost.get("stage") == "expired":
                stage = "confirmed"
        else:
            stage = "confirmed"
        if maker_offer.opted_out(gw, company, None):
            stage = "opted_out" if stage in ("confirmed", "sent") else stage
        times = []
        info_confirmed = None
        if g:
            for p in g["products"]:
                c = (p.get("maker") or {}).get("confirmed_at")
                if c:
                    info_confirmed = c
        for o in offers:
            times += [_epoch(o.get("sent_at")), _epoch(o.get("opened_at")), _epoch(o.get("joining_at"))]
        if seller:
            times.append(_epoch(seller.get("joined_at")))
        times = sorted(t for t in times if t)
        last_contact = times[-1] if times else None
        meta = _meta(gw, key)
        nxt = NEXT[stage]
        if stage == "sent" and last_offer:
            ok, why = maker_offer.can_send(gw, last_offer["group_key"], company, last_offer.get("to"))
            nxt = "다시 보내기" if ok else (why or nxt)
        live_offers = sum(1 for f in gw.offers.values() if sids and f.seller_id in sids and f.status == "active")
        return {"key": key, "company": company, "stage": stage, "stage_label": STAGE_TEXT[stage],
                "role": ((g or {}).get("products") or [{}])[0].get("maker", {}).get("role") if g else None,
                "contact": (g or {}).get("contact"), "households": (g or {}).get("households", 0),
                "repurchase_households": (g or {}).get("repurchase_households", 0),
                "products": len((g or {}).get("products") or []), "offers_sent": len(offers),
                "confirmed_at": info_confirmed, "last_contact_at": last_contact, "next_action": nxt,
                "owner": meta["owner"], "owner_name": meta["owner_name"],
                "seller_ids": sids, "brn": ((seller or {}).get("business") or {}).get("brn"),
                "live_offers": live_offers}

    def m_company_list(self, q: str | None = None, stage: str | None = None, owner: str | None = None,
                       stale_days: int | None = None, offset: int = 0, limit: int = 50) -> dict:
        if stage not in (None, *STAGES):
            raise invalid(f"stage는 {list(STAGES)} 중 하나입니다.")
        if not isinstance(offset, int) or offset < 0 or not isinstance(limit, int) or not 1 <= limit <= 200:
            raise invalid("offset은 0 이상, limit은 1~200입니다.")
        rows = self._company_rows()
        counts = {s: sum(1 for r in rows if r["stage"] == s) for s in STAGES}
        qq = (q or "").strip().lower()
        now = ts(self.gw.clock.now())
        out = []
        for r in rows:
            if stage and r["stage"] != stage:
                continue
            if owner and r["owner"] != owner:
                continue
            if qq and qq not in (r["company"] or "").lower() and qq not in (r["brn"] or ""):
                continue
            if stale_days:
                last = r["last_contact_at"]
                if r["stage"] in ("selling", "opted_out"):
                    continue
                if last and (datetime.fromisoformat(now) - datetime.fromisoformat(last)).days < stale_days:
                    continue
            out.append(r)
        order = {s: i for i, s in enumerate(("pending", "confirmed", "sent", "opened", "joining", "stopped",
                                             "selling", "opted_out"))}
        out.sort(key=lambda r: (order[r["stage"]], -r["households"], r["company"] or ""))
        return self._env(total=len(out), offset=offset, items=out[offset:offset + limit], stage_counts=counts,
                         stage_labels=dict(STAGE_TEXT))

    def _company(self, key: str) -> dict:
        row = next((r for r in self._company_rows() if r["key"] == key), None)
        if row is None:
            raise not_found("그런 회사가 없습니다.")
        return row

    def m_company_get(self, key: str) -> dict:
        gw = self.gw
        row = self._company(key)
        g = next((g for g in self._maker_groups() if g["group_key"] == key), None)
        keys = accounts.list_seller_keys(gw)
        sellers = [self._seller_item(sid, keys) for sid in row["seller_ids"]]
        products = []
        for p in (g or {}).get("products") or []:
            pid = p.get("product_id") or next((x for x, v in gw.products.items() if p["gtin"] in (v.get("gtins") or [])), None)
            offers = [f for f in gw.offers.values() if f.product_id == pid and f.seller_id in row["seller_ids"]] if pid else []
            products.append({"product_id": pid, "gtin": p["gtin"], "title": p.get("title"),
                             "households": p["households"],
                             "price": min((f.item for f in offers if f.status == "active"), default=None),
                             "offer_status": offers[0].status if offers else None})
        offers = [maker_offer._view(gw, o) for o in maker_offer._offers_for(gw, key, row["company"])] if g else []
        targets = {key, *row["seller_ids"]}
        history = [a for a in gw.admin_audit if a.get("target_id") in targets][-100:]
        return self._env(company=row, products=products, offers=offers, sellers=sellers,
                         keys=[k for k in keys if k["seller_id"] in row["seller_ids"]],
                         notes=list(_meta(gw, key)["notes"]), history=list(reversed(history)))

    def m_company_owner(self, key: str, idempotency_key: str, operator_id: str | None = None) -> dict:
        """담당 운영자 정하기 (빈 값이면 담당 없음)."""
        def run():
            self._company(key)
            meta = _meta(self.gw, key)
            name = None
            if operator_id:
                ops = [*accounts.list_operators(self.gw), *seed.OPERATORS.values()]  # 인증 앱 운영자 + 고정 토큰 운영자
                op = next((o for o in ops if o["operator_id"] == operator_id), None)
                if op is None:
                    raise not_found("그런 운영자가 없습니다.")
                name = op["name"]
            meta.update(owner=operator_id, owner_name=name)
            self._log("company.owner", "maker", key, None, owner=operator_id)
            return self._env(company=self._company(key))
        return self._write("admin.company.owner", idempotency_key, {"key": key, "operator_id": operator_id}, run)

    def m_company_note(self, key: str, text: str, idempotency_key: str) -> dict:
        if not isinstance(text, str) or not text.strip() or len(text) > 1000:
            raise invalid("메모는 1~1000자입니다.")

        def run():
            self._company(key)
            meta = _meta(self.gw, key)
            meta["notes"].append({"at": ts(self.gw.clock.now()), "by": self.op["operator_id"],
                                  "by_name": self.op["name"], "text": text.strip()})
            self._log("company.note", "maker", key, None)
            return self._env(notes=list(meta["notes"]))
        return self._write("admin.company.note", idempotency_key, {"key": key, "text": text}, run)

    def m_company_pause(self, key: str, pause: bool, reason: str, idempotency_key: str) -> dict:
        """판매 멈춤/다시 켜기. 이 회사의 판매자를 긴급 차단(seller)과 같은 기록으로 멈춘다(판매 조건도 함께)."""
        why = self._need_reason(reason)

        def run():
            row = self._company(key)
            if not row["seller_ids"]:
                raise invalid("아직 가입한 판매자가 없어 멈출 판매가 없습니다.")
            for sid in row["seller_ids"]:
                active = next((b for b in self.gw.blocks if b["target_type"] == "seller" and b["target_id"] == sid
                               and b["lifted_at"] is None), None)
                if pause and not active and self.gw.sellers[sid].get("status", "active") == "active":
                    self.m_block_create("seller", sid, why, f"{idempotency_key}:{sid}"[:128])
                elif not pause and active:
                    self.m_block_lift(active["block_id"], why, f"{idempotency_key}:{sid}"[:128])
            return self._env(company=self._company(key))
        return self._write("admin.company.pause", idempotency_key, {"key": key, "pause": pause}, run)
