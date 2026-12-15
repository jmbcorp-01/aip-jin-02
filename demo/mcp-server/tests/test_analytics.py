"""앱 사용 로그: 허용 목록, 가명 키, 지역(시·구), 보관 기간, 원본 사진 자동 삭제, 관제 통계·내보내기."""
from datetime import timedelta

from starlette.testclient import TestClient

from aip_demo import analytics, seed
from aip_demo.admin import Admin
from aip_demo.rpc_http import build_app, handle

UID = seed.USER_ID


def _client(gw, **kw):
    store = analytics.MemoryEventStore()
    app = build_app(gw, store=False, photo_store=False, recognizer=False, maker_resolver=False, event_store=store, **kw)
    return TestClient(app), store, app


def _admin(gw):
    from aip_demo.admin import operator_for
    return Admin(gw, operator_for("demo-op-alice", gw))


def test_only_allowed_events_and_props_are_kept(gw):
    c, store, _ = _client(gw)
    r = c.post("/events", json={
        "context": {"os": "android", "app_version": "1.0.0+1", "session": "s_abcdefgh12", "imei": "123", "locale": "ko-KR"},
        "events": [
            {"name": "screen_view", "props": {"screen": "home", "prev_screen": "scan", "prev_seconds": 12,
                                              "note": "홍길동 010-1234-5678"}},
            {"name": "scan_start", "props": {"entry": "home"}},
            {"name": "barcode_read", "props": {"ok": True, "method": "camera_live", "lat": 37.5}},
            {"name": "typed_text", "props": {"text": "우리집 주소"}},
            {"name": "api_call", "props": {"method": "registration.create", "ms": 420, "ok": False,
                                           "reason": "홍길동"}},
        ]})
    assert r.status_code == 200 and r.json() == {"accepted": 4, "dropped": 1}
    rows = list(store.rows)
    assert rows[0]["props"] == {"screen": "home", "prev_screen": "scan", "prev_seconds": 12}
    assert rows[2]["props"] == {"ok": True, "method": "camera_live"}  # 좌표는 버림
    assert "reason" not in rows[3]["props"]  # 이유 코드 모양이 아닌 글자는 버림
    assert rows[0]["ctx"] == {"os": "android", "app_version": "1.0.0+1", "session": "s_abcdefgh12", "locale": "ko-KR"}
    # 사람 대신 서버가 만든 가명 키. 회원 번호·IP는 남지 않는다
    pid = rows[0]["pid"]
    assert pid.startswith("p_") and UID not in str(rows) and "testclient" not in str(rows)
    assert analytics.pseudonym(gw, UID) == pid


def test_batch_limit_and_bad_body(gw):
    c, _, _ = _client(gw)
    assert c.post("/events", json={"events": [{"name": "app_open"}] * 51}).status_code == 400
    assert c.post("/events", content=b"nope").status_code == 400


def test_withdraw_unlinks_pseudonym_and_region(gw):
    analytics.region_set(gw, UID, "경기도", "고양시 일산동구")
    pid = analytics.pseudonym(gw, UID)
    analytics.forget_user(gw, UID)
    assert analytics.region_get(gw, UID)["region"] is None
    assert analytics.pseudonym(gw, UID) != pid  # 옛 로그와 다시 이어지지 않는다


def test_region_is_sigungu_level_only(gw):
    out = handle(gw, {"jsonrpc": "2.0", "id": 1, "method": "profile.region.set",
                      "params": {"sido": "서울특별시", "sigungu": "강남구"}})
    assert out["result"]["region"] == {"sido": "서울특별시", "sigungu": "강남구"}
    bad = handle(gw, {"jsonrpc": "2.0", "id": 2, "method": "profile.region.set",
                      "params": {"sido": "서울특별시", "sigungu": "강남구 테헤란로 123"}})
    assert bad["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert handle(gw, {"jsonrpc": "2.0", "id": 3, "method": "profile.region.set",
                       "params": {"sido": "서울시"}})["error"]
    assert handle(gw, {"jsonrpc": "2.0", "id": 4, "method": "profile.region.set", "params": {}})["result"]["region"] is None


def test_old_events_are_purged(gw, monkeypatch):
    monkeypatch.setenv("AIP_EVENTS_KEEP_DAYS", "30")
    store = analytics.MemoryEventStore()
    analytics.accept(gw, store, {"events": [{"name": "app_open"}]}, UID)
    gw.clock.advance(31 * 86400)
    analytics.accept(gw, store, {"events": [{"name": "app_open"}]}, UID)
    assert analytics.purge_old(gw, store) == 1 and store.count() == 1


def test_dir_store_writes_daily_files_and_purges(gw, tmp_path):
    store = analytics.DirEventStore(tmp_path)
    analytics.accept(gw, store, {"events": [{"name": "app_open", "props": {"cold": True}}]}, UID)
    gw.clock.advance(2 * 86400)
    analytics.accept(gw, store, {"events": [{"name": "app_open"}]}, UID)
    assert len(list(tmp_path.glob("*.jsonl"))) == 2 and store.count() == 2
    assert len(list(store.since(gw.clock.now() - timedelta(days=1)))) == 1
    assert store.purge(gw.clock.now() - timedelta(days=1)) == 1 and store.count() == 1


def test_usage_summary_funnel(gw):
    store = analytics.store_for(gw)
    ctx = {"os": "ios", "app_version": "1.0.0", "session": "s_aaaaaaaa01"}
    analytics.accept(gw, store, {"context": ctx, "events": [
        {"name": "scan_start", "props": {"entry": "home"}},
        {"name": "photo_taken", "props": {"kind": "front", "source": "camera"}},
        {"name": "barcode_read", "props": {"ok": False, "method": "camera_live"}},
        {"name": "scan_abandon", "props": {"step": "photos", "seconds": 40}},
    ]}, UID)
    ctx2 = {**ctx, "session": "s_aaaaaaaa02"}
    analytics.accept(gw, store, {"context": ctx2, "events": [
        {"name": "scan_start", "props": {"entry": "tab"}},
        {"name": "photo_taken", "props": {"kind": "barcode", "source": "camera"}},
        {"name": "barcode_read", "props": {"ok": True, "method": "camera_live"}},
        {"name": "registration_submit", "props": {"photos": 2, "has_barcode": True, "intent": "yes"}},
        {"name": "registration_result", "props": {"status": "approved", "ms": 900}},
        {"name": "screen_view", "props": {"screen": "home", "prev_screen": "scan", "prev_seconds": 30}},
    ]}, UID)
    out = _admin(gw).call("admin.stats.usage", {"days": 7})
    u = out["usage"]
    steps = {s["step"]: s["sessions"] for s in u["funnel"]}
    assert steps == {"scan_start": 2, "photo_taken": 2, "registration_submit": 1, "registration_done": 1}
    assert u["funnel"][-1]["of_start"] == 0.5
    assert u["barcode"] == {"ok": 1, "fail": 1, "fail_ratio": 0.5}
    assert u["active_total"] == 1 and u["active"][-1]["users"] == 1
    assert {"step": "photos", "count": 1} in u["abandon"]
    assert u["screens"][0] == {"screen": "home", "views": 1, "median_seconds": None}
    assert out["retention"]["events_keep_days"] == 180 and out["retention"]["min_users"] == 5


def _approve_many(gw, n_users, sido, gtin="8801234567893"):
    """n명이 같은 바코드 상품을 등록(승인)하게 만든다."""
    uids = []
    for i in range(n_users):
        uid = f"usr_T{sido[:1]}{i:08d}"
        gw.users[uid] = {"status": "active"}
        analytics.region_set(gw, uid, sido, "강남구" if sido == "서울특별시" else None)
        gw._register(uid, [{"upload_ref": f"upl_{uid}", "kind": "front"}], gtin, "yes")
        gw.clock.advance(25 * 3600)  # 같은 상품 단시간 다계정 등록(어뷰징 신호)을 피한다
        uids.append(uid)
    return uids


def test_regional_hides_small_cells_and_export_is_audited(gw):
    _approve_many(gw, 5, "서울특별시")
    _approve_many(gw, 2, "부산광역시")
    a = _admin(gw)
    reg = a.call("admin.stats.regional", {"days": 30, "level": "sido"})["regional"]
    regions = {c["region"] for c in reg["cells"]}
    assert "서울특별시" in regions and "부산광역시" not in regions  # 2명뿐인 칸은 숨김
    assert reg["hidden_cells"] >= 1
    gu = a.call("admin.stats.regional", {"days": 30, "level": "sigungu"})["regional"]
    assert any(c["region"] == "서울특별시 강남구" for c in gu["cells"])
    assert reg["products"] and reg["products"][0]["owners"] >= 5
    out = a.call("admin.stats.export", {"reason": "제조사 미팅 자료", "days": 30})
    assert "서울특별시" in out["csv"] and "부산" not in out["csv"] and "usr_" not in out["csv"] and "p_" not in out["csv"]
    assert gw.admin_audit[-1]["action"] == "stats.export"
    viewer = Admin(gw, {"operator_id": "opr_V", "name": "v", "roles": []})
    try:
        viewer.call("admin.stats.export", {"reason": "x"})
        raise AssertionError("조회 전용은 내보낼 수 없어야 함")
    except Exception as e:  # noqa: BLE001
        assert "policy_admin" in str(e)


def test_data_stats(gw):
    _approve_many(gw, 3, "서울특별시")
    d = _admin(gw).call("admin.stats.data", {"days": 30})["data"]
    assert d["registrations"]["by_status"].get("approved", 0) >= 3
    assert d["registrations"]["users"] >= 3
    assert "rewards" in d and "orders" in d and d["products"]["total"] > 0


class _Photos:
    def __init__(self):
        self.files = {}

    def put(self, k, d):
        self.files[k] = d

    def get(self, k):
        return self.files[k]

    def delete(self, k):
        self.files.pop(k, None)

    def describe(self):
        return "mem"


def test_original_photos_deleted_after_decision(gw, monkeypatch):
    monkeypatch.setenv("AIP_PHOTO_KEEP_DAYS", "1")
    ps = _Photos()
    app = build_app(gw, store=False, photo_store=ps, recognizer=False, maker_resolver=False,
                    event_store=analytics.MemoryEventStore())
    now = gw.clock.now()
    for ref in ("upl_DONE00000001", "upl_REVIEW000001", "upl_ORPHAN000001"):
        key = f"photos/x/{ref}.jpg"
        ps.put(key, b"jpg")
        gw.photo_received(UID, key, "0" * 16, 10, 10, upload_ref=ref)
    done = gw._register(UID, [{"upload_ref": "upl_DONE00000001", "kind": "front"}], "8804444555566", None)
    assert done["status"] == "approved"
    gw.registrations["reg_REVIEW"] = {"registration_id": "reg_REVIEW", "user_id": UID, "status": "pending_review",
                                      "images": [{"upload_ref": "upl_REVIEW000001", "kind": "front"}],
                                      "created_at": now, "updated_at": now}
    assert app.state.cleanup()["photos_deleted"] == 0  # 아직 하루가 안 지남
    gw.clock.advance(25 * 3600)
    assert app.state.cleanup()["photos_deleted"] == 2  # 결정 끝난 사진 + 쓰이지 않은 사진
    assert list(ps.files) == ["photos/x/upl_REVIEW000001.jpg"]  # 검수 중 사진은 남김
    assert gw.uploads["upl_DONE00000001"]["phash"]  # 같은 사진 반복 방지용 지문은 남김
    assert done["status"] == "approved" and done["images"]


def test_stats_responses_match_schema(gw):
    from aip_demo import schemas
    _approve_many(gw, 5, "서울특별시")
    a = _admin(gw)
    for m, p in [("admin.stats.usage", {}), ("admin.stats.data", {}), ("admin.stats.regional", {"level": "sigungu"}),
                 ("admin.stats.export", {"reason": "시험"})]:
        assert not schemas.errors_def("admin", m, a.call(m, p)), m
