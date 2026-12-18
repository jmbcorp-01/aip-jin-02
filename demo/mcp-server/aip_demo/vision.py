"""사진 인식: 사용자가 올린 앞면·바코드 사진에서 바코드 번호와 상품명·브랜드·용량·카테고리를 읽는다.

두 단계
1) 바코드 해독(무료, 서버 안): zxing-cpp로 사진 속 바코드를 읽는다. 사진 저장소가 있으면 항상 켜진다.
   읽은 번호가 이미 아는 상품이면 여기서 끝난다(AI를 부르지 않음).
2) Claude API(유료): 처음 보는 제품이거나 바코드를 못 읽었을 때만 포장의 글자를 읽는다.
   서버 환경에 ANTHROPIC_API_KEY가 있으면 켜진다 (배포에서는 비밀 noddot/alpha/app-tokens-login).
키가 없거나, 사진 저장소가 없거나(데모), API가 실패·거절하면 2)를 건너뛰고 지금처럼 처리한다:
바코드 번호가 없으면 바코드 사진을 다시 받고(needs_photo), 모르는 바코드는 검수로 간다.

읽은 값의 쓰임
- 바코드 번호: 체크 숫자가 맞을 때만 쓴다. 앱이 보낸 번호와 다르면 검수로 보낸다(barcode_mismatch).
- 상품명·브랜드·제조원·용량·카테고리: 바코드 DB에 없는 새 상품의 검수 화면에 미리 채운다. 출처는 photo_ai, verified=false.
  기존 분류에 맞는 것이 없으면 AI가 새 분류(경로+한국어 이름)를 제안하고, 승인 때 분류 목록에 들어간다(aip_demo/categories.py).
  사진 AI를 켜기 전에 올라온 검수 대기 등록은 관제에서 admin.review.recognize로 다시 읽는다.
  사진만으로 새 상품을 자동 승인하지는 않는다(정책 photo_ai_auto_approve, 기본 false).
  정확도를 tools/gtin_eval 하네스로 실제 사진 묶음에 재 본 뒤에만 켠다.

설정
- AIP_VISION_MODEL: 기본 claude-haiku-5-5 (가장 싸다, 사진 2장 1건 약 1원)
- AIP_VISION_RETRY_MODEL: 기본 claude-sonnet-5-5. 상품명을 못 읽었거나 분류 확신이 0.6 미만이면 이 모델로 한 번 더 (약 20원). off면 안 함
- AIP_VISION: off 이면 키가 있어도 끈다
- AIP_VISION_TIMEOUT: 초, 기본 45
"""
from __future__ import annotations

import base64
import io
import logging
import os
from pathlib import Path
from typing import Literal, Protocol

from pydantic import BaseModel, Field

from . import categories

log = logging.getLogger("aip.vision")

DEFAULT_MODEL = "claude-haiku-5-5"
RETRY_MODEL = "claude-sonnet-5-5"  # 싼 모델이 못 읽은 사진만 (AIP_VISION_RETRY_MODEL=off 로 끔)
RETRY_BELOW = 0.6  # 분류 확신이 이보다 낮으면 다시 읽는다
TOPS = tuple(categories.TOP_NAMES)  # 기본 최상위. 맞는 것이 없으면 AI가 새 분류를 제안한다 (aip_demo/categories.py)
KINDS = {"front": "앞면", "barcode": "바코드", "label": "성분·표시 라벨", "other": "기타"}


class Reading(BaseModel):
    """모델이 돌려주는 값 (구조화 출력)."""
    is_product: bool = Field(description="사진이 포장된 소비재 상품이면 true. 사람·풍경·화면 캡처·영수증 등이면 false")
    gtin: str | None = Field(description="바코드 아래 인쇄된 숫자 전체(8·12·13·14자리). 숫자가 하나라도 안 보이면 null. 추측 금지")
    title: str | None = Field(description="포장에 적힌 한국어 상품명. 용량·수량 포함 (예: '○○ 주방세제 1L')")
    brand: str | None = Field(description="브랜드명. 안 보이면 null")
    manufacturer: str | None = Field(description="포장에 적힌 제조원·제조사(또는 수입원·판매원) 회사명. 안 보이면 null")
    # 바코드 없이 제조사를 찾는 실마리 (뒷면·옆면 표시 사항). 안 보이면 null
    seller: str | None = Field(default=None, description="판매원·유통전문판매원·책임판매업자(화장품) 회사명. 안 보이면 null")
    importer: str | None = Field(default=None, description="수입원·수입판매원 회사명. 안 보이면 null")
    report_no: str | None = Field(default=None, description="식품 품목보고번호(품목제조보고번호) 숫자. 안 보이면 null. 추측 금지")
    contact_phone: str | None = Field(default=None, description="소비자상담실·고객센터 전화번호. 안 보이면 null")
    company_address: str | None = Field(default=None, description="판매원(없으면 제조원) 주소. 안 보이면 null")
    volume_value: float | None = Field(description="용량·중량 숫자. 없으면 null")
    volume_unit: Literal["ml", "l", "g", "kg"] | None
    count_value: int | None = Field(description="개수(매·포·정·개 등). 없으면 null")
    count_unit: str | None
    category_top: str = Field(description="최상위 분류 (영문 소문자)")
    category: str = Field(description="영문 소문자 3단계 경로 top/sub/leaf (예: household/kitchen/detergent, food/sauce/syrup)")
    category_names: list[str] = Field(description="경로 각 단계의 한국어 이름 (예: ['식품', '소스·시럽', '시럽'])")
    confidence: float = Field(description="카테고리가 맞을 확률 0~1")


PROMPT = """한국 소비자가 집에 있는 상품을 등록하려고 찍은 사진입니다. 사진에 보이는 것만 읽어 주세요.
- 바코드 숫자는 사진에 인쇄된 숫자를 그대로 옮기고, 가려지거나 흐린 자리가 있으면 gtin은 null로 둡니다. 추측한 번호는 엉뚱한 상품에 연결되므로 쓰지 않습니다.
- 상품명은 포장의 한국어 표기를 따르고, 용량·수량을 붙입니다.
- 제조원·제조사(없으면 수입원·판매원) 회사명이 보이면 manufacturer에 옮깁니다.
- 뒷면·옆면 표시 사항이 보이면 판매원(seller), 수입원(importer), 품목보고번호(report_no), 소비자상담·고객센터 번호(contact_phone),
  주소(company_address)도 그대로 옮깁니다. 바코드가 없는 제품의 제조사를 찾는 데 씁니다. 안 보이면 null입니다.
- 카테고리는 3단계 영문 경로입니다. 아래 기존 분류 중 맞는 것이 있으면 그 경로를 그대로 씁니다.
  맞는 것이 없으면 새 경로를 만들고(영문 소문자, 단계마다 한 낱말), category_names에 단계별 한국어 이름을 적습니다.
  최상위는 되도록 기존 것({tops})을 쓰고, 정말 어디에도 안 맞을 때만 새 최상위를 만듭니다.
  기존 분류: {known}
- 사진이 상품이 아니면 is_product=false로 둡니다."""


def gtin_check_ok(code: str | None) -> bool:
    """GTIN-8/12/13/14 체크 숫자 (GS1 mod 10). tools/gtin_eval과 같은 규칙."""
    if not code or not code.isdigit() or len(code) not in (8, 12, 13, 14):
        return False
    digits = [int(c) for c in code]
    body, check = digits[:-1], digits[-1]
    total = sum(d * (3 if i % 2 == 0 else 1) for i, d in enumerate(reversed(body)))
    return (10 - total % 10) % 10 == check


def package_label(reading: Reading) -> dict:
    """포장 표시 사항(판매원·수입원·품목보고번호·고객센터·주소). 보인 것만. 사진·사용자 정보는 넣지 않는다."""
    out: dict = {}
    for k, n in (("seller", 100), ("importer", 100), ("contact_phone", 40), ("company_address", 200)):
        v = (getattr(reading, k, None) or "").strip()[:n]
        if v:
            out[k] = v
    no = "".join(c for c in (reading.report_no or "") if c.isdigit())
    if 8 <= len(no) <= 20:  # 품목보고번호는 보통 10~16자리 숫자
        out["report_no"] = no
    return out


def normalize(reading: Reading, model: str) -> dict:
    """게이트웨이가 쓰는 dict로. 체크 숫자가 틀린 바코드는 버린다(읽지 못한 것으로 본다)."""
    gtin = "".join(c for c in (reading.gtin or "") if c.isdigit()) or None
    attrs: dict = {}
    if reading.volume_value and reading.volume_unit:
        value, unit = reading.volume_value, reading.volume_unit
        if unit in ("l", "kg"):
            value, unit = value * 1000, "ml" if unit == "l" else "g"
        attrs["volume" if unit == "ml" else "weight"] = {
            "value": round(value, 1) if value % 1 else int(value), "unit": unit,
            "source": "photo_ai", "verified": False}
    if reading.count_value and reading.count_unit:
        attrs["count"] = {"value": reading.count_value, "unit": reading.count_unit,
                          "source": "photo_ai", "verified": False}
    top = categories.clean_path(reading.category_top) or "unknown"
    top = top.split("/")[0]
    path = reading.category.strip().lower().strip("/")
    if path.split("/")[0] != top:
        path = top + "/" + path.split("/", 1)[-1] if "/" in path else top
    path = categories.clean_path(path) or top
    names = [n.strip() for n in reading.category_names if isinstance(n, str) and n.strip()][:3]
    return {
        "is_product": reading.is_product,
        "gtin": gtin if gtin_check_ok(gtin) else None,
        "gtin_unreadable": bool(gtin) and not gtin_check_ok(gtin),
        "title": (reading.title or "").strip() or None,
        "brand": (reading.brand or "").strip() or None,
        "manufacturer": (reading.manufacturer or "").strip()[:100] or None,
        "package": package_label(reading),
        "category": {"internal": path, "confidence": round(max(0.0, min(1.0, reading.confidence)), 2)},
        "category_names": names,
        "attributes": attrs,
        "model": model,
    }


def decode_barcode(images: list[tuple[str, bytes]]) -> str | None:
    """사진 속 상품 바코드(EAN-13·EAN-8·UPC-A·UPC-E·ITF-14)를 무료 라이브러리로 읽는다. 바코드 사진부터 본다.
    체크 숫자가 맞는 번호만 돌려준다. 라이브러리가 없거나 못 읽으면 None."""
    try:
        import zxingcpp
        from PIL import Image
    except ImportError:
        return None
    formats = (zxingcpp.BarcodeFormat.EANUPC, zxingcpp.BarcodeFormat.ITF14)
    for _, data in sorted(images, key=lambda i: i[0] != "barcode"):
        try:
            found = zxingcpp.read_barcodes(Image.open(io.BytesIO(data)).convert("L"), formats=formats)
        except Exception:  # 깨진 사진 등: 다음 사진으로
            continue
        for b in found:
            code = "".join(c for c in b.text if c.isdigit())
            if gtin_check_ok(code):
                return code
    return None


class Recognizer(Protocol):
    def recognize(self, images: list[tuple[str, bytes]]) -> dict | None: ...


def recognize(recognizer, images: list[tuple[str, bytes]], known: list[str] | None = None) -> dict | None:
    """기존 분류 목록을 받을 수 있는 인식기면 넘긴다 (시험용 가짜 인식기는 사진만 받는다)."""
    if known is not None and isinstance(recognizer, ClaudeRecognizer):
        return recognizer.recognize(images, known)
    return recognizer.recognize(images)


class ClaudeRecognizer:
    """Claude API로 사진을 읽는다. 실패·거절이면 None (호출한 쪽은 인식 없이 처리)."""

    def __init__(self, client=None, model: str | None = None, timeout: float | None = None):
        import anthropic  # 키가 없는 서버·테스트에서는 불러오지 않는다
        self.model = model or os.environ.get("AIP_VISION_MODEL", "").strip() or DEFAULT_MODEL
        retry = os.environ.get("AIP_VISION_RETRY_MODEL", RETRY_MODEL).strip()
        self.retry_model = None if retry.lower() in ("", "off") else retry
        self.client = client or anthropic.Anthropic(
            timeout=timeout or float(os.environ.get("AIP_VISION_TIMEOUT", "45") or 45), max_retries=2)
        self._errors = (anthropic.APIError,)

    def recognize(self, images: list[tuple[str, bytes]], known: list[str] | None = None) -> dict | None:
        """싼 모델로 먼저 읽고, 상품명을 못 읽었거나 분류 확신이 낮으면 더 좋은 모델로 한 번 더 읽는다."""
        first = self._read(images, known, self.model)
        if not self.retry_model or self.retry_model == self.model:
            return first
        weak = (first is None or (first.get("is_product") is not False
                                  and (not first.get("title") or first["category"]["confidence"] < RETRY_BELOW)))
        if not weak:
            return first
        second = self._read(images, known, self.retry_model)
        return second if second and (second.get("title") or not first) else first

    def _read(self, images: list[tuple[str, bytes]], known: list[str] | None, model: str) -> dict | None:
        if not images:
            return None
        content: list[dict] = []
        for kind, data in images[:6]:
            content.append({"type": "text", "text": f"[{KINDS.get(kind, '기타')} 사진]"})
            content.append({"type": "image", "source": {
                "type": "base64", "media_type": "image/jpeg",  # /upload가 모두 JPEG로 다시 저장한다
                "data": base64.standard_b64encode(data).decode()}})
        content.append({"type": "text", "text": PROMPT.format(tops=", ".join(TOPS), known=", ".join(known or TOPS))})
        try:
            response = self.client.messages.parse(
                model=model,
                max_tokens=4096,
                output_config={"effort": "low"},  # 보이는 글자를 옮기는 일이라 깊은 추론이 필요 없다
                messages=[{"role": "user", "content": content}],
                output_format=Reading,
            )
        except self._errors as e:
            log.warning("vision: API 실패, 인식 없이 처리 (%s)", type(e).__name__)
            return None
        if response.stop_reason == "refusal":
            log.warning("vision: 모델이 거절, 인식 없이 처리")
            return None
        if response.stop_reason == "max_tokens" or response.parsed_output is None:
            log.warning("vision: 답을 끝까지 받지 못함 (%s)", response.stop_reason)
            return None
        return normalize(response.parsed_output, response.model or model)


def recognizer_from_env() -> Recognizer | None:
    if os.environ.get("AIP_VISION", "").strip().lower() == "off":
        return None
    if not os.environ.get("ANTHROPIC_API_KEY", "").strip():
        return None
    try:
        return ClaudeRecognizer()
    except ImportError:
        log.warning("vision: anthropic 패키지가 없어 사진 인식을 끕니다")
        return None


def eval_recognizer(sample: dict) -> dict:
    """tools/gtin_eval 하네스용: --recognizer aip_demo.vision:eval_recognizer
    사진 경로는 GTIN_EVAL_ROOT(기본: 현재 폴더) 기준. 실제 API를 부르므로 비용이 든다."""
    global _eval
    if "_eval" not in globals():
        _eval = ClaudeRecognizer()
    root = Path(os.environ.get("GTIN_EVAL_ROOT", "."))
    imgs = [(i.get("kind", "other"), (root / i["path"]).read_bytes()) for i in sample.get("images", [])]
    out = _eval.recognize(imgs) or {}
    return {"sample_id": sample.get("sample_id"), "gtin": out.get("gtin"), "title": out.get("title"),
            "brand": out.get("brand"), "category": out.get("category") or {"internal": None, "confidence": 0.0}}
