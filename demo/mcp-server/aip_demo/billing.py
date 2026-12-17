"""AI 비서 고객사 이용료 (MCP 연결 가구당 월 이용료) — 측정, 요금 설정, 월 청구서.

누구에게 청구하나: AI 비서를 만든 회사(고객사). 비서는 OAuth로 붙으므로 따로 API 키를 주지 않고,
비서 주소(client_id·돌아갈 주소의 도메인)로 어느 고객사인지 알아본다. 관제에서 고객사에 도메인을 묶는다.

무엇을 세나 (사용자 결정 2026-12-17, '그 달 실제로 쓴 가구'):
- 과금 가구 = 그 달에 '내 집 제품과 재구매 주기' 제공을 켠 채로 비서가 한 번 이상 일한 가구.
  제공을 끈 가구, 연결만 해 두고 쓰지 않은 가구는 세지 않는다.
- 호출 수 = 그 비서가 로그인 연결로 부른 도구 수(검색처럼 로그인 없이 부른 것은 세지 않는다).
- 가구는 사용자 ID 대신 서버 비밀로 만든 가명(HMAC)으로만 남긴다. 청구서에는 수만 나온다.

요금(관제 '청구' 탭, policy_admin, 사유 필수):
- 무료 기간(기본 켜짐): 켜져 있으면 측정만 하고 청구 금액은 0원. 고객사마다 '무료 끝나는 날'도 줄 수 있다.
- 가구당 월 단가, 가구당 포함 호출 수, 초과 1,000회당 금액, 고객사별 기업 계약 월 고정액(대량 호출·익명 집계),
  부가세, 지급 기한(일).

청구서: 지난달 것만 확정할 수 있다(이번 달은 미리보기). 확정하면 숫자가 고정되고 번호가 붙는다
(NOD-YYYYMM-NNN). 그 뒤 입금 확인 또는 취소(사유). 실제 결제(PG)·세금계산서 전송은 하지 않고,
홈택스 등에 올릴 CSV만 만든다.
"""
from __future__ import annotations

import copy
import csv
import io
import re
import urllib.parse
from datetime import date, datetime, timedelta
from typing import Any

from .gateway import KST, Gateway, GatewayError, invalid, money, new_id, not_found, ts

KEEP_MONTHS = 25  # 사용량(가명 가구) 보관: 25개월 지나면 지운다. 확정한 청구서는 남는다.

SETTINGS = [
    # 키, 형, 최소, 최대, 이름
    ("free_period", bool, None, None, "무료 기간 (켜면 측정만, 청구 0원)"),
    ("price_per_household", int, 0, 100_000, "가구당 월 단가(원)"),
    ("included_calls_per_household", int, 0, 1_000_000, "가구당 포함 호출 수(월)"),
    ("overage_per_1000_calls", int, 0, 1_000_000, "초과 호출 1,000회당(원)"),
    ("vat_bps", int, 0, 2000, "부가세(bp, 1000=10%)"),
    ("payment_days", int, 0, 90, "지급 기한(청구일부터 며칠)"),
]
DEFAULT_SETTINGS = {"free_period": True, "price_per_household": 300, "included_calls_per_household": 1000,
                    "overage_per_1000_calls": 500, "vat_bps": 1000, "payment_days": 14}

CUSTOMER_FIELDS = ("name", "biz_no", "ceo_name", "address", "contact_email", "domains",
                   "enterprise_monthly", "enterprise_note", "free_until", "status", "memo")
DOMAIN_RE = re.compile(r"^(?=.{1,253}$)([a-z0-9](?:[a-z0-9-]{0,61}[a-z0-9])?\.)+[a-z]{2,63}$")
EMAIL_RE = re.compile(r"^[^@\s]+@[^@\s]+\.[^@\s]+$")
MONTH_RE = re.compile(r"^\d{4}-(0[1-9]|1[0-2])$")


# ---------------------------------------------------------------- 상태

def state(gw: Gateway) -> dict:
    if not hasattr(gw, "billing"):
        gw.billing = {"settings": dict(DEFAULT_SETTINGS), "customers": {}, "usage": {}, "invoices": {}, "seq": {}}
    b = gw.billing
    for k, v in DEFAULT_SETTINGS.items():
        b["settings"].setdefault(k, v)
    return b


def month_of(dt: datetime) -> str:
    return dt.astimezone(KST).strftime("%Y-%m")


def current_month(gw: Gateway) -> str:
    return month_of(gw.clock.now())


def _check_month(month: str | None, gw: Gateway) -> str:
    if month is None:
        return current_month(gw)
    if not isinstance(month, str) or not MONTH_RE.match(month):
        raise invalid("월은 YYYY-MM 형식입니다. 예: 2026-12")
    return month


def _month_last_day(month: str) -> date:
    y, m = map(int, month.split("-"))
    return (date(y + (m == 12), m % 12 + 1, 1) - timedelta(days=1))


def _prev_month(month: str) -> str:
    y, m = map(int, month.split("-"))
    return f"{y - (m == 1)}-{(m - 2) % 12 + 1:02d}"


def host_of(g: dict) -> str:
    """연결(grant)의 비서 도메인. 사용자 동의 화면에 보인 도메인과 같다."""
    h = (g.get("client_host") or "").lower().strip(".")
    if h and h != "-":
        return h
    cid = str(g.get("client_id") or "")
    return (urllib.parse.urlparse(cid).hostname or "unknown").lower() if cid.startswith("https://") else "unknown"


# ---------------------------------------------------------------- 측정

def record_call(gw: Gateway, g: dict) -> None:
    """로그인 연결로 비서가 도구를 한 번 부를 때마다 (server._result에서, GW_LOCK 안)."""
    from . import agent_oauth
    b = state(gw)
    now = gw.clock.now()
    month = month_of(now)
    usage = b["usage"].setdefault(month, {})
    row = usage.setdefault(host_of(g), {"calls": 0, "households": {}, "first_at": ts(now), "last_at": None})
    row["calls"] += 1
    row["last_at"] = ts(now)
    hid = _household(gw, g["user_id"])
    h = row["households"].setdefault(hid, {"calls": 0, "shared": False})
    h["calls"] += 1
    if agent_oauth.share_of(g).get("reorder"):
        h["shared"] = True
    if len(b["usage"]) > KEEP_MONTHS:
        for m in sorted(b["usage"])[:-KEEP_MONTHS]:
            del b["usage"][m]


def _household(gw: Gateway, uid: str) -> str:
    from . import auth
    return "hh_" + auth._h(gw, "billing-household", uid)[:20]


def _match(domains: list[str], host: str) -> bool:
    return any(host == d or host.endswith("." + d) for d in domains)


def customer_for_host(gw: Gateway, host: str) -> dict | None:
    """가장 길게 맞는 도메인을 가진 고객사 (a.example.com이 example.com보다 먼저)."""
    best, best_len = None, -1
    for c in state(gw)["customers"].values():
        for d in c["domains"]:
            if (host == d or host.endswith("." + d)) and len(d) > best_len:
                best, best_len = c, len(d)
    return best


def measure(gw: Gateway, month: str) -> dict:
    """그 달 고객사별 측정값과 아직 고객사에 묶지 않은 비서 도메인."""
    b = state(gw)
    by_cus: dict[str, dict] = {}
    unassigned = []
    for host, row in sorted((b["usage"].get(month) or {}).items()):
        c = customer_for_host(gw, host)
        if c is None:
            unassigned.append({"host": host, "calls": row["calls"],
                               "billable_households": sum(h["shared"] for h in row["households"].values()),
                               "connected_households": len(row["households"]), "last_at": row["last_at"]})
            continue
        m = by_cus.setdefault(c["customer_id"], {"calls": 0, "households": {}, "hosts": []})
        m["calls"] += row["calls"]
        m["hosts"].append(host)
        for hid, h in row["households"].items():
            cur = m["households"].setdefault(hid, False)
            m["households"][hid] = cur or h["shared"]
    out = {}
    for cid, m in by_cus.items():
        out[cid] = {"calls": m["calls"], "hosts": m["hosts"],
                    "billable_households": sum(m["households"].values()),
                    "connected_households": len(m["households"])}
    unassigned.sort(key=lambda x: -x["calls"])
    return {"customers": out, "unassigned": unassigned}


# ---------------------------------------------------------------- 요금 계산

def _is_free(settings: dict, customer: dict, month: str) -> tuple[bool, str | None]:
    if settings["free_period"]:
        return True, "무료 기간 (전체)"
    fu = customer.get("free_until")
    if fu and _month_last_day(month).isoformat() <= fu:
        return True, f"무료 기간 (~{fu})"
    return False, None


def compute(settings: dict, customer: dict, month: str, usage: dict) -> dict:
    """청구서 한 장의 줄과 금액. 정수 원 단위, 부가세는 원 미만 버림."""
    hh = usage.get("billable_households", 0)
    calls = usage.get("calls", 0)
    included = hh * settings["included_calls_per_household"]
    over = max(0, calls - included)
    over_units = -(-over // 1000)  # 1,000회 단위 올림
    lines = []
    if hh or settings["price_per_household"]:
        lines.append({"kind": "households", "label": f"AI 비서 연결 이용료 ({month})",
                      "quantity": hh, "unit": "가구", "unit_price": settings["price_per_household"],
                      "amount": hh * settings["price_per_household"]})
    if over_units:
        lines.append({"kind": "overage", "label": f"초과 호출 ({over:,}회, 1,000회 단위)",
                      "quantity": over_units, "unit": "1,000회", "unit_price": settings["overage_per_1000_calls"],
                      "amount": over_units * settings["overage_per_1000_calls"]})
    if customer.get("enterprise_monthly"):
        lines.append({"kind": "enterprise", "label": "기업 계약 월 고정액" + (
            f" ({customer['enterprise_note']})" if customer.get("enterprise_note") else ""),
                      "quantity": 1, "unit": "월", "unit_price": customer["enterprise_monthly"],
                      "amount": customer["enterprise_monthly"]})
    gross = sum(x["amount"] for x in lines)
    free, why = _is_free(settings, customer, month)
    if free and gross:
        lines.append({"kind": "free", "label": why, "quantity": 1, "unit": "", "unit_price": -gross,
                      "amount": -gross})
    supply = gross - (gross if free else 0)
    vat = supply * settings["vat_bps"] // 10000
    return {"lines": lines, "gross": gross, "free": free, "free_reason": why, "supply": supply, "vat": vat,
            "total": supply + vat,
            "usage": {"billable_households": hh, "connected_households": usage.get("connected_households", 0),
                      "calls": calls, "included_calls": included, "overage_calls": over,
                      "hosts": list(usage.get("hosts", []))}}


# ---------------------------------------------------------------- 보기

def _won(n: int) -> dict:
    return money(n)


def customer_view(c: dict) -> dict:
    return copy.deepcopy(c)


def invoice_view(inv: dict) -> dict:
    v = copy.deepcopy(inv)
    for k in ("supply", "vat", "total", "gross"):
        v[k + "_money"] = _won(inv[k])
    return v


def _live_invoice(gw: Gateway, customer: dict, month: str, usage: dict) -> dict:
    b = state(gw)
    for inv in b["invoices"].values():
        if inv["customer_id"] == customer["customer_id"] and inv["month"] == month and inv["status"] != "void":
            return invoice_view(inv)
    calc = compute(b["settings"], customer, month, usage)
    return {"invoice_id": None, "number": None, "status": "preview", "customer_id": customer["customer_id"],
            "customer_name": customer["name"], "month": month, **calc,
            **{k + "_money": _won(calc[k]) for k in ("supply", "vat", "total", "gross")}}


def overview(gw: Gateway, month: str | None = None) -> dict:
    b = state(gw)
    month = _check_month(month, gw)
    meas = measure(gw, month)
    rows = []
    for c in sorted(b["customers"].values(), key=lambda x: x["name"]):
        usage = meas["customers"].get(c["customer_id"], {})
        rows.append({"customer": customer_view(c), "invoice": _live_invoice(gw, c, month, usage)})
    cur = current_month(gw)
    totals = {k: sum(r["invoice"][k] for r in rows) for k in ("gross", "supply", "vat", "total")}
    totals.update(billable_households=sum(r["invoice"]["usage"]["billable_households"] for r in rows),
                  calls=sum(r["invoice"]["usage"]["calls"] for r in rows))
    return {"month": month, "current_month": cur, "closed": month < cur,
            "months": sorted(set(b["usage"]) | {cur} | {i["month"] for i in b["invoices"].values()}, reverse=True),
            "settings": dict(b["settings"]), "settings_spec": [
                {"key": k, "type": "bool" if t is bool else "int", "min": lo, "max": hi, "label": label}
                for k, t, lo, hi, label in SETTINGS],
            "rows": rows, "unassigned": meas["unassigned"], "totals": totals}


# ---------------------------------------------------------------- 바꾸기

def update_settings(gw: Gateway, values: dict) -> dict:
    """바뀐 항목 {키: {before, after}}. 확정한 청구서에는 영향 없음."""
    b = state(gw)
    if not isinstance(values, dict) or not values:
        raise invalid("바꿀 값(values)을 보내 주세요.")
    spec = {k: (t, lo, hi, label) for k, t, lo, hi, label in SETTINGS}
    for k, v in values.items():
        if k not in spec:
            raise invalid(f"바꿀 수 없는 설정입니다: {k}")
        t, lo, hi, label = spec[k]
        if t is bool:
            if not isinstance(v, bool):
                raise invalid(f"{label}은(는) 켜기/끄기입니다.")
        elif isinstance(v, bool) or not isinstance(v, int) or not lo <= v <= hi:
            raise invalid(f"{label}은(는) {lo}~{hi} 사이 숫자입니다.")
    changed = {k: {"before": b["settings"][k], "after": v} for k, v in values.items() if b["settings"][k] != v}
    b["settings"].update(values)
    return changed


def _clean_customer(gw: Gateway, data: dict, customer_id: str | None) -> dict:
    out: dict[str, Any] = {}
    for k, v in data.items():
        if k not in CUSTOMER_FIELDS:
            raise invalid(f"고객사 항목이 아닙니다: {k}")
        out[k] = v
    def s(k: str, n: int) -> str:
        v = out.get(k)
        if v is None:
            return ""
        if not isinstance(v, str):
            raise invalid(f"{k}는 글자입니다.")
        return v.strip()[:n]
    for k, n in (("name", 80), ("ceo_name", 40), ("address", 200), ("contact_email", 120),
                 ("enterprise_note", 120), ("memo", 500)):
        if k in out:
            out[k] = s(k, n)
    if "name" in out and not out["name"]:
        raise invalid("회사 이름을 적어 주세요.")
    if "biz_no" in out:
        digits = re.sub(r"\D", "", s("biz_no", 20))
        if digits and len(digits) != 10:
            raise invalid("사업자등록번호는 10자리 숫자입니다.")
        out["biz_no"] = f"{digits[:3]}-{digits[3:5]}-{digits[5:]}" if digits else ""
    if out.get("contact_email") and not EMAIL_RE.match(out["contact_email"]):
        raise invalid("담당자 메일 주소를 확인해 주세요.")
    if "domains" in out:
        ds = out["domains"]
        if not isinstance(ds, list) or not all(isinstance(d, str) for d in ds):
            raise invalid("도메인은 글자 목록입니다. 예: [\"assistant.example.com\"]")
        clean = []
        for d in ds:
            d = d.strip().lower().removeprefix("https://").removeprefix("http://").split("/")[0].strip(".")
            if not d:
                continue
            if not DOMAIN_RE.match(d):
                raise invalid(f"도메인 형식이 아닙니다: {d}")
            clean.append(d)
        clean = list(dict.fromkeys(clean))
        for other in state(gw)["customers"].values():
            if other["customer_id"] == customer_id:
                continue
            dup = set(clean) & set(other["domains"])
            if dup:
                raise invalid(f"{', '.join(sorted(dup))}은(는) 이미 '{other['name']}'에 묶여 있습니다.")
        out["domains"] = clean
    if "enterprise_monthly" in out:
        v = out["enterprise_monthly"]
        if isinstance(v, bool) or not isinstance(v, int) or not 0 <= v <= 1_000_000_000:
            raise invalid("기업 계약 월 고정액은 0 이상 원 단위 숫자입니다.")
    if out.get("free_until"):
        try:
            out["free_until"] = date.fromisoformat(out["free_until"]).isoformat()
        except (TypeError, ValueError):
            raise invalid("무료 끝나는 날은 YYYY-MM-DD입니다.") from None
    elif "free_until" in out:
        out["free_until"] = None
    if "status" in out and out["status"] not in ("active", "paused"):
        raise invalid("상태는 active(청구) 또는 paused(청구 멈춤)입니다.")
    return out


def save_customer(gw: Gateway, data: dict, customer_id: str | None, by: str) -> tuple[dict, dict]:
    """(고객사, 바뀐 항목). customer_id가 없으면 새로 만든다."""
    b = state(gw)
    if not isinstance(data, dict):
        raise invalid("customer는 객체입니다.")
    clean = _clean_customer(gw, data, customer_id)
    if customer_id is None:
        if not clean.get("name"):
            raise invalid("회사 이름을 적어 주세요.")
        c = {"customer_id": new_id("cus"), "name": "", "biz_no": "", "ceo_name": "", "address": "",
             "contact_email": "", "domains": [], "enterprise_monthly": 0, "enterprise_note": "",
             "free_until": None, "status": "active", "memo": "", "created_at": ts(gw.clock.now()), "created_by": by}
        c.update(clean)
        b["customers"][c["customer_id"]] = c
        return customer_view(c), {k: {"before": None, "after": v} for k, v in clean.items()}
    c = b["customers"].get(customer_id)
    if not c:
        raise not_found("그런 고객사가 없습니다.")
    before = {k: copy.deepcopy(c.get(k)) for k in clean}
    c.update(clean)
    changed = {k: {"before": before[k], "after": clean[k]} for k in clean if before[k] != clean[k]}
    return customer_view(c), changed


def issue_invoice(gw: Gateway, customer_id: str, month: str, by: str) -> dict:
    b = state(gw)
    month = _check_month(month, gw)
    if month >= current_month(gw):
        raise GatewayError("CONFLICT", "끝난 달의 청구서만 확정할 수 있습니다. 이번 달은 미리보기만 됩니다.")
    c = b["customers"].get(customer_id)
    if not c:
        raise not_found("그런 고객사가 없습니다.")
    if c["status"] != "active":
        raise GatewayError("CONFLICT", "청구를 멈춘 고객사입니다. 먼저 상태를 '청구'로 바꿔 주세요.")
    for inv in b["invoices"].values():
        if inv["customer_id"] == customer_id and inv["month"] == month and inv["status"] != "void":
            raise GatewayError("CONFLICT", f"이미 확정한 청구서가 있습니다: {inv['number']}")
    if not c.get("biz_no") or not c.get("ceo_name") or not c.get("contact_email"):
        raise invalid("세금계산서에 필요한 사업자번호·대표자·담당자 메일을 먼저 채워 주세요.")
    usage = measure(gw, month)["customers"].get(customer_id, {})
    calc = compute(b["settings"], c, month, usage)
    ym = month.replace("-", "")
    b["seq"][ym] = b["seq"].get(ym, 0) + 1
    now = gw.clock.now()
    issued_on = now.astimezone(KST).date()
    inv = {"invoice_id": new_id("inv"), "number": f"NOD-{ym}-{b['seq'][ym]:03d}", "status": "issued",
           "customer_id": customer_id, "customer_name": c["name"], "month": month,
           "bill_to": {k: c.get(k) for k in ("name", "biz_no", "ceo_name", "address", "contact_email")},
           "settings": {k: b["settings"][k] for k in DEFAULT_SETTINGS},
           **calc, "issued_at": ts(now), "issued_by": by, "issued_on": issued_on.isoformat(),
           "due_on": (issued_on + timedelta(days=b["settings"]["payment_days"])).isoformat(),
           "paid_at": None, "paid_on": None, "paid_note": None, "void_at": None, "void_reason": None}
    b["invoices"][inv["invoice_id"]] = inv
    return invoice_view(inv)


def _invoice(gw: Gateway, invoice_id: str) -> dict:
    inv = state(gw)["invoices"].get(invoice_id)
    if not inv:
        raise not_found("그런 청구서가 없습니다.")
    return inv


def mark_paid(gw: Gateway, invoice_id: str, paid_on: str | None, note: str | None) -> dict:
    inv = _invoice(gw, invoice_id)
    if inv["status"] != "issued":
        raise GatewayError("CONFLICT", "확정 상태인 청구서만 입금 확인할 수 있습니다.")
    try:
        day = date.fromisoformat(paid_on) if paid_on else gw.clock.now().astimezone(KST).date()
    except (TypeError, ValueError):
        raise invalid("입금일은 YYYY-MM-DD입니다.") from None
    inv.update(status="paid", paid_at=ts(gw.clock.now()), paid_on=day.isoformat(),
               paid_note=(note or "").strip()[:200] or None)
    return invoice_view(inv)


def void_invoice(gw: Gateway, invoice_id: str, reason: str) -> dict:
    inv = _invoice(gw, invoice_id)
    if inv["status"] == "void":
        raise GatewayError("CONFLICT", "이미 취소한 청구서입니다.")
    inv.update(status="void", void_at=ts(gw.clock.now()), void_reason=reason)
    return invoice_view(inv)


def get_invoice(gw: Gateway, invoice_id: str) -> dict:
    return invoice_view(_invoice(gw, invoice_id))


EXPORT_COLUMNS = ["청구서번호", "작성일자", "공급받는자 사업자등록번호", "공급받는자 상호", "공급받는자 대표자",
                  "공급받는자 주소", "공급받는자 이메일", "품목", "공급가액", "세액", "합계", "상태", "입금일"]


def export_csv(gw: Gateway, month: str) -> str:
    """세금계산서 발행 준비용: 그 달 확정·입금 청구서(0원 제외). 홈택스 일괄 발급 양식에 옮겨 적는 원본."""
    month = _check_month(month, gw)
    buf = io.StringIO()
    buf.write("\ufeff")  # 엑셀에서 한글이 깨지지 않게
    w = csv.writer(buf)
    w.writerow(EXPORT_COLUMNS)
    for inv in sorted(state(gw)["invoices"].values(), key=lambda x: x["number"]):
        if inv["month"] != month or inv["status"] == "void" or inv["total"] == 0:
            continue
        bt = inv["bill_to"]
        w.writerow([inv["number"], inv["issued_on"], bt["biz_no"], bt["name"], bt["ceo_name"], bt.get("address") or "",
                    bt["contact_email"], f"AI 비서 연결 이용료 {month}", inv["supply"], inv["vat"], inv["total"],
                    {"issued": "미입금", "paid": "입금"}[inv["status"]], inv.get("paid_on") or ""])
    return buf.getvalue()


def previous_month(gw: Gateway) -> str:
    return _prev_month(current_month(gw))
