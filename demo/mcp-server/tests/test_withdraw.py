"""탈퇴와 카카오 연결 끊기 알림 (예전 방식 어드민 키 + 웹훅 SET)."""
import threading
import time

import jwt
import pytest
from cryptography.hazmat.primitives.asymmetric import rsa

from aip_demo import auth

from test_auth import env, login, register, rpc  # noqa: F401  (fixture 재사용)


def test_withdraw_needs_confirm_then_clears_account(env, monkeypatch):  # noqa: F811
    gw, c, fake = env
    called = threading.Event()
    seen = []
    monkeypatch.setattr(auth, "kakao_unlink_remote", lambda sid: (seen.append(sid), called.set()))
    s = login(c, fake, "kakao", "w1", {"id": 501, "phone": "+82 10-5555-0001"})
    tok, uid = s["token"], s["user"]["user_id"]
    assert "result" in register(c, tok, "withdraw-reg-01", barcode="8804444555566")
    assert any(e["user_id"] == uid and e["status"] == "pending" for e in gw.rewards)

    assert rpc(c, tok, "auth.withdraw").json()["error"]["data"]["reason"] == "INVALID_REQUEST"
    assert rpc(c, tok, "auth.withdraw", {"confirm": True}).json()["result"] == {"ok": True}
    assert called.wait(2) and seen == ["501"]  # 카카오 연결도 끊는다
    u = gw.users[uid]
    assert u["status"] == "withdrawn" and u["display"] is None and u["providers"] == []
    assert u["phone_hash"]  # 부정 재가입 방지용 해시만 남김
    assert all(e["status"] == "revoked" for e in gw.rewards if e["user_id"] == uid)
    assert rpc(c, tok, "registration.list").status_code == 401  # 세션 끊김

    # 같은 번호로 다시 가입하면 예전 계정에 다시 붙는다 (리워드는 회수된 채)
    s2 = login(c, fake, "naver", "w2", {"id": "nv501", "phone": "+82 10-5555-0001"})
    assert s2["user"]["user_id"] == uid and gw.users[uid]["status"] == "active"


def test_demo_user_cannot_withdraw(monkeypatch):
    from starlette.testclient import TestClient
    from aip_demo.gateway import Gateway
    from aip_demo.rpc_http import build_app
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        r = c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": "auth.withdraw", "params": {"confirm": True}})
    assert r.json()["error"]["data"]["reason"] == "INVALID_REQUEST"


def test_legacy_kakao_unlink_callback(env, monkeypatch):  # noqa: F811
    gw, c, fake = env
    monkeypatch.setenv("KAKAO_ADMIN_KEY", "admin-secret")
    only = login(c, fake, "kakao", "u1", {"id": 601, "phone": "+82 10-6000-0001"})["user"]["user_id"]
    both = login(c, fake, "kakao", "u2", {"id": 602, "phone": "+82 10-6000-0002"})["user"]["user_id"]
    login(c, fake, "naver", "u3", {"id": "nv602", "phone": "+82 10-6000-0002"})

    form = {"app_id": "1688113", "user_id": "601", "referrer_type": "UNLINK_FROM_APPS"}
    assert c.post("/auth/kakao/unlink", data=form, headers={"authorization": "KakaoAK wrong"}).status_code == 401
    assert c.post("/auth/kakao/unlink", data=form, headers={"authorization": "KakaoAK admin-secret"}).status_code == 200
    assert gw.users[only]["status"] == "withdrawn"  # 카카오가 유일한 로그인 방법 → 탈퇴

    r = c.get("/auth/kakao/unlink", params={**form, "user_id": "602"}, headers={"authorization": "KakaoAK admin-secret"})
    assert r.status_code == 200
    assert gw.users[both]["status"] == "active" and gw.users[both]["providers"] == ["naver"]  # 카카오만 뗌


class FakeJwks:
    def __init__(self, key):
        self.key = key

    def get_signing_key_from_jwt(self, token):
        return self


@pytest.fixture
def signer():
    priv = rsa.generate_private_key(public_exponent=65537, key_size=2048)

    def make(claims, key=priv, typ="secevent+jwt"):
        return jwt.encode(claims, key, algorithm="RS256", headers={"typ": typ, "kid": "k1"})
    return priv, make


def _set(sub, aud="k"):
    return {"iss": "https://kauth.kakao.com", "aud": aud, "iat": int(time.time()), "jti": "j1",
            "events": {"https://schemas.openid.net/secevent/oauth/event-type/user-unlinked":
                       {"subject": {"format": "opaque", "sub": sub}}}}


def test_kakao_webhook_set(env, signer, monkeypatch):  # noqa: F811
    gw, c, fake = env
    priv, make = signer
    monkeypatch.setattr(auth, "_jwks_client", FakeJwks(priv.public_key()))
    uid = login(c, fake, "kakao", "s1", {"id": 701, "phone": "+82 10-7000-0001"})["user"]["user_id"]
    hdr = {"content-type": "application/secevent+jwt"}

    other = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    assert c.post("/auth/kakao/unlink", content=make(_set("701"), key=other), headers=hdr).status_code == 400
    assert c.post("/auth/kakao/unlink", content=make(_set("701", aud="someone-else")), headers=hdr).status_code == 400
    assert c.post("/auth/kakao/unlink", content=make(_set("701"), typ="JWT"), headers=hdr).status_code == 400
    assert gw.users[uid]["status"] == "active"

    assert c.post("/auth/kakao/unlink", content=make(_set("701")), headers=hdr).status_code == 202
    assert gw.users[uid]["status"] == "withdrawn"
    # 모르는 사용자·다른 이벤트도 받기만 한다
    assert c.post("/auth/kakao/unlink", content=make(_set("999")), headers=hdr).status_code == 202


def test_withdraw_revokes_apple_token(env, monkeypatch):  # noqa: F811
    """애플 로그인 사용자는 탈퇴 때 애플 토큰도 회수한다 (앱스토어 규정)."""
    gw, c, fake = env
    revoked = []
    done = threading.Event()
    monkeypatch.setattr(auth, "apple_revoke", lambda t: (revoked.append(t), done.set()))
    s = login(c, fake, "kakao", "ap1", {"id": 701, "phone": "+82 10-7000-0001"})
    uid = s["user"]["user_id"]
    monkeypatch.setattr(auth, "kakao_unlink_remote", lambda sid: None)
    auth.sign_in(gw, auth.Identity("apple", "apple-sub-1", refresh_token="r-apple-1"))  # 다른 사용자
    auth.sign_in(gw, auth.Identity("apple", "apple-sub-2", phone="01070000001", refresh_token="r-apple-2"))
    assert gw.identities["apple:apple-sub-2"] == uid  # 같은 번호 → 같은 계정
    assert rpc(c, s["token"], "auth.withdraw", {"confirm": True}).json()["result"] == {"ok": True}
    assert done.wait(2) and revoked == ["r-apple-2"]
    assert "apple:apple-sub-2" not in gw.provider_tokens and "apple:apple-sub-1" in gw.provider_tokens


def test_app_redirect_allowed(env):  # noqa: F811
    assert auth.allowed_redirect("noddot://auth")
    assert not auth.allowed_redirect("noddot://evil")
    assert not auth.allowed_redirect("other://auth")
    gw, c, fake = env
    assert c.get("/auth/kakao/start", params={"redirect": "noddot://auth"}).status_code == 302


def _sms_verify(c, tok, phone):
    start = rpc(c, tok, "auth.phone.start", {"phone": phone}).json()
    if "error" in start:
        return start
    code = auth.DEV_OUTBOX[-1][1].split("인증번호 ")[1][:6]
    return rpc(c, tok, "auth.phone.verify", {"code": code}).json()


def test_rejoin_after_withdraw_with_sms(env, monkeypatch):  # noqa: F811
    """카카오(번호 안 줌)로 탈퇴 후 다시 가입: 문자 인증에서 막히지 않고 예전 계정에 다시 붙는다(첫 보너스 두 번 안 됨)."""
    gw, c, fake = env
    monkeypatch.setattr(auth, "kakao_unlink_remote", lambda sid: None)
    s = login(c, fake, "kakao", "rj1", {"id": 601})
    tok, uid = s["token"], s["user"]["user_id"]
    assert _sms_verify(c, tok, "01055550601")["result"]["user"]["phone_verified"]
    assert "result" in register(c, tok, "rejoin-reg-01", barcode="8804444555566")
    assert rpc(c, tok, "auth.withdraw", {"confirm": True}).json()["result"] == {"ok": True}

    s2 = login(c, fake, "kakao", "rj2", {"id": 601})
    tok2 = s2["token"]
    assert s2["user"]["user_id"] != uid and not s2["user"]["phone_verified"]  # 새 빈 계정으로 들어옴
    r = _sms_verify(c, tok2, "01055550601")
    assert r["result"]["user"]["user_id"] == uid and r["result"]["user"]["phone_verified"]
    assert gw.users[uid]["status"] == "active"
    me = rpc(c, tok2, "auth.me").json()["result"]["user"]
    assert me["user_id"] == uid and me["phone_last4"] == "0601"
    assert all(e["status"] == "revoked" for e in gw.rewards if e["user_id"] == uid)  # 예전 리워드는 회수된 채
    # 같은 번호를 문자로 확인한 다른 로그인도 새 계정이 아니라 이 계정으로 들어온다 (한 번호 한 계정)
    other = login(c, fake, "kakao", "rj3", {"id": 602})
    assert _sms_verify(c, other["token"], "01055550601")["result"]["user"]["user_id"] == uid


def test_withdraw_closes_pending_registrations(env, monkeypatch):  # noqa: F811
    gw, c, fake = env
    monkeypatch.setattr(auth, "kakao_unlink_remote", lambda sid: None)
    s = login(c, fake, "kakao", "wp1", {"id": 611, "phone": "+82 10-5555-0611"})
    tok, uid = s["token"], s["user"]["user_id"]
    r = register(c, tok, "withdraw-pend-01", barcode="8806666777788")["result"]["registration"]
    assert r["status"] == "pending_review"
    rpc(c, tok, "auth.withdraw", {"confirm": True})
    reg = gw.registrations[r["registration_id"]]
    assert reg["status"] == "rejected" and reg["rejection_reason"] == "account_withdrawn"
    assert gw._grant(uid, "claim_bonus", 1000) is None  # 탈퇴한 사람에게는 새로 쌓지 않는다


def test_withdrawn_phone_hash_purged_after_six_months(env, monkeypatch):  # noqa: F811
    from datetime import timedelta
    gw, c, fake = env
    monkeypatch.setattr(auth, "kakao_unlink_remote", lambda sid: None)
    s = login(c, fake, "kakao", "pp1", {"id": 621, "phone": "+82 10-5555-0621"})
    uid = s["user"]["user_id"]
    rpc(c, s["token"], "auth.withdraw", {"confirm": True})
    assert auth.purge_withdrawn_phones(gw) == 0  # 아직 6개월 안 됨
    gw.users[uid]["withdrawn_at"] -= timedelta(days=auth.PHONE_KEEP_DAYS + 1)
    assert auth.purge_withdrawn_phones(gw) == 1
    assert gw.users[uid]["phone_hash"] is None and uid not in gw.phone_index.values()
