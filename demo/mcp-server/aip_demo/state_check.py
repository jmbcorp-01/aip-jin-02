"""운영 저장 상태 읽기 전용 점검 (2026-12-18 "한 회원이 2개씩" 확인용).

서버 컨테이너 안에서 `python -m aip_demo.state_check` 로 돌린다. 가장 최근 스냅숏을 읽기만 하고 쓰지 않는다.
개인정보(전화·이름·토큰)는 찍지 않고, 회원 키는 끝 4자리만 보인다.
"""
from __future__ import annotations

import pickle
from collections import Counter, defaultdict
from datetime import datetime, timezone

from aip_demo.store import store_from_env


def _m(uid: str | None) -> str:
    return f"…{uid[-4:]}" if uid else "-"


def report(g: dict, real_now: datetime) -> list[str]:
    out: list[str] = []
    clock = g.get("clock")
    off = getattr(clock, "offset", None)
    out.append(f"[시계] 서버 시계 앞당김: {off} (0이 정상)")
    users = g.get("users", {})
    st = Counter(u.get("status", "active") for u in users.values())
    out.append(f"[회원] 전체 {len(users)}명 · 상태 {dict(st)}")
    by_phone, by_dev = defaultdict(list), defaultdict(list)
    for uid, u in users.items():
        if u.get("status") in ("withdrawn", "merged"):
            continue
        if u.get("phone_hash"):
            by_phone[u["phone_hash"]].append(uid)
        if u.get("device_id"):
            by_dev[u["device_id"]].append(uid)
    dp = [v for v in by_phone.values() if len(v) > 1]
    dd = [v for v in by_dev.values() if len(v) > 1]
    out.append(f"[회원] 같은 전화번호로 살아 있는 계정 2개 이상: {len(dp)}묶음 {[list(map(_m, v)) for v in dp][:10]}")
    out.append(f"[회원] 같은 기기에 살아 있는 계정 2개 이상: {len(dd)}묶음 {[list(map(_m, v)) for v in dd][:10]}")
    idents = g.get("identities", {})
    per_user = Counter(idents.values())
    out.append(f"[회원] 로그인 수단 연결 수 분포: {dict(Counter(per_user.values()))}")
    nophone = sum(1 for u in users.values() if u.get("status", "active") == "active" and not u.get("phone_hash"))
    out.append(f"[회원] 전화 확인 안 된 활성 계정: {nophone}")

    rewards = g.get("rewards", [])
    out.append(f"[리워드] 전체 {len(rewards)}건 · 종류 {dict(Counter(e['type'] for e in rewards))}")
    same = Counter((e["user_id"], e.get("product_id"), e["type"]) for e in rewards
                   if e["type"] not in ("sale_share", "referral_bonus"))
    dup = {k: n for k, n in same.items() if n > 1 and k[1]}
    out.append(f"[리워드] 같은 회원·같은 제품·같은 종류가 2번 이상(진짜 중복): {len(dup)}건 "
               f"{[(_m(k[0]), k[1], k[2], n) for k, n in list(dup.items())[:10]]}")
    kinds = defaultdict(set)
    for e in rewards:
        if e.get("product_id"):
            kinds[(e["user_id"], e["product_id"])].add(e["type"])
    both = sum(1 for v in kinds.values() if {"first_registration", "extra_registration"} <= v)
    out.append(f"[리워드] 한 제품에 '아무도 안 올린 제품'+'11~20번째'가 함께 쌓인 경우(설계상 둘 다 지급): {both}건")
    fut = sum(1 for e in rewards if e["created_at"] > real_now)
    out.append(f"[리워드] 적립 시각이 실제 지금보다 미래인 건: {fut}")

    regs = g.get("registrations", {}).values()
    appr = Counter((r["user_id"], r.get("product_id")) for r in regs if r.get("status") == "approved"
                   and r.get("source") != "seller")
    rd = {k: n for k, n in appr.items() if n > 1}
    out.append(f"[등록] 같은 회원이 같은 제품을 2번 이상 승인받음: {len(rd)}건 "
               f"{[(_m(k[0]), k[1], n) for k, n in list(rd.items())[:10]]}")
    return out


def main() -> None:
    store = store_from_env()
    if store is None:
        raise SystemExit("저장소 설정(AIP_DATABASE_URL 또는 상태 파일)이 없습니다.")
    blob = store.load()
    if not blob:
        raise SystemExit("저장된 상태가 없습니다.")
    g = pickle.loads(blob)["gateway"]
    print(f"저장소: {store.describe()}")
    for line in report(g, datetime.now(timezone.utc)):
        print(line)


if __name__ == "__main__":
    main()
