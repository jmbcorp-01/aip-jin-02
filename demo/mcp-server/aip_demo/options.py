"""상품 옵션(판매 단위): 판매자가 매칭된 상품 아래에 옵션(색상·사이즈·용량·묶음 수 등)을 붙여 판매 단위를 만든다.

- 사용자는 "이 제품이 우리 집에 있다"까지만 올린다. 팔 수 있는 형태(옵션·가격·재고)는 판매자가 만든다.
- 판매 단위 하나 = 판매 조건(OfferState) 하나. 옵션은 offer.variant에 둔다. 홀드·주문·재고는 지금처럼 offer 단위.
- 옵션 항목은 분류(카테고리)마다 정해져 있다(TEMPLATES). 판매자는 항목에 값만 넣고, 값은 같은 모양으로 맞춘다
  ('0.5L' → 500ml, '검정' → 블랙, '95' → M(95)). 그래서 모든 판매자의 옵션이 같은 형식으로 AI 비서에게 간다.
- 분류별 항목 표는 관제 '설정 › 옵션 항목'에서 고친다(gw.__dict__["option_templates"]). 판매자가 '항목 추가'로
  넣은 새 항목은 쓰는 판매자가 PROPOSAL_MIN곳 넘으면 관제에 승인 대기로 올라온다.
- AI 초안: 사용자 사진에서 읽은 상품명·속성(등록 검수 때 사진 AI가 읽은 값)에서 옵션 값을 뽑는다. 판매자가
  확인(저장)하기 전에는 AI 비서에게 보내지 않는다.
- 판매 시작 규칙: 판매 단위 1개 이상, 분류의 필수 항목 채움. 옵션이 하나뿐인 상품은 '단일' 판매 단위.
"""
from __future__ import annotations

import copy
import re
from collections import Counter

from .gateway import invalid

PROPOSAL_MIN = 3  # 판매자가 만든 새 항목: 이만큼 넘는 판매자가 쓰면 관제 승인 대기
MAX_AXES = 3
MAX_UNITS = 200
MAX_VALUE = 30

# ---------------------------------------------------------------- 항목(축) 종류

COLORS = {
    "블랙": ["검정", "검정색", "검은색", "black", "blk"], "화이트": ["흰색", "하양", "white", "wht"],
    "그레이": ["회색", "gray", "grey", "차콜그레이"], "네이비": ["남색", "navy"], "베이지": ["beige"],
    "브라운": ["갈색", "brown"], "레드": ["빨강", "빨간색", "red"], "블루": ["파랑", "파란색", "blue"],
    "그린": ["초록", "초록색", "green"], "옐로우": ["노랑", "노란색", "yellow"], "핑크": ["분홍", "분홍색", "pink"],
    "퍼플": ["보라", "보라색", "purple"], "오렌지": ["주황", "주황색", "orange"], "실버": ["은색", "silver"],
    "골드": ["금색", "gold"], "아이보리": ["ivory"], "카키": ["khaki"], "민트": ["mint"], "멀티": ["multi"],
}
CLOTH_SIZES = ["XS(85)", "S(90)", "M(95)", "L(100)", "XL(105)", "XXL(110)", "FREE"]
_CLOTH_ALIAS = {"xs": "XS(85)", "85": "XS(85)", "s": "S(90)", "90": "S(90)", "소": "S(90)", "m": "M(95)",
                "95": "M(95)", "중": "M(95)", "l": "L(100)", "100": "L(100)", "xl": "XL(105)", "105": "XL(105)",
                "xxl": "XXL(110)", "2xl": "XXL(110)", "110": "XXL(110)", "free": "FREE", "프리": "FREE", "f": "FREE"}
_CLOTH_SUGGEST = {"대": ["L(100)", "XL(105)"], "특대": ["XL(105)", "XXL(110)"], "빅": ["XL(105)", "XXL(110)"]}
_US_SHOE = {5: 230, 5.5: 235, 6: 240, 6.5: 245, 7: 250, 7.5: 255, 8: 260, 8.5: 265, 9: 270, 9.5: 275, 10: 280,
            10.5: 285, 11: 290, 12: 300}

# 종류: count(숫자+단위, 곱해서 총량), measure(용량·중량, 단위 맞춤), color, cloth_size, shoe_size, text
AXES: dict[str, dict] = {
    "매수": {"kind": "count", "unit": "매"},
    "묶음 수": {"kind": "count", "unit": "개", "pack": True},
    "개수": {"kind": "count", "unit": "개", "units": ["정", "포", "캡슐", "알", "개", "매", "입"]},
    "1회 분량": {"kind": "text"},
    "용량": {"kind": "measure"},
    "중량": {"kind": "measure"},
    "색상": {"kind": "color"},
    "사이즈": {"kind": "cloth_size"},
    "사이즈(mm)": {"kind": "shoe_size"},
}

DEFAULT_TEMPLATES: list[dict] = [
    {"prefix": "household/paper", "name": "생활용품 › 화장지·물티슈",
     "required": ["매수", "묶음 수"], "optional": ["형태"], "units": {"묶음 수": "팩"}},
    {"prefix": "household", "name": "생활용품 › 세제·샴푸",
     "required": ["용량", "묶음 수"], "optional": ["향", "리필 여부"]},
    {"prefix": "beauty", "name": "화장품", "required": ["용량"], "optional": ["묶음 수", "호수"]},
    {"prefix": "health", "name": "식품 › 건강식품", "required": ["개수", "1회 분량"], "optional": ["맛"]},
    {"prefix": "food", "name": "식품", "required": ["용량"], "optional": ["묶음 수", "맛"]},
    {"prefix": "fashion", "name": "의류", "required": ["색상", "사이즈"], "optional": ["핏"]},
    {"prefix": "clothing", "name": "의류", "required": ["색상", "사이즈"], "optional": ["핏"]},
    {"prefix": "fashion/shoes", "name": "신발", "required": ["색상", "사이즈(mm)"], "optional": ["발볼"]},
    {"prefix": "shoes", "name": "신발", "required": ["색상", "사이즈(mm)"], "optional": ["발볼"]},
    {"prefix": "appliance", "name": "가전·디지털", "required": ["모델", "색상"], "optional": ["용량", "구성"]},
    {"prefix": "electronics", "name": "가전·디지털", "required": ["모델", "색상"], "optional": ["용량", "구성"]},
    {"prefix": "", "name": "그 밖의 분류", "required": ["규격"], "optional": []},
]


# ---------------------------------------------------------------- 표 (관제에서 고침)

def templates(gw) -> list[dict]:
    t = gw.__dict__.get("option_templates")
    if t is None:
        t = gw.__dict__["option_templates"] = copy.deepcopy(DEFAULT_TEMPLATES)
    return t


def _proposals(gw) -> dict:
    """판매자가 만든 새 항목: {prefix: {항목: {seller_id, ...}}}"""
    return gw.__dict__.setdefault("option_proposals", {})


def template_for(gw, category: str) -> dict:
    """상품 분류에 맞는 항목 표 (가장 길게 맞는 prefix)."""
    best = None
    for t in templates(gw):
        pre = t["prefix"]
        if pre == "" or category == pre or category.startswith(pre + "/"):
            if best is None or len(pre) > len(best["prefix"]):
                best = t
    return best or {"prefix": "", "name": "그 밖의 분류", "required": ["규격"], "optional": []}


def axis_spec(t: dict, name: str) -> dict:
    spec = dict(AXES.get(name) or {"kind": "text"})
    unit = (t.get("units") or {}).get(name)
    if unit:
        spec["unit"] = unit
    return spec


def template_view(gw, category: str) -> dict:
    t = template_for(gw, category)
    axes = []
    for name in [*t["required"], *t["optional"]]:
        s = axis_spec(t, name)
        a = {"name": name, "required": name in t["required"], "kind": s["kind"]}
        if s.get("unit"):
            a["unit"] = s["unit"]
        if s["kind"] == "color":
            a["standard"] = list(COLORS)
        elif s["kind"] == "cloth_size":
            a["standard"] = list(CLOTH_SIZES)
        axes.append(a)
    return {"category": category, "name": t["name"], "prefix": t["prefix"], "axes": axes}


# ---------------------------------------------------------------- 값 맞추기

_NUM = r"(\d+(?:\.\d+)?)"


def _fmt(x: float) -> str:
    return str(int(x)) if float(x).is_integer() else f"{x:g}"


def normalize(name: str, value, spec: dict) -> tuple[str | None, str | None, list[str]]:
    """(맞춘 값, 오류, 제안). 맞출 수 없으면 값 None과 이유."""
    v = re.sub(r"\s+", " ", str(value if value is not None else "")).strip()
    if not v:
        return None, f"'{name}' 값이 비었습니다", []
    if len(v) > MAX_VALUE:
        return None, f"'{name}' 값은 {MAX_VALUE}자까지입니다", []
    kind = spec.get("kind", "text")
    low = v.lower().replace(" ", "")
    if kind == "count":
        m = re.fullmatch(_NUM + r"([가-힣a-z]*)", low)
        if not m:
            return None, f"'{name}'은(는) 숫자와 단위로 적어 주세요 (예: 100{spec.get('unit', '개')})", []
        n, u = float(m.group(1)), m.group(2)
        if n <= 0 or n > 100000:
            return None, f"'{name}' 숫자가 맞지 않습니다", []
        u = {"매입": "매", "개입": "개", "입": "개", "ea": "개", "p": "개", "pack": "팩", "팩입": "팩"}.get(u, u)
        allowed = spec.get("units")
        unit = spec.get("unit", "개")
        if spec.get("pack"):
            out_u = unit  # 묶음 수: 1팩·3팩 / 1개·3개 (분류가 정한 단위)
        elif allowed:
            out_u = u if u in allowed else unit
        else:
            out_u = unit
        return f"{_fmt(n)}{out_u}", None, []
    if kind == "measure":
        m = re.fullmatch(_NUM + r"(ml|l|리터|g|kg|그램|키로|gb|기가|tb|테라|oz|cc)?", low)
        if not m:
            return None, f"'{name}'은(는) 숫자와 단위로 적어 주세요 (예: 500ml, 1kg)", []
        n, u = float(m.group(1)), m.group(2) or ""
        if u in ("l", "리터"):
            n, u = n * 1000, "ml"
        elif u == "cc":
            u = "ml"
        elif u in ("kg", "키로"):
            n, u = n * 1000, "g"
        elif u == "그램":
            u = "g"
        elif u in ("gb", "기가"):
            u = "GB"
        elif u in ("tb", "테라"):
            n, u = n * 1024, "GB"
        elif u == "oz":
            return None, "oz 대신 ml이나 g으로 적어 주세요", []
        if not u:
            return None, f"'{name}' 단위(ml·g·GB)를 붙여 주세요", []
        return f"{_fmt(round(n, 2))}{u}", None, []
    if kind == "color":
        for std, aliases in COLORS.items():
            if low == std.lower() or low in (a.replace(" ", "") for a in aliases):
                return std, None, []
        return v, None, []  # 판매자 고유 색 이름(오트밀 등)은 그대로
    if kind == "cloth_size":
        for std in CLOTH_SIZES:
            if low == std.lower():
                return std, None, []
        if low in _CLOTH_ALIAS:
            return _CLOTH_ALIAS[low], None, []
        sug = _CLOTH_SUGGEST.get(low, [])
        return None, f"'{v}'은(는) 표준 사이즈가 아닙니다", sug or ["S(90)", "M(95)", "L(100)", "XL(105)"]
    if kind == "shoe_size":
        m = re.fullmatch(r"us" + _NUM, low)
        if m:
            mm = _US_SHOE.get(float(m.group(1)))
            if not mm:
                return None, f"'{v}'을(를) mm로 바꿀 수 없습니다", []
            return str(mm), None, []
        m = re.fullmatch(r"(\d{3})(mm)?", low)
        if not m or not 100 <= int(m.group(1)) <= 330 or int(m.group(1)) % 5:
            return None, "신발 사이즈는 5mm 단위 숫자입니다 (예: 250)", []
        return m.group(1), None, []
    return v, None, []


def variant_key(options: list[dict]) -> str:
    return "|".join(f"{o['name']}={o['value']}" for o in options)


def label(options: list[dict]) -> str:
    return " · ".join(o["value"] for o in options) or "단일"


def clean_units(gw, category: str, units: list[dict], need_required: bool = True) -> tuple[list[dict], list[str]]:
    """판매 단위 목록 검사. 돌려주는 것: 맞춘 단위들, 판매자가 만든 새 항목 이름들.
    units: [{options: {항목: 값} 또는 [{name, value}], item_price, stock, gtin?, active?}]"""
    if not isinstance(units, list) or not units:
        raise invalid("판매 단위를 1개 이상 넣어 주세요.")
    if len(units) > MAX_UNITS:
        raise invalid(f"판매 단위는 {MAX_UNITS}개까지입니다.")
    t = template_for(gw, category)
    known = [*t["required"], *t["optional"]]
    out, keys, gtins, custom = [], set(), set(), set()
    for i, u in enumerate(units, 1):
        if not isinstance(u, dict):
            raise invalid(f"{i}번째 판매 단위가 올바르지 않습니다.")
        raw = u.get("options") or {}
        if isinstance(raw, list):
            raw = {str(o.get("name", "")).strip(): o.get("value") for o in raw if isinstance(o, dict)}
        if not isinstance(raw, dict):
            raise invalid(f"{i}번째 판매 단위의 옵션이 올바르지 않습니다.")
        raw = {str(k).strip(): v for k, v in raw.items() if str(k).strip()}
        if len(raw) > MAX_AXES + len(t["required"]):
            raise invalid(f"{i}번째 판매 단위의 옵션 항목이 너무 많습니다.")
        opts = []
        for name in sorted(raw, key=lambda n: (known.index(n) if n in known else 99, n)):
            if len(name) > 20:
                raise invalid(f"옵션 항목 이름은 20자까지입니다: {name[:20]}…")
            val, err, _ = normalize(name, raw[name], axis_spec(t, name))
            if err:
                raise invalid(f"{i}번째 판매 단위: {err}")
            opts.append({"name": name, "value": val})
            if name not in known:
                custom.add(name)
        active = u.get("active", True) is not False
        if need_required and active:
            missing = [n for n in t["required"] if n not in raw]
            if missing:
                raise invalid(f"{i}번째 판매 단위: 필수 항목 '{', '.join(missing)}'을(를) 채워 주세요.")
        key = variant_key(opts)
        if key in keys:
            raise invalid(f"같은 옵션의 판매 단위가 두 번 있습니다: {label(opts)}")
        keys.add(key)
        g = str(u.get("gtin") or "").strip() or None
        if g:
            if not g.isdigit() or len(g) not in (8, 12, 13, 14):
                raise invalid(f"{label(opts)}: 바코드는 숫자 8·12·13·14자리입니다.")
            if g in gtins:
                raise invalid(f"같은 바코드를 두 판매 단위에 쓸 수 없습니다: {g}")
            gtins.add(g)
        price, stock = u.get("item_price"), u.get("stock")
        if active:
            if not isinstance(price, int) or isinstance(price, bool) or price <= 0:
                raise invalid(f"{label(opts)}: 판매가는 0원보다 큰 정수입니다.")
            if not isinstance(stock, int) or isinstance(stock, bool) or stock < 0:
                raise invalid(f"{label(opts)}: 재고는 0 이상의 정수입니다.")
        out.append({"options": opts, "key": key, "label": label(opts), "gtin": g, "active": active,
                    "item_price": price if isinstance(price, int) else 0,
                    "stock": stock if isinstance(stock, int) else 0})
    if any(not u["options"] for u in out) and len(out) > 1:
        raise invalid("옵션 없는 '단일' 판매 단위는 하나만 둘 수 있습니다. 옵션을 넣어 나눠 주세요.")
    if not any(u["active"] for u in out):
        raise invalid("판매하는 판매 단위가 1개 이상 있어야 합니다.")
    return out, sorted(custom)


def note_custom(gw, category: str, seller_id: str, names: list[str]) -> None:
    if not names:
        return
    pre = template_for(gw, category)["prefix"]
    bucket = _proposals(gw).setdefault(pre, {})
    for n in names:
        bucket.setdefault(n, set()).add(seller_id)


# ---------------------------------------------------------------- AI 비서에게 보내는 모양

def unit_price(options: list[dict], item: int) -> dict | None:
    """총량(매수 × 묶음 수 등)으로 나눈 단위 가격. 비서가 '매당·100ml당'으로 비교하게."""
    qty, unit, packs = None, None, 1.0
    for o in options:
        spec = AXES.get(o["name"], {})
        m = re.match(_NUM + r"([^\d]*)$", o["value"])
        if not m:
            continue
        n, u = float(m.group(1)), m.group(2)
        if spec.get("pack"):
            packs *= n
        elif spec.get("kind") in ("count", "measure") and qty is None and u:
            qty, unit = n, u
    if qty is None or packs <= 0 or qty <= 0:
        return None
    total = qty * packs
    if unit in ("ml", "g"):
        per, base = f"100{unit}", total / 100
    elif unit == "GB":
        return None
    else:
        per, base = f"1{unit}", total
    return {"per": per, "amount": round(item / base), "currency": "KRW",
            "total_quantity": f"{_fmt(total)}{unit}"}


def variant_view(variant: dict | None, item: int) -> dict | None:
    if not variant:
        return None
    v = {"label": variant["label"], "options": copy.deepcopy(variant["options"])}
    if variant.get("gtin"):
        v["gtin"] = variant["gtin"]
    up = unit_price(variant["options"], item)
    if up:
        v["unit_price"] = up
    return v


# ---------------------------------------------------------------- AI 초안과 수요 신호

def _extract(text: str, t: dict) -> dict[str, str]:
    """상품명 같은 글에서 항목 값 찾기 (예: '물티슈 100매 3팩' → 매수 100매, 묶음 수 3팩)."""
    s = (text or "").lower()
    found: dict[str, str] = {}
    axes = [*t["required"], *t["optional"]]
    for name in axes:
        spec = axis_spec(t, name)
        kind = spec.get("kind")
        val = None
        if kind == "count" and spec.get("pack"):
            m = re.search(r"(\d+)\s*(팩|개입|입|세트|박스|pack|ea)(?![가-힣])", s)
            # 묶음 표기가 없으면 낱개 하나로 본다 (사용자는 보통 한 개짜리 포장을 찍는다)
            val = f"{m.group(1) if m else 1}{spec.get('unit', '개')}"
        elif kind == "count":
            units = spec.get("units") or [spec.get("unit", "개")]
            m = re.search(r"(\d+)\s*(" + "|".join(map(re.escape, units)) + r")(?![가-힣])", s)
            if m:
                val, _, _ = normalize(name, m.group(1) + m.group(2), spec)
        elif kind == "measure":
            m = re.search(_NUM + r"\s*(ml|l|kg|g|gb|tb)(?![a-z])", s)
            if m:
                val, _, _ = normalize(name, m.group(1) + m.group(2), spec)
        elif kind == "color":
            for std, aliases in COLORS.items():
                if std.lower() in s or any(a in s for a in aliases if len(a) > 2):
                    val = std
                    break
        elif kind == "cloth_size":
            m = re.search(r"(?<![a-z])(xxl|xl|xs|s|m|l|free)(?![a-z])", s)
            if m:
                val = _CLOTH_ALIAS.get(m.group(1))
        elif name == "형태":
            for w in ("캡형", "리필", "휴대용", "엠보싱"):
                if w in s:
                    val = w
                    break
        if val:
            found[name] = val
    return found


def _attr_values(p: dict, t: dict) -> dict[str, str]:
    """상품 속성(바코드 DB·사진에서 읽은 값)에서 항목 값."""
    out = {}
    attrs = p.get("attributes") or {}
    vol = attrs.get("volume")
    if vol and isinstance(vol.get("value"), (int, float)):
        for name in ("용량", "중량"):
            if name in [*t["required"], *t["optional"]]:
                val, _, _ = normalize(name, f"{vol['value']}{vol.get('unit') or 'ml'}", axis_spec(t, name))
                if val:
                    out[name] = val
                break
    return out


def draft(gw, pid: str) -> dict:
    """AI 옵션 초안 + 수요 신호 (판매자 '상품 걸기').
    - values: 항목마다 후보 값. source=title(카탈로그 상품명)/attribute/photos(사용자 사진에서 읽은 상품명), count=그 값이 읽힌 사진 수
    - demand: 가진 집, 파는 곳, 사진에서 읽힌 규격 분포, AI 비서가 찾은 말(30일)"""
    p = gw.products[pid]
    t = template_for(gw, p["category"]["internal"])
    vals: dict[str, dict[str, dict]] = {}

    def add(name, value, source, n=1):
        slot = vals.setdefault(name, {}).setdefault(value, {"value": value, "source": source, "count": 0})
        slot["count"] += n
        if source == "photos":
            slot["source"] = "photos"

    for name, v in _extract(p["title"], t).items():
        add(name, v, "title", 0)
    for name, v in _attr_values(p, t).items():
        add(name, v, "attribute", 0)
    photos = 0
    for r in gw.registrations.values():
        if r.get("product_id") != pid or r.get("status") != "approved" or r.get("source") == "seller":
            continue
        ex = r.get("extracted") or {}
        text = " ".join(str(ex.get(k) or "") for k in ("title", "size", "variant", "label_text"))
        if not text.strip():
            continue
        photos += 1
        for name, v in _extract(text, t).items():
            add(name, v, "photos")
    values = {k: sorted(v.values(), key=lambda x: -x["count"]) for k, v in vals.items()}
    spread = Counter()
    for name, vs in values.items():
        for x in vs:
            if x["count"]:
                spread[f"{x['value']}"] += x["count"]
    sellers = {o.seller_id for o in gw.offers.values() if o.product_id == pid and o.seller_id and gw._buyable(o)}
    return {
        "values": values,
        "photos_read": photos,
        "demand": {
            "verified_owners": p["demand"].get("verified_owners", 0),
            "sellers": len(sellers),
            "photo_values": [{"value": k, "count": n} for k, n in spread.most_common(6)],
            "agent_queries": agent_queries(gw, pid),
        },
    }


# ---------------------------------------------------------------- AI 비서 검색 말 (판매자 수요 신호)

QUERY_DAYS = 30
QUERY_MIN = 3  # 이보다 적게 나온 검색 말은 보여 주지 않는다 (드문 말에 개인 정보가 섞일 수 있어서)


def log_search(gw, query: str | None, pids: list[str]) -> None:
    """AI 비서의 catalog.search 검색 말을 상위 결과 상품별·날짜별로 센다. 원문 글은 짧게 자르고 숫자·글자만 남긴다."""
    q = re.sub(r"[^0-9a-zA-Z가-힣 ]", "", (query or "")).strip()
    q = re.sub(r"\s+", " ", q)[:40]
    if len(q) < 2 or not pids:
        return
    day = gw.clock.now().date().isoformat()
    log = gw.__dict__.setdefault("search_log", {})
    for pid in pids[:3]:
        per = log.setdefault(pid, {})
        if len(per) > 300 and q not in per:
            continue
        per.setdefault(q, {})
        per[q][day] = per[q].get(day, 0) + 1


def agent_queries(gw, pid: str, limit: int = 5) -> list[dict]:
    from datetime import timedelta
    log = (gw.__dict__.get("search_log") or {}).get(pid) or {}
    since = (gw.clock.now() - timedelta(days=QUERY_DAYS)).date().isoformat()
    counts = {q: sum(n for d, n in days.items() if d >= since) for q, days in log.items()}
    rows = sorted(((q, n) for q, n in counts.items() if n >= QUERY_MIN), key=lambda x: (-x[1], x[0]))
    return [{"query": q, "count": n} for q, n in rows[:limit]]


# ---------------------------------------------------------------- 관제

def admin_view(gw) -> dict:
    props = []
    for pre, axes in sorted(_proposals(gw).items()):
        t = next((x for x in templates(gw) if x["prefix"] == pre), None)
        for name, sellers in sorted(axes.items()):
            if t and name in [*t["required"], *t["optional"]]:
                continue
            props.append({"prefix": pre, "category_name": t["name"] if t else pre, "name": name,
                          "sellers": len(sellers), "ready": len(sellers) >= PROPOSAL_MIN})
    props.sort(key=lambda x: (not x["ready"], -x["sellers"], x["prefix"], x["name"]))
    return {"templates": copy.deepcopy(templates(gw)), "axes": sorted(AXES), "proposals": props,
            "proposal_min": PROPOSAL_MIN}


def save_templates(gw, items) -> list[dict]:
    if not isinstance(items, list) or not items:
        raise invalid("항목 표가 비었습니다.")
    out, seen = [], set()
    for it in items:
        if not isinstance(it, dict):
            raise invalid("항목 표의 줄이 올바르지 않습니다.")
        pre = str(it.get("prefix") or "").strip().strip("/").lower()
        if pre and not re.fullmatch(r"[a-z][a-z0-9_]{0,30}(/[a-z][a-z0-9_]{0,30}){0,2}", pre):
            raise invalid(f"분류 경로가 올바르지 않습니다: {pre}")
        if pre in seen:
            raise invalid(f"같은 분류가 두 번 있습니다: {pre or '(그 밖의 분류)'}")
        seen.add(pre)
        name = str(it.get("name") or "").strip()[:40] or pre or "그 밖의 분류"

        def names(key):
            v = it.get(key) or []
            if not isinstance(v, list) or not all(isinstance(x, str) and 0 < len(x.strip()) <= 20 for x in v):
                raise invalid(f"{name}: 항목 이름은 1~20자 글자 목록입니다.")
            return list(dict.fromkeys(x.strip() for x in v))
        req, opt = names("required"), names("optional")
        if not req:
            raise invalid(f"{name}: 필수 항목이 1개 이상 있어야 합니다.")
        if len(req) + len(opt) > 6:
            raise invalid(f"{name}: 항목은 6개까지입니다.")
        opt = [x for x in opt if x not in req]
        row = {"prefix": pre, "name": name, "required": req, "optional": opt}
        if isinstance(it.get("units"), dict):
            row["units"] = {str(k): str(v)[:4] for k, v in it["units"].items() if k in req + opt and str(v).strip()}
        out.append(row)
    if "" not in seen:
        raise invalid("'그 밖의 분류'(빈 경로) 줄은 지울 수 없습니다.")
    gw.__dict__["option_templates"] = out
    return out


def approve_proposal(gw, prefix: str, name: str) -> dict:
    t = next((x for x in templates(gw) if x["prefix"] == prefix), None)
    if not t:
        raise invalid("그 분류의 항목 표가 없습니다.")
    sellers = _proposals(gw).get(prefix, {}).get(name)
    if not sellers:
        raise invalid("승인 대기 중인 항목이 아닙니다.")
    if name not in t["required"] and name not in t["optional"]:
        if len(t["required"]) + len(t["optional"]) >= 6:
            raise invalid(f"{t['name']}: 항목은 6개까지입니다. 다른 항목을 먼저 빼 주세요.")
        t["optional"].append(name)
    _proposals(gw)[prefix].pop(name, None)
    return t
