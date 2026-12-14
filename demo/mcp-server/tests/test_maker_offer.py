"""입점 제안 보내기: 자동 작성 → 운영자 클릭 → 열림·가입·판매 따라가기, 수신 거부, 다시 보내기 규칙."""
import pytest
from starlette.testclient import TestClient

from aip_demo import accounts, mailer, maker_offer, schemas, seller_signup
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

from test_seller_signup import T0, rpc, signup

DAY = 86400
GROUP = "company:예시화장품"


@pytest.fixture
def clock(monkeypatch):
    now = {"t": T0}
    for m in (accounts, seller_signup, maker_offer):
        monkeypatch.setattr(m, "NOW", lambda: now["t"])
    monkeypatch.delenv("AIP_MAIL_FROM", raising=False)
    monkeypatch.delenv("NTS_SERVICE_KEY", raising=False)
    monkeypatch.delenv("AIP_OFFER_AD_LABEL", raising=False)
    monkeypatch.setenv("AIP_SELLER_ORIGIN", "https://seller.example")
    return now


@pytest.fixture
def outbox(monkeypatch):
    sent = []
    monkeypatch.setattr(mailer, "send", lambda to, subject, body: sent.append((to, subject, body)))
    return sent


@pytest.fixture
def client(clock, outbox):
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False, maker_resolver=False)) as c:
        yield gw, c


def admin(c, method, params=None, op="demo-op-alice"):
    st, res = rpc(c, "/admin/rpc", op, method, params)
    if "result" in res:
        assert not schemas.errors_def("admin", method, res["result"]), schemas.errors_def("admin", method, res["result"])
    return st, res


def confirm(c, contact="입점 문의 Partner@Yesi.example / 고객센터 080-123-4567"):
    st, res = admin(c, "admin.maker.confirm", {"group_key": "prefix:8801234", "company": "(주)예시화장품",
                                               "role": "brand_owner", "reason": "라벨 확인", "contact": contact,
                                               "idempotency_key": "key-mk-0001"})
    assert st == 200, res


def send(c, key, channel="email", to="partner@yesi.example", op="demo-op-alice"):
    return admin(c, "admin.maker.offer.send", {"group_key": GROUP, "channel": channel, "to": to,
                                               "idempotency_key": key}, op)


def test_preview_is_written_from_counts_only(client):
    gw, c = client
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": "prefix:8801234"})
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"  # 확정 전엔 못 씀
    confirm(c)
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": GROUP})
    p = res["result"]
    assert p["emails"] == ["partner@yesi.example"] and p["phones"] == ["080-123-4567"]
    assert p["subject"].startswith("(광고) [nod.] (주)예시화장품")
    assert "1가구" in p["body"] and "수신 거부" in p["body"] and "109-87-02378" in p["body"]
    assert "usr_" not in p["body"] and "user" not in p["body"]
    assert p["can_send"] and p["history"] == [] and p["mail_ready"]


def test_send_track_open_join_and_sell(client, outbox, clock):
    gw, c = client
    confirm(c)
    st, res = send(c, "key-of-0001", op="demo-op-viewer")
    assert res["error"]["data"]["reason"] == "PERMISSION_DENIED"
    st, res = send(c, "key-of-0002")
    assert st == 200, res
    o = res["result"]["offer"]
    assert o["stage"] == "sent" and o["attempt"] == 1 and "invite_url" not in res["result"]
    (to, subject, body), = outbox
    assert to == "partner@yesi.example" and subject.startswith("(광고)")
    inv = body.split("invite=")[1].split()[0]
    optout = body.split("/offer/optout?t=")[1].split()[0]
    assert gw.admin_audit[-1]["action"] == "maker.offer.send"
    # 같은 키로 다시 눌러도 메일은 한 번
    send(c, "key-of-0002")
    assert len(outbox) == 1
    # 링크를 열면 "열림"
    assert c.post("/auth/seller/invite", json={"invite": inv}).status_code == 200
    st, res = admin(c, "admin.maker.offer.list")
    assert res["result"]["items"][0]["stage"] == "opened" and res["result"]["this_month"]["opened"] == 1
    # 열린 뒤엔 다시 보낼 수 없음
    st, res = send(c, "key-of-0003")
    assert res["error"]["data"]["reason"] == "CONFLICT"
    # 가입 → 관제 확인 → 판매
    _, _, done = signup(c, inv=inv)
    st, res = admin(c, "admin.maker.offer.list")
    item = res["result"]["items"][0]
    assert item["stage"] == "joined" and item["seller_status"] == "pending_review"
    admin(c, "admin.seller.approve", {"seller_id": item["seller_id"], "reason": "등록증 확인",
                                      "idempotency_key": "key-ap-0001"})
    st, res = admin(c, "admin.maker.offer.list", {"stage": "selling"})
    assert len(res["result"]["items"]) == 1 and res["result"]["this_month"]["selling"] == 1
    # 31일이 지나도 기록은 남는다
    clock["t"] += 31 * DAY
    st, res = admin(c, "admin.maker.offer.list")
    assert res["result"]["items"][0]["stage"] == "selling"
    assert optout  # (수신 거부는 아래 시험)


def test_resend_after_7_days_only_twice(client, outbox, clock):
    gw, c = client
    confirm(c)
    send(c, "key-of-0101")
    st, res = send(c, "key-of-0102")
    assert res["error"]["data"]["reason"] == "CONFLICT" and "7일" in str(res["error"])
    clock["t"] += 7 * DAY
    st, res = send(c, "key-of-0103")
    assert st == 200 and res["result"]["offer"]["attempt"] == 2
    clock["t"] += 8 * DAY
    st, res = send(c, "key-of-0104")
    assert res["error"]["data"]["reason"] == "CONFLICT" and "2번" in str(res["error"])
    clock["t"] += 30 * DAY  # 링크가 모두 닫히면 새로 보낼 수 있다
    st, res = send(c, "key-of-0105")
    assert st == 200 and res["result"]["offer"]["attempt"] == 1
    assert len(outbox) == 3


def test_optout_blocks_company_and_closes_link(client, outbox):
    gw, c = client
    confirm(c)
    send(c, "key-of-0201")
    body = outbox[0][2]
    inv = body.split("invite=")[1].split()[0]
    t = body.split("/offer/optout?t=")[1].split()[0]
    r = c.get(f"/offer/optout?t={t}")  # 보기만 해서는 거부되지 않는다(메일 보안 검사기)
    assert r.status_code == 200 and "수신 거부" in r.text and r.headers["x-frame-options"] == "DENY"
    assert gw.offer_optouts == {}
    r = c.post("/offer/optout", data={"t": t})
    assert r.status_code == 200 and "다시 보내지 않습니다" in r.text
    assert c.post("/auth/seller/invite", json={"invite": inv}).status_code == 404
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": GROUP})
    assert not res["result"]["can_send"] and "수신 거부" in res["result"]["blocked_reason"]
    assert res["result"]["history"][0]["stage"] == "opted_out"
    st, res = send(c, "key-of-0202", to="ceo@yesi.example")
    assert res["error"]["data"]["reason"] == "CONFLICT"
    assert c.get("/offer/optout?t=nod_oo_nope").status_code == 404


def test_manual_channel_returns_script_and_link(client, outbox):
    gw, c = client
    confirm(c, contact="고객센터 080-123-4567")
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": GROUP})
    assert res["result"]["emails"] == []
    st, res = send(c, "key-of-0301", channel="email", to=None)
    assert res["error"]["data"]["reason"] == "INVALID_REQUEST"
    st, res = send(c, "key-of-0302", channel="manual", to="080-123-4567")
    assert st == 200, res
    r = res["result"]
    assert r["invite_url"].startswith("https://seller.example/?invite=nod_inv_")
    assert r["invite_url"] in r["sms"] and "(주)예시화장품" in r["call_script"]
    assert r["offer"]["channel"] == "manual" and outbox == []


def test_ad_label_off_and_deployed_without_mail(client, monkeypatch):
    gw, c = client
    confirm(c)
    monkeypatch.setenv("AIP_OFFER_AD_LABEL", "0")
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": GROUP})
    assert res["result"]["subject"].startswith("[nod.]") and not res["result"]["ad_label"]
    monkeypatch.setenv("AIP_PUBLIC_API", "https://api.example")
    st, res = admin(c, "admin.maker.offer.preview", {"group_key": GROUP})
    assert not res["result"]["mail_ready"]
    st, res = send(c, "key-of-0401")
    assert res["error"]["data"]["reason"] == "MAIL_NOT_CONFIGURED"
