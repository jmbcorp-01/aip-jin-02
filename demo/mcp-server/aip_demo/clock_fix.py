"""데모 '시간 넘기기'(demo.advanceTime)가 남긴 운영 시계 어긋남 바로잡기.

로그인을 켜기 전 데모에서 시간 넘기기를 누르면 게이트웨이 시계(clock.offset)가 앞선 채 스냅숏에 저장된다.
로그인을 켠 실서버에서는 시간 넘기기가 막혀 있으므로, 서버가 시작할 때 offset이 남아 있으면 0으로 되돌리고
그 뒤에 만들어진 기록(만든 시각 created_at이 실제 지금보다 미래인 것)의 날짜를 offset만큼 당긴다.
그 전에 만들어진 기록은 건드리지 않는다(그때 찍힌 날짜는 실제 시각이라 맞다).

2026-12-18 사용자 결정: 실서버 시계 +7일 → 시계와 기존 날짜를 함께 7일 당기기.
되돌리기: DB 스냅숏(gateway_snapshots)이 최근 것까지 남아 있다.
"""
from __future__ import annotations

import logging
from dataclasses import fields, is_dataclass
from datetime import datetime, timedelta, timezone

log = logging.getLogger("aip.clock_fix")

BIRTH_KEYS = ("created_at",)


def _records(obj, seen: set[int]):
    """상태 안의 기록(created_at이 있는 dict·dataclass)을 모두 찾는다. 기록 안의 기록도."""
    if id(obj) in seen:
        return
    seen.add(id(obj))
    if isinstance(obj, dict):
        if isinstance(obj.get("created_at"), datetime):
            yield obj
        for v in list(obj.values()):
            if isinstance(v, (dict, list, tuple, set)) or is_dataclass(v):
                yield from _records(v, seen)
    elif isinstance(obj, (list, tuple, set)):
        for v in list(obj):
            if isinstance(v, (dict, list, tuple, set)) or is_dataclass(v):
                yield from _records(v, seen)
    elif is_dataclass(obj) and not isinstance(obj, type):
        if isinstance(getattr(obj, "created_at", None), datetime):
            yield obj
        for f in fields(obj):
            v = getattr(obj, f.name, None)
            if isinstance(v, (dict, list, tuple, set)) or is_dataclass(v):
                yield from _records(v, seen)


def _shift(obj, d: timedelta, seen: set[int]) -> int:
    """기록 하나의 날짜(바로 아래와, created_at 없는 하위 dict·list)를 d만큼 옮긴다. 하위 기록은 따로 판단."""
    if id(obj) in seen:
        return 0
    seen.add(id(obj))
    n = 0
    if isinstance(obj, dict):
        items = list(obj.items())
        setter = obj.__setitem__
    elif is_dataclass(obj):
        items = [(f.name, getattr(obj, f.name, None)) for f in fields(obj)]
        setter = lambda k, v: setattr(obj, k, v)  # noqa: E731
    elif isinstance(obj, list):
        items = list(enumerate(obj))
        setter = obj.__setitem__
    else:
        return 0
    for k, v in items:
        if isinstance(v, datetime):
            setter(k, v - d)
            n += 1
        elif isinstance(v, (dict, list)) or is_dataclass(v):
            if isinstance(v, dict) and isinstance(v.get("created_at"), datetime):
                continue  # 하위 기록은 자기 created_at으로 따로 판단
            if is_dataclass(v) and isinstance(getattr(v, "created_at", None), datetime):
                continue
            n += _shift(v, d, seen)
    return n


def undo_demo_clock(gw, real_now: datetime | None = None) -> dict | None:
    """offset이 남아 있으면 0으로 되돌리고 그 뒤 기록의 날짜를 당긴다. 바꾼 것이 없으면 None."""
    clock = getattr(gw, "clock", None)
    off = getattr(clock, "offset", None)
    if not off or off <= timedelta(0):
        return None
    real_now = real_now or datetime.now(timezone.utc)
    records = [r for r in _records({k: v for k, v in gw.__dict__.items() if k != "clock"}, set())
               if (r.get("created_at") if isinstance(r, dict) else r.created_at) > real_now]
    seen: set[int] = set()
    moved = sum(_shift(r, off, seen) for r in records)
    clock.offset = timedelta(0)
    out = {"offset_removed_s": int(off.total_seconds()), "records": len(records), "dates": moved}
    log.warning("데모 시간 넘기기로 앞선 시계를 바로잡았습니다: %s", out)
    return out
