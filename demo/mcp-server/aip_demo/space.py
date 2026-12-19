"""우리 집 3D 공간 보기: 사용자가 고른 공간(집·사무실), 방 배치, 제품을 옮긴 자리.

시안: "nod. 디자인 시안 (최종 모음)"의 "3D 내 공간 · 내 등록 (시안 12/19)" 페이지.

- 3D 화면은 서버의 정적 페이지(deploy/site/space)다. 앱은 그 화면을 앱 안 창으로 띄우고
  재구매 목록·이 상태·분류→방 표를 넘겨 준다. 화면에서 바꾼 배치는 space.set으로 돌아온다.
- 제품이 들어갈 방은 (1) 사용자가 옮긴 자리 (2) 분류→방 표(가장 길게 맞는 분류) (3) 기본 방 순서로 정한다.
- 분류→방 표는 기본값(DEFAULT_MAP). 관제에서 고치면(정책 operational.space_map) 그 공간은 고친 표 전체를 쓴다.
- 표 어디에도 안 맞는 새 분류는 AI가 고른 방(gw.space_ai, aip_demo/space_ai.py)을 쓰고, 그것도 없으면 기본 방.
- 상태는 집·사무실 따로 저장한다(공간을 바꿨다 돌아와도 그대로).
"""
from __future__ import annotations

import copy
import re

from .gateway import Gateway, invalid

TYPES = {
    "home": {"base": [["study", 0, 0, 1], ["bath", 1, 0, 1], ["laundry", 2, 0, 1], ["living", 0, 1, 2], ["kitchen", 2, 1, 1]],
             "extra": ["dress", "kids", "veranda"], "fallback": "living"},
    "office": {"base": [["meeting", 0, 0, 1], ["restroom", 1, 0, 1], ["storage", 2, 0, 1], ["desk", 0, 1, 2], ["pantry", 2, 1, 1]],
               "extra": ["lounge", "ceo", "phone"], "fallback": "storage"},
}
NAMES = {
    "bath": "욕실", "kitchen": "주방", "laundry": "세탁실", "living": "거실", "study": "서재", "dress": "드레스룸",
    "kids": "아이 방", "veranda": "베란다", "restroom": "화장실", "pantry": "탕비실", "desk": "사무 공간",
    "storage": "창고", "meeting": "회의실", "lounge": "라운지", "ceo": "대표실", "phone": "집중 부스",
}
WIDE = {"living", "desk"}  # 두 칸짜리 방
# 분류(앞부분이 맞으면) → 방. 가장 길게 맞는 것을 쓴다. 표에 없는 분류는 fallback 방.
DEFAULT_MAP = {
    "home": {"beauty": "bath", "household/bath": "bath", "household/oral": "bath", "household/kitchen": "kitchen", "food": "kitchen", "health": "kitchen",
             "household/laundry": "laundry", "household": "living", "appliance": "living", "electronics": "study", "office": "study"},
    "office": {"beauty": "restroom", "household/bath": "restroom", "household/oral": "restroom", "household/kitchen": "pantry", "food": "pantry", "health": "pantry",
               "household/laundry": "storage", "household": "storage", "appliance": "storage", "electronics": "desk", "office": "desk"},
}
MIN_ROOMS, MAX_ROOMS, NAME_MAX, COLS, ROWS = 2, 8, 8, 3, 6


def _state(gw: Gateway) -> None:
    if not hasattr(gw, "space_state"):
        gw.space_state = {}  # user_id -> {"preset": str, "home": {...}, "office": {...}}


def fresh(preset: str) -> dict:
    return {"rooms": [{"type": t, "name": NAMES[t], "c": c, "r": r, "w": w} for t, c, r, w in TYPES[preset]["base"]], "moves": {}}


def rooms_of(preset: str) -> list[str]:
    return [t for t, *_ in TYPES[preset]["base"]] + list(TYPES[preset]["extra"])


KEY_RE = re.compile(r"^[a-z0-9_-]+(/[a-z0-9_-]+)*$")
MAP_MAX = 200


def check_map(preset: str, m) -> dict:
    """관제에서 고친 분류→방 표 검사. 분류는 소문자 경로(beauty/hair), 방은 그 공간에 있는 종류."""
    if preset not in TYPES:
        raise invalid("공간은 home 또는 office예요.")
    if not isinstance(m, dict) or len(m) > MAP_MAX:
        raise invalid(f"분류→방 표는 {MAP_MAX}줄까지예요.")
    allowed, out = set(rooms_of(preset)), {}
    for k, v in m.items():
        k = k.strip().strip("/").lower() if isinstance(k, str) else ""
        if not k or len(k) > 64 or not KEY_RE.match(k):
            raise invalid(f"분류 이름이 올바르지 않아요: {k or '(빈 칸)'} (예: beauty/hair)")
        if v not in allowed:
            raise invalid(f"{k}: 이 공간에 없는 방이에요 ({v}).")
        out[k] = v
    return out


def check_policy(policy: dict) -> None:
    """정책 버전을 넣을 때 operational.space_map 검사 (gateway.set_fee_policy)."""
    sm = (policy.get("operational") or {}).get("space_map")
    if sm is None:
        return
    if not isinstance(sm, dict) or set(sm) - set(TYPES):
        raise invalid("space_map은 home·office 표예요.")
    for preset, m in sm.items():
        check_map(preset, m)


def table_map(gw: Gateway) -> dict:
    """사람이 정한 표: 관제에서 고친 공간은 그 표 전체, 아니면 기본 표."""
    over = gw.current_policy()["operational"].get("space_map") or {}
    out = copy.deepcopy(DEFAULT_MAP)
    for preset in out:
        m = over.get(preset)
        if isinstance(m, dict):
            out[preset] = {k: v for k, v in m.items() if v in rooms_of(preset)}
    return out


def ai_picks(gw: Gateway) -> dict:
    """AI가 고른 방 {분류: {home, office, model, at}} (저장되는 게이트웨이 상태)"""
    return gw.__dict__.setdefault("space_ai", {})


def space_map(gw: Gateway) -> dict:
    """앱이 쓰는 표: 사람이 정한 표 + 표에 안 맞는 분류의 AI 추천(분류 전체 경로로)."""
    table = table_map(gw)
    out = copy.deepcopy(table)
    for c, pick in ai_picks(gw).items():
        for preset in out:
            if match(table[preset], c) is None and pick.get(preset) in rooms_of(preset):
                out[preset][c] = pick[preset]
    return out


AI_RETRY_SECONDS = 3600


def unplaced(gw: Gateway, limit: int = 30) -> list[dict]:
    """표에도 AI 추천에도 없는 분류 (AI에게 물을 것): [{category, names, titles}]"""
    from . import categories
    m, ai = table_map(gw), ai_picks(gw)
    tried = gw.__dict__.setdefault("space_ai_tried", {})
    now = gw.clock.now().timestamp()
    titles: dict[str, list[str]] = {}
    for p in gw.products.values():
        c = (p.get("category") or {}).get("internal")
        if c and len(titles.setdefault(c, [])) < 3:
            titles[c].append(str(p.get("title", ""))[:40])
    out = []
    for c in sorted(set(categories.registry(gw)) | set(titles)):
        if c in ai or all(match(m[preset], c) for preset in TYPES) or now - tried.get(c, 0) < AI_RETRY_SECONDS:
            continue
        out.append({"category": c, "names": categories.names(gw, c), "titles": titles.get(c, [])})
        if len(out) >= limit:
            break
    return out


def ai_rooms() -> dict:
    return {p: [{"type": t, "name": NAMES[t]} for t in rooms_of(p)] for p in TYPES}


def ai_put(gw: Gateway, asked: list[str], picks: dict) -> None:
    """AI 결과를 넣는다. 답이 없던 분류는 한동안 다시 묻지 않는다."""
    ai, tried, now = ai_picks(gw), gw.__dict__.setdefault("space_ai_tried", {}), gw.clock.now()
    for c in asked:
        if c in picks:
            ai[c] = {"home": picks[c]["home"], "office": picks[c]["office"],
                     "model": picks[c].get("model", ""), "at": now.isoformat()}
            tried.pop(c, None)
        else:
            tried[c] = now.timestamp()


def match(m: dict, category: str | None) -> str | None:
    """표에서 가장 길게 맞는 분류 키"""
    best = None
    for k in m:
        if category and (category == k or category.startswith(k + "/")) and (best is None or len(k) > len(best)):
            best = k
    return best


def admin_view(gw: Gateway) -> dict:
    """관제: 지금 표·기본 표·방 이름, 카탈로그에 있는 분류마다 들어가는 방(표에 없으면 기본 방으로)."""
    m, ai = table_map(gw), ai_picks(gw)
    over = gw.current_policy()["operational"].get("space_map") or {}
    counts: dict[str, int] = {}
    for p in gw.products.values():
        c = (p.get("category") or {}).get("internal")
        if c:
            counts[c] = counts.get(c, 0) + 1
    cats = []
    for c, n in sorted(counts.items()):
        row = {"category": c, "products": n}
        for preset in TYPES:
            k = match(m[preset], c)
            if k:
                row[preset] = {"room": m[preset][k], "by": k}
            elif (ai.get(c) or {}).get(preset) in rooms_of(preset):
                row[preset] = {"room": ai[c][preset], "by": None, "ai": True}
            else:
                row[preset] = {"room": TYPES[preset]["fallback"], "by": None}
        cats.append(row)
    return {
        "map": m, "defaults": copy.deepcopy(DEFAULT_MAP), "custom": {p: isinstance(over.get(p), dict) for p in TYPES},
        "rooms": ai_rooms(),
        "fallback": {p: TYPES[p]["fallback"] for p in TYPES}, "categories": cats,
        "ai_enabled": bool(gw.__dict__.get("space_ai_enabled")),
    }


def room_for(gw: Gateway, preset: str, category: str | None, rooms: list[str]) -> str:
    """분류 → 방 (그 방이 없으면 fallback, 그것도 없으면 첫 방)."""
    m = space_map(gw)[preset]
    k = match(m, category)
    for cand in (m[k] if k else None, TYPES[preset]["fallback"]):
        if cand in rooms:
            return cand
    return rooms[0]


def view(gw: Gateway, uid: str) -> dict:
    _state(gw)
    st = gw.space_state.get(uid) or {}
    out = {"preset": st.get("preset", "home")}
    for p in TYPES:
        out[p] = copy.deepcopy(st.get(p) or fresh(p))
    return {"space": out, "map": space_map(gw), "fallback": {p: TYPES[p]["fallback"] for p in TYPES}}


def _check_layout(preset: str, layout) -> dict:
    if not isinstance(layout, dict):
        raise invalid(f"{preset} 배치가 올바르지 않아요.")
    rooms = layout.get("rooms")
    if not isinstance(rooms, list) or not MIN_ROOMS <= len(rooms) <= MAX_ROOMS:
        raise invalid(f"공간은 {MIN_ROOMS}~{MAX_ROOMS}개예요.")
    allowed = {t for t, *_ in TYPES[preset]["base"]} | set(TYPES[preset]["extra"])
    seen, cells, clean = set(), set(), []
    for r in rooms:
        if not isinstance(r, dict):
            raise invalid("공간 정보가 올바르지 않아요.")
        t = r.get("type")
        if t not in allowed or t in seen:
            raise invalid("쓸 수 없는 공간이에요.")
        seen.add(t)
        name = r.get("name")
        name = name.strip() if isinstance(name, str) else ""
        if not name or len(name) > NAME_MAX:
            raise invalid(f"공간 이름은 1~{NAME_MAX}자예요.")
        c, row, w = r.get("c"), r.get("r"), 2 if t in WIDE else 1
        if not (isinstance(c, int) and isinstance(row, int) and 0 <= c and c + w <= COLS and 0 <= row < ROWS):
            raise invalid("공간 자리가 올바르지 않아요.")
        for k in range(w):
            if (c + k, row) in cells:
                raise invalid("공간이 겹쳐요.")
            cells.add((c + k, row))
        clean.append({"type": t, "name": name, "c": c, "r": row, "w": w})
    moves = layout.get("moves") or {}
    if not isinstance(moves, dict) or len(moves) > 2000:
        raise invalid("옮긴 자리가 올바르지 않아요.")
    clean_moves = {str(k)[:64]: v for k, v in moves.items() if isinstance(k, str) and v in seen}
    return {"rooms": clean, "moves": clean_moves}


def update(gw: Gateway, uid: str, space) -> dict:
    """앱(3D 화면)에서 바꾼 상태 저장. 집·사무실 중 넘어온 것만 바꾼다."""
    _state(gw)
    if not isinstance(space, dict):
        raise invalid("space가 필요해요.")
    cur = gw.space_state.get(uid) or {}
    nxt = dict(cur)
    if "preset" in space:
        if space["preset"] not in TYPES:
            raise invalid("공간은 집 또는 사무실이에요.")
        nxt["preset"] = space["preset"]
    for p in TYPES:
        if p in space:
            nxt[p] = _check_layout(p, space[p])
    gw.space_state[uid] = nxt
    return view(gw, uid)


def forget(gw: Gateway, uid: str) -> None:
    """탈퇴할 때 지운다."""
    _state(gw)
    gw.space_state.pop(uid, None)
