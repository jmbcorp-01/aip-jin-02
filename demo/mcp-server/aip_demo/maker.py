"""바코드 → 회사(브랜드 소유자·제조사) 찾기와 입점 제안 후보.

설계: 프로젝트 문서 "제품 사진·바코드로 제조사 찾아 입점 제안하기", 시험 tools/maker_eval.

등록 1건마다가 아니라 처음 보는 바코드 1개당 한 번만 찾고 결과를 저장한다(gw.makers).
찾는 순서 (앞에서 찾으면 멈춘다)
1) 저장된 결과: 운영자가 확정했거나 이미 찾은 바코드
2) 식약처 식품안전나라 오픈API: I2570 유통바코드, C005 바코드연계제품정보 (식품만, 무료, 하루 500건)
   서버 환경 FOODSAFETY_API_KEY (배포: 비밀 noddot/alpha/app-tokens-login)
3) 구글 검색을 붙인 Gemini: 회사·제조사·제품명·근거 (건당 약 $0.014, 월 5,000건 무료)
   서버 환경 GEMINI_API_KEY. 바코드 숫자만 보내고 사진·사용자 정보는 보내지 않는다.
   시험에서 검색 없이 모델 기억만 쓰면 확신 0.9로 틀린 회사를 댔다 → 검색 없는 호출은 하지 않는다.
결과는 항상 status=estimated(추정). 입점 제안 전에 운영자가 admin.maker.confirm으로 확정한다(자동 발송 없음).

회사 묶기: 회사가 정해지면 회사 이름으로, 아직 모르면 바코드 앞자리(GS1 회사 코드 추정)로 묶는다.
제안 기준: 같은 회사 제품을 등록한 가구 수 >= AIP_MAKER_MIN_HOUSEHOLDS (기본 30).
"""
from __future__ import annotations

import json
import logging
import os
import re
import urllib.parse
import urllib.request
from typing import Any, Callable, Protocol

log = logging.getLogger("aip.maker")

ROLES = ("brand_owner", "manufacturer", "importer", "distributor", "unknown")
DEFAULT_MIN_HOUSEHOLDS = 30
LOOKUP_MAX = 20
GEMINI_MODEL = "gemini-flash-latest"

Fetch = Callable[[str, dict | None, bytes | None, float], Any]  # (url, headers, body, timeout) -> parsed JSON


def min_households() -> int:
    try:
        return max(1, int(os.environ.get("AIP_MAKER_MIN_HOUSEHOLDS", "") or DEFAULT_MIN_HOUSEHOLDS))
    except ValueError:
        return DEFAULT_MIN_HOUSEHOLDS


def gtin_ok(code: str | None) -> bool:
    if not code or not code.isdigit() or len(code) not in (8, 12, 13, 14):
        return False
    d = [int(c) for c in code]
    total = sum(x * (3 if i % 2 == 0 else 1) for i, x in enumerate(reversed(d[:-1])))
    return (10 - total % 10) % 10 == d[-1]


def company_prefix(gtin: str) -> str:
    """GS1 회사 코드 추정 (묶기용 힌트, 정답 아님).
    한국 880: 오래된 회사는 880+4자리(7자리), 8809로 시작하는 새 회사는 880+6자리(9자리)를 많이 쓴다.
    그 밖의 나라는 앞 7자리. 회사 코드 길이는 GS1 등록 정보로만 확실히 알 수 있다."""
    g = gtin.zfill(13)[-13:] if len(gtin) <= 13 else gtin[1:]
    if g.startswith("8809"):
        return g[:9]
    return g[:7]


def normalize_company(name: str | None) -> str | None:
    """'(주)농심', '주식회사 농심', '농심(주)' → '농심'. 묶기 키용."""
    if not name:
        return None
    n = re.sub(r"\(주\)|㈜|주식회사|\(유\)|유한회사|\(재\)|co\.,?\s*ltd\.?|inc\.?|corp\.?", "", name, flags=re.I)
    n = re.sub(r"\s+", "", n).strip(" .,")
    n = re.sub(r"(제\d+공장|[가-힣]{2}(공장|사업장))$", "", n) or n  # 식약처는 공장 단위로 적기도 한다: 해태제과식품(주)청주공장
    return n or None


def _http_json(url: str, headers: dict | None = None, body: bytes | None = None, timeout: float = 30) -> Any:
    req = urllib.request.Request(url, data=body, headers=headers or {})
    with urllib.request.urlopen(req, timeout=timeout) as res:  # noqa: S310 (고정된 https/http 주소만)
        return json.loads(res.read().decode("utf-8"))


LABEL_CONFIDENCE = 0.8  # 포장에 인쇄된 표시. 사람이 확인하기 전이라 1.0은 아니다


def label_result(gtin: str, target: dict, companies: list[dict], product: str | None = None) -> dict:
    """사진 뒷면 표시(vision.normalize의 label_target·companies)로 만든 제조사 후보.
    수입품의 제조원처럼 제안 대상이 아닌 회사는 manufacturer·근거로 남긴다."""
    made = next((c["name"] for c in companies if c.get("maker_role") == "manufacturer" and c is not target), None)
    contact = " · ".join(x for x in (target.get("phone"), target.get("address")) if x) or None
    return _result(gtin, company=target["name"], role=target.get("maker_role") or "unknown",
                   manufacturer=made, product=product, source="photo_label", confidence=LABEL_CONFIDENCE,
                   evidence=[f"{c['label_role']}: {c['name']}" for c in companies][:5], status="estimated",
                   contact=contact)


def _result(gtin: str, **kw) -> dict:
    out = {"gtin": gtin, "prefix": company_prefix(gtin), "company": None, "role": "unknown",
           "manufacturer": None, "product": None, "source": None, "confidence": 0.0,
           "evidence": [], "status": "not_found"}
    out.update({k: v for k, v in kw.items() if v is not None})
    return out


class Source(Protocol):
    name: str

    def lookup(self, gtin: str) -> dict | None: ...


class FoodSafetySource:
    """식약처 식품안전나라 오픈API. 주소 형식: /api/{키}/{서비스}/json/{시작}/{끝}/{조건}.
    응답 칸 이름은 서비스마다 달라 후보 이름을 차례로 본다."""
    name = "foodsafety"
    BASE = "http://openapi.foodsafetykorea.go.kr/api"
    SERVICES = (("I2570", "BRCD_NO"), ("C005", "BAR_CD"))
    COMPANY = ("CMPNY_NM", "BSSH_NM", "MNFCTUR_NM", "ENTRPS_NM")
    PRODUCT = ("PRDT_NM", "PRDLST_NM", "PRDT_NM_KOR")

    def __init__(self, key: str, fetch: Fetch = _http_json, timeout: float = 20):
        self.key, self.fetch, self.timeout = key, fetch, timeout

    @staticmethod
    def _pick(row: dict, names: tuple[str, ...]) -> str | None:
        for n in names:
            v = str(row.get(n) or "").strip()
            if v:
                return v
        return None

    def lookup(self, gtin: str) -> dict | None:
        for svc, field in self.SERVICES:
            url = f"{self.BASE}/{urllib.parse.quote(self.key)}/{svc}/json/1/5/{field}={gtin}"
            try:
                data = self.fetch(url, None, None, self.timeout)
            except Exception as e:  # 한 곳이 실패해도 다음 출처로
                log.warning("maker: 식약처 %s 실패 (%s)", svc, type(e).__name__)
                continue
            rows = ((data or {}).get(svc) or {}).get("row") or []
            for row in rows:
                company = self._pick(row, self.COMPANY)
                if company:
                    return _result(gtin, company=company, product=self._pick(row, self.PRODUCT),
                                   source=f"foodsafety:{svc}", confidence=0.95, status="estimated",
                                   evidence=[f"식품안전나라 {svc}"])
        return None


class GeminiSearchSource:
    """구글 검색을 붙인 Gemini. tools/maker_eval과 같은 질문."""
    name = "web_ai"
    URL = "https://generativelanguage.googleapis.com/v1beta/models/{model}:generateContent"
    PROMPT = ("바코드(GTIN) {g} 인 상품의 바코드 소유 회사를 찾아라.\n"
              "GTIN 앞자리(GS1 회사 코드)를 발급받은 회사, 즉 브랜드 소유자와, 확인되면 실제 제조사도 구분해라.\n"
              "확실하지 않으면 지어내지 말고 company를 null로 둬라.\n"
              '마지막 줄에 JSON 한 줄만 출력: {{"company": 회사명|null, "role": '
              '"brand_owner|manufacturer|importer|distributor|unknown", "manufacturer": 제조사|null, '
              '"product": 제품명|null, "confidence": 0~1}}')

    def __init__(self, key: str, model: str | None = None, fetch: Fetch = _http_json, timeout: float = 90):
        self.key, self.fetch, self.timeout = key, fetch, timeout
        self.model = model or os.environ.get("AIP_MAKER_MODEL", "").strip() or GEMINI_MODEL

    def lookup(self, gtin: str) -> dict | None:
        body = json.dumps({"contents": [{"parts": [{"text": self.PROMPT.format(g=gtin)}]}],
                           "tools": [{"google_search": {}}]}).encode()
        try:
            data = self.fetch(self.URL.format(model=self.model),
                              {"Content-Type": "application/json", "x-goog-api-key": self.key}, body, self.timeout)
            cand = data["candidates"][0]
        except Exception as e:
            log.warning("maker: Gemini 실패 (%s)", type(e).__name__)
            return None
        text = "".join(p.get("text", "") for p in (cand.get("content") or {}).get("parts", []))
        found = re.findall(r"\{.*\}", text)
        try:
            out = json.loads(found[-1]) if found else {}
        except ValueError:
            out = {}
        company = (out.get("company") or "").strip() or None
        if not company:
            return None
        chunks = (cand.get("groundingMetadata") or {}).get("groundingChunks") or []
        # uri는 구글의 임시 이동 주소라 곧 만료된다 → 출처 사이트 이름(title, 보통 도메인)을 남긴다
        evidence = list(dict.fromkeys(c["web"].get("title") or c["web"].get("uri") for c in chunks if c.get("web")))[:5]
        if not evidence:  # 검색 근거 없이 나온 회사는 기억에서 나온 것일 수 있다 → 쓰지 않는다
            return None
        role = out.get("role") if out.get("role") in ROLES else "unknown"
        try:
            conf = max(0.0, min(1.0, float(out.get("confidence") or 0)))
        except (TypeError, ValueError):
            conf = 0.0
        return _result(gtin, company=company, role=role, manufacturer=(out.get("manufacturer") or None),
                       product=(out.get("product") or None), source=f"web_ai:{self.model}",
                       confidence=min(conf, 0.9), status="estimated", evidence=[e for e in evidence if e])


class Resolver:
    def __init__(self, sources: list[Source]):
        self.sources = sources

    def resolve(self, gtin: str) -> dict:
        for s in self.sources:
            r = s.lookup(gtin)
            if r:
                return r
        return _result(gtin, source=",".join(s.name for s in self.sources) or None)


def resolver_from_env() -> Resolver | None:
    if os.environ.get("AIP_MAKER", "").strip().lower() == "off":
        return None
    sources: list[Source] = []
    if os.environ.get("FOODSAFETY_API_KEY", "").strip():
        sources.append(FoodSafetySource(os.environ["FOODSAFETY_API_KEY"].strip()))
    if os.environ.get("GEMINI_API_KEY", "").strip():
        sources.append(GeminiSearchSource(os.environ["GEMINI_API_KEY"].strip()))
    return Resolver(sources) if sources else None


def main(argv: list[str] | None = None) -> int:
    """서버·CI에서 시험: python -m aip_demo.maker 8801043157766 ... (키는 환경 변수)"""
    import sys
    gtins = (argv if argv is not None else sys.argv[1:])
    r = resolver_from_env()
    if r is None:
        print("FOODSAFETY_API_KEY, GEMINI_API_KEY 둘 다 없습니다.", file=sys.stderr)
        return 2
    print("sources:", [s.name for s in r.sources], file=sys.stderr)
    for g in gtins:
        if not gtin_ok(g):
            print(json.dumps({"gtin": g, "error": "체크 숫자가 틀림"}, ensure_ascii=False))
            continue
        print(json.dumps(r.resolve(g), ensure_ascii=False))
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
