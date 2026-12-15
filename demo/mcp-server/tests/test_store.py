"""저장 계층: 재시작해도 등록·리워드·운영 기록이 남는다."""
import os
import pickle

import pytest
from starlette.testclient import TestClient

from aip_demo import store as store_mod
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app
from aip_demo.store import FileStore, Persistence, PostgresStore, StateError


def _register(c: TestClient, key: str) -> dict:
    r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.create",
                             "params": {"images": [{"upload_ref": f"upl_{key}", "kind": "front"}],
                                        "barcode": "8801234567897", "idempotency_key": key}})
    body = r.json()
    assert "result" in body, body
    return body["result"]["registration"]


def _restart_roundtrip(store) -> None:
    with TestClient(build_app(Gateway(), store=store)) as c:
        assert c.get("/").json()["persisted"] is True
        reg = _register(c, "persist-key-0001")
    # 새 프로세스처럼: 새 게이트웨이(데모 시드)로 시작해도 저장된 상태가 올라온다
    with TestClient(build_app(Gateway(), store=store)) as c:
        r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "registration.get",
                                 "params": {"registration_id": reg["registration_id"]}}).json()
        assert r["result"]["registration"]["registration_id"] == reg["registration_id"]
        # 같은 멱등 키는 저장된 첫 결과를 돌려준다 (중복 등록·중복 리워드 없음)
        again = _register(c, "persist-key-0001")
        assert again["registration_id"] == reg["registration_id"]


def test_file_store_survives_restart(tmp_path):
    path = tmp_path / "state.pkl"
    _restart_roundtrip(FileStore(path))
    assert path.exists() and path.with_suffix(".pkl.prev").exists()


def test_unchanged_state_is_not_rewritten(tmp_path):
    p = Persistence(Gateway(), FileStore(tmp_path / "s.pkl"))
    assert p.save_now() is True
    assert p.save_now() is False
    assert p.saves == 1


def test_unreadable_state_stops_instead_of_overwriting(tmp_path, monkeypatch):
    path = tmp_path / "state.pkl"
    path.write_bytes(b"not a snapshot")
    with pytest.raises(StateError):
        build_app(Gateway(), store=FileStore(path))
    assert path.read_bytes() == b"not a snapshot"
    monkeypatch.setenv("AIP_STATE_RESET", "1")
    build_app(Gateway(), store=FileStore(path))  # 일부러 초기화할 때만 시작


def test_newer_or_unmigrated_version_is_refused(tmp_path, monkeypatch):
    gw = Gateway()
    blob = pickle.dumps({"state_version": store_mod.STATE_VERSION + 1, "gateway": gw.__dict__})
    with pytest.raises(StateError, match="새 버전"):
        store_mod.restore(Gateway(), blob)
    monkeypatch.setattr(store_mod, "STATE_VERSION", store_mod.STATE_VERSION + 1)
    with pytest.raises(StateError, match="변환이 없습니다"):
        store_mod.restore(Gateway(), store_mod.pickle.dumps({"state_version": 1, "gateway": gw.__dict__}))


def test_no_store_by_default(monkeypatch):
    monkeypatch.delenv("AIP_DATABASE_URL", raising=False)
    monkeypatch.delenv("AIP_STATE_FILE", raising=False)
    with TestClient(build_app(Gateway())) as c:
        assert c.get("/").json()["persisted"] is False


@pytest.mark.skipif(not os.environ.get("AIP_TEST_DATABASE_URL"), reason="AIP_TEST_DATABASE_URL 없음")
def test_postgres_store_survives_restart_and_keeps_history():
    url = os.environ["AIP_TEST_DATABASE_URL"]
    import psycopg
    with psycopg.connect(url) as conn:
        conn.execute("DROP TABLE IF EXISTS gateway_snapshots")
    s = PostgresStore(url, keep=3)
    _restart_roundtrip(s)
    for i in range(5):
        s.save(f"blob-{i}".encode())
    with psycopg.connect(url) as conn:
        assert conn.execute("SELECT count(*) FROM gateway_snapshots").fetchone()[0] == 3
    assert s.load() == b"blob-4"


@pytest.mark.skipif(not os.environ.get("AIP_TEST_DATABASE_URL"), reason="AIP_TEST_DATABASE_URL 없음")
def test_empty_db_takes_over_file_data(tmp_path, monkeypatch):
    url = os.environ["AIP_TEST_DATABASE_URL"]
    import psycopg
    with psycopg.connect(url) as conn:
        conn.execute("DROP TABLE IF EXISTS gateway_snapshots")
    path = tmp_path / "state.pkl"
    with TestClient(build_app(Gateway(), store=FileStore(path))) as c:
        reg = _register(c, "file-to-db-0001")
    monkeypatch.setenv("AIP_DATABASE_URL", url)
    monkeypatch.setenv("AIP_STATE_FILE", str(path))
    with TestClient(build_app(Gateway())) as c:
        r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "registration.get",
                                 "params": {"registration_id": reg["registration_id"]}}).json()
        assert "result" in r, r
    assert PostgresStore(url).load() is not None


def test_attribute_added_in_new_code_keeps_its_default(tmp_path):
    old = Gateway()
    del old.__dict__["proxy_stores"]  # 옛 코드에는 없던 속성이라고 치고 저장
    s = FileStore(tmp_path / "s.pkl")
    Persistence(old, s).save_now()
    new = Gateway()
    Persistence(new, s).load_into_gateway()
    assert new.proxy_stores  # 생성자 기본값 유지


def test_health_reports_saving_that_keeps_failing(monkeypatch):
    class Broken:
        def load(self):
            return None

        def save(self, blob):
            raise OSError("disk full")

        def describe(self):
            return "broken"

    now = {"t": 1000.0}
    monkeypatch.setattr(store_mod.time, "time", lambda: now["t"])
    p = Persistence(Gateway(), Broken())
    assert p.health()["ok"] and p.health()["failing_for_s"] is None
    with pytest.raises(OSError):
        p.write(b"x")
    assert p.health()["ok"] and p.health()["failing_for_s"] == 0
    now["t"] += 61
    with pytest.raises(OSError):
        p.write(b"x")
    assert p.health()["ok"] is False and p.health()["failing_for_s"] == 61


def test_health_endpoint_shows_state(tmp_path):
    with TestClient(build_app(Gateway(), store=FileStore(str(tmp_path / "s.pkl")), photo_store=False)) as c:
        r = c.get("/")
        assert r.status_code == 200 and r.json()["state"]["ok"] and r.json()["state"]["saves"] >= 1


def test_health_tells_app_maintenance_and_min_version(monkeypatch):
    monkeypatch.setenv("AIP_MAINTENANCE", "12월 20일 새벽 2~4시 점검")
    monkeypatch.setenv("AIP_MIN_APP_VERSION", "1.2.0")
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        assert c.get("/").json()["app"] == {"maintenance": "12월 20일 새벽 2~4시 점검", "min_version": "1.2.0"}
    monkeypatch.delenv("AIP_MAINTENANCE")
    monkeypatch.delenv("AIP_MIN_APP_VERSION")
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        assert c.get("/").json()["app"] == {"maintenance": None, "min_version": None}
