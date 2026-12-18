"""나라별 통화 (aip_demo/fx.py): 기본 꺼짐, 관제에서 사유 쓰고 켜기, 환율 받기, 앱·판매자에게 보이는 값."""
from datetime import timedelta

import pytest
from starlette.testclient import TestClient

from aip_demo import auth, fx
from aip_demo.rpc_http import build_app

from test_seller import NEW, _caller

BACKUP = {"rates": {"USD": 0.00069, "CNY": 0.005, "VND": 17.9, "THB": 0.024, "RUB": 0.056, "MNT": 2.4,
                    "NPR": 0.094, "IDR": 11.3, "PHP": 0.04, "JPY": 0.105}}


def fake_fetch(url):
    if url == fx.BACKUP_URL:
        return BACKUP
    return [{"cur_unit": "USD", "deal_bas_r": "1,450"}, {"cur_unit": "JPY(100)", "deal_bas_r": "950.00"},
            {"cur_unit": "IDR(100)", "deal_bas_r": "8.85"}]


@pytest.fixture
def client(gw):
    return TestClient(build_app(gw))


def test_off_by_default_everyone_sees_won(gw, client):
    assert client.get("/policy").json()["operational"]["fx"] == {"enabled": False}
    assert fx.currency_for(gw, "VN", "reward") == "KRW"
    assert auth.me(gw, "usr_DEMOUSER01")["country"] == "KR"


def test_refresh_exim_first_then_backup(gw, monkeypatch):
    monkeypatch.setenv("AIP_EXIM_KEY", "k")
    out = fx.refresh(gw, fetch=fake_fetch)
    assert out["missing"] == [] and out["error"] is None
    r = gw.fx["rates"]
    assert r["USD"]["source"] == "수출입은행" and r["USD"]["per_krw"] == pytest.approx(1 / 1450)
    assert r["JPY"]["per_krw"] == pytest.approx(100 / 950)
    assert r["VND"]["source"] == "보조 API"
    assert not fx.due(gw)


def test_failed_fetch_keeps_old_rates_and_stale_falls_back_to_won(gw):
    fx.refresh(gw, fetch=fake_fetch)

    def boom(url):
        raise OSError("down")
    out = fx.refresh(gw, fetch=boom)
    assert out["error"] and gw.fx["rates"]["VND"]["per_krw"] == 17.9
    fx.update(gw, {"enabled": True, "countries": {"VN": {"reward": True}}})
    assert fx.currency_for(gw, "VN", "reward") == "VND"
    assert fx.convert(gw, 10000, "VND", "reward") == 177200.0  # 10,000 × 17.9 × 0.99, 100 단위
    gw.clock.offset += timedelta(hours=49)
    assert fx.currency_for(gw, "VN", "reward") == "KRW"  # 48시간 넘게 못 받음 → 원화


def test_admin_turns_on_with_reason_and_audit(gw, client, monkeypatch):
    admin = _caller(client, "/admin/rpc", "demo-op-alice")
    viewer = _caller(client, "/admin/rpc", "demo-op-viewer")
    assert admin("admin.fx.get")["result"]["fx"]["enabled"] is False
    # 환율을 받기 전에는 나라를 켤 수 없다
    res = admin("admin.fx.update", reason="베트남 시범", idempotency_key="fx-test-key-1",
                changes={"enabled": True, "countries": {"VN": {"reward": True}}})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    monkeypatch.setattr(fx, "_get_json", fake_fetch)
    admin("admin.fx.refresh")
    res = viewer("admin.fx.update", reason="x", idempotency_key="fx-test-key-2", changes={"enabled": True})
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    res = admin("admin.fx.update", reason="", idempotency_key="fx-test-key-3", changes={"enabled": True})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    res = admin("admin.fx.update", reason="러시아", idempotency_key="fx-test-key-4", changes={"countries": {"RU": {"reward": True}}})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"  # 막힌 나라
    res = admin("admin.fx.update", reason="베트남 시범", idempotency_key="fx-test-key-5",
                changes={"enabled": True, "countries": {"VN": {"reward": True, "sale": True}, "US": {"sale": True}}})
    assert "result" in res, res
    assert res["result"]["changed"]["enabled"] == {"before": False, "after": True}
    audit = [a for a in gw.admin_audit if a["action"] == "fx.update"]
    assert audit and audit[-1]["reason"] == "베트남 시범"
    pol = client.get("/policy").json()["operational"]["fx"]
    assert pol["enabled"] and set(pol["countries"]) == {"KR", "VN", "US"}
    assert pol["countries"]["VN"]["reward"] and pol["margin"] == {"reward_pct": -1.0, "sale_pct": 2.0}
    # 판매자는 해외 판매를 켠 나라만 (원화 제외)
    seller = _caller(client, "/seller/rpc", NEW)
    v = seller("seller.fx.view")["result"]
    assert set(v["countries"]) == {"VN", "US"}
    # 끄면 바로 원화로
    admin("admin.fx.update", reason="중단", idempotency_key="fx-test-key-6", changes={"enabled": False})
    assert client.get("/policy").json()["operational"]["fx"] == {"enabled": False}
