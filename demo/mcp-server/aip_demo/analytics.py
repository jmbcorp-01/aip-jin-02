"""앱 사용 로그: 사람을 알아볼 수 없게 쌓고, 밖으로는 지역·제품 단위 통계만 낸다.

원칙
- 사람 대신 **가명 키**: 서버가 사용자마다 무작위 키(p_...)를 만들어 로그에 붙인다. 회원 번호·전화번호·
  기기 고유번호·광고 ID·IP·User-Agent는 로그에 남기지 않는다. 키와 회원의 연결은 게이트웨이 상태에만 있고,
  탈퇴하면 연결을 지워 그 사람의 옛 로그는 누구 것인지 알 수 없게 된다.
- **허용 목록**: 앱은 아래 EVENTS에 있는 이벤트와 속성만 보낼 수 있다. 속성은 정해진 값(목록)이나
  짧은 숫자·기호뿐이고, 자유 입력 글자·사진·좌표를 넣을 자리가 없다. 모르는 이벤트·속성은 서버가 버린다.
- **지역은 시·구까지만**: 사용자가 '내 정보'에서 직접 고른다(선택). GPS는 쓰지 않는다.
- **보관 기간**: 원본 로그는 AIP_EVENTS_KEEP_DAYS일(기본 180) 뒤 자동 삭제. 통계는 그때그때 계산한다.
- **외부 제공**: 지역·제품 단위 통계만, 사용자 AIP_STATS_MIN_USERS명(기본 5) 미만인 칸은 숨긴다.

저장소 (환경 변수)
- AIP_DATABASE_URL 이 있으면 PostgreSQL 표 app_events
- 아니면 AIP_EVENTS_DIR(서버 디스크, 하루 한 파일 YYYY-MM-DD.jsonl)
- 둘 다 없으면 메모리(최근 10만 건, 데모·테스트)
"""
from __future__ import annotations

import json
import os
import re
import secrets
import threading
import weakref
from collections import Counter, defaultdict, deque
from datetime import datetime, timedelta, timezone
from pathlib import Path
from typing import Any, Iterator, Protocol

from .gateway import KST, Gateway, invalid

# ---------------------------------------------------------------- 이벤트 허용 목록

SCREENS = ["welcome", "sms", "home", "scan", "scan_result", "reorder", "rewards", "me", "notify",
           "inbox", "agent", "agents", "region", "registrations", "other"]
STEPS = ["camera", "photos", "intent", "submit"]

# 속성 규칙: list = 그 값들 중 하나, "bool", ("int", 최소, 최대), ("re", 정규식)
EVENTS: dict[str, dict[str, Any]] = {
    "app_open": {"cold": "bool"},
    "app_background": {"session_seconds": ("int", 0, 86_400)},
    # 화면 이동: 지금 화면, 직전 화면과 거기 머문 시간
    "screen_view": {"screen": SCREENS, "prev_screen": SCREENS, "prev_seconds": ("int", 0, 86_400)},
    # 등록 단계 (촬영 → 사진 → 바코드 → 보내기 → 결과, 중간에 그만두기)
    "scan_start": {"entry": ["home", "tab", "needs_photo", "other"]},
    "photo_taken": {"kind": ["front", "barcode", "label", "other"], "source": ["camera", "gallery", "assist"]},
    "barcode_read": {"ok": "bool", "method": ["camera_live", "photo", "manual", "server"]},
    "registration_submit": {"photos": ("int", 0, 6), "has_barcode": "bool", "intent": ["yes", "no", "unknown"]},
    "registration_result": {"status": ["approved", "pending_review", "needs_photo", "rejected", "processing", "error"],
                            "reason": ("re", r"^[A-Z_]{1,40}$|^[a-z_]{1,40}$"), "ms": ("int", 0, 600_000),
                            "first": "bool"},
    "scan_abandon": {"step": STEPS, "seconds": ("int", 0, 86_400)},
    # 리워드·재구매·알림
    "reward_view": {"pending": ("int", 0, 10_000_000), "granted": ("int", 0, 10_000_000)},
    "reorder_action": {"action": ["auto_on", "auto_off", "snooze", "skip", "stop", "buy_self"]},
    "notify_open": {"kind": ["reorder_due", "auto_order_heads_up", "reward", "order", "other"]},
    "region_set": {"level": ["sido", "sigungu", "none"]},
    # 오류·속도: 메시지 글자는 받지 않는다(개인정보가 섞일 수 있음). 종류와 이유 코드만.
    "api_call": {"method": ("re", r"^[a-zA-Z.]{1,48}$"), "ms": ("int", 0, 600_000), "ok": "bool",
                 "reason": ("re", r"^[A-Z_]{1,40}$")},
    "app_error": {"kind": ["flutter", "async", "network", "camera", "other"], "screen": SCREENS,
                  "type": ("re", r"^[A-Za-z_]{1,60}$")},
}

CONTEXT: dict[str, Any] = {
    "os": ["ios", "android", "web", "other"],
    "os_version": ("re", r"^[0-9A-Za-z._ -]{1,24}$"),
    "app_version": ("re", r"^[0-9A-Za-z.+_-]{1,24}$"),
    "screen_w": ("int", 0, 10_000), "screen_h": ("int", 0, 10_000),
    "locale": ("re", r"^[a-z]{2}([_-][A-Z]{2})?$"),
    "session": ("re", r"^s_[A-Za-z0-9]{8,32}$"),  # 앱을 켤 때마다 새로 만드는 임시 번호
}

MAX_BATCH = 50


def _ok(rule: Any, v: Any) -> bool:
    if isinstance(rule, list):
        return v in rule
    if rule == "bool":
        return isinstance(v, bool)
    kind = rule[0]
    if kind == "int":
        return isinstance(v, int) and not isinstance(v, bool) and rule[1] <= v <= rule[2]
    if kind == "re":
        return isinstance(v, str) and re.fullmatch(rule[1], v) is not None
    return False


def _clean(rules: dict[str, Any], given: Any) -> dict:
    """허용된 키·값만 남긴다."""
    if not isinstance(given, dict):
        return {}
    return {k: v for k, v in given.items() if k in rules and _ok(rules[k], v)}


# ---------------------------------------------------------------- 가명 키·지역

def _state(gw: Gateway) -> None:
    for k in ("analytics_pids", "user_regions"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


def pseudonym(gw: Gateway, uid: str | None) -> str | None:
    """회원마다 서버가 만든 무작위 가명 키. 회원 번호에서 계산할 수 없다."""
    if not uid:
        return None
    _state(gw)
    pid = gw.analytics_pids.get(uid)
    if pid is None:
        pid = gw.analytics_pids[uid] = "p_" + secrets.token_hex(8)
    return pid


SIDO = ["서울특별시", "부산광역시", "대구광역시", "인천광역시", "광주광역시", "대전광역시", "울산광역시",
        "세종특별자치시", "경기도", "강원특별자치도", "충청북도", "충청남도", "전북특별자치도", "전라남도",
        "경상북도", "경상남도", "제주특별자치도"]
# 시·군·구 (일반구까지): "강남구", "고양시 일산동구", "양평군"
SIGUNGU_RE = r"^[가-힣]{1,8}(시|군|구)( [가-힣]{1,8}구)?$"


def region_get(gw: Gateway, uid: str) -> dict:
    _state(gw)
    return {"region": gw.user_regions.get(uid), "sido_list": SIDO}


def region_set(gw: Gateway, uid: str, sido: str | None, sigungu: str | None = None) -> dict:
    """사용자가 직접 고르는 시·구. sido가 없으면 지운다."""
    _state(gw)
    if not sido:
        gw.user_regions.pop(uid, None)
        return region_get(gw, uid)
    if sido not in SIDO:
        raise invalid("시·도를 목록에서 골라 주세요.")
    if sigungu is not None and sigungu != "" and not re.fullmatch(SIGUNGU_RE, sigungu):
        raise invalid("시·군·구 이름만 적어 주세요 (예: 강남구, 고양시 일산동구).")
    gw.user_regions[uid] = {"sido": sido, "sigungu": sigungu or None}
    return region_get(gw, uid)


def forget_user(gw: Gateway, uid: str) -> None:
    """탈퇴: 가명 키 연결과 지역을 지운다. 이미 쌓인 로그는 누구 것인지 알 수 없는 상태로 남았다가 보관 기간에 지워진다."""
    _state(gw)
    gw.analytics_pids.pop(uid, None)
    gw.user_regions.pop(uid, None)


# ---------------------------------------------------------------- 저장소

def keep_days() -> int:
    return max(1, int(os.environ.get("AIP_EVENTS_KEEP_DAYS", "180") or 180))


def min_users() -> int:
    return max(2, int(os.environ.get("AIP_STATS_MIN_USERS", "5") or 5))


class EventStore(Protocol):
    def add(self, rows: list[dict]) -> None: ...
    def since(self, at: datetime) -> Iterator[dict]: ...
    def purge(self, before: datetime) -> int: ...
    def count(self) -> int: ...
    def describe(self) -> str: ...


class MemoryEventStore:
    def __init__(self, cap: int = 100_000):
        self.rows: deque[dict] = deque(maxlen=cap)
        self.lock = threading.Lock()

    def describe(self) -> str:
        return "memory"

    def add(self, rows: list[dict]) -> None:
        with self.lock:
            self.rows.extend(rows)

    def since(self, at: datetime) -> Iterator[dict]:
        s = at.isoformat()
        with self.lock:
            rows = [r for r in self.rows if r["at"] >= s]
        return iter(rows)

    def purge(self, before: datetime) -> int:
        s = before.isoformat()
        with self.lock:
            keep = [r for r in self.rows if r["at"] >= s]
            n = len(self.rows) - len(keep)
            self.rows.clear()
            self.rows.extend(keep)
        return n

    def count(self) -> int:
        return len(self.rows)


class DirEventStore:
    """하루 한 파일(UTC 날짜). 지울 때는 파일째 지운다."""

    def __init__(self, root: str | Path):
        self.root = Path(root)
        self.lock = threading.Lock()

    def describe(self) -> str:
        return f"dir:{self.root}"

    def _file(self, day: str) -> Path:
        return self.root / f"{day}.jsonl"

    def add(self, rows: list[dict]) -> None:
        by_day: dict[str, list[str]] = defaultdict(list)
        for r in rows:
            by_day[r["at"][:10]].append(json.dumps(r, ensure_ascii=False, separators=(",", ":")))
        with self.lock:
            self.root.mkdir(parents=True, exist_ok=True)
            for day, lines in by_day.items():
                with open(self._file(day), "a", encoding="utf-8") as f:
                    f.write("\n".join(lines) + "\n")

    def _days(self) -> list[str]:
        if not self.root.exists():
            return []
        return sorted(p.stem for p in self.root.glob("*.jsonl") if re.fullmatch(r"\d{4}-\d{2}-\d{2}", p.stem))

    def since(self, at: datetime) -> Iterator[dict]:
        s = at.isoformat()
        for day in self._days():
            if day < s[:10]:
                continue
            with open(self._file(day), encoding="utf-8") as f:
                for line in f:
                    try:
                        r = json.loads(line)
                    except ValueError:
                        continue
                    if r.get("at", "") >= s:
                        yield r

    def purge(self, before: datetime) -> int:
        n = 0
        with self.lock:
            for day in self._days():
                if day < before.date().isoformat():
                    p = self._file(day)
                    with open(p, encoding="utf-8") as f:
                        n += sum(1 for _ in f)
                    p.unlink(missing_ok=True)
        return n

    def count(self) -> int:
        n = 0
        for day in self._days():
            with open(self._file(day), encoding="utf-8") as f:
                n += sum(1 for _ in f)
        return n


class PostgresEventStore:
    DDL = """
    CREATE TABLE IF NOT EXISTS app_events (
        id BIGSERIAL PRIMARY KEY,
        at TIMESTAMPTZ NOT NULL,
        pid TEXT,
        name TEXT NOT NULL,
        props JSONB NOT NULL,
        ctx JSONB NOT NULL
    );
    CREATE INDEX IF NOT EXISTS app_events_at ON app_events (at)"""

    def __init__(self, url: str):
        import psycopg

        self._psycopg = psycopg
        self.url = url
        with self._connect() as conn:
            for stmt in self.DDL.split(";"):
                conn.execute(stmt)

    def _connect(self):
        return self._psycopg.connect(self.url, connect_timeout=10)

    def describe(self) -> str:
        return "postgres:app_events"

    def add(self, rows: list[dict]) -> None:
        from psycopg.types.json import Jsonb

        with self._connect() as conn, conn.cursor() as cur:
            cur.executemany("INSERT INTO app_events (at, pid, name, props, ctx) VALUES (%s, %s, %s, %s, %s)",
                            [(r["at"], r.get("pid"), r["name"], Jsonb(r["props"]), Jsonb(r["ctx"])) for r in rows])

    def since(self, at: datetime) -> Iterator[dict]:
        with self._connect() as conn:
            for a, pid, name, props, ctx in conn.execute(
                    "SELECT at, pid, name, props, ctx FROM app_events WHERE at >= %s ORDER BY id", (at,)):
                yield {"at": a.astimezone(timezone.utc).isoformat(), "pid": pid, "name": name, "props": props, "ctx": ctx}

    def purge(self, before: datetime) -> int:
        with self._connect() as conn:
            return conn.execute("DELETE FROM app_events WHERE at < %s", (before,)).rowcount

    def count(self) -> int:
        with self._connect() as conn:
            return conn.execute("SELECT count(*) FROM app_events").fetchone()[0]


_STORES: "weakref.WeakKeyDictionary[Gateway, EventStore]" = weakref.WeakKeyDictionary()


def attach(gw: Gateway, store: EventStore) -> None:
    _STORES[gw] = store


def store_for(gw: Gateway) -> EventStore:
    """게이트웨이에 붙은 로그 저장소. 없으면(테스트·MCP만 쓰는 경우) 메모리 저장소를 붙인다."""
    if gw not in _STORES:
        _STORES[gw] = MemoryEventStore()
    return _STORES[gw]


def event_store_from_env() -> EventStore:
    if url := os.environ.get("AIP_DATABASE_URL", "").strip():
        return PostgresEventStore(url)
    if d := os.environ.get("AIP_EVENTS_DIR", "").strip():
        return DirEventStore(d)
    return MemoryEventStore()


# ---------------------------------------------------------------- 받기

def accept(gw: Gateway, store: EventStore, body: Any, uid: str | None) -> dict:
    rows, dropped = prepare(gw, body, uid)
    if rows:
        store.add(rows)
    return {"accepted": len(rows), "dropped": dropped}


def prepare(gw: Gateway, body: Any, uid: str | None) -> tuple[list[dict], int]:
    """앱이 보낸 묶음 {context, events:[{name, props}]}을 검사해 저장할 행으로 만든다. 시각은 서버 시계를 쓴다."""
    if not isinstance(body, dict) or not isinstance(body.get("events"), list):
        raise invalid("events 목록이 필요합니다.")
    events = body["events"]
    if len(events) > MAX_BATCH:
        raise invalid(f"한 번에 {MAX_BATCH}개까지 보낼 수 있습니다.")
    ctx = _clean(CONTEXT, body.get("context"))
    at = gw.clock.now().astimezone(timezone.utc).isoformat()
    pid = pseudonym(gw, uid)
    rows, dropped = [], 0
    for e in events:
        name = e.get("name") if isinstance(e, dict) else None
        if name not in EVENTS:
            dropped += 1
            continue
        rows.append({"at": at, "pid": pid, "name": name, "props": _clean(EVENTS[name], e.get("props")), "ctx": ctx})
    return rows, dropped


def purge_old(gw: Gateway, store: EventStore) -> int:
    return store.purge(gw.clock.now().astimezone(timezone.utc) - timedelta(days=keep_days()))


# ---------------------------------------------------------------- 관제 통계

# 바코드 인식은 단계가 아니다(바코드 없이도 보낼 수 있음): 따로 성공·실패 비율로 본다.
FUNNEL = [("scan_start", "촬영 시작"), ("photo_taken", "사진 찍음"),
          ("registration_submit", "등록 보냄"), ("registration_done", "등록 완료")]


def _who(r: dict) -> str:
    return r.get("pid") or r.get("ctx", {}).get("session") or "anon"


def _share(c: Counter, top: int = 8) -> list[dict]:
    total = sum(c.values()) or 1
    return [{"key": k, "count": n, "ratio": round(n / total, 3)} for k, n in c.most_common(top)]


def summary(gw: Gateway, store: EventStore, days: int = 7) -> dict:
    """관제 '사용 통계': 사용자 수, 등록 단계 전환, 화면, 오류·속도, 기기."""
    if not isinstance(days, int) or not 1 <= days <= 90:
        raise invalid("days는 1~90입니다.")
    now = gw.clock.now()
    today = now.astimezone(KST).date()
    start_day = today - timedelta(days=days - 1)
    start = datetime(start_day.year, start_day.month, start_day.day, tzinfo=KST).astimezone(timezone.utc)
    daily: dict[str, set] = {(start_day + timedelta(days=i)).isoformat(): set() for i in range(days)}
    funnel: dict[str, set] = {k: set() for k, _ in FUNNEL}
    screens: Counter = Counter()
    dwell: dict[str, list[int]] = defaultdict(list)
    abandon: Counter = Counter()
    results: Counter = Counter()
    barcode = Counter()
    api_err: Counter = Counter()
    api_ms: list[int] = []
    app_err: Counter = Counter()
    os_c: Counter = Counter()
    ver_c: Counter = Counter()
    seen_ctx: set = set()
    n = 0
    for r in store.since(start):
        n += 1
        who = _who(r)
        name, p, ctx = r["name"], r.get("props") or {}, r.get("ctx") or {}
        day = datetime.fromisoformat(r["at"]).astimezone(KST).date().isoformat()
        if day in daily:
            daily[day].add(who)
        if who not in seen_ctx:
            seen_ctx.add(who)
            os_c[ctx.get("os", "알 수 없음")] += 1
            ver_c[ctx.get("app_version", "알 수 없음")] += 1
        sess = ctx.get("session") or who
        if name in funnel:
            funnel[name].add(sess)
        if name == "barcode_read":
            barcode["ok" if p.get("ok") else "fail"] += 1
        elif name == "registration_result":
            results[p.get("status", "error")] += 1
            if p.get("status") in ("approved", "pending_review"):
                funnel["registration_done"].add(sess)
        elif name == "screen_view":
            screens[p.get("screen", "other")] += 1
            if "prev_screen" in p and "prev_seconds" in p:
                dwell[p["prev_screen"]].append(p["prev_seconds"])
        elif name == "scan_abandon":
            abandon[p.get("step", "camera")] += 1
        elif name == "api_call":
            if "ms" in p:
                api_ms.append(p["ms"])
            if p.get("ok") is False:
                api_err[f"{p.get('method', '?')} {p.get('reason', '?')}"] += 1
        elif name == "app_error":
            app_err[f"{p.get('kind', 'other')} {p.get('type', '')}".strip()] += 1
    first = len(funnel["scan_start"]) or 1
    steps, prev = [], None
    for k, label in FUNNEL:
        c = len(funnel[k])
        steps.append({"step": k, "label": label, "sessions": c, "of_start": round(c / first, 3),
                      "of_prev": round(c / prev, 3) if prev else 1.0})
        prev = c or None

    def med(xs: list[int]) -> int | None:
        xs = sorted(xs)
        return xs[len(xs) // 2] if xs else None

    api_ms.sort()
    return {
        "days": days, "from": start_day.isoformat(), "to": today.isoformat(), "events": n,
        "active": [{"day": d, "users": len(s)} for d, s in daily.items()],
        "active_total": len(set().union(*daily.values())) if daily else 0,
        "funnel": steps,
        "abandon": [{"step": s, "count": abandon[s]} for s in STEPS],
        "registration_results": dict(results),
        "barcode": {"ok": barcode["ok"], "fail": barcode["fail"],
                    "fail_ratio": round(barcode["fail"] / (sum(barcode.values()) or 1), 3)},
        "screens": [{"screen": s, "views": c, "median_seconds": med(dwell.get(s, []))} for s, c in screens.most_common(12)],
        "api": {"calls": len(api_ms), "p50_ms": med(api_ms),
                "p95_ms": api_ms[min(len(api_ms) - 1, int(len(api_ms) * 0.95))] if api_ms else None,
                "errors": [{"key": k, "count": c} for k, c in api_err.most_common(10)]},
        "app_errors": [{"key": k, "count": c} for k, c in app_err.most_common(10)],
        "os": _share(os_c), "app_versions": _share(ver_c),
    }


def business(gw: Gateway, days: int = 30) -> dict:
    """서버에 쌓인 데이터의 통계: 등록·제품·리워드·재구매·주문·AI 비서·판매자. 개인 단위는 내보내지 않는다."""
    if not isinstance(days, int) or not 1 <= days <= 365:
        raise invalid("days는 1~365입니다.")
    now = gw.clock.now()
    since = now - timedelta(days=days)
    regs = [r for r in gw.registrations.values() if r.get("source") != "seller"]
    recent = [r for r in regs if r["created_at"] >= since]
    by_status = Counter(r["status"] for r in recent)
    registrants = {r["user_id"] for r in recent}
    approved_users: Counter = Counter(r["user_id"] for r in regs if r["status"] == "approved")
    per_user = sorted(approved_users.values())
    buckets = Counter("1" if n == 1 else "2-4" if n <= 4 else "5-9" if n <= 9 else "10-19" if n <= 19 else "20+"
                      for n in per_user)
    first = sum(1 for r in recent if r.get("is_first_registrant"))
    cat = Counter(_top((gw.products.get(r.get("product_id"), {}).get("category") or {}).get("internal"))
                  for r in recent if r["status"] == "approved")
    intent = Counter({True: "yes", False: "no"}.get(r.get("repurchase_intent"), r.get("repurchase_intent") or "unknown")
                     for r in recent)
    rw = [e for e in gw.rewards if e["created_at"] >= since]
    rw_type: dict[str, dict] = defaultdict(lambda: {"count": 0, "amount": 0})
    for e in rw:
        rw_type[e["type"]]["count"] += 1
        rw_type[e["type"]]["amount"] += e["amount"]
    rw_status = Counter()
    for e in rw:
        rw_status[e["status"]] += e["amount"]
    reorder_items = [x for items in gw.reorders.values() for x in items if not x.get("stopped")]
    orders = [o for o in gw.orders.values() if o.created_at >= since]
    o_status = Counter(o.status for o in orders)
    grants = [g for g in getattr(gw, "agent_grants", {}).values() if not g.get("revoked_at")]
    sellers = Counter(s.get("status", "active") for s in gw.sellers.values())
    return {
        "days": days,
        "registrations": {
            "total": len(recent), "by_status": dict(by_status), "users": len(registrants),
            "per_user_avg": round(len(recent) / len(registrants), 2) if registrants else 0,
            "first_registrations": first,
            "approval_ratio": round(by_status.get("approved", 0) / (len(recent) or 1), 3),
            "by_category": dict(cat.most_common()),
            "repurchase_intent": dict(intent),
            "households_by_count": [{"bucket": b, "users": buckets.get(b, 0)} for b in ("1", "2-4", "5-9", "10-19", "20+")],
        },
        "products": {
            "total": sum(1 for p in gw.products.values() if p.get("catalog_status") == "approved"),
            "with_offer": len({o.product_id for o in gw.offers.values() if o.status == "active"}),
            "maker_verified": sum(1 for p in gw.products.values() if p.get("manufacturer_verified")),
        },
        "rewards": {
            "by_type": {k: v for k, v in rw_type.items()},
            "amount_by_status": dict(rw_status),
            "per_registration": round(sum(e["amount"] for e in rw) / (len(recent) or 1)),
        },
        "reorder": {"items": len(reorder_items), "auto_order": sum(1 for x in reorder_items if x.get("auto_order")),
                    "users": sum(1 for items in gw.reorders.values() if any(not x.get("stopped") for x in items))},
        "orders": {"total": len(orders), "by_status": dict(o_status), "amount": sum(o.total for o in orders),
                   "proxy": sum(1 for o in orders if o.fulfillment_type == "proxy")},
        "agents": {"connected": len(grants)},
        "sellers": dict(sellers),
    }


def _region_label(reg: dict | None, level: str) -> str:
    if not reg:
        return "미지정"
    if level == "sido" or not reg.get("sigungu"):
        return reg["sido"] if level == "sido" else f"{reg['sido']} (구 미지정)"
    return f"{reg['sido']} {reg['sigungu']}"


def _top(internal: str | None) -> str:
    return (internal or "unknown").split("/")[0]


def regional(gw: Gateway, days: int = 90, level: str = "sido") -> dict:
    """지역×카테고리 등록 통계, 요일·시간대, 제품별 보유자 수. 사용자 수가 기준 미만인 칸은 숨긴다.
    회사 안에서 보는 화면도 밖으로 내보내는 파일도 같은 기준이다."""
    if level not in ("sido", "sigungu"):
        raise invalid("level은 sido 또는 sigungu입니다.")
    if not isinstance(days, int) or not 1 <= days <= 365:
        raise invalid("days는 1~365입니다.")
    _state(gw)
    k = min_users()
    since = gw.clock.now() - timedelta(days=days)
    cells: dict[tuple[str, str], dict] = defaultdict(lambda: {"registrations": 0, "users": set()})
    weekday_hour: Counter = Counter()
    products: dict[str, dict] = defaultdict(lambda: {"registrations": 0, "users": set()})
    regions_users: dict[str, set] = defaultdict(set)
    for r in gw.registrations.values():
        if r["status"] != "approved" or r.get("source") == "seller" or r["created_at"] < since:
            continue
        uid = r["user_id"]
        pid = r.get("product_id")
        p = gw.products.get(pid, {})
        top = _top((p.get("category") or {}).get("internal"))
        label = _region_label(gw.user_regions.get(uid), level)
        c = cells[(label, top)]
        c["registrations"] += 1
        c["users"].add(uid)
        regions_users[label].add(uid)
        local = r["created_at"].astimezone(KST)
        weekday_hour[(local.weekday(), local.hour)] += 1
        if pid:
            products[pid]["registrations"] += 1
            products[pid]["users"].add(uid)
    rows, hidden = [], 0
    for (label, top), c in sorted(cells.items(), key=lambda kv: (-kv[1]["registrations"], kv[0])):
        if len(c["users"]) < k:
            hidden += 1
            continue
        rows.append({"region": label, "category": top, "registrations": c["registrations"], "users": len(c["users"])})
    prod_rows = []
    for pid, c in sorted(products.items(), key=lambda kv: -kv[1]["registrations"]):
        if len(c["users"]) < k:
            continue
        p = gw.products.get(pid, {})
        prod_rows.append({"product_id": pid, "gtin": (p.get("gtins") or [None])[0], "title": p.get("title"),
                          "brand": p.get("brand"), "category": _top((p.get("category") or {}).get("internal")),
                          "owners": len(c["users"]), "registrations": c["registrations"]})
        if len(prod_rows) >= 50:
            break
    total_users = len(set().union(*regions_users.values())) if regions_users else 0
    region_set_users = len(gw.user_regions)
    return {
        "days": days, "level": level, "min_users": k,
        "cells": rows, "hidden_cells": hidden,
        "products": prod_rows,
        "weekday_hour": [{"weekday": wd, "hour": h, "registrations": n} for (wd, h), n in sorted(weekday_hour.items())],
        "users_with_registrations": total_users, "users_with_region": region_set_users,
    }


def export_csv(gw: Gateway, days: int = 90, level: str = "sido") -> str:
    """외부 제공용: 지역×카테고리, 제품별 보유자 수만. 가명 키·회원·개별 등록은 들어가지 않는다."""
    r = regional(gw, days, level)
    lines = [f"# nod. 지역·제품 통계 (최근 {days}일, 사용자 {r['min_users']}명 미만 칸 제외)",
             "구분,지역,카테고리,GTIN,제품,등록 수,사용자 수"]

    def q(s: Any) -> str:
        s = "" if s is None else str(s)
        if s[:1] in ("=", "+", "-", "@"):  # 표 계산 프로그램 수식 주입 방지
            s = "'" + s
        return '"' + s.replace('"', '""') + '"'

    for c in r["cells"]:
        lines.append(",".join(["지역", q(c["region"]), q(c["category"]), "", "", str(c["registrations"]), str(c["users"])]))
    for p in r["products"]:
        lines.append(",".join(["제품", "", q(p["category"]), q(p["gtin"]), q(p["title"]),
                               str(p["registrations"]), str(p["owners"])]))
    return "\n".join(lines) + "\n"


# ---------------------------------------------------------------- 원본 사진 자동 삭제

def photo_keep_days() -> float:
    return max(0.0, float(os.environ.get("AIP_PHOTO_KEEP_DAYS", "1") or 1))


ORPHAN_HOURS = 24  # 올렸지만 등록에 쓰지 않은 사진
FINAL = ("approved", "rejected")


def photos_due(gw: Gateway) -> list[str]:
    """지울 차례가 된 원본 사진의 저장소 키. 지문(phash)·인식 결과는 남기고 키만 떼어 낸다.
    - 등록이 승인·반려로 끝나고 AIP_PHOTO_KEEP_DAYS일(기본 1) 지난 사진
    - 올리고 24시간 동안 어떤 등록에도 쓰이지 않은 사진
    검수 중·사진 더 필요(needs_photo)·처리 중인 등록의 사진은 남긴다."""
    now = gw.clock.now()
    keep = timedelta(days=photo_keep_days())
    status_of: dict[str, list[tuple[str, datetime]]] = defaultdict(list)
    for r in gw.registrations.values():
        for i in r.get("images") or []:
            status_of[i.get("upload_ref")].append((r["status"], r["updated_at"]))
    keys = []
    for ref, u in gw.uploads.items():
        if not u.get("key"):
            continue
        uses = status_of.get(ref)
        if uses:
            if all(s in FINAL and now - at >= keep for s, at in uses):
                keys.append(u.pop("key"))
                u["deleted_at"] = now
        elif now - u["created_at"] >= timedelta(hours=ORPHAN_HOURS):
            keys.append(u.pop("key"))
            u["deleted_at"] = now
    return keys


def photo_counts(gw: Gateway) -> dict:
    kept = sum(1 for u in gw.uploads.values() if u.get("key"))
    deleted = sum(1 for u in gw.uploads.values() if u.get("deleted_at"))
    return {"kept": kept, "deleted": deleted, "keep_days_after_decision": photo_keep_days(),
            "orphan_hours": ORPHAN_HOURS}


def retention_info(store: EventStore | None, gw: Gateway) -> dict:
    return {"events_keep_days": keep_days(), "events_store": store.describe() if store else None,
            "min_users": min_users(), "photos": photo_counts(gw)}

