"""관제 '회원 관리': 사용자 앱 회원 찾기·보기·조치 (시안 AdminMembers·AdminMemberDetail, 2026-12-18).

- 전화번호는 원래 뒤 4자리만 저장한다(번호 원문은 서버에 없음). 이름·주소도 보여 주지 않는다.
- 조치(리워드 보류·정지·메모)는 사유를 적어야 하고 감사 로그에 남는다. 정지는 긴급 차단(user)과 같은 기록을 쓴다.
- 리워드 보류 중인 회원과 정지된 회원의 대기 리워드는 지급 날짜가 지나도 지급되지 않는다(gateway._sweep).
"""
from __future__ import annotations

import csv
import io
from collections import Counter, defaultdict
from datetime import datetime, timedelta
from typing import Any

from .gateway import invalid, not_found, ts

PAGE_MAX = 200
STATUSES = ("active", "suspended", "withdrawn")
SIGNAL_TEXT = {
    "shared_device": "같은 기기에 다른 계정",
    "phone_unverified": "전화 확인 전",
    "many_rejected": "검수 반려 3번 이상",
    "reward_hold": "리워드 보류 중",
}
LIVE_REG = ("pending_review", "processing", "needs_photo")


def _dt(v: Any) -> datetime | None:
    return v if isinstance(v, datetime) else None


def _iso(v: Any) -> str | None:
    d = _dt(v)
    return ts(d) if d else None


def _state(gw) -> None:
    if not hasattr(gw, "member_notes"):
        gw.member_notes = {}  # user_id -> [{at, by, text}]


def _index(gw) -> dict:
    """한 번 훑어서 회원별 숫자를 모은다 (목록 한 번 = 전체 한 번)."""
    regs = defaultdict(Counter)
    last = {}
    for r in gw.registrations.values():
        if r.get("source") == "seller":
            continue
        u = r["user_id"]
        st = r["status"]
        regs[u]["approved" if st == "approved" else "pending" if st in LIVE_REG else "rejected" if st == "rejected" else "other"] += 1
        c = _dt(r.get("created_at"))
        if c and (u not in last or c > last[u]):
            last[u] = c
    rw = defaultdict(lambda: {"pending": 0, "granted": 0})
    for e in gw.rewards:
        if e["status"] in ("pending", "granted"):
            rw[e["user_id"]][e["status"]] += int(e["amount"])
    devices = defaultdict(list)
    for uid, u in gw.users.items():
        if u.get("device_id") and u.get("status") != "withdrawn":
            devices[u["device_id"]].append(uid)
    return {"regs": regs, "last": last, "rewards": rw, "devices": devices}


def _signals(gw, uid: str, u: dict, idx: dict) -> list[str]:
    out = []
    if u.get("device_id") and len(idx["devices"].get(u["device_id"], [])) > 1:
        out.append("shared_device")
    if not u.get("phone_hash") and u.get("status") == "active":
        out.append("phone_unverified")
    if idx["regs"][uid]["rejected"] >= 3:
        out.append("many_rejected")
    if u.get("reward_hold"):
        out.append("reward_hold")
    return out


def _region(gw, uid: str) -> str | None:
    reg = (getattr(gw, "user_regions", None) or {}).get(uid)
    if not reg:
        return None
    return " ".join(x for x in (reg.get("sido"), reg.get("sigungu")) if x)


def _row(gw, uid: str, idx: dict) -> dict:
    u = gw.users[uid]
    c = idx["regs"][uid]
    joined = _dt(u.get("joined_at"))
    last = max((d for d in (idx["last"].get(uid), joined) if d), default=None)
    return {"user_id": uid, "status": u.get("status", "active"), "joined_at": _iso(joined),
            "providers": list(u.get("providers") or []), "phone_last4": u.get("phone_last4"),
            "phone_verified": bool(u.get("phone_hash")), "region": _region(gw, uid),
            "approved": c["approved"], "pending_review": c["pending"], "rejected": c["rejected"],
            "reward_pending": idx["rewards"][uid]["pending"], "reward_granted": idx["rewards"][uid]["granted"],
            "last_active_at": _iso(last), "signals": _signals(gw, uid, u, idx),
            "reward_hold": bool(u.get("reward_hold"))}


def search(gw, q: str | None = None, status: str | None = "active", provider: str | None = None,
           joined_days: int | None = None, signal: str | None = None, region: str | None = None,
           sort: str = "joined", offset: int = 0, limit: int = 50) -> dict:
    if status not in (None, "all", *STATUSES):
        raise invalid(f"status는 {list(STATUSES)} 또는 all입니다.")
    if signal not in (None, "any", *SIGNAL_TEXT):
        raise invalid(f"signal은 any 또는 {list(SIGNAL_TEXT)} 중 하나입니다.")
    if sort not in ("joined", "active", "approved", "reward"):
        raise invalid("sort는 joined, active, approved, reward 중 하나입니다.")
    if not isinstance(offset, int) or offset < 0 or not isinstance(limit, int) or not 1 <= limit <= PAGE_MAX:
        raise invalid(f"offset은 0 이상, limit은 1~{PAGE_MAX}입니다.")
    idx = _index(gw)
    now = gw.clock.now()
    qq = (q or "").strip().lower()
    rows = []
    for uid in gw.users:
        row = _row(gw, uid, idx)
        if status not in (None, "all") and row["status"] != status:
            continue
        if provider and provider not in row["providers"]:
            continue
        if joined_days:
            j = _dt(gw.users[uid].get("joined_at"))
            if not j or j < now - timedelta(days=int(joined_days)):
                continue
        if signal == "any" and not row["signals"]:
            continue
        if signal not in (None, "any") and signal not in row["signals"]:
            continue
        if region and region not in (row["region"] or ""):
            continue
        if qq and not (qq in uid.lower() or (row["phone_last4"] or "") == qq):
            continue
        rows.append(row)
    key = {"joined": lambda r: r["joined_at"] or "", "active": lambda r: r["last_active_at"] or "",
           "approved": lambda r: r["approved"], "reward": lambda r: r["reward_pending"] + r["reward_granted"]}[sort]
    rows.sort(key=key, reverse=True)
    counts = {"all": len(rows), **{s: sum(1 for r in rows if s in r["signals"]) for s in SIGNAL_TEXT}}
    return {"total": len(rows), "offset": offset, "items": rows[offset:offset + limit],
            "signal_counts": counts, "signal_labels": dict(SIGNAL_TEXT)}


def _reward_groups(gw, uid: str) -> list[dict]:
    """한 제품에서 받은 리워드(처음 올린 제품 + 추가 등록 등)를 한 줄로 묶는다."""
    groups: dict[str, dict] = {}
    for e in sorted(gw.rewards, key=lambda e: e["created_at"]):
        if e["user_id"] != uid:
            continue
        k = e.get("product_id") if e["type"] not in ("starter_bonus", "referral_bonus") else e["entry_id"]
        k = k or e["entry_id"]
        g = groups.setdefault(k, {"product_id": e.get("product_id") if k == e.get("product_id") else None,
                                  "title": None, "parts": [], "total": 0, "created_at": _iso(e["created_at"]),
                                  "status": e["status"], "available_at": _iso(e["available_at"])})
        g["parts"].append({"type": e["type"], "amount": int(e["amount"]), "status": e["status"],
                           "entry_id": e["entry_id"]})
        if e["status"] != "revoked":
            g["total"] += int(e["amount"])
        if g["product_id"] and not g["title"]:
            g["title"] = (gw.products.get(g["product_id"]) or {}).get("title")
        if e["status"] == "pending":
            g["status"] = "pending"
    out = list(groups.values())
    out.sort(key=lambda g: g["created_at"] or "", reverse=True)
    return out


def detail(gw, user_id: str) -> dict:
    _state(gw)
    u = gw.users.get(user_id)
    if not u:
        raise not_found("회원을 찾을 수 없습니다.")
    idx = _index(gw)
    row = _row(gw, user_id, idx)
    related = []
    if u.get("device_id"):
        for other in idx["devices"].get(u["device_id"], []):
            if other != user_id:
                related.append({**_row(gw, other, idx), "why": "shared_device"})
    regs = []
    for r in sorted((r for r in gw.registrations.values() if r["user_id"] == user_id and r.get("source") != "seller"),
                    key=lambda r: _iso(r.get("created_at")) or "",
                    reverse=True)[:200]:
        p = gw.products.get(r.get("product_id") or "") or {}
        regs.append({"registration_id": r["registration_id"], "status": r["status"],
                     "title": p.get("title") or (r.get("extracted") or {}).get("title"),
                     "product_id": r.get("product_id"), "created_at": _iso(r.get("created_at")),
                     "first_registrant": bool(r.get("is_first_registrant")), "signals": list(r.get("signals") or [])})
    invited = [x for x, v in gw.users.items() if v.get("referred_by") == user_id]
    audits = [a for a in gw.admin_audit if a.get("target_id") == user_id
              or user_id in ((a.get("detail") or {}).get("user_ids") or [])][-50:]
    agents = [a for a in (getattr(gw, "agent_grants", None) or {}).values() if a.get("user_id") == user_id] \
        if isinstance(getattr(gw, "agent_grants", None), dict) else []
    return {"member": row, "related": related, "rewards": _reward_groups(gw, user_id), "registrations": regs,
            "login": {"providers": row["providers"], "device_known": bool(u.get("device_id")),
                      "sessions": sum(1 for s in (getattr(gw, "sessions", None) or {}).values()
                                      if s.get("user_id") == user_id),
                      "agents": len(agents)},
            "referral": {"referred_by": u.get("referred_by"), "invited": invited,
                         "blocked": u.get("referral_blocked")},
            "notes": list(gw.member_notes.get(user_id, [])), "actions": list(reversed(audits)),
            "withdraw_reason": u.get("withdraw_reason"),
            "fair_notices": list(reversed(u.get("fair_notices") or []))}


def export_csv(rows: list[dict]) -> str:
    buf = io.StringIO()
    w = csv.writer(buf)
    w.writerow(["회원 키", "상태", "가입", "로그인", "전화 뒤 4자리", "동네", "승인 등록", "검수 대기",
                "리워드 대기", "리워드 지급", "최근 활동", "신호"])
    for r in rows:
        w.writerow([r["user_id"], r["status"], r["joined_at"] or "", " ".join(r["providers"]), r["phone_last4"] or "",
                    r["region"] or "", r["approved"], r["pending_review"], r["reward_pending"], r["reward_granted"],
                    r["last_active_at"] or "", " ".join(SIGNAL_TEXT[s] for s in r["signals"])])
    return "\ufeff" + buf.getvalue()


class MemberOps:
    """Admin에 섞어 쓰는 회원 관리."""

    def m_member_search(self, **params) -> dict:
        return self._env(**search(self.gw, **params))

    def m_member_get(self, user_id: str) -> dict:
        return self._env(**detail(self.gw, user_id))

    def _users(self, user_ids: list) -> list[str]:
        if not isinstance(user_ids, list) or not user_ids or len(user_ids) > 500:
            raise invalid("user_ids는 1~500명입니다.")
        unknown = [u for u in user_ids if u not in self.gw.users]
        if unknown:
            raise not_found(f"회원을 찾을 수 없습니다: {unknown[:5]}")
        return list(dict.fromkeys(user_ids))

    def m_member_hold(self, user_ids: list, hold: bool, reason: str, idempotency_key: str) -> dict:
        """리워드 보류/해제. 보류 중에는 대기 리워드가 지급 날짜가 지나도 지급되지 않는다(회수는 아님)."""
        why = self._need_reason(reason)

        def run():
            ids = self._users(user_ids)
            for uid in ids:
                u = self.gw.users[uid]
                if hold:
                    u["reward_hold"] = {"at": ts(self.gw.clock.now()), "by": self.op["operator_id"], "reason": why}
                else:
                    u.pop("reward_hold", None)
            self._log("member.hold" if hold else "member.unhold", "user", ids[0] if len(ids) == 1 else f"{len(ids)}명",
                      why, user_ids=ids)
            idx = _index(self.gw)
            return self._env(items=[_row(self.gw, uid, idx) for uid in ids])
        return self._write("admin.member.hold", idempotency_key, {"user_ids": user_ids, "hold": hold}, run)

    def m_member_suspend(self, user_ids: list, suspend: bool, reason: str, idempotency_key: str) -> dict:
        """여러 명 정지/해제. 한 명씩 긴급 차단(user)과 같은 기록을 남겨 '긴급 차단'에서도 보인다."""
        why = self._need_reason(reason)

        def run():
            ids = self._users(user_ids)
            done = []
            for uid in ids:
                active = next((b for b in self.gw.blocks if b["target_type"] == "user" and b["target_id"] == uid
                               and b["lifted_at"] is None), None)
                if suspend and not active and self.gw.users[uid].get("status") == "active":
                    self.m_block_create("user", uid, why, f"{idempotency_key}:{uid}"[:128])
                    done.append(uid)
                elif not suspend and active:
                    self.m_block_lift(active["block_id"], why, f"{idempotency_key}:{uid}"[:128])
                    done.append(uid)
            idx = _index(self.gw)
            return self._env(changed=done, items=[_row(self.gw, uid, idx) for uid in ids])
        return self._write("admin.member.suspend", idempotency_key, {"user_ids": user_ids, "suspend": suspend}, run)

    def m_member_note(self, user_id: str, text: str, idempotency_key: str) -> dict:
        if user_id not in self.gw.users:
            raise not_found("회원을 찾을 수 없습니다.")
        if not isinstance(text, str) or not text.strip() or len(text) > 1000:
            raise invalid("메모는 1~1000자입니다.")

        def run():
            _state(self.gw)
            n = {"at": ts(self.gw.clock.now()), "by": self.op["operator_id"], "by_name": self.op["name"],
                 "text": text.strip()}
            self.gw.member_notes.setdefault(user_id, []).append(n)
            self._log("member.note", "user", user_id, None)
            return self._env(notes=list(self.gw.member_notes[user_id]))
        return self._write("admin.member.note", idempotency_key, {"user_id": user_id, "text": text}, run)

    def m_member_export(self, reason: str, **filters) -> dict:
        """지금 조건의 회원 목록 CSV(최대 1만 명). 전화는 뒤 4자리뿐. 누가 왜 내려받았는지 남긴다."""
        why = self._need_reason(reason)
        filters.pop("offset", None)
        filters.pop("limit", None)
        total = search(self.gw, offset=0, limit=1, **filters)["total"]
        all_rows = []
        for off in range(0, min(total, 10_000), PAGE_MAX):
            all_rows += search(self.gw, offset=off, limit=PAGE_MAX, **filters)["items"]
        self._log("member.export", "user", f"{len(all_rows)}명", why, filters=filters)
        return self._env(filename="nod-members.csv", csv=export_csv(all_rows[:10_000]), rows=len(all_rows[:10_000]))
