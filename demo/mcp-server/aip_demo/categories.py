"""카테고리(분류) 목록. 처음 보는 제품에 맞는 분류가 없으면 새로 만든다.

- 경로는 영문 소문자 1~3단계 top/sub/leaf (예: food/sauce/syrup). 각 단계에 한국어 이름을 붙인다.
- 기본 최상위 6개(seed.DEFAULT_CYCLE_DAYS + food)는 처음부터 있다.
- 사진 AI가 기존 분류 중 맞는 것이 없다고 보면 새 경로와 한국어 이름을 제안하고,
  검수 승인(또는 자동 승인)으로 상품이 만들어질 때 그 경로가 목록에 들어간다(created_by=photo_ai/operator).
- 목록은 저장되는 게이트웨이 상태(gw.__dict__["categories"])에 둔다. 예전 상태에는 없을 수 있어 처음 읽을 때 만든다.
- 새 최상위 분류는 AI 비서 구매 허용 범위(mandate.allowed_categories)에 저절로 들어가지 않는다.
"""
from __future__ import annotations

import re

from . import seed

TOP_NAMES = {"beauty": "화장품", "household": "생활용품", "health": "건강식품", "appliance": "소형가전",
             "electronics": "전자기기", "food": "식품"}
CYCLE_DAYS = {**seed.DEFAULT_CYCLE_DAYS, "food": 30}  # 새 최상위는 60일
PATH_RE = re.compile(r"^[a-z][a-z0-9_]{1,30}(/[a-z][a-z0-9_]{1,30}){0,2}$")


def clean_path(path: str | None) -> str | None:
    """공백·대문자·앞뒤 /를 정리한다. 규칙에 안 맞으면 None."""
    if not isinstance(path, str):
        return None
    p = "/".join(s.strip().replace(" ", "_").replace("-", "_") for s in path.strip().lower().strip("/").split("/"))
    return p if PATH_RE.match(p) else None


def registry(gw) -> dict:
    reg = gw.__dict__.setdefault("categories", {})
    for top, name in TOP_NAMES.items():
        reg.setdefault(top, {"name": name, "created_by": "seed"})
    return reg


def known_paths(gw) -> list[str]:
    """사진 AI에 보여 줄 기존 분류 (최상위와 카탈로그에 쓰인 경로). 너무 길면 앞쪽만."""
    paths = set(registry(gw))
    paths.update(p["category"]["internal"] for p in gw.products.values() if p.get("category"))
    return sorted(paths)[:300]


def is_new(gw, path: str | None) -> bool:
    p = clean_path(path)
    return bool(p) and p not in registry(gw) and not any(
        x.get("category", {}).get("internal") == p for x in gw.products.values())


def names(gw, path: str) -> list[str]:
    """경로 각 단계의 한국어 이름 (모르면 영문 그대로)."""
    reg, parts, out = registry(gw), path.split("/"), []
    for i in range(len(parts)):
        sub = "/".join(parts[:i + 1])
        out.append((reg.get(sub) or {}).get("name") or parts[i])
    return out


def ensure(gw, path: str, names_ko: list | None = None, by: str = "photo_ai") -> list[str]:
    """경로의 모든 단계를 목록에 넣는다. 새로 넣은 경로를 돌려준다(감사 로그용)."""
    reg, parts, added = registry(gw), path.split("/"), []
    names_ko = [n.strip() for n in (names_ko or []) if isinstance(n, str)]
    for i in range(len(parts)):
        sub = "/".join(parts[:i + 1])
        if sub in reg:
            continue
        name = names_ko[i] if i < len(names_ko) and names_ko[i] and len(names_ko[i]) <= 30 else parts[i]
        reg[sub] = {"name": name, "created_by": by, "created_at": gw.clock.now().isoformat()}
        added.append(sub)
    return added


def cycle_days(top: str) -> int:
    return CYCLE_DAYS.get(top, 60)
