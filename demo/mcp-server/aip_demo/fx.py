"""나라별 통화 (관제 설정 > 나라별 통화). 처음엔 꺼져 있다.

원칙
- 장부·리워드 정책·판매자 정산은 늘 원화. 나라 통화는 "보여 줄 때"와 "받을 때"만 쓴다.
- 통화는 사는 나라(가입 휴대폰 번호 나라)를 따른다. 언어와는 따로다.
- 환율은 한국수출입은행 API(AIP_EXIM_KEY)를 하루 한 번, 없는 통화는 보조 API(open.er-api.com).
  못 받으면 어제 값을 쓰고, 48시간 넘게 못 받으면 그 통화는 저절로 원화로 보인다.
- 환율 여유: 리워드 환산 −1%, 해외 판매 가격 +2% (관제에서 바꿈).
- 바꾸기는 policy_admin 한 명이 사유를 쓰고 바로. 감사 로그에 남는다 (admin.py).
- 실제 해외 송금·결제(PG)는 아직 없다. 한국은 PG 지급대행을 투자 뒤 계약.
"""
from __future__ import annotations

import copy
import json
import logging
import os
import urllib.request
from datetime import datetime, timedelta

from .gateway import Gateway, invalid, ts

log = logging.getLogger("aip.fx")

# 나라, 통화, 소수 자리, 휴대폰 국가 번호, 막힌 이유(켤 수 없음)
COUNTRIES = [
    {"country": "KR", "name": "대한민국", "currency": "KRW", "digits": 0, "dial": "82"},
    {"country": "US", "name": "미국", "currency": "USD", "digits": 2, "dial": "1"},
    {"country": "CN", "name": "중국", "currency": "CNY", "digits": 2, "dial": "86"},
    {"country": "VN", "name": "베트남", "currency": "VND", "digits": 0, "dial": "84", "round": 100},
    {"country": "TH", "name": "태국", "currency": "THB", "digits": 2, "dial": "66"},
    {"country": "RU", "name": "러시아", "currency": "RUB", "digits": 2, "dial": "7",
     "blocked": "국제 제재로 결제·송금 확인 필요"},
    {"country": "MN", "name": "몽골", "currency": "MNT", "digits": 0, "dial": "976", "round": 10},
    {"country": "NP", "name": "네팔", "currency": "NPR", "digits": 2, "dial": "977"},
    {"country": "ID", "name": "인도네시아", "currency": "IDR", "digits": 0, "dial": "62", "round": 100},
    {"country": "PH", "name": "필리핀", "currency": "PHP", "digits": 2, "dial": "63"},
    {"country": "JP", "name": "일본", "currency": "JPY", "digits": 0, "dial": "81"},
]
BY_COUNTRY = {c["country"]: c for c in COUNTRIES}
STALE_HOURS = 48
EXIM_URL = "https://oapi.koreaexim.go.kr/site/program/financial/exchangeJSON"
BACKUP_URL = "https://open.er-api.com/v6/latest/KRW"


def _state(gw: Gateway) -> dict:
    s = getattr(gw, "fx", None)
    if s is None:
        s = gw.fx = {
            "enabled": False,
            "countries": {c["country"]: {"reward": c["country"] == "KR", "sale": c["country"] == "KR"} for c in COUNTRIES},
            "margin": {"reward_pct": -1.0, "sale_pct": 2.0},
            "rates": {},  # 통화 -> {per_krw, source, fetched_at}
            "last_try": None, "last_error": None,
        }
    return s


def _fresh(gw: Gateway, cur: str) -> dict | None:
    r = _state(gw)["rates"].get(cur)
    if not r:
        return None
    if gw.clock.now() - datetime.fromisoformat(r["fetched_at"]) > timedelta(hours=STALE_HOURS):
        return None
    return r


def convert(gw: Gateway, krw: int, currency: str, kind: str) -> float | None:
    """원화 → 그 나라 통화 (여유 포함). kind: reward(−1%) 또는 sale(+2%). 환율이 없으면 None."""
    if currency == "KRW":
        return float(krw)
    r = _fresh(gw, currency)
    if not r:
        return None
    m = _state(gw)["margin"]["reward_pct" if kind == "reward" else "sale_pct"]
    c = next(x for x in COUNTRIES if x["currency"] == currency)
    v = krw * r["per_krw"] * (1 + m / 100)
    if c.get("round"):
        return float(round(v / c["round"]) * c["round"])
    return round(v, c["digits"])


def currency_for(gw: Gateway, country: str | None, kind: str) -> str:
    """그 나라 사람에게 보일 통화. 꺼져 있거나 환율이 없으면 KRW."""
    s = _state(gw)
    c = BY_COUNTRY.get(country or "KR")
    if not s["enabled"] or not c or c.get("blocked") or not s["countries"][c["country"]].get(kind):
        return "KRW"
    if c["currency"] != "KRW" and not _fresh(gw, c["currency"]):
        return "KRW"
    return c["currency"]


def public_view(gw: Gateway) -> dict:
    """앱·판매자 센터가 읽는 값 (GET /policy 의 fx). 꺼져 있으면 enabled=false 만."""
    s = _state(gw)
    if not s["enabled"]:
        return {"enabled": False}
    out = {}
    for c in COUNTRIES:
        cfg = s["countries"][c["country"]]
        r = _fresh(gw, c["currency"]) if c["currency"] != "KRW" else {"per_krw": 1.0}
        if c.get("blocked") or not r or not (cfg["reward"] or cfg["sale"]):
            continue
        out[c["country"]] = {"currency": c["currency"], "digits": c["digits"], "round": c.get("round"),
                             "reward": cfg["reward"], "sale": cfg["sale"], "per_krw": r["per_krw"]}
    return {"enabled": True, "margin": dict(s["margin"]), "countries": out,
            "as_of": max((r["fetched_at"] for r in s["rates"].values()), default=None)}


def admin_view(gw: Gateway) -> dict:
    s = _state(gw)
    rows = []
    for c in COUNTRIES:
        r = s["rates"].get(c["currency"])
        rows.append({**{k: c.get(k) for k in ("country", "name", "currency", "digits", "blocked")},
                     **s["countries"][c["country"]],
                     "per_1000_krw": round(1000 * r["per_krw"], 4) if r else (1000 if c["currency"] == "KRW" else None),
                     "source": r["source"] if r else None, "fetched_at": r["fetched_at"] if r else None,
                     "stale": c["currency"] != "KRW" and not _fresh(gw, c["currency"])})
    return {"enabled": s["enabled"], "margin": dict(s["margin"]), "countries": rows,
            "last_try": s["last_try"], "last_error": s["last_error"], "exim_key": bool(os.environ.get("AIP_EXIM_KEY")),
            "pg": {"KR": "PG 지급대행 (투자 뒤 계약)", "other": "나중"}}


def update(gw: Gateway, changes: dict) -> dict:
    """{enabled, countries: {KR: {reward, sale}}, margin: {reward_pct, sale_pct}}. 바뀐 것만 돌려준다.
    하나라도 틀리면 아무것도 바꾸지 않는다."""
    live = _state(gw)
    s = copy.deepcopy(live)
    if not isinstance(changes, dict):
        raise invalid("changes는 객체입니다.")
    diff: dict = {}
    if "enabled" in changes:
        if not isinstance(changes["enabled"], bool):
            raise invalid("enabled는 켜기/끄기입니다.")
        if s["enabled"] != changes["enabled"]:
            diff["enabled"] = {"before": s["enabled"], "after": changes["enabled"]}
            s["enabled"] = changes["enabled"]
    for code, want in (changes.get("countries") or {}).items():
        c = BY_COUNTRY.get(code)
        if not c or not isinstance(want, dict):
            raise invalid(f"모르는 나라입니다: {code}")
        for k, v in want.items():
            if k not in ("reward", "sale") or not isinstance(v, bool):
                raise invalid("나라별로 reward·sale 켜기/끄기만 바꿀 수 있어요.")
            if v and c.get("blocked"):
                raise invalid(f"{c['name']}: {c['blocked']}")
            if v and c["currency"] != "KRW" and not s["rates"].get(c["currency"]):
                raise invalid(f"{c['name']} 환율을 아직 받지 못했어요. '환율 지금 받기' 뒤에 켜 주세요.")
            if s["countries"][code][k] != v:
                diff[f"{code}.{k}"] = {"before": s["countries"][code][k], "after": v}
                s["countries"][code][k] = v
    for k, (lo, hi) in (("reward_pct", (-5.0, 0.0)), ("sale_pct", (0.0, 10.0))):
        if k in (changes.get("margin") or {}):
            v = changes["margin"][k]
            if isinstance(v, bool) or not isinstance(v, (int, float)) or not lo <= v <= hi:
                raise invalid(f"환율 여유 {k}는 {lo}~{hi}% 사이입니다.")
            if s["margin"][k] != float(v):
                diff[f"margin.{k}"] = {"before": s["margin"][k], "after": float(v)}
                s["margin"][k] = float(v)
    live.update(s)
    return diff


# ---------------------------------------------------------------- 환율 받아오기

def _get_json(url: str) -> object:
    req = urllib.request.Request(url, headers={"User-Agent": "nod-fx/1"})
    with urllib.request.urlopen(req, timeout=20) as r:  # noqa: S310 - 고정 주소
        return json.loads(r.read().decode("utf-8"))


def parse_exim(rows: list) -> dict[str, float]:
    """수출입은행 응답 → 통화당 1원에 얼마. JPY(100)·IDR(100)은 100 단위."""
    out = {}
    for row in rows or []:
        unit = str(row.get("cur_unit", ""))
        rate = str(row.get("deal_bas_r", "")).replace(",", "")
        cur, per = unit, 1
        if "(" in unit:
            cur, per = unit.split("(")[0], int(unit.split("(")[1].rstrip(")"))
        try:
            krw = float(rate)
        except ValueError:
            continue
        if krw > 0:
            out[cur] = per / krw
    return out


def _exim_url() -> str | None:
    key = os.environ.get("AIP_EXIM_KEY")
    return f"{EXIM_URL}?authkey={key}&data=AP01" if key else None


def urls() -> list[str]:
    return [u for u in (_exim_url(), BACKUP_URL) if u]


def refresh(gw: Gateway, fetch=None) -> dict:
    """환율을 받아 저장한다. 수출입은행에 없는 통화는 보조 API. 실패해도 예전 값은 그대로."""
    fetch = fetch or _get_json
    s = _state(gw)
    now = gw.clock.now()
    s["last_try"] = ts(now)
    want = {c["currency"] for c in COUNTRIES} - {"KRW"}
    got: dict[str, tuple[float, str]] = {}
    errors = []
    exim = _exim_url()
    if exim:
        try:
            for cur, v in parse_exim(fetch(exim)).items():
                if cur in want:
                    got[cur] = (v, "수출입은행")
        except Exception as e:  # noqa: BLE001
            errors.append(f"수출입은행: {type(e).__name__}")
    if want - set(got):
        try:
            rates = (fetch(BACKUP_URL) or {}).get("rates") or {}
            for cur in want - set(got):
                if isinstance(rates.get(cur), (int, float)) and rates[cur] > 0:
                    got[cur] = (float(rates[cur]), "보조 API")
        except Exception as e:  # noqa: BLE001
            errors.append(f"보조 API: {type(e).__name__}")
    for cur, (v, src) in got.items():
        s["rates"][cur] = {"per_krw": v, "source": src, "fetched_at": ts(now)}
    s["last_error"] = ", ".join(errors) or None
    if errors:
        log.warning("환율 받기 일부 실패: %s", s["last_error"])
    return {"updated": sorted(got), "missing": sorted(want - set(got)), "error": s["last_error"]}


def due(gw: Gateway) -> bool:
    """하루 한 번 (마지막 시도 뒤 20시간)."""
    last = _state(gw)["last_try"]
    return not last or gw.clock.now() - datetime.fromisoformat(last) > timedelta(hours=20)
