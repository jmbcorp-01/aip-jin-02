"""재구매 알림: 하루 한 번 모아서, 떨어지기 3일 전·자동 주문 하루 전, 밤에는 안 보냄, 미루기·건너뛰기·그만 쓰기."""
from datetime import datetime, timedelta

import pytest
from starlette.testclient import TestClient

from aip_demo import notify
from aip_demo.gateway import KST, Clock, Gateway
from aip_demo.rpc_http import build_app

from conftest import START  # 2026-12-09 11:00 KST

UID = "usr_DEMOUSER01"


def at(gw: Gateway, y, m, d, h, mi=0):
    """시계를 KST 그 시각으로."""
    gw.clock.offset = datetime(y, m, d, h, mi, tzinfo=KST) - START


def kinds(gw):
    return [(i["kind"], i["product_id"]) for i in notify.inbox_list(gw, UID)["items"]]


def test_once_a_day_heads_up_before_auto_order_and_skip(gw):
    # 첫날: 떨어질 날이 멀어서 없음
    assert notify.run_due(gw)["notifications"] == 0
    # 비타민D(자동 주문) 12-14 → 하루 전 12-13 오전 9시에 알림
    at(gw, 2026, 12, 13, 8, 30)
    assert notify.run_due(gw)["notifications"] == 0  # 알림 시간(9시) 전
    at(gw, 2026, 12, 13, 9, 5)
    out = notify.run_due(gw)
    assert out == {"users": 1, "notifications": 1, "pushed": 0}
    item = notify.inbox_list(gw, UID)["items"][0]
    assert item["kind"] == "auto_order_heads_up" and item["product_id"] == "prd_VITAMIND0001"
    assert item["title"].startswith("내일 비서가 주문해요") and "원)" in item["body"]
    # 같은 날 다시 돌려도 안 보냄
    at(gw, 2026, 12, 13, 15)
    assert notify.run_due(gw)["notifications"] == 0
    # 이번엔 건너뛰기 → 한 주기(90일) 뒤
    gw.use_user(UID)
    r = notify.skip_next(gw, "prd_VITAMIND0001")
    assert next(i for i in r["items"] if i["product_id"] == "prd_VITAMIND0001")["due_at"] == "2027-03-14"


def test_due_soon_snooze_and_stop(gw):
    gw.use_user(UID)
    # 크림(직접 사기) 01-03 → 3일 전 12-31
    at(gw, 2026, 12, 30, 10)
    notify.run_due(gw)
    assert ("reorder_due", "prd_CREAM0000001") not in kinds(gw)
    at(gw, 2026, 12, 31, 10)
    notify.run_due(gw)
    assert kinds(gw)[0] == ("reorder_due", "prd_CREAM0000001")
    assert "지난번 산 지 42일" in notify.inbox_list(gw, UID)["items"][0]["body"]
    # 아직 남았어요 → 오늘부터 7일 뒤, 그 날 3일 전에 다시
    notify.snooze(gw, "prd_CREAM0000001")
    at(gw, 2027, 1, 4, 10)
    notify.run_due(gw)
    assert kinds(gw).count(("reorder_due", "prd_CREAM0000001")) == 2
    # 이제 안 써요 → 목록에서 빠짐
    r = notify.stop(gw, "prd_CREAM0000001")
    assert "prd_CREAM0000001" not in [i["product_id"] for i in r["items"]]
    with pytest.raises(Exception):
        notify.snooze(gw, "prd_CREAM0000001")


def test_quiet_hours_and_prefs(gw):
    at(gw, 2026, 12, 13, 22)
    assert notify.run_due(gw)["notifications"] == 0
    at(gw, 2026, 12, 14, 7)
    assert notify.run_due(gw)["notifications"] == 0
    v = notify.update_prefs(gw, UID, {"hour": 11, "auto_order_heads_up": False, "marketing": True})
    assert v["prefs"]["hour"] == 11 and v["prefs"]["marketing_agreed_at"]
    assert v["quiet"] == {"from": 21, "until": 8} and 21 not in v["hours"]
    for bad in ({"hour": 22}, {"hour": 7}, {"rewards": "yes"}, {"nope": True}, {}):
        with pytest.raises(Exception):
            notify.update_prefs(gw, UID, bad)
    assert notify.update_prefs(gw, UID, {"marketing": False})["prefs"]["marketing_agreed_at"] is None
    # 자동 주문 알림을 끄면 하루 전 알림 없음
    at(gw, 2026, 12, 13, 12)
    assert notify.run_due(gw)["notifications"] == 0


def test_push_devices_and_dead_tokens(gw, monkeypatch):
    other = next(u for u in gw.users if u != UID)
    tok = "t" * 40
    notify.register_device(gw, other, tok, "ios")
    notify.register_device(gw, UID, tok, "ios")  # 같은 기기가 다른 계정으로 → 옮김
    notify.register_device(gw, UID, "d" * 40, "android")
    assert gw.push_tokens[other] == {} and len(gw.push_tokens[UID]) == 2
    with pytest.raises(Exception):
        notify.register_device(gw, UID, "short", "ios")
    monkeypatch.setenv("FIREBASE_SERVICE_ACCOUNT", '{"project_id":"p"}')
    sent = []
    monkeypatch.setattr(notify, "_send_fcm", lambda t, title, body, data: sent.append((t, title)) or t == tok)
    at(gw, 2026, 12, 13, 9)
    out = notify.run_due(gw)
    assert out["pushed"] == 1 and len(sent) == 2
    assert list(gw.push_tokens[UID]) == [tok]  # 죽은 토큰은 지움
    assert notify.prefs_view(gw, UID)["push"] == {"devices": 1, "enabled": True}


def test_app_methods_over_rpc():
    gw = Gateway(clock=Clock(START))
    c = TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=False))

    def call(method, params=None):
        r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}})
        return r.json()

    assert call("notify.prefs.get")["result"]["prefs"]["hour"] == 9
    gw.clock.offset = timedelta(days=4)  # 12-13 11:00 KST
    r = call("demo.runNotifications")["result"]
    assert r["unread"] == 1 and r["items"][0]["kind"] == "auto_order_heads_up"
    nid = r["items"][0]["notification_id"]
    assert call("notify.inbox.read", {"ids": [nid]})["result"]["unread"] == 0
    r = call("reorder.skipNext", {"product_id": "prd_VITAMIND0001"})["result"]
    assert r["items"][-1]["product_id"] == "prd_VITAMIND0001"  # 떨어질 날이 가장 늦어짐
    assert call("reorder.snooze", {"product_id": "prd_CREAM0000001", "days": 0})["error"]
    assert call("notify.device.register", {"token": "x" * 30, "platform": "web"})["result"]["devices"] == 1


def test_service_account_json_or_base64(monkeypatch):
    import base64
    monkeypatch.setenv("FIREBASE_SERVICE_ACCOUNT", '{"project_id": "nod"}')
    assert notify._service_account()["project_id"] == "nod"
    monkeypatch.setenv("FIREBASE_SERVICE_ACCOUNT", base64.b64encode(b'{"project_id":"nod2"}').decode())
    assert notify._service_account()["project_id"] == "nod2"
