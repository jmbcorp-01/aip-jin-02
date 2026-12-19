"""관제 콘솔 메서드 (`admin.*`, spec/v0.2/admin.md).

운영자가 부르는 메서드다. 에이전트·사용자·판매자 토큰으로는 부를 수 없고, 운영자 토큰과 역할로만 부른다.
모든 쓰기는 idempotency_key를 받고, 누가·언제·무엇을·왜 했는지 관제 감사 로그에 남긴다.
게이트웨이 상태(gateway.Gateway)를 그대로 다루며, 데모라 메모리에만 있다.
"""
from __future__ import annotations

import copy
import re
from datetime import datetime, timedelta
from typing import Any, Callable

from . import accounts, analytics, billing, categories, content, fx, notify, referral, schemas, seed, space
from .catalog_admin import CatalogOps
from .company_admin import CompanyOps
from .maker_admin import MakerOps
from .member_admin import MemberOps
from .proxy import ProxyOps
from .gateway import SPEC_VERSION, Gateway, GatewayError, invalid, money, new_id, not_found, ts

# 메서드 → 필요한 역할 (None = 로그인한 운영자 누구나 조회 가능)
ROLES: dict[str, str | None] = {
    "admin.me": None,
    "admin.dashboard": None,
    "admin.review.list": None,
    "admin.review.decide": "reviewer",
    "admin.claim.list": None,
    "admin.claim.decide": "reviewer",
    "admin.abuse.list": None,
    "admin.reward.revoke": "trust_safety",
    "admin.dispute.list": None,
    "admin.dispute.resolve": "reviewer",
    "admin.policy.list": None,
    "admin.policy.get": None,
    "admin.policy.propose": "policy_admin",
    "admin.policy.decide": "policy_admin",
    "admin.block.list": None,
    "admin.block.create": "trust_safety",
    "admin.block.lift": "trust_safety",
    "admin.audit.list": None,
    "admin.proxy.queue": None,
    "admin.proxy.assign": "proxy_ops",
    "admin.proxy.purchase": "proxy_ops",
    "admin.proxy.cancel": "proxy_ops",
    "admin.proxy.ship": "proxy_ops",
    "admin.proxy.stores": None,
    "admin.proxy.source.upsert": "proxy_ops",
    "admin.proxy.store.update": "proxy_ops",
    "admin.catalog.search": None,
    "admin.catalog.bulk": "reviewer",  # 판매 중지(suspend)는 trust_safety도 필요
    "admin.job.list": None,
    "admin.job.undo": "reviewer",  # 판매 중지를 되돌리려면 trust_safety도 필요
    "admin.catalog.export": None,
    "admin.review.flag": "reviewer",
    "admin.review.recognize": "reviewer",
    "admin.settings.get": None,
    # 우리 집 3D 공간: 분류→방 표 (aip_demo/space.py)
    "admin.space.get": None,
    "admin.space.update": "policy_admin",
    # 미션·레벨 사용기 검수·통계 (aip_demo/missions.py)
    "admin.mission.review.list": None,
    "admin.mission.review.decide": "reviewer",
    "admin.mission.stats": None,
    "admin.settings.update": "policy_admin",
    # 나라별 통화 (aip_demo/fx.py). 처음엔 꺼짐
    "admin.fx.get": None,
    "admin.fx.update": "policy_admin",
    "admin.fx.refresh": "policy_admin",
    # 앱 안내 글 (aip_demo/content.py)
    "admin.content.get": None,
    "admin.content.faq.save": "policy_admin",
    "admin.content.notice.save": "policy_admin",
    "admin.content.notice.delete": "policy_admin",
    "admin.content.company.save": "policy_admin",
    "admin.content.doc.publish": "policy_admin",
    "admin.operator.list": None,
    "admin.operator.create": "policy_admin",
    "admin.operator.update": "policy_admin",
    "admin.operator.reset_otp": "policy_admin",
    "admin.seller.list": None,
    "admin.seller.key.list": None,
    "admin.seller.key.issue": "policy_admin",
    "admin.seller.key.revoke": "policy_admin",
    "admin.seller.approve": "trust_safety",
    "admin.maker.candidates": None,
    "admin.maker.lookup": "reviewer",
    "admin.maker.confirm": "reviewer",
    "admin.maker.invite": "reviewer",
    "admin.maker.offer.preview": None,
    "admin.maker.offer.send": "reviewer",
    "admin.maker.offer.list": None,
    # 사용 통계 (aip_demo/analytics.py). 외부 제공용 내보내기는 정책 관리자만, 감사 로그에 남는다.
    "admin.stats.usage": None,
    "admin.stats.data": None,
    "admin.stats.regional": None,
    "admin.stats.export": "policy_admin",
    "admin.billing.overview": None,
    "admin.billing.settings.update": "policy_admin",
    "admin.billing.customer.save": "policy_admin",
    "admin.billing.invoice.get": None,
    "admin.billing.invoice.issue": "policy_admin",
    "admin.billing.invoice.paid": "policy_admin",
    "admin.billing.invoice.void": "policy_admin",
    "admin.billing.export": "policy_admin",
    # 회원 관리 (member_admin.py)
    "admin.member.search": None,
    "admin.member.get": None,
    "admin.member.hold": "trust_safety",
    "admin.member.suspend": "trust_safety",
    "admin.member.note": "reviewer",
    "admin.member.export": "policy_admin",
    # 제조사 관리 (company_admin.py)
    "admin.company.list": None,
    "admin.company.get": None,
    "admin.company.owner": "reviewer",
    "admin.company.note": "reviewer",
    "admin.company.pause": "trust_safety",
}

REJECTION_REASONS = {"not_a_product", "duplicate_photo", "prohibited_category", "fraud_suspected", "unreadable"}
BLOCK_TARGETS = {"agent", "seller", "offer", "product", "user"}
SIGNAL_LABELS = {
    "duplicate_photo": "다른 계정이 쓴 사진",
    "gtin_burst": "같은 상품을 짧은 시간에 여러 계정이 등록",
    "shared_device": "한 기기에서 여러 계정",
    "gallery_photo": "앨범에서 고른 사진",
    "assist_photo": "찍기 도움: 카메라가 어려운 분이 앨범 사진으로 등록",
    "assist_repeat": "중복 의심: 이 회원이 전에 쓴 사진과 같음",
    "similar_photo": "비슷한 사진: 다른 회원 사진과 비슷함 (같은 제품일 수 있어 사람이 확인)",
    "repeat_suspect": "반복 의심: 한 달 안에 의심 등록이 여러 번 (모두 사람 확인)",
    "operator_flag": "검수자가 어뷰징 의심으로 보냄",
    "barcode_mismatch": "앱이 읽은 바코드와 사진의 바코드가 다름",
    "photo_not_product": "사진 인식: 상품 사진이 아닌 것 같음",
    "no_barcode": "바코드 없음: 앞면 사진으로 상품·브랜드를 확인하세요",
}


class Admin(ProxyOps, CatalogOps, MakerOps, MemberOps, CompanyOps):
    """운영자 한 명의 세션. 운영자 정보는 전송 계층이 토큰으로 찾아 넘긴다."""

    def __init__(self, gw: Gateway, operator: dict):
        self.gw = gw
        self.op = operator

    # ------------------------------------------------------------ 공통

    def call(self, method: str, params: dict) -> dict:
        if method not in ROLES:
            raise KeyError(method)
        need = ROLES[method]
        if need and need not in self.op["roles"]:
            raise GatewayError("PERMISSION_DENIED", f"이 작업에는 '{need}' 역할이 필요합니다.")
        self.gw._sweep()
        fn: Callable[..., dict] = getattr(self, "m_" + method.removeprefix("admin.").replace(".", "_"))
        return fn(**params)

    def _write(self, method: str, key: str, params: dict, fn: Callable[[], dict]) -> dict:
        return self.gw._idempotent(method, key, params, fn, caller=self.op["operator_id"])

    def _log(self, action: str, target_type: str, target_id: str, reason: str | None = None, **detail: Any) -> None:
        self.gw.admin_audit.append({
            "audit_id": new_id("aud"), "at": ts(self.gw.clock.now()), "operator_id": self.op["operator_id"],
            "operator_name": self.op["name"], "action": action, "target_type": target_type,
            "target_id": target_id, "reason": reason, "detail": detail})

    @staticmethod
    def _need_reason(reason: str | None) -> str:
        if not reason or not reason.strip():
            raise invalid("사유(reason)를 적어 주세요. 감사 로그에 남습니다.")
        return reason.strip()[:500]

    @staticmethod
    def _env(**body) -> dict:
        return {"spec_version": SPEC_VERSION, **body}

    # ------------------------------------------------------------ 조회: 나, 대시보드

    def m_me(self) -> dict:
        return self._env(operator={"operator_id": self.op["operator_id"], "name": self.op["name"],
                                   "roles": list(self.op["roles"])})

    def m_dashboard(self) -> dict:
        gw = self.gw
        p = gw.current_policy()
        return self._env(
            now=ts(gw.clock.now()),
            counts={
                "review_queue": sum(r["status"] == "pending_review" for r in gw.registrations.values()),
                "claims_pending": sum(c["status"] == "pending" for c in gw.claims.values()),
                "abuse_cases": len(self._abuse_cases()),
                "disputes_open": sum(o.status == "disputed" for o in gw.orders.values()),
                "policies_pending": sum(m["status"] == "pending_approval" for m in gw.policy_meta.values()),
                "blocks_active": sum(b["lifted_at"] is None for b in gw.blocks),
                "rewards_pending": sum(e["status"] == "pending" for e in gw.rewards),
                "proxy_queue": sum(o.status == "proxy_queued" for o in gw.orders.values()),
                "proxy_overdue": sum(v["overdue"] for v in self.m_proxy_queue()["items"]),
                "sellers_pending": sum(s.get("status") == "pending_review" for s in gw.sellers.values()),
                "makers_ready": sum(g["threshold_met"] and g["status"] != "confirmed" for g in self._maker_groups()),
                "mission_reviews": sum(v["status"] == "pending_review" for v in (getattr(self.gw, "reviews", None) or {}).values()),
            },
            policy={"version": p["version"], "effective_from": p["effective_from"]},
        )

    # ------------------------------------------------------------ 사용 통계

    def m_stats_usage(self, days: int = 7) -> dict:
        """앱 사용 로그: 사용자 수, 등록 단계 전환, 화면, 오류·속도, 기기. 보관 기간 설정도 같이."""
        store = analytics.store_for(self.gw)
        return self._env(usage=analytics.summary(self.gw, store, days),
                         retention=analytics.retention_info(store, self.gw))

    def m_stats_data(self, days: int = 30) -> dict:
        """서버 데이터 통계: 등록·제품·리워드·재구매·주문·AI 비서·판매자."""
        return self._env(data=analytics.business(self.gw, days))

    def m_stats_regional(self, days: int = 90, level: str = "sido") -> dict:
        return self._env(regional=analytics.regional(self.gw, days, level))

    def m_stats_export(self, reason: str, days: int = 90, level: str = "sido", idempotency_key: str | None = None) -> dict:
        """외부 제공용 CSV (지역·제품 단위, 기준 미만 칸 제외). 누가 왜 내보냈는지 감사 로그에 남긴다."""
        why = self._need_reason(reason)
        csv = analytics.export_csv(self.gw, days, level)
        self._log("stats.export", "stats", f"regional:{level}:{days}d", why)
        return self._env(filename=f"nod-stats-{level}-{days}d.csv", csv=csv)

    # ------------------------------------------------------------ 등록 검수

    def _user_brief(self, uid: str) -> dict:
        u = self.gw.users.get(uid, {})
        if uid in self.gw.sellers:  # 판매자의 상품 등록 요청
            s = self.gw.sellers[uid]
            return {"user_id": uid, "display": f"판매자 {s['name']}", "status": s.get("status", "active"), "device_id": None}
        return {"user_id": uid, "display": u.get("display", uid), "status": u.get("status", "active"),
                "device_id": u.get("device_id")}

    def _review_view(self, r: dict) -> dict:
        gw = self.gw
        gtin = r.get("barcode") or (r.get("extracted") or {}).get("gtin")
        same = [x for x in gw.registrations.values()
                if gtin and x["registration_id"] != r["registration_id"]
                and (x.get("barcode") == gtin or (x.get("extracted") or {}).get("gtin") == gtin)]
        v = {"registration_id": r["registration_id"], "status": r["status"], "user": self._user_brief(r["user_id"]),
             "source": r.get("source", "user"),
             "images": copy.deepcopy(r["images"]), "signals": list(r.get("signals") or []),
             "same_gtin_registrations": len(same), "existing_product_id": gw._product_by_gtin(gtin) if gtin else None,
             "created_at": ts(r["created_at"])}
        if gtin:
            v["gtin"] = gtin
        if r.get("extracted"):
            v["extracted"] = copy.deepcopy(r["extracted"])
        if r.get("rejection_reason"):
            v["rejection_reason"] = r["rejection_reason"]
        if r.get("vision"):  # 사진 인식이 읽은 값 그대로 (extracted는 검수자가 고칠 수 있는 값)
            v["photo_ai"] = {k: copy.deepcopy(r["vision"].get(k)) for k in
                             ("is_product", "gtin", "gtin_unreadable", "title", "brand", "manufacturer", "package",
                              "category", "category_names", "model")}
        path = ((r.get("extracted") or {}).get("category") or {}).get("internal")
        if path and r["status"] == "pending_review":
            # 분류 목록에 없는 경로면 승인할 때 새로 만들어진다. 이름은 AI가 붙인 한국어 이름, 없으면 목록의 이름
            names = list((r.get("extracted") or {}).get("category_names") or [])
            known = categories.names(gw, path)
            v["category_new"] = categories.is_new(gw, path)
            v["category_names"] = [names[i] if i < len(names) and names[i] else known[i] for i in range(len(known))]
        if r.get("categories_created"):
            v["categories_created"] = list(r["categories_created"])
            if r.get("barcode_source"):
                v["barcode_source"] = r["barcode_source"]
        if r.get("product_id"):
            v["product_id"] = r["product_id"]
        if not gtin and r["status"] == "pending_review" and r.get("source") != "seller":
            # 바코드 없는 제품: 이름이 비슷한 상품 (같은 제품이면 "이 상품과 같아요"로 연결, 리워드 없음)
            v["similar_products"] = gw.similar_products(r)
        return v

    def m_review_list(self, status: str = "pending_review") -> dict:
        regs = sorted((r for r in self.gw.registrations.values() if r["status"] == status),
                      key=lambda r: r["created_at"])
        return self._env(items=[self._review_view(r) for r in regs],
                         photo_ai=bool(self.gw.__dict__.get("photo_ai_enabled")))

    def m_review_recognize(self, registration_id: str) -> dict:
        """사진 AI를 켜기 전에 올라온 검수 대기 등록: 사진을 다시 읽어 빈 칸을 채운다.
        사진 읽기(느림)는 전송 계층(rpc_http)이 먼저 해 둔다. 여기서는 읽은 값을 붙이기만 한다."""
        r = self.gw.registrations.get(registration_id)
        if not r:
            raise not_found("등록을 찾을 수 없습니다.")
        filled = r["status"] == "pending_review" and self.gw.refill_from_vision(r)
        return self._env(item=self._review_view(r), filled=bool(filled),
                         photo_ai=bool(self.gw.__dict__.get("photo_ai_enabled")))

    def m_review_decide(self, registration_id: str, approve: bool, idempotency_key: str,
                        title: str | None = None, brand: str | None = None, category: str | None = None,
                        rejection_reason: str | None = None, note: str | None = None,
                        product_id: str | None = None, manufacturer: str | None = None,
                        category_names: list | None = None, confirm_new: bool = False) -> dict:
        """승인할 때 product_id를 주면 이미 있는 상품으로 확정한다 (바코드 없는 등록이 기존 상품일 때).
        카테고리가 분류 목록에 없으면 새로 만든다 (category_names: 단계별 한국어 이름, 예 ["식품", "소스", "시럽"])."""
        params = dict(registration_id=registration_id, approve=approve, title=title, brand=brand,
                      category=category, rejection_reason=rejection_reason, note=note, product_id=product_id,
                      manufacturer=manufacturer, category_names=category_names, confirm_new=confirm_new)

        def run():
            gw = self.gw
            r = gw.registrations.get(registration_id)
            if not r:
                raise not_found("등록을 찾을 수 없습니다.")
            if r["status"] != "pending_review":
                raise invalid(f"검수 대기 중인 등록이 아닙니다 ({r['status']}).")
            if approve and product_id:
                gw.review_registration_demo(registration_id, True, product_id=product_id)
                self._log("review.approve", "registration", registration_id, note,
                          product_id=product_id, first=False)
            elif approve:
                ex = r.setdefault("extracted", {"gtin": r["barcode"]} if r.get("barcode") else {})
                if not (title or ex.get("title")) or not (category or ex.get("category")):
                    raise invalid("바코드 DB에 없는 상품입니다. 상품명(title)과 카테고리(category)를 넣어 주세요.")
                path = None
                if category:
                    path = categories.clean_path(category)
                    if not path:
                        raise invalid("카테고리 경로는 영문 소문자 1~3단계입니다 (예: food/sauce/syrup).")
                names = None
                if category_names is not None:
                    if (not isinstance(category_names, list) or len(category_names) > 3
                            or not all(isinstance(n, str) and len(n.strip()) <= 30 for n in category_names)):
                        raise invalid("category_names는 단계별 한국어 이름 3개 이하입니다.")
                    names = [n.strip() for n in category_names]
                if brand is not None:
                    ex["brand"] = brand
                if manufacturer is not None:
                    ex["manufacturer"] = manufacturer.strip()[:100]
                gw.review_registration_demo(registration_id, True, title, path, category_names=names,
                                            category_by=("operator:" + self.op["operator_id"]) if path or names else None,
                                            confirm_new=bool(confirm_new))
                self._log("review.approve", "registration", registration_id, note,
                          product_id=r.get("product_id"), first=r.get("is_first_registrant"),
                          categories_created=r.get("categories_created") or None)
            else:
                reason = rejection_reason or "not_a_product"
                if reason not in REJECTION_REASONS:
                    raise invalid(f"거절 사유는 {sorted(REJECTION_REASONS)} 중 하나입니다.")
                gw.review_registration_demo(registration_id, False, rejection_reason=reason)
                self._log("review.reject", "registration", registration_id, note, rejection_reason=reason)
            notify.registration_decided(gw, r)
            return self._env(item=self._review_view(r))

        return self._write("admin.review.decide", idempotency_key, params, run)

    def m_review_flag(self, registration_id: str, reason: str, idempotency_key: str) -> dict:
        """검수 중 어뷰징이 의심되면 어뷰징 사건으로 보낸다. 등록은 검수 대기로 두고(승인·거절은 사건을 본 뒤),
        같은 기기를 쓰는 계정과 함께 리워드 어뷰징 화면에 한 사건으로 묶인다."""
        def run():
            r = self.gw.registrations.get(registration_id)
            if not r:
                raise not_found("등록을 찾을 수 없습니다.")
            if r["status"] != "pending_review":
                raise invalid(f"검수 대기 중인 등록이 아닙니다 ({r['status']}).")
            if r.get("source") == "seller":
                raise invalid("판매자의 등록 요청은 리워드가 없어 어뷰징 사건으로 보내지 않습니다. 거절하세요.")
            why = self._need_reason(reason)
            sig = r.setdefault("signals", [])
            if "operator_flag" in sig:
                raise invalid("이미 어뷰징 사건으로 보낸 등록입니다.")
            sig.append("operator_flag")
            self._log("review.flag", "registration", registration_id, why, user_id=r["user_id"])
            return self._env(item=self._review_view(r))

        return self._write("admin.review.flag", idempotency_key,
                           {"registration_id": registration_id, "reason": reason}, run)

    # ------------------------------------------------------------ Claim 심사

    def _claim_view(self, c: dict) -> dict:
        gw = self.gw
        s = gw.sellers[c["seller_id"]]
        p = gw.products[c["product_id"]]
        t = c["terms"]
        competing = [gw.offer_view(o) for o in gw.offers.values()
                     if o.product_id == c["product_id"] and o.status == "active"]
        return {"claim_id": c["claim_id"], "status": c["status"],
                "seller": {"seller_id": c["seller_id"], "name": s["name"], "trust": s["trust"],
                           "joined_at": ts(s["joined_at"]), "status": s.get("status", "active")},
                "product": {"product_id": p["product_id"], "title": p["title"], "category": p["category"]["internal"],
                            "gtins": list(p["gtins"])},
                "terms": {"item": money(t["item"]), "shipping": money(t["shipping"]),
                          "total": money(t["item"] + t["shipping"]), "stock": t["stock"],
                          "ship_days": list(t["ship_days"])},
                "documents": copy.deepcopy(c["documents"]),
                "competing_offers": competing,
                "submitted_at": ts(c["submitted_at"]),
                "decided_at": ts(c["decided_at"]) if c["decided_at"] else None,
                "decided_by": c["decided_by"], "offer_id": c["offer_id"], "note": c["note"]}

    def m_claim_list(self, status: str | None = "pending") -> dict:
        cs = sorted((c for c in self.gw.claims.values() if not status or c["status"] == status),
                    key=lambda c: c["submitted_at"])
        return self._env(items=[self._claim_view(c) for c in cs])

    def m_claim_decide(self, claim_id: str, approve: bool, idempotency_key: str, note: str | None = None) -> dict:
        def run():
            c = self.gw.claims.get(claim_id)
            if not c:
                raise not_found("Claim 신청을 찾을 수 없습니다.")
            if c["status"] != "pending":
                raise invalid(f"심사 대기 중인 신청이 아닙니다 ({c['status']}).")
            if approve:
                self.gw._activate_claim(c, self.op["operator_id"])
                c["note"] = note
                self._log("claim.approve", "claim", claim_id, note, offer_id=c["offer_id"])
            else:
                reason = self._need_reason(note)
                c.update(status="rejected", decided_at=self.gw.clock.now(), decided_by=self.op["operator_id"],
                         note=reason)
                self._log("claim.reject", "claim", claim_id, reason)
            return self._env(item=self._claim_view(c))

        return self._write("admin.claim.decide", idempotency_key,
                           {"claim_id": claim_id, "approve": approve, "note": note}, run)

    # ------------------------------------------------------------ 리워드 어뷰징

    def _abuse_cases(self) -> list[dict]:
        """신호가 있는 등록을 기기 단위로 묶는다. 같은 기기를 쓰는 계정은 한 사건으로 본다."""
        gw = self.gw
        # 앨범 사진은 검수로 보내는 표시일 뿐이라 그것만으로는 사건을 만들지 않는다
        flagged = [r for r in gw.registrations.values() if set(r.get("signals") or []) - {"gallery_photo", "no_barcode", "assist_photo"}]
        groups: dict[str, set[str]] = {}
        for r in flagged:
            dev = gw.users.get(r["user_id"], {}).get("device_id") or r["user_id"]
            groups.setdefault(dev, set()).add(r["user_id"])
        for dev, uids in groups.items():
            uids.update(u["user_id"] for u in gw.users.values() if u.get("device_id") == dev)
        cases = []
        for dev, uids in sorted(groups.items()):
            regs = [r for r in gw.registrations.values() if r["user_id"] in uids]
            entries = [e for e in gw.rewards if e["user_id"] in uids]
            signals = sorted({s for r in regs for s in (r.get("signals") or [])})
            cases.append({
                "case_id": "case_" + dev.split("_", 1)[-1],
                "device_id": dev if dev.startswith("dev_") else None,
                "users": [{**self._user_brief(u),
                           "registrations": sum(r["user_id"] == u for r in regs),
                           "approved": sum(r["user_id"] == u and r["status"] == "approved" for r in regs)}
                          for u in sorted(uids)],
                "signals": [{"code": s, "label": SIGNAL_LABELS.get(s, s)} for s in signals],
                "registrations": [self._review_view(r) for r in sorted(regs, key=lambda r: r["created_at"])],
                "rewards": [self._reward_view(e) for e in entries],
                "pending_reward": money(sum(e["amount"] for e in entries if e["status"] == "pending")),
                "resolved": all(e["status"] != "pending" for e in entries)
                and all(gw.users.get(u, {}).get("status") == "suspended" for u in uids),
            })
        return [c for c in cases if not c["resolved"]]

    @staticmethod
    def _reward_view(e: dict) -> dict:
        return {"entry_id": e["entry_id"], "user_id": e["user_id"], "type": e["type"], "amount": money(e["amount"]),
                "status": e["status"], "product_id": e.get("product_id"), "available_at": ts(e["available_at"]),
                **({"policy_version": e["policy_version"], "period": e.get("period")} if e.get("policy_version") else {})}

    def m_abuse_list(self) -> dict:
        return self._env(items=self._abuse_cases())

    def m_reward_revoke(self, user_ids: list[str], reason: str, idempotency_key: str,
                        exclude_from_demand: bool = True) -> dict:
        """대기 중인 리워드를 회수한다. 확정(granted)된 리워드는 회수하지 않는다 (별도 환수 절차).
        exclude_from_demand면 이 계정들의 승인 등록을 실수요 신호(verified_owners)에서 뺀다."""
        def run():
            gw = self.gw
            why = self._need_reason(reason)
            unknown = [u for u in user_ids if u not in gw.users]
            if not user_ids or unknown:
                raise not_found(f"사용자를 찾을 수 없습니다: {unknown or '(없음)'}")
            revoked = []
            for e in gw.rewards:
                if e["user_id"] in user_ids and e["status"] == "pending":
                    e["status"] = "revoked"
                    revoked.append(self._reward_view(e))
                    for r in gw.registrations.values():
                        if r["registration_id"] == e.get("registration_id") and r["reward"]["status"] == "pending":
                            r["reward"]["status"] = "revoked"
            excluded = 0
            if exclude_from_demand:
                for r in gw.registrations.values():
                    if r["user_id"] in user_ids and r["status"] == "approved" and not r.get("demand_excluded"):
                        d = gw.products[r["product_id"]]["demand"]
                        d["verified_owners"] = max(d.get("verified_owners", 0) - 1, 0)
                        r["demand_excluded"] = True
                        excluded += 1
            self._log("reward.revoke", "user", ",".join(user_ids), why,
                      revoked=len(revoked), demand_excluded=excluded)
            return self._env(revoked=revoked, demand_excluded=excluded)

        return self._write("admin.reward.revoke", idempotency_key,
                           {"user_ids": user_ids, "reason": reason, "exclude": exclude_from_demand}, run)

    # ------------------------------------------------------------ 분쟁

    def _dispute_view(self, o) -> dict:
        gw = self.gw
        v = {"order": gw.order_view(o), "product_title": gw.products[o.product_id]["title"], "agent_id": o.agent_id}
        if o.seller_id:
            v["seller"] = {"seller_id": o.seller_id, "name": gw.sellers[o.seller_id]["name"]}
        req = next((e for e in reversed(o.events) if e["status"] == "disputed"), None)
        v["dispute_reason"] = (req or {}).get("note", "")
        if o.seller_response:
            v["seller_response"] = {**o.seller_response, "at": ts(o.seller_response["at"])}
        return v

    def m_dispute_list(self, status: str = "disputed") -> dict:
        os_ = sorted((o for o in self.gw.orders.values() if o.status == status), key=lambda o: o.created_at)
        return self._env(items=[self._dispute_view(o) for o in os_])

    def m_dispute_resolve(self, order_id: str, decision: str, note: str, idempotency_key: str) -> dict:
        """refund = 반품 입고 확인 후 PG 에스크로 환불 지시, reject = 반품 거절하고 정산 진행."""
        def run():
            o = self.gw.orders.get(order_id)
            if not o:
                raise not_found("주문을 찾을 수 없습니다.")
            if decision not in ("refund", "reject"):
                raise invalid("decision은 refund 또는 reject입니다.")
            why = self._need_reason(note)
            self.gw.resolve_return_demo(order_id, decision == "refund")
            o.events[-1]["note"] += f" (관제 {self.op['name']}: {why})"
            self._log("dispute." + decision, "order", order_id, why)
            return self._env(item=self._dispute_view(o))

        return self._write("admin.dispute.resolve", idempotency_key,
                           {"order_id": order_id, "decision": decision, "note": note}, run)

    # ------------------------------------------------------------ 정책 버전 (제안 → 다른 운영자 승인)

    def _policy_status(self, p: dict) -> str:
        m = self.gw.policy_meta[p["version"]]
        if m["status"] != "approved":
            return m["status"]
        current = self.gw.current_policy()["version"]
        if p["version"] == current:
            return "active"
        return "scheduled" if datetime.fromisoformat(p["effective_from"]) > self.gw.clock.now() else "superseded"

    def _policy_view(self, p: dict, with_diff: bool = True) -> dict:
        m = self.gw.policy_meta[p["version"]]
        v = {"version": p["version"], "effective_from": p["effective_from"], "status": self._policy_status(p),
             "proposed_by": m["proposed_by"], "proposed_at": ts(m["proposed_at"]),
             "decided_by": m["decided_by"], "decided_at": ts(m["decided_at"]) if m["decided_at"] else None,
             "note": m["note"]}
        if with_diff:
            v["changes"] = diff(self.gw.current_policy(), p)
        periods = referral.period_states(p, self.gw.clock.now())
        if periods:
            v["reward_periods"] = periods
        return v

    def m_policy_list(self) -> dict:
        ps = sorted(self.gw.policies, key=lambda p: (p["effective_from"], p["version"]), reverse=True)
        return self._env(items=[self._policy_view(p) for p in ps])

    def m_policy_get(self, version: str) -> dict:
        p = next((p for p in self.gw.policies if p["version"] == version), None)
        if not p:
            raise not_found("정책 버전을 찾을 수 없습니다.")
        return self._env(item=self._policy_view(p), policy=copy.deepcopy(p))

    def m_policy_propose(self, policy: dict, idempotency_key: str, note: str | None = None) -> dict:
        def run():
            if not isinstance(policy, dict):
                raise invalid("policy는 객체입니다.")
            problems = schemas.errors("fee-policy", policy)
            if problems:
                raise invalid("정책 스키마 위반: " + "; ".join(problems[:5]))
            try:
                eff = datetime.fromisoformat(policy["effective_from"])
            except ValueError:
                raise invalid("effective_from은 RFC 3339 시각입니다.")
            if eff < self.gw.clock.now():
                raise invalid("지난 시각으로 정책을 적용할 수 없습니다. 지금 이후로 예약하세요.")
            p = {k: v for k, v in policy.items() if k != "approved_by"}
            self.gw.set_fee_policy(p, status="pending_approval", proposed_by=self.op["operator_id"])
            self.gw.policy_meta[p["version"]]["note"] = note
            self._log("policy.propose", "policy", p["version"], note, effective_from=p["effective_from"])
            return self._env(item=self._policy_view(p))

        return self._write("admin.policy.propose", idempotency_key, {"policy": policy, "note": note}, run)

    def m_policy_decide(self, version: str, approve: bool, idempotency_key: str, note: str | None = None) -> dict:
        def run():
            gw = self.gw
            p = next((p for p in gw.policies if p["version"] == version), None)
            if not p:
                raise not_found("정책 버전을 찾을 수 없습니다.")
            m = gw.policy_meta[version]
            if m["status"] != "pending_approval":
                raise invalid(f"승인 대기 중인 정책이 아닙니다 ({m['status']}).")
            if m["proposed_by"] == self.op["operator_id"]:
                raise GatewayError("PERMISSION_DENIED", "제안한 사람은 승인할 수 없습니다. 다른 운영자가 승인해야 합니다.")
            if approve and datetime.fromisoformat(p["effective_from"]) < gw.clock.now():
                raise invalid("적용 시각이 이미 지났습니다. 새 시각으로 다시 제안하세요.")
            why = note if approve else self._need_reason(note)
            m.update(status="approved" if approve else "rejected", decided_by=self.op["operator_id"],
                     decided_at=gw.clock.now())
            if approve:
                p["approved_by"] = self.op["operator_id"]
            else:
                m["note"] = why
            self._log("policy." + ("approve" if approve else "reject"), "policy", version, note)
            return self._env(item=self._policy_view(p))

        return self._write("admin.policy.decide", idempotency_key,
                           {"version": version, "approve": approve, "note": note}, run)

    # ------------------------------------------------------------ 설정 (운영 값 몇 가지는 바로 적용)
    # 금액·수수료처럼 돈이 바뀌는 값은 정책 버전(제안 → 다른 운영자 승인)으로만 바꾼다.
    # 여기 값은 운영 속도 조절이라 policy_admin 한 사람이 사유를 남기고 바로 바꾼다 (새 정책 버전 + 감사 로그).

    # 키: operational.reward 안의 경로, 종류, 최소, 최대, 이름. 금액은 원.
    SETTINGS = [
        ("pending_days", int, 0, 30, "리워드 확인 기간(일)"),
        ("daily_registration_limit", int, 1, 200, "하루 등록 한도(개)"),
        ("assist_daily_limit", int, 0, 200, "찍기 도움(앨범) 하루 한도(개)"),
        ("abuse_review_after", int, 0, 50, "반복 의심: 한 달 안 의심 등록이 이 횟수면 그 뒤 등록은 모두 사람 확인 (0이면 끔)"),
        ("assist_max_age_minutes", int, 0, 1440, "찍기 도움 사진 유효 시간(분, 찍은 지 이 시간 안의 사진만. 0이면 검사 안 함)"),
        ("starter_bonus.count", int, 1, 50, "처음 등록 보너스 개수"),
        ("starter_bonus.amount", int, 0, 100_000, "처음 등록 보너스(원)"),
        ("first_registration.amount", int, 0, 10_000, "아무도 안 올린 제품(원)"),
        ("extra_registration.from", int, 1, 1000, "추가 등록 시작(번째)"),
        ("extra_registration.to", int, 1, 1000, "추가 등록 끝(번째)"),
        ("extra_registration.amount", int, 0, 10_000, "추가 등록(원)"),
        ("referral_bonus.amount", int, 0, 100_000, "초대 보너스(원)"),
        ("referral_bonus.max_referrals", int, 0, 100, "초대 최대 인원"),
        ("sale_share_bps", int, 0, 2000, "판매 나눔 비율(bp, 100=1%)"),
        ("sale_share_confirmed", bool, None, None, "판매 나눔 비율을 앱에 보이기"),
        # 미션·레벨과 사용기 (aip_demo/missions.py)
        ("missions.enabled", bool, None, None, "미션·레벨 켜기"),
        ("missions.base_slots", int, 1, 1000, "기본 등록 칸(개)"),
        ("missions.review_amount", int, 0, 10_000, "연구 감사 리워드(원)"),
        ("missions.slots_per_review", int, 0, 100, "사용기 1개당 여는 칸(개)"),
        ("missions.level3_reviews", int, 1, 1000, "레벨 3 기준 사용기 수(개)"),
        ("missions.level3_slots", int, 0, 10_000, "레벨 3 여는 칸(개)"),
        ("missions.after_level3_amount", int, 0, 10_000, "레벨 3 이후 사용기(원)"),
        ("missions.min_chars", int, 1, 100, "한 줄 최소 글자(자)"),
        ("missions.ai_pass", int, 0, 100, "AI 자동 통과 점수"),
        ("missions.ai_reject", int, 0, 100, "AI 다시 쓰기 점수"),
        ("missions.sample_pct", int, 0, 100, "무작위 사람 검수(%)"),
        ("missions.daily_reviews", int, 1, 200, "하루 사용기 한도(개)"),
        ("missions.monthly_budget", int, 0, 1_000_000_000, "월 연구 감사 리워드 예산(원, 0=없음)"),
        # 승인 축하 화면 (aip_demo/celebrate.py)
        ("celebrate.enabled", bool, None, None, "승인 축하 화면 켜기"),
        ("celebrate.daily_full", int, 0, 20, "하루 전체 화면 축하(번)"),
    ]
    SETTINGS_RANGE = {"pending_days": (0, 30)}

    @staticmethod
    def _reward_get(reward: dict, key: str):
        from . import referral
        node: Any = reward
        for part in key.split("."):
            node = node.get(part) if isinstance(node, dict) else None
        if node is None:  # 정책에 없으면 프로그램 기본값 (예전 정책 버전)
            node = referral.DEFAULT_PROGRAM
            for part in key.split("."):
                node = node.get(part) if isinstance(node, dict) else None
        if node is None:
            node = 7 if key == "pending_days" else 20 if key in ("daily_registration_limit", "assist_daily_limit") else 5 if key == "assist_max_age_minutes" else 3 if key == "abuse_review_after" else 0
        return node

    def _settings_view(self) -> dict:
        gw = self.gw
        cur = gw.current_policy()
        reward = (cur.get("operational") or {}).get("reward") or {}
        pending = [e for e in gw.rewards if e["status"] == "pending"]
        values = {k: (bool if t is bool else int)(self._reward_get(reward, k)) for k, t, *_ in self.SETTINGS}
        return {"pending_days": values["pending_days"], "values": values,
                "policy_version": cur["version"], "pending_rewards": len(pending),
                "pending_amount": money(sum(e["amount"] for e in pending)),
                "payout": copy.deepcopy(reward.get("payout") or {})}

    # ------------------------------------------------------------ 사용기 검수 (미션·레벨)

    def m_mission_review_list(self, status: str = "pending_review") -> dict:
        if status not in ("pending_review", "sample", "approved", "rejected"):
            raise invalid("status는 pending_review, sample, approved, rejected 중 하나입니다.")
        from . import missions
        items = missions.admin_queue(self.gw, status)
        return self._env(items=items, stats=missions.admin_stats(self.gw))

    def m_mission_review_decide(self, review_id: str, approve: bool, idempotency_key: str,
                                note: str | None = None) -> dict:
        from . import missions

        def run():
            why = note if approve else self._need_reason(note)
            v = missions.decide(self.gw, review_id, approve)
            self._log("mission.review." + ("approve" if approve else "reject"), "review", review_id, why)
            item = next((x for x in missions.admin_queue(self.gw, v["status"]) if x["review_id"] == review_id), None)
            return self._env(item=item or {"review_id": review_id, "status": v["status"]})

        return self._write("admin.mission.review.decide", idempotency_key,
                           {"review_id": review_id, "approve": approve, "note": note}, run)

    def m_mission_stats(self) -> dict:
        from . import missions
        return self._env(stats=missions.admin_stats(self.gw))

    def m_fx_get(self) -> dict:
        return self._env(fx=fx.admin_view(self.gw))

    def m_fx_update(self, reason: str, idempotency_key: str, changes: dict) -> dict:
        """나라별 통화 켜고 끄기·환율 여유. policy_admin 한 사람이 사유를 쓰고 바로 (감사 로그)."""
        def run():
            why = self._need_reason(reason)
            diff = fx.update(self.gw, changes)
            if diff:
                self._log("fx.update", "settings", "fx", why, changes=diff)
            return self._env(fx=fx.admin_view(self.gw), changed=diff)
        return self._write("admin.fx.update", idempotency_key, {"changes": changes, "reason": reason}, run)

    def m_fx_refresh(self) -> dict:
        """환율 지금 받기 (보통은 서버가 하루 한 번 받는다)."""
        out = fx.refresh(self.gw)
        self._log("fx.refresh", "settings", "fx", None, **out)
        return self._env(fx=fx.admin_view(self.gw), refresh=out)

    def m_space_get(self) -> dict:
        return self._env(**space.admin_view(self.gw))

    def m_space_update(self, preset: str, reason: str, idempotency_key: str, map: dict | None = None,
                       reset: bool = False) -> dict:
        """분류→방 표를 바로 바꾼다 (policy_admin 한 사람, 사유 필수, 새 정책 버전 + 감사 로그).
        reset이면 그 공간은 서버 기본 표로 돌아간다. 사용자 앱은 다음에 3D 화면을 열 때부터 새 표를 쓴다."""
        def run():
            why = self._need_reason(reason)
            if preset not in space.TYPES:
                raise invalid("공간은 home 또는 office예요.")
            new = None if reset else space.check_map(preset, map)
            gw = self.gw
            cur = gw.current_policy()
            before = space.space_map(gw)[preset]
            after = space.DEFAULT_MAP[preset] if new is None else new
            p = copy.deepcopy(cur)
            sm = p.setdefault("operational", {}).setdefault("space_map", {})
            if new is None:
                sm.pop(preset, None)
                if not sm:
                    p["operational"].pop("space_map")
            else:
                sm[preset] = new
            if p["operational"] != cur["operational"]:
                base = re.sub(r"-s\d+$", "", cur["version"])
                n = 1
                while any(x["version"] == f"{base}-s{n}" for x in gw.policies):
                    n += 1
                p["version"] = f"{base}-s{n}"
                p["effective_from"] = gw.clock.now().isoformat(timespec="seconds")
                p["approved_by"] = self.op["operator_id"]
                gw.set_fee_policy(p, status="approved", proposed_by=self.op["operator_id"])
                label = "집" if preset == "home" else "사무실"
                gw.policy_meta[p["version"]]["note"] = f"3D 공간 {label} 분류→방 표" + (" 기본값으로" if new is None else "") + f" ({why})"
            changed = {k: {"before": before.get(k), "after": after.get(k)} for k in sorted(set(before) | set(after))
                       if before.get(k) != after.get(k)}
            self._log("space.update", "policy", gw.current_policy()["version"], why, preset=preset, reset=reset, changed=changed)
            return self._env(**space.admin_view(gw))

        return self._write("admin.space.update", idempotency_key,
                           {"preset": preset, "map": map, "reason": reason, "reset": reset}, run)

    def m_settings_get(self) -> dict:
        return self._env(settings=self._settings_view())

    def m_settings_update(self, reason: str, idempotency_key: str, pending_days: int | None = None,
                          values: dict | None = None, apply_to_pending: bool = False) -> dict:
        """리워드 금액·조건을 바로 바꾼다 (policy_admin 한 사람, 사유 필수, 새 정책 버전 + 감사 로그).
        apply_to_pending이면 지금 확인 중인 리워드의 지급일도 (적립일 + 확인 기간)으로 다시 잡는다."""
        def run():
            why = self._need_reason(reason)
            spec = {k: (t, lo, hi, label) for k, t, lo, hi, label in self.SETTINGS}
            want = dict(values or {})
            if not isinstance(values, (dict, type(None))):
                raise invalid("values는 객체입니다.")
            if pending_days is not None:
                want["pending_days"] = pending_days
            for k, v in want.items():
                if k not in spec:
                    raise invalid(f"바꿀 수 없는 설정입니다: {k}")
                t, lo, hi, label = spec[k]
                if t is bool:
                    if not isinstance(v, bool):
                        raise invalid(f"{label}은(는) 켜기/끄기입니다.")
                elif isinstance(v, bool) or not isinstance(v, int) or not lo <= v <= hi:
                    raise invalid(f"{label}은(는) {lo}~{hi} 사이 숫자입니다.")
            gw = self.gw
            cur = gw.current_policy()
            before = self._settings_view()["values"]
            merged = {**before, **want}
            if merged["extra_registration.from"] > merged["extra_registration.to"]:
                raise invalid("추가 등록 시작 번째가 끝 번째보다 클 수 없습니다.")
            if merged["missions.ai_reject"] > merged["missions.ai_pass"]:
                raise invalid("AI 다시 쓰기 점수가 자동 통과 점수보다 클 수 없습니다.")
            changed = {k: {"before": before[k], "after": v} for k, v in want.items() if before[k] != v}
            if changed:
                now = gw.clock.now()
                p = copy.deepcopy(cur)
                base = re.sub(r"-s\d+$", "", cur["version"])
                n = 1
                while any(x["version"] == f"{base}-s{n}" for x in gw.policies):
                    n += 1
                p["version"] = f"{base}-s{n}"
                p["effective_from"] = now.isoformat(timespec="seconds")
                p["approved_by"] = self.op["operator_id"]
                reward = p.setdefault("operational", {}).setdefault("reward", {})
                for k in changed:
                    *path, last = k.split(".")
                    node = reward
                    for part in path:
                        if not isinstance(node.get(part), dict):
                            from . import referral
                            node[part] = copy.deepcopy(referral.DEFAULT_PROGRAM.get(part) or {})
                        node = node[part]
                        if part != "payout":
                            node.setdefault("currency", "KRW")
                    node[last] = want[k]
                gw.set_fee_policy(p, status="approved", proposed_by=self.op["operator_id"])
                spec_label = {k: spec[k][3] for k in changed}
                gw.policy_meta[p["version"]]["note"] = "설정: " + ", ".join(
                    f"{spec_label[k]} {c['before']} → {c['after']}" for k, c in changed.items()) + f" ({why})"
            if want.get("missions.enabled") and not getattr(gw, "missions_enabled_at", None):
                gw.missions_enabled_at = gw.clock.now()  # 이보다 먼저 등록한 칸은 그대로 인정 (missions.state)
            moved = 0
            days = merged["pending_days"]
            if apply_to_pending:
                for e in gw.rewards:
                    if e["status"] == "pending":
                        e["available_at"] = e["created_at"] + timedelta(days=days)
                        moved += 1
                gw._sweep()  # 새 지급일이 이미 지났으면 바로 확정
            detail = {k: c for k, c in changed.items()}
            if "pending_days" in changed:
                detail["pending_days"] = changed["pending_days"]
            self._log("settings.update", "policy", gw.current_policy()["version"], why,
                      changed=detail, rescheduled=moved)
            return self._env(settings=self._settings_view(), rescheduled=moved)

        return self._write("admin.settings.update", idempotency_key,
                           {"pending_days": pending_days, "values": values, "reason": reason,
                            "apply_to_pending": apply_to_pending}, run)

    # ------------------------------------------------------------ 앱 안내 글 (FAQ·공지·사업자 정보·약관)

    def m_content_get(self) -> dict:
        return self._env(content=content.admin_view(self.gw))

    def _content_write(self, method: str, key: str | None, params: dict, fn: Callable[[], dict]) -> dict:
        return self._write(method, key, params, fn) if key else fn()

    def m_content_faq_save(self, items: list, reason: str, idempotency_key: str | None = None) -> dict:
        why = self._need_reason(reason)

        def run() -> dict:
            r = content.faq_save(self.gw, items)
            self._log("content.faq.save", "content", "faq", why, **r)
            return self._env(content=content.admin_view(self.gw))
        return self._content_write("admin.content.faq.save", idempotency_key, {"items": items, "reason": reason}, run)

    def m_content_notice_save(self, title: str, body: str, reason: str, notice_id: str | None = None,
                              pinned: bool = False, idempotency_key: str | None = None) -> dict:
        why = self._need_reason(reason)

        def run() -> dict:
            n = content.notice_save(self.gw, notice_id, title, body, pinned)
            self._log("content.notice.save", "notice", n["notice_id"], why, title=n["title"], new=notice_id is None)
            return self._env(notice=dict(n), content=content.admin_view(self.gw))
        return self._content_write("admin.content.notice.save", idempotency_key,
                                   {"title": title, "body": body, "notice_id": notice_id, "pinned": pinned,
                                    "reason": reason}, run)

    def m_content_notice_delete(self, notice_id: str, reason: str, idempotency_key: str | None = None) -> dict:
        why = self._need_reason(reason)

        def run() -> dict:
            n = content.notice_delete(self.gw, notice_id)
            self._log("content.notice.delete", "notice", notice_id, why, title=n["title"])
            return self._env(content=content.admin_view(self.gw))
        return self._content_write("admin.content.notice.delete", idempotency_key,
                                   {"notice_id": notice_id, "reason": reason}, run)

    def m_content_company_save(self, values: dict, reason: str, idempotency_key: str | None = None) -> dict:
        why = self._need_reason(reason)

        def run() -> dict:
            changed = content.company_save(self.gw, values)
            if not changed:
                raise invalid("바뀐 값이 없습니다.")
            self._log("content.company.save", "content", "company", why, changed=changed)
            return self._env(content=content.admin_view(self.gw))
        return self._content_write("admin.content.company.save", idempotency_key,
                                   {"values": values, "reason": reason}, run)

    def m_content_doc_publish(self, doc: str, body: str, summary: str, reason: str,
                              effective_at: str | None = None, notify: bool = False,
                              idempotency_key: str | None = None) -> dict:
        why = self._need_reason(reason)

        def run() -> dict:
            r = content.doc_publish(self.gw, doc, body, summary, effective_at, notify, self.op["name"])
            v = r["version"]
            self._log("content.doc.publish", "legal", f"{doc}-v{v['version']}", why, summary=v["summary"],
                      effective_at=v["effective_at"], notify=v["notify"])
            return self._env(published={k: v[k] for k in ("version", "effective_at", "published_at", "summary",
                                                             "notify")},
                             notice=r["notice"], content=content.admin_view(self.gw))
        return self._content_write("admin.content.doc.publish", idempotency_key,
                                   {"doc": doc, "body": body, "summary": summary, "effective_at": effective_at,
                                    "notify": notify, "reason": reason}, run)

    # ------------------------------------------------------------ 긴급 차단

    def _block_view(self, b: dict) -> dict:
        return {k: (ts(v) if isinstance(v, datetime) else copy.deepcopy(v)) for k, v in b.items()}

    def m_block_list(self, active_only: bool = False) -> dict:
        bs = [b for b in self.gw.blocks if not active_only or b["lifted_at"] is None]
        return self._env(items=[self._block_view(b) for b in sorted(bs, key=lambda b: b["created_at"], reverse=True)])

    def _release_holds(self, offer_ids: set[str]) -> int:
        n = 0
        for h in self.gw.holds.values():
            if h.status == "active" and h.offer_id in offer_ids:
                h.status = "released"
                self.gw._unreserve(h)
                n += 1
        return n

    def m_block_create(self, target_type: str, target_id: str, reason: str, idempotency_key: str) -> dict:
        """즉시 효력. agent=모든 호출 AGENT_BLOCKED, seller·offer·product=판매 중지와 진행 중 홀드 해제,
        user=등록 차단(ACCOUNT_SUSPENDED). 이미 들어온 주문은 그대로 두고 분쟁·취소 절차로 처리한다."""
        def run():
            gw = self.gw
            why = self._need_reason(reason)
            if target_type not in BLOCK_TARGETS:
                raise invalid(f"target_type은 {sorted(BLOCK_TARGETS)} 중 하나입니다.")
            if any(b["target_type"] == target_type and b["target_id"] == target_id and b["lifted_at"] is None
                   for b in gw.blocks):
                raise invalid("이미 차단된 대상입니다.")
            affected: list[str] = []
            if target_type == "agent":
                gw.blocked_agents.add(target_id)
            elif target_type == "user":
                if target_id not in gw.users:
                    raise not_found("사용자를 찾을 수 없습니다.")
                gw.users[target_id]["status"] = "suspended"
            else:
                if target_type == "seller":
                    if target_id not in gw.sellers:
                        raise not_found("판매자를 찾을 수 없습니다.")
                    gw.sellers[target_id]["status"] = "suspended"
                    offers = [o for o in gw.offers.values() if o.seller_id == target_id]
                elif target_type == "offer":
                    if target_id not in gw.offers:
                        raise not_found("판매 조건을 찾을 수 없습니다.")
                    offers = [gw.offers[target_id]]
                else:
                    if target_id not in gw.products:
                        raise not_found("상품을 찾을 수 없습니다.")
                    gw.products[target_id]["catalog_status"] = "suspended"
                    offers = [o for o in gw.offers.values() if o.product_id == target_id]
                for o in offers:
                    if target_type != "product" and o.status == "active":
                        o.status = "suspended"
                        affected.append(o.offer_id)
                released = self._release_holds({o.offer_id for o in offers})
            b = {"block_id": new_id("blk"), "target_type": target_type, "target_id": target_id, "reason": why,
                 "created_by": self.op["operator_id"], "created_at": gw.clock.now(),
                 "suspended_offers": affected, "lifted_at": None, "lifted_by": None, "lift_reason": None}
            if target_type in ("seller", "offer", "product"):
                b["released_holds"] = released
            gw.blocks.append(b)
            self._log("block.create", target_type, target_id, why)
            return self._env(item=self._block_view(b))

        return self._write("admin.block.create", idempotency_key,
                           {"target_type": target_type, "target_id": target_id, "reason": reason}, run)

    def m_block_lift(self, block_id: str, reason: str, idempotency_key: str) -> dict:
        def run():
            gw = self.gw
            b = next((b for b in gw.blocks if b["block_id"] == block_id), None)
            if not b:
                raise not_found("차단을 찾을 수 없습니다.")
            if b["lifted_at"] is not None:
                raise invalid("이미 풀린 차단입니다.")
            why = self._need_reason(reason)
            t, tid = b["target_type"], b["target_id"]
            if t == "agent":
                gw.blocked_agents.discard(tid)
            elif t == "user":
                gw.users[tid]["status"] = "active"
            elif t == "seller":
                gw.sellers[tid]["status"] = "active"
            elif t == "product":
                gw.products[tid]["catalog_status"] = "approved"
            for oid in b["suspended_offers"]:
                if gw.offers[oid].status == "suspended":
                    gw.offers[oid].status = "active"
            b.update(lifted_at=gw.clock.now(), lifted_by=self.op["operator_id"], lift_reason=why)
            self._log("block.lift", t, tid, why)
            return self._env(item=self._block_view(b))

        return self._write("admin.block.lift", idempotency_key, {"block_id": block_id, "reason": reason}, run)

    # ------------------------------------------------------------ 감사 로그

    # ------------------------------------------------------------ 계정: 운영자, 판매자 API 키

    def m_operator_list(self) -> dict:
        return self._env(items=accounts.list_operators(self.gw))

    def m_operator_create(self, name: str, roles: list[str], idempotency_key: str) -> dict:
        def run():
            out = accounts.create_operator(self.gw, name, roles, by=self.op["operator_id"])
            self._log("operator.create", "operator", out["operator"]["operator_id"], roles=out["operator"]["roles"])
            return self._env(**out)
        return run()  # 비밀값이 멱등 저장소(스냅숏)에 남지 않도록 _write를 쓰지 않는다

    def m_operator_update(self, operator_id: str, reason: str, idempotency_key: str,
                          roles: list[str] | None = None, status: str | None = None) -> dict:
        def run():
            why = self._need_reason(reason)
            if operator_id == self.op["operator_id"] and (status == "disabled" or
                                                          (roles is not None and "policy_admin" not in roles)):
                raise invalid("자기 계정은 끄거나 관리 권한을 뺄 수 없습니다. 다른 관리자에게 맡기세요.")
            view = accounts.update_operator(self.gw, operator_id, roles=roles, status=status)
            self._log("operator.update", "operator", operator_id, why, roles=view["roles"], status=view["status"])
            return self._env(operator=view)
        return self._write("admin.operator.update", idempotency_key,
                           {"operator_id": operator_id, "roles": roles, "status": status}, run)

    def m_operator_reset_otp(self, operator_id: str, reason: str, idempotency_key: str) -> dict:
        def run():
            why = self._need_reason(reason)
            out = accounts.reset_otp(self.gw, operator_id)
            self._log("operator.reset_otp", "operator", operator_id, why)
            return self._env(**out)
        return run()  # 비밀값이 멱등 저장소에 남지 않도록

    def _seller_item(self, sid: str, keys: list[dict] | None = None) -> dict:
        s = self.gw.sellers[sid]
        keys = accounts.list_seller_keys(self.gw) if keys is None else keys
        v = {"seller_id": sid, "name": s.get("name"), "status": s.get("status", "active"),
             "active_keys": sum(1 for k in keys if k["seller_id"] == sid and k["status"] == "active")}
        if s.get("email"):  # 스스로 가입한 판매자 (seller_signup.py)
            b = s.get("business") or {}
            v.update(email=s["email"], joined_at=ts(s["joined_at"]), invite_company=s.get("invite_company"),
                     invited_gtins=list(s.get("invited_gtins") or []),
                     invited_product_ids=list(s.get("invited_product_ids") or []),
                     business={k: b.get(k) for k in ("brn", "company", "ceo", "cs_phone", "mail_order_no", "nts")})
        return v

    def m_seller_list(self, status: str | None = None) -> dict:
        keys = accounts.list_seller_keys(self.gw)
        items = [self._seller_item(sid, keys) for sid, s in self.gw.sellers.items()
                 if status in (None, s.get("status", "active"))]
        items.sort(key=lambda i: (i["status"] != "pending_review", i.get("joined_at") or ""), reverse=False)
        return self._env(items=items)

    def m_seller_approve(self, seller_id: str, reason: str, idempotency_key: str) -> dict:
        """스스로 가입한 판매자 확인: 사업자 정보·국세청 상태를 보고 판매를 켠다. 사유 필수, 감사 로그."""
        def run():
            why = self._need_reason(reason)
            s = self.gw.sellers.get(seller_id)
            if not s:
                raise not_found(f"판매자 {seller_id}를 찾을 수 없습니다.")
            if s.get("status") != "pending_review":
                raise invalid("확인 대기 중인 판매자가 아닙니다.")
            s["status"] = "active"
            s["approved_by"] = self.op["operator_id"]
            self._log("seller.approve", "seller", seller_id, why)
            return self._env(seller=self._seller_item(seller_id))
        return self._write("admin.seller.approve", idempotency_key, {"seller_id": seller_id}, run)

    def m_seller_key_list(self, seller_id: str | None = None) -> dict:
        return self._env(items=accounts.list_seller_keys(self.gw, seller_id))

    def m_seller_key_issue(self, seller_id: str, idempotency_key: str, label: str | None = None) -> dict:
        def run():
            out = accounts.issue_seller_key(self.gw, seller_id, label or "", by=self.op["operator_id"])
            self._log("seller.key.issue", "seller", seller_id, key_id=out["api_key"]["key_id"],
                      label=out["api_key"]["label"])
            return self._env(**out)
        return run()  # 키 원문이 멱등 저장소에 남지 않도록 _write를 쓰지 않는다(다시 보내면 새 키가 하나 더 생김)

    def m_seller_key_revoke(self, key_id: str, reason: str, idempotency_key: str) -> dict:
        def run():
            why = self._need_reason(reason)
            view = accounts.revoke_seller_key(self.gw, key_id, by=self.op["operator_id"])
            self._log("seller.key.revoke", "seller", view["seller_id"], why, key_id=key_id)
            return self._env(api_key=view)
        return self._write("admin.seller.key.revoke", idempotency_key, {"key_id": key_id}, run)

    # ------------------------------------------------------------ AI 비서 고객사 이용료 (billing.py)

    def m_billing_overview(self, month: str | None = None) -> dict:
        """그 달 고객사별 측정값·청구서(미리보기 또는 확정본), 묶지 않은 비서 도메인, 요금 설정."""
        return self._env(**billing.overview(self.gw, month))

    def m_billing_settings_update(self, values: dict, reason: str, idempotency_key: str) -> dict:
        def run():
            why = self._need_reason(reason)
            changed = billing.update_settings(self.gw, values)
            if changed:
                self._log("billing.settings.update", "billing", "settings", why, changed=changed)
            return self._env(settings=dict(billing.state(self.gw)["settings"]), changed=changed)
        return self._write("admin.billing.settings.update", idempotency_key, {"values": values, "reason": reason}, run)

    def m_billing_customer_save(self, customer: dict, reason: str, idempotency_key: str,
                                customer_id: str | None = None) -> dict:
        def run():
            why = self._need_reason(reason)
            view, changed = billing.save_customer(self.gw, customer, customer_id, self.op["operator_id"])
            self._log("billing.customer." + ("update" if customer_id else "create"), "billing_customer",
                      view["customer_id"], why, changed=changed)
            return self._env(customer=view)
        return self._write("admin.billing.customer.save", idempotency_key,
                           {"customer": customer, "customer_id": customer_id, "reason": reason}, run)

    def m_billing_invoice_get(self, invoice_id: str) -> dict:
        return self._env(invoice=billing.get_invoice(self.gw, invoice_id))

    def m_billing_invoice_issue(self, customer_id: str, month: str, idempotency_key: str) -> dict:
        def run():
            inv = billing.issue_invoice(self.gw, customer_id, month, self.op["operator_id"])
            self._log("billing.invoice.issue", "billing_invoice", inv["invoice_id"], None,
                      number=inv["number"], customer_id=customer_id, month=month, total=inv["total"])
            return self._env(invoice=inv)
        return self._write("admin.billing.invoice.issue", idempotency_key,
                           {"customer_id": customer_id, "month": month}, run)

    def m_billing_invoice_paid(self, invoice_id: str, idempotency_key: str, paid_on: str | None = None,
                               note: str | None = None) -> dict:
        def run():
            inv = billing.mark_paid(self.gw, invoice_id, paid_on, note)
            self._log("billing.invoice.paid", "billing_invoice", invoice_id, note, number=inv["number"],
                      paid_on=inv["paid_on"])
            return self._env(invoice=inv)
        return self._write("admin.billing.invoice.paid", idempotency_key,
                           {"invoice_id": invoice_id, "paid_on": paid_on, "note": note}, run)

    def m_billing_invoice_void(self, invoice_id: str, reason: str, idempotency_key: str) -> dict:
        def run():
            why = self._need_reason(reason)
            inv = billing.void_invoice(self.gw, invoice_id, why)
            self._log("billing.invoice.void", "billing_invoice", invoice_id, why, number=inv["number"])
            return self._env(invoice=inv)
        return self._write("admin.billing.invoice.void", idempotency_key,
                           {"invoice_id": invoice_id, "reason": reason}, run)

    def m_billing_export(self, month: str) -> dict:
        """세금계산서 발행 준비용 CSV (확정·입금 청구서). 누가 내보냈는지 감사 로그에 남긴다."""
        data = billing.export_csv(self.gw, month)
        self._log("billing.export", "billing", month)
        return self._env(filename=f"nod-billing-{month}.csv", csv=data)

    def m_audit_list(self, limit: int = 100) -> dict:
        if not 1 <= limit <= 500:
            raise invalid("limit은 1~500입니다.")
        return self._env(items=copy.deepcopy(list(reversed(self.gw.admin_audit))[:limit]))


def diff(old: Any, new: Any, path: str = "") -> list[dict]:
    """두 정책의 차이를 경로별로 돌려준다. 규칙 배열은 (type, priority)로 짝을 맞춘다."""
    out: list[dict] = []
    if isinstance(old, dict) and isinstance(new, dict):
        for k in sorted(set(old) | set(new)):
            if k in ("version", "effective_from", "approved_by") and not path:
                continue
            p = f"{path}.{k}" if path else k
            if k not in old:
                out.append({"path": p, "before": None, "after": copy.deepcopy(new[k])})
            elif k not in new:
                out.append({"path": p, "before": copy.deepcopy(old[k]), "after": None})
            else:
                out += diff(old[k], new[k], p)
    elif path == "rules" and isinstance(old, list) and isinstance(new, list):
        key = lambda r: f"{r.get('type')}#{r.get('priority')}"  # noqa: E731
        o, n = {key(r): r for r in old}, {key(r): r for r in new}
        for k in sorted(set(o) | set(n)):
            out += diff(o.get(k), n.get(k), f"rules[{k}]") if k in o and k in n else \
                [{"path": f"rules[{k}]", "before": copy.deepcopy(o.get(k)), "after": copy.deepcopy(n.get(k))}]
    elif old != new:
        out.append({"path": path, "before": copy.deepcopy(old), "after": copy.deepcopy(new)})
    return out


def operator_for(token: str | None, gw: Gateway | None = None) -> dict | None:
    """토큰 → 운영자. OTP 로그인 세션(nod_op_…) 또는 환경 변수로 넣은 고정 토큰 (accounts.py)."""
    return accounts.operator_for(token, gw)
