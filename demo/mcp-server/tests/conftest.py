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
