"""관제: 제조사(입점 제안) 후보 `admin.maker.*` (spec/v0.2/admin.md, 회사 찾기는 aip_demo/maker.py).

- admin.maker.candidates: 등록된 바코드를 회사별로 묶어 가구 수가 많은 순으로. 외부 호출 없음.
- admin.maker.lookup: 고른 바코드·바코드 없는 브랜드 묶음(합쳐 최대 20개)의 회사를 찾는다. 느린 외부 호출은 전송 계층(rpc_http)이
  다른 스레드에서 먼저 해 gw.maker_put으로 넣어 두고, 이 메서드는 저장된 결과를 돌려준다.
- admin.maker.confirm: 운영자가 회사·역할·연락처를 확정. 같은 묶음의 바코드 전부에 적용, 사유 필수, 감사 로그.
입점 제안 발송은 여기서 하지 않는다(운영자가 직접).
"""
from __future__ import annotations

import copy
from collections import Counter, defaultdict

from . import maker
from .gateway import invalid, not_found, ts

LIVE = ("approved", "pending_review", "processing", "needs_photo")


def registration_gtin(gw, r: dict) -> str | None:
    g = r.get("barcode") or (r.get("extracted") or {}).get("gtin")
    if not g and r.get("product_id") in gw.products:
        gs = gw.products[r["product_id"]].get("gtins") or []
        g = gs[0] if gs else None
    return g if maker.gtin_ok(g) else None


def registration_brand(gw, r: dict) -> str | None:
    """바코드 없는 제품: 검수에서 확정한 상품의 브랜드 (승인된 등록만). 이 브랜드로 제조사 후보를 묶는다."""
    if r.get("status") != "approved" or r.get("product_id") not in gw.products or gw.products[r["product_id"]].get("gtins"):
        return None
    b = (gw.products[r["product_id"]].get("brand") or "").strip()
    return b or None


def package(gw, r: dict) -> dict:
    """사진 AI가 포장에서 읽은 판매원·수입원·품목보고번호·고객센터·주소 (확인 전)."""
    p = gw.products.get(r.get("product_id") or "") or {}
    pk = p.get("package_label") or (r.get("extracted") or {}).get("package") or {}
    return pk if isinstance(pk, dict) else {}


def photo_label(gw, r: dict) -> str | None:
    """사진 AI가 포장에서 읽은 회사 (확인 전 실마리). 판매원이 있으면 판매원(보통 브랜드 주인), 없으면 제조원.
    승인된 상품에 남은 것, 없으면 등록의 읽은 값."""
    p = gw.products.get(r.get("product_id") or "") or {}
    label = package(gw, r).get("seller") or p.get("manufacturer_label") or (r.get("extracted") or {}).get("manufacturer")
    return label.strip() if isinstance(label, str) and label.strip() else None


def clues_for(gw, brand_key: str) -> dict:
    """바코드 없는 브랜드 묶음의 찾기 실마리: 가장 많이 등록된 제품의 이름·브랜드와 포장 표기 (사용자 정보 없음)."""
    norm = brand_key.removeprefix("brand:")
    count: Counter = Counter()
    sample: dict[str, dict] = {}
    for r in gw.registrations.values():
        if r.get("status") not in LIVE or registration_gtin(gw, r):
            continue
        b = registration_brand(gw, r)
        if not b or (maker.normalize_company(b) or b) != norm:
            continue
        count[r["product_id"]] += 1
        pk = package(gw, r)
        if r["product_id"] not in sample or len(pk) > len(sample[r["product_id"]].get("pk", {})):
            sample[r["product_id"]] = {"r": r, "pk": pk}
    if not count:
        return {}
    pid = count.most_common(1)[0][0]
    r, pk = sample[pid]["r"], sample[pid]["pk"]
    p = gw.products.get(pid) or {}
    clues = {"title": p.get("title"), "brand": p.get("brand"),
             "manufacturer": p.get("manufacturer_label") or (r.get("extracted") or {}).get("manufacturer"), **pk}
    return maker.clean_clues(clues)


def _top(labels: list[str]) -> str | None:
    """가장 많이 읽힌 회사: "(주)농심"과 "농심"은 같은 회사로 세고, 그중 가장 흔한 표기를 고른다."""
    if not labels:
        return None
    best = Counter(maker.normalize_company(x) or x for x in labels).most_common(1)[0][0]
    return Counter(x for x in labels if (maker.normalize_company(x) or x) == best).most_common(1)[0][0]


def auto_lookup_targets(gw) -> list[str]:
    """기준 가구 수를 넘었는데 회사를 아직 안 찾아본 묶음의 바코드·바코드 없는 브랜드 묶음 키(brand:...)
    (한 번에 최대 LOOKUP_MAX개).
    전송 계층이 검수 승인·후보 조회 뒤에 자동으로 회사 찾기를 돌린다. 확정·입점 제안은 여전히 사람이."""
    class _G(MakerOps):
        def __init__(self, gw):
            self.gw = gw
    m = makers(gw)
    out: list[str] = []
    for grp in _G(gw)._maker_groups():
        if not grp["threshold_met"] or grp["status"] == "confirmed":
            continue
        for p in grp["products"]:
            g = p["gtin"] or p["maker"].get("brand_key")
            if g and g not in m and g not in out:
                out.append(g)
    return out[:maker.LOOKUP_MAX]


def makers(gw) -> dict:
    return gw.__dict__.setdefault("makers", {})  # 예전 저장 상태에는 없다


def is_brand_key(k) -> bool:
    return isinstance(k, str) and k.startswith("brand:") and 6 < len(k) <= 120


def lookup_targets(gw, gtins: list, force: bool = False) -> list[str]:
    """찾아야 할 바코드·브랜드 묶음 키: 형식이 맞고, 확정되지 않았고, (force가 아니면) 아직 찾은 적 없는 것."""
    m = makers(gw)
    out = []
    for g in gtins[:maker.LOOKUP_MAX]:
        if not (maker.gtin_ok(g) if isinstance(g, str) and not is_brand_key(g) else is_brand_key(g)) or g in out:
            continue
        cur = m.get(g)
        if cur and (cur.get("status") == "confirmed" or not force):
            continue
        out.append(g)
    return out


def maker_put(gw, results: list[dict]) -> None:
    m = makers(gw)
    now = ts(gw.clock.now())
    for r in results:
        k = r.get("key") or r["gtin"]  # 바코드 없는 묶음은 brand:... 키에 저장
        if m.get(k, {}).get("status") == "confirmed":
            continue  # 찾는 사이 운영자가 확정했으면 그대로 둔다
        m[k] = {**r, "looked_up_at": now}


class MakerOps:
    """Admin에 섞어 쓰는 제조사 후보."""

    def _maker_view(self, g: str) -> dict:
        info = makers(self.gw).get(g)
        if not info:
            return {"gtin": g, "prefix": maker.company_prefix(g), "status": "unknown", "company": None,
                    "role": "unknown", "manufacturer": None, "product": None, "source": None,
                    "confidence": 0.0, "evidence": []}
        v = {k: copy.deepcopy(info.get(k)) for k in ("gtin", "prefix", "status", "company", "role", "manufacturer",
                                                     "product", "source", "confidence", "evidence")}
        v["evidence"] = v["evidence"] or []
        v["confidence"] = float(v["confidence"] or 0.0)
        for k in ("contact", "looked_up_at", "confirmed_at", "confirmed_by"):
            if info.get(k):
                v[k] = info[k]
        return v

    def _maker_groups(self) -> list[dict]:
        gw = self.gw
        by_gtin: dict[str, dict] = defaultdict(lambda: {"households": set(), "repurchase": set(), "title": None,
                                                      "labels": [], "package": {}})
        by_brand: dict[str, dict] = defaultdict(lambda: {"brand": None, "products": defaultdict(
            lambda: {"households": set(), "title": None, "labels": [], "package": {}}), "households": set(),
            "repurchase": set()})
        for r in gw.registrations.values():
            if r.get("status") not in LIVE:
                continue
            g = registration_gtin(gw, r)
            if not g:
                b = registration_brand(gw, r)
                if b:  # 바코드 없는 제품은 검수에서 확정한 브랜드로 묶는다
                    row = by_brand[maker.normalize_company(b) or b]
                    row["brand"] = row["brand"] or b
                    row["households"].add(r["user_id"])
                    if r.get("repurchase_intent") == "yes":
                        row["repurchase"].add(r["user_id"])
                    pr = row["products"][r["product_id"]]
                    pr["households"].add(r["user_id"])
                    pr["title"] = gw.products[r["product_id"]]["title"]
                    if photo_label(gw, r):
                        pr["labels"].append(photo_label(gw, r))
                    pr["package"] = {**package(gw, r), **pr["package"]}
                continue
            row = by_gtin[g]
            row["households"].add(r["user_id"])
            row["package"] = {**package(gw, r), **row["package"]}
            if photo_label(gw, r):
                row["labels"].append(photo_label(gw, r))
            if r.get("repurchase_intent") in ("yes", True):  # 앱은 "yes"로 보낸다
                row["repurchase"].add(r["user_id"])
            if not row["title"]:
                p = gw.products.get(r.get("product_id") or "")
                row["title"] = (p or {}).get("title") or (r.get("extracted") or {}).get("title")
        groups: dict[str, dict] = {}
        for g, row in by_gtin.items():
            info = self._maker_view(g)
            name = maker.normalize_company(info["company"]) if info["status"] != "unknown" else None
            key = f"company:{name}" if name else f"prefix:{info['prefix']}"
            grp = groups.setdefault(key, {"group_key": key, "company": info["company"] if name else None,
                                          "status": info["status"], "households": set(), "repurchase": set(),
                                          "prefixes": set(), "products": [], "contact": None})
            grp["households"] |= row["households"]
            grp["repurchase"] |= row["repurchase"]
            grp["prefixes"].add(info["prefix"])
            if info["status"] == "confirmed":
                grp["status"] = "confirmed"
                grp["company"] = info["company"]
                grp["contact"] = grp["contact"] or info.get("contact")
            elif grp["status"] == "unknown" and info["status"] != "unknown":
                grp["status"] = info["status"]
            hint = (makers(gw).get(g) or {}).get("contact_hint")
            if hint and info["status"] != "confirmed":
                grp.setdefault("contact_hint", hint)
            grp.setdefault("labels", []).extend(row["labels"])
            item = {"gtin": g, "title": row["title"], "households": len(row["households"]), "maker": info}
            if row["package"]:
                item["package"] = copy.deepcopy(row["package"])
            if row["labels"]:
                item["photo_label"] = _top(row["labels"])
            grp["products"].append(item)
        m = makers(gw)
        for norm, row in by_brand.items():
            key = f"brand:{norm}"
            info = m.get(key) or {}
            confirmed = info.get("status") == "confirmed"
            found = info.get("status") == "estimated" and info.get("company")
            # 찾은 회사(추정)가 있으면 그 이름으로 보여 준다. 묶음 키는 확정 전까지 brand:... 그대로
            company = info.get("company") if confirmed or found else row["brand"]
            ckey = f"company:{maker.normalize_company(company)}" if confirmed else key
            grp = groups.setdefault(ckey, {"group_key": ckey, "company": company,
                                           "status": info.get("status", "unknown"), "households": set(),
                                           "repurchase": set(), "prefixes": set(), "products": [],
                                           "contact": info.get("contact") if confirmed else None})
            if info.get("contact_hint") and not confirmed:
                grp["contact_hint"] = info["contact_hint"]
            grp["households"] |= row["households"]
            grp["repurchase"] |= row["repurchase"]
            view = {"gtin": "", "prefix": "", "status": info.get("status", "unknown"), "company": company,
                    "role": info.get("role", "unknown"), "manufacturer": info.get("manufacturer"),
                    "product": info.get("product"),
                    "source": "brand" if confirmed or not info else info.get("source"),
                    "confidence": 1.0 if confirmed else float(info.get("confidence") or 0.0),
                    "evidence": list(info.get("evidence") or []) if not confirmed else [],
                    "brand_key": key}
            for k in ("looked_up_at", "contact_hint"):
                if info.get(k):
                    view[k] = info[k]
            for pid, pr in row["products"].items():
                item = {"gtin": "", "product_id": pid, "brand": row["brand"], "title": pr["title"],
                        "households": len(pr["households"]), "maker": view}
                if pr["package"]:
                    item["package"] = copy.deepcopy(pr["package"])
                if pr["labels"]:
                    item["photo_label"] = _top(pr["labels"])
                    grp.setdefault("labels", []).extend(pr["labels"])
                grp["products"].append(item)
        threshold = maker.min_households()
        out = []
        for grp in groups.values():
            grp["products"].sort(key=lambda p: (-p["households"], p["gtin"]))
            v = {"group_key": grp["group_key"], "company": grp["company"], "status": grp["status"],
                 "households": len(grp["households"]), "repurchase_households": len(grp["repurchase"]),
                 "prefixes": sorted(grp["prefixes"]), "products": grp["products"],
                 "threshold_met": len(grp["households"]) >= threshold}
            if grp["contact"]:
                v["contact"] = grp["contact"]
            if grp.get("contact_hint"):
                v["contact_hint"] = grp["contact_hint"]
            # 사진 AI가 포장에서 읽은 제조원 중 가장 많은 것: 회사 확정 칸의 첫 후보
            if grp.get("labels"):
                v["photo_label"] = _top(grp["labels"])
            out.append(v)
        out.sort(key=lambda x: (-x["households"], x["group_key"]))
        return out

    def m_maker_candidates(self, min_households: int = 1, limit: int = 100) -> dict:
        if not isinstance(min_households, int) or not isinstance(limit, int) or not 1 <= limit <= 500:
            raise invalid("min_households는 정수, limit은 1~500입니다.")
        groups = [g for g in self._maker_groups() if g["households"] >= min_households]
        return self._env(groups=groups[:limit], total=len(groups), threshold=maker.min_households(),
                         lookup_enabled=bool(self.gw.__dict__.get("maker_lookup_enabled")))

    def m_maker_lookup(self, idempotency_key: str, gtins: list | None = None, force: bool = False,
                       brand_keys: list | None = None) -> dict:
        """바코드(gtins)와 바코드 없는 브랜드 묶음(brand_keys, 'brand:...')을 합쳐 1~20개."""
        gtins = gtins if gtins is not None else []
        brand_keys = brand_keys if brand_keys is not None else []
        if not isinstance(gtins, list) or not isinstance(brand_keys, list) \
                or not 1 <= len(gtins) + len(brand_keys) <= maker.LOOKUP_MAX:
            raise invalid(f"gtins·brand_keys는 합쳐 1~{maker.LOOKUP_MAX}개입니다.")
        bad = [g for g in gtins if not isinstance(g, str) or not maker.gtin_ok(g)]
        if bad:
            raise invalid(f"체크 숫자가 맞지 않는 바코드: {', '.join(map(str, bad[:5]))}")
        bad = [k for k in brand_keys if not is_brand_key(k)]
        if bad:
            raise invalid(f"brand_keys는 'brand:'로 시작하는 묶음 키입니다: {', '.join(map(str, bad[:5]))}")

        def run():
            self._log("maker.lookup", "gtin", ",".join(gtins + brand_keys)[:200], None,
                      count=len(gtins) + len(brand_keys))
            m = makers(self.gw)
            items = [self._maker_view(g) for g in gtins]
            for k in brand_keys:
                info = m.get(k) or {}
                items.append({"gtin": "", "prefix": "", "brand_key": k, "status": info.get("status", "unknown"),
                              **{f: copy.deepcopy(info.get(f)) for f in ("company", "role", "manufacturer", "product",
                                                                         "source")},
                              "evidence": list(info.get("evidence") or []),
                              "confidence": float(info.get("confidence") or 0.0)})
            return self._env(items=items, lookup_enabled=bool(self.gw.__dict__.get("maker_lookup_enabled")))
        return self._write("admin.maker.lookup", idempotency_key,
                           {"gtins": gtins, "brand_keys": brand_keys, "force": force}, run)

    def m_maker_confirm(self, group_key: str, company: str, role: str, reason: str, idempotency_key: str,
                        contact: str | None = None) -> dict:
        reason = self._need_reason(reason)
        if not isinstance(company, str) or not company.strip() or len(company) > 100:
            raise invalid("회사명(company)을 적어 주세요 (100자 이하).")
        if role not in maker.ROLES or role == "unknown":
            raise invalid("role은 brand_owner, manufacturer, importer, distributor 중 하나입니다.")
        if contact is not None and (not isinstance(contact, str) or len(contact) > 300):
            raise invalid("연락처(contact)는 300자 이하 글입니다.")

        def run():
            grp = next((g for g in self._maker_groups() if g["group_key"] == group_key), None)
            if grp is None:
                raise not_found("그런 제조사 묶음이 없습니다.")
            m = makers(self.gw)
            now = ts(self.gw.clock.now())
            for p in grp["products"]:
                if not p["gtin"]:  # 바코드 없는 제품: 브랜드 묶음 단위로 확정
                    k = p["maker"]["brand_key"]
                    m[k] = {**(m.get(k) or {}), "company": company.strip(), "role": role, "status": "confirmed",
                            "confirmed_at": now, "confirmed_by": self.op["operator_id"],
                            "contact": (contact or "").strip() or (m.get(k) or {}).get("contact")}
                    continue
                old = m.get(p["gtin"]) or {}
                m[p["gtin"]] = {**maker._result(p["gtin"]), **old, "company": company.strip(), "role": role,
                                "status": "confirmed", "confidence": 1.0, "confirmed_at": now,
                                "confirmed_by": self.op["operator_id"],
                                "contact": (contact or "").strip() or old.get("contact")}
            self._log("maker.confirm", "maker", group_key, reason, company=company.strip(), role=role,
                      gtins=[p["gtin"] for p in grp["products"] if p["gtin"]],
                      products=[p["product_id"] for p in grp["products"] if not p["gtin"]])
            new_key = f"company:{maker.normalize_company(company)}"
            return self._env(group=next(g for g in self._maker_groups() if g["group_key"] == new_key))
        return self._write("admin.maker.confirm", idempotency_key,
                           {"group_key": group_key, "company": company, "role": role, "contact": contact}, run)

    def m_maker_invite(self, group_key: str, idempotency_key: str) -> dict:
        """확정한 회사 묶음의 입점 제안 링크(30일). 운영자가 직접 회사에 보낸다. 원문 링크는 이때 한 번만 보인다."""
        from . import seller_signup
        grp = next((g for g in self._maker_groups() if g["group_key"] == group_key), None)
        if grp is None:
            raise not_found("그런 제조사 묶음이 없습니다.")
        if grp["status"] != "confirmed":
            raise invalid("확정한 회사에만 제안 링크를 만들 수 있습니다.")
        out = seller_signup.create_invite(self.gw, grp, by=self.op["operator_id"])
        self._log("maker.invite", "maker", group_key, None, company=grp["company"])
        return self._env(group_key=group_key, company=grp["company"], **out)

    def _group(self, group_key: str) -> dict:
        grp = next((g for g in self._maker_groups() if g["group_key"] == group_key), None)
        if grp is None:
            raise not_found("그런 제조사 묶음이 없습니다.")
        return grp

    def m_maker_offer_preview(self, group_key: str) -> dict:
        """입점 제안 메일 미리보기(자동 작성), 연락처에서 뽑은 메일·전화, 보낼 수 있는지와 지난 제안."""
        from . import maker_offer
        grp = self._group(group_key)
        if grp["status"] != "confirmed":
            raise invalid("확정한 회사에만 제안을 보낼 수 있습니다.")
        return self._env(**maker_offer.preview(self.gw, grp))

    def m_maker_offer_send(self, group_key: str, channel: str, idempotency_key: str, to: str | None = None) -> dict:
        """운영자가 확인하고 누른 보내기. email은 SES로 보내고, manual은 링크·통화 안내문·문자 문구를 돌려준다."""
        from . import maker_offer

        def run():
            grp = self._group(group_key)
            out = maker_offer.send(self.gw, grp, channel, to, by=self.op["operator_id"])
            self._log("maker.offer.send", "maker", group_key, None, company=grp["company"], channel=channel,
                      to=out["offer"]["to"], offer_id=out["offer"]["offer_id"])
            return self._env(**out)
        if channel == "manual":
            return run()  # 링크 원문이 멱등 저장소에 남지 않게
        return self._write("admin.maker.offer.send", idempotency_key,
                           {"group_key": group_key, "channel": channel, "to": to}, run)

    def m_maker_offer_list(self, stage: str | None = None) -> dict:
        from . import maker_offer
        return self._env(**maker_offer.list_offers(self.gw, stage))
