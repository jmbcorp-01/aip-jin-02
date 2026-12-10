from datetime import datetime, timezone

import pytest

from aip_demo.gateway import Clock, Gateway

START = datetime(2026, 12, 9, 2, 0, tzinfo=timezone.utc)


@pytest.fixture
def gw():
    return Gateway(clock=Clock(START))


@pytest.fixture
def anyio_backend():
    return "asyncio"


@pytest.fixture(autouse=True)
def _no_real_vision(monkeypatch):
    """개발 PC에 API 키가 있어도 테스트는 실제 사진 인식(유료 API)을 부르지 않는다."""
    monkeypatch.delenv("ANTHROPIC_API_KEY", raising=False)
