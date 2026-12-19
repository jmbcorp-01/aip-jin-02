"""우리 집 3D 공간 보기: 사용자가 고른 공간(집·사무실), 방 배치, 제품을 옮긴 자리.

시안: "nod. 디자인 시안 (최종 모음)"의 "3D 내 공간 · 내 등록 (시안 12/19)" 페이지.

- 3D 화면은 서버의 정적 페이지(deploy/site/space)다. 앱은 그 화면을 앱 안 창으로 띄우고
  재구매 목록·이 상태·분류→방 표를 넘겨 준다. 화면에서 바꾼 배치는 space.set으로 돌아온다.
- 제품이 들어갈 방은 (1) 사용자가 옮긴 자리 (2) 분류→방 표(가장 길게 맞는 분류) (3) 기본 방 순서로 정한다.
- 분류→방 표는 기본값(DEFAULT_MAP)에 관제 설정(정책 operational.space_map)을 덮어쓴다.
- 상태는 집·사무실 따로 저장한다(공간을 바꿨다 돌아와도 그대로).
"""
from __future__ import annotations

import copy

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
    "home": {"beauty": "bath", "household/bath": "bath", "household/kitchen": "kitchen", "food": "kitchen", "health": "kitchen",
             "household/laundry": "laundry", "household": "living", "appliance": "living", "electronics": "study", "office": "study"},
    "office": {"beauty": "restroom", "household/bath": "restroom", "household/kitchen": "pantry", "food": "pantry", "health": "pantry",
               "household/laundry": "storage", "household": "storage", "appliance": "storage", "electronics": "desk", "office": "desk"},
}
MIN_ROOMS, MAX_ROOMS, NAME_MAX, COLS, ROWS = 2, 8, 8, 3, 6


def _state(gw: Gateway) -> None:
    if not hasattr(gw, "space_state"):
        gw.space_state = {}  # user_id -> {"preset": str, "home": {...}, "office": {...}}


def fresh(preset: str) -> dict:
    return {"rooms": [{"type": t, "name": NAMES[t], "c": c, "r": r, "w": w} for t, c, r, w in TYPES[preset]["base"]], "moves": {}}


def space_map(gw: Gateway) -> dict:
    over = gw.current_policy()["operational"].get("space_map") or {}
    out = copy.deepcopy(DEFAULT_MAP)
    for preset in out:
        for k, v in (over.get(preset) or {}).items():
            if v in NAMES:
                out[preset][k] = v
    return out


def room_for(gw: Gateway, preset: str, category: str | None, rooms: list[str]) -> str:
    """분류 → 방 (그 방이 없으면 fallback, 그것도 없으면 첫 방)."""
    m = space_map(gw)[preset]
    best, best_len = None, -1
    for k, v in m.items():
        if category and (category == k or category.startswith(k + "/")) and len(k) > best_len:
            best, best_len = v, len(k)
    for cand in (best, TYPES[preset]["fallback"]):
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
