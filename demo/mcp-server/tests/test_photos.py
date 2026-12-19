"""사진 받기: 위치정보 제거, 저장, 받은 사진만 등록, 지각 해시로 다른 계정 중복 사진 탐지."""
import io

import pytest
from PIL import Image
from starlette.testclient import TestClient

from aip_demo import photos
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app


def _jpeg(seed: int = 1, size=(800, 600), gps: bool = False, fmt="JPEG") -> bytes:
    img = Image.new("RGB", size)
    px = img.load()
    for x in range(size[0]):
        for y in range(size[1]):
            px[x, y] = ((x * seed) % 256, (y * 3 + seed * 40) % 256, ((x + y) * seed) % 256)
    out = io.BytesIO()
    if gps:
        exif = Image.Exif()
        exif[0x010F] = "PhoneMaker"  # Make
        exif.get_ifd(0x8825)[2] = (37.0, 33.0, 0.0)  # GPSLatitude
        img.save(out, fmt, exif=exif)
    else:
        img.save(out, fmt)
    return out.getvalue()


@pytest.fixture
def setup(tmp_path):
    gw = Gateway()
    store = photos.DirPhotoStore(tmp_path)
    with TestClient(build_app(gw, store=False, photo_store=store)) as c:
        yield gw, store, c


def _upload(c, data: bytes, ctype="image/jpeg"):
    return c.post("/upload", content=data, headers={"content-type": ctype})


def _register(c, ref: str, key: str, barcode="8801234567897"):
    return c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.create",
                                "params": {"images": [{"upload_ref": ref, "kind": "front"}],
                                           "barcode": barcode, "idempotency_key": key}}).json()


def test_upload_strips_exif_and_stores(setup):
    gw, store, c = setup
    raw = _jpeg(gps=True)
    assert Image.open(io.BytesIO(raw)).getexif()  # 원본엔 EXIF가 있다
    r = _upload(c, raw)
    assert r.status_code == 200, r.text
    ref = r.json()["upload_ref"]
    saved = store.get(gw.uploads[ref]["key"])
    assert not Image.open(io.BytesIO(saved)).getexif()
    assert gw.uploads[ref]["user_id"] == gw.user_id
    assert "result" in _register(c, ref, "photo-reg-0001")


def test_only_received_photos_can_be_registered(setup):
    _, _, c = setup
    body = _register(c, "upl_NOTUPLOADED", "photo-reg-0002")
    assert body["error"]["data"]["reason"] == "INVALID_REQUEST"


def test_rejects_wrong_type_and_garbage_and_too_big(setup, monkeypatch):
    _, _, c = setup
    assert _upload(c, b"hello", "text/plain").status_code == 415
    assert _upload(c, b"not really a jpeg").status_code == 400
    monkeypatch.setenv("AIP_PHOTO_MAX_MB", "0.01")
    assert _upload(c, _jpeg()).status_code == 413


def test_png_and_large_photo_are_normalised(setup):
    gw, store, c = setup
    ref = _upload(c, _jpeg(size=(3000, 1000), fmt="PNG"), "image/png").json()["upload_ref"]
    assert max(gw.uploads[ref]["width"], gw.uploads[ref]["height"]) == photos.MAX_SIDE
    assert Image.open(io.BytesIO(store.get(gw.uploads[ref]["key"]))).format == "JPEG"


def test_resaved_photo_from_other_account_is_duplicate(setup):
    gw, _, c = setup
    original = _jpeg(seed=3)
    # 다른 계정이 같은 사진을 조금 줄이고 다시 저장해서 올림
    img = Image.open(io.BytesIO(original)).resize((640, 480))
    out = io.BytesIO()
    img.save(out, "JPEG", quality=60)
    data, phash, w, h = photos.clean(out.getvalue())
    other = next(u for u in gw.users if u != gw.user_id)
    theirs = gw.photo_received(other, "photos/x.jpg", phash, w, h)["upload_ref"]
    gw._register(other, [{"upload_ref": theirs, "kind": "front"}], "8809999999990", "yes")

    mine = _upload(c, original).json()["upload_ref"]
    reg = _register(c, mine, "photo-reg-0003", barcode="8801111111110")["result"]["registration"]
    assert reg["status"] == "rejected"

    fresh = _upload(c, _jpeg(seed=7)).json()["upload_ref"]
    reg = _register(c, fresh, "photo-reg-0004", barcode="8802222222220")["result"]["registration"]
    assert reg["status"] != "rejected"


def test_demo_server_without_photo_store_keeps_old_behaviour():
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False)) as c:
        assert c.get("/").json()["photos"] is False
        assert _upload(c, _jpeg()).status_code == 404
        assert "result" in _register(c, "upl_ANYTHING01", "photo-reg-0005")


def test_dir_store_refuses_paths_outside_root(tmp_path):
    with pytest.raises(ValueError):
        photos.DirPhotoStore(tmp_path).put("../escape.jpg", b"x")


def test_add_barcode_number_without_photo(setup):
    gw, _, c = setup
    ref = _upload(c, _jpeg(seed=5)).json()["upload_ref"]
    reg = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.create",
                               "params": {"images": [{"upload_ref": ref, "kind": "front"}],
                                          "idempotency_key": "photo-reg-0006"}}).json()["result"]["registration"]
    assert reg["status"] == "pending_review"  # 바코드는 선택: 앞면만이면 사람 검수
    rpc = lambda images, key: c.post("/rpc", json={"jsonrpc": "2.0", "id": 2, "method": "registration.addPhotos", "params": {
        "registration_id": reg["registration_id"], "images": images, "barcode": "8801234567897",
        "idempotency_key": key}}).json()
    assert rpc([{"upload_ref": "upl_FAKE", "kind": "barcode"}], "photo-add-0001")["error"]["data"]["reason"] == "INVALID_REQUEST"
    r = rpc([], "photo-add-0002")["result"]["registration"]
    assert r["status"] == "pending_review"  # 나중에 바코드를 더하면 바로 다시 판정 (바코드 DB에 없는 번호라 검수)
    assert gw.registrations[r["registration_id"]]["barcode"] == "8801234567897"


def test_withdraw_deletes_photo_files(setup):
    """탈퇴하면 그 사용자가 올린 사진 파일을 저장소에서 지운다. 중복 탐지용 지문(phash)은 남는다."""
    import time
    from aip_demo import auth
    gw, store, c = setup
    uid = auth.sign_in(gw, auth.Identity("google", "photo-withdraw"))
    store.put("photos/x/mine.jpg", b"jpeg")
    store.put("photos/x/other.jpg", b"jpeg")
    gw.photo_received(uid, "photos/x/mine.jpg", "ffff0000ffff0000", 10, 10, upload_ref="upl_MINE")
    gw.photo_received(gw.user_id, "photos/x/other.jpg", "0000ffff0000ffff", 10, 10, upload_ref="upl_OTHER")
    auth.withdraw(gw, uid, "test")
    c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.list", "params": {}})
    for _ in range(50):
        if not (store.root / "photos/x/mine.jpg").exists():
            break
        time.sleep(0.02)
    assert not (store.root / "photos/x/mine.jpg").exists()
    assert (store.root / "photos/x/other.jpg").exists()
    assert "key" not in gw.uploads["upl_MINE"] and gw.uploads["upl_MINE"]["phash"]
    assert gw.photo_trash == []


def test_operator_can_view_uploaded_photo(setup):
    gw, _, c = setup
    ref = _upload(c, _jpeg(seed=21)).json()["upload_ref"]
    assert c.get(f"/admin/photo/{ref}").status_code == 401
    r = c.get(f"/admin/photo/{ref}", headers={"Authorization": "Bearer demo-op-alice"})
    assert r.status_code == 200 and r.headers["content-type"] == "image/jpeg" and r.content[:2] == b"\xff\xd8"
    assert c.get("/admin/photo/upl_NONE0001", headers={"Authorization": "Bearer demo-op-alice"}).status_code == 404


def _shot(seed: int, at, offset: str | None = "+09:00") -> bytes:
    """카메라 사진처럼 촬영 시각(EXIF DateTimeOriginal)이 든 JPEG."""
    img = Image.open(io.BytesIO(_jpeg(seed, size=(200, 150))))
    exif = Image.Exif()
    exif[0x010F] = "PhoneMaker"
    sub = exif.get_ifd(0x8769)
    sub[36867] = at.strftime("%Y:%m:%d %H:%M:%S")
    if offset:
        sub[36881] = offset
    out = io.BytesIO()
    img.save(out, "JPEG", exif=exif)
    return out.getvalue()


def _assist(c, ref: str, key: str, barcode: str):
    return c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "registration.create",
                                "params": {"images": [{"upload_ref": ref, "kind": "front", "source": "assist"}],
                                           "barcode": barcode, "idempotency_key": key}}).json()


def test_assist_album_takes_only_fresh_camera_photos(setup):
    """찍기 도움(앨범): 찍은 지 5분(관제 설정) 안의 카메라 사진만. 스크린숏·오래된 사진은 PHOTO_NOT_RECENT."""
    from datetime import timedelta, timezone
    gw, _, c = setup
    kst = timezone(timedelta(hours=9))
    now = gw.clock.now().astimezone(kst).replace(tzinfo=None)
    fresh = _upload(c, _shot(3, now - timedelta(minutes=2))).json()["upload_ref"]
    assert gw.uploads[fresh]["taken_at"] is not None
    ok = _assist(c, fresh, "ast-fresh-0001", "8801234567897")
    assert ok["result"]["registration"]["status"] == "pending_review", ok
    old = _upload(c, _shot(4, now - timedelta(minutes=30))).json()["upload_ref"]
    err = _assist(c, old, "ast-old-0001", "8804444555566")["error"]["data"]
    assert err["reason"] == "PHOTO_NOT_RECENT" and "5분" in err["message"]
    shot = _upload(c, _jpeg(5, size=(200, 150))).json()["upload_ref"]  # EXIF 없음 = 스크린숏·인터넷 이미지
    err = _assist(c, shot, "ast-none-0001", "8805555666677")["error"]["data"]
    assert err["reason"] == "PHOTO_NOT_RECENT" and "카메라로 찍은 사진" in err["message"]
    # 사진에 시간대가 없으면 앱이 보낸 기기 시간대를 쓴다 (베트남 +7 시간)
    vn = gw.clock.now().astimezone(timezone(timedelta(hours=7))).replace(tzinfo=None)
    r = c.post("/upload", content=_shot(6, vn - timedelta(minutes=1), offset=None),
               headers={"content-type": "image/jpeg", "x-tz-offset": "420"}).json()["upload_ref"]
    assert _assist(c, r, "ast-tz-0001", "8802222333344")["result"]["registration"]["status"] == "pending_review"
    # 일반 카메라 등록은 그대로 (EXIF 없어도)
    assert "result" in _register(c, shot, "cam-0001", "8809999888877")
