"""국세청 사업자 상태 조회 (공공데이터포털 "국세청_사업자등록정보 진위확인 및 상태조회 서비스").

키: NTS_SERVICE_KEY (공공데이터포털 일반 인증키, Decoding). 없으면 None을 돌려주고 운영자가 사업자등록증을 본다.
응답 data[0]: b_stt(계속사업자·휴업자·폐업자), b_stt_cd(01·02·03), tax_type(과세 유형). 등록 안 된 번호는 b_stt_cd가 빈 값.
"""
from __future__ import annotations

import json
import logging
import os
import urllib.parse
import urllib.request

URL = "https://api.odcloud.kr/api/nts-businessman/v1/status"
log = logging.getLogger("aip.nts")


def enabled() -> bool:
    return bool(os.environ.get("NTS_SERVICE_KEY", "").strip())


def status(brn: str, timeout: float = 8.0) -> dict | None:
    """사업자등록번호 10자리 → 국세청 상태 한 줄. 키가 없거나 조회가 실패하면 None (가입은 막지 않고 운영자 확인)."""
    key = os.environ.get("NTS_SERVICE_KEY", "").strip()
    if not key:
        return None
    req = urllib.request.Request(
        f"{URL}?serviceKey={urllib.parse.quote(key, safe='')}&returnType=JSON",
        data=json.dumps({"b_no": [brn]}).encode(), method="POST",
        headers={"content-type": "application/json", "accept": "application/json"})
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            rows = json.loads(r.read().decode()).get("data") or []
    except Exception:  # 조회 실패는 운영자 확인으로 넘긴다
        log.exception("국세청 상태 조회 실패")
        return None
    return rows[0] if rows else None
