"""로그인: 제공자 코드 흐름, 1회용 코드 교환, 한 번호 한 계정, 문자 인증, 사용자별 데이터 분리."""
import base64
import json
import urllib.parse

import pytest
from starlette.testclient import TestClient

from aip_demo import auth, seed
from aip_demo.gateway import Gateway
from aip_demo.rpc_http import build_app

APP = "https://app.noddot.app/"


def _jwt(payload: dict) -> str:
    enc = lambda d: base64.urlsafe_b64encode(json.dumps(d).encode()).rstrip(b"=").decode()
    return f"{enc({'alg': 'none'})}.{enc(payload)}.sig"


class FakeProviders:
    """제공자 HTTP를 흉내. code마다 돌려줄 사용자를 정해 둔다."""

    def __init__(self):
        self.users: dict[str, dict] = {}
        self.calls: list[tuple] = []

    def __call__(self, method, url, data=None, headers=None):
        self.calls.append((method, url, data))
        if url.endswith("/oauth/token") and "kakao" in url:
            return {"access_token": "kakao:" + data["code"]}
        if "kapi.kakao.com" in url:
            u = self.users[headers["authorization"].split(":", 1)[1]]
            return {"id": u["id"], "kakao_account": {"phone_number": u.get("phone"), "profile": {"nickname": "카카오님"}}}
        if "nid.naver.com/oauth2.0/token" in url:
            return {"access_token": "naver:" + data["code"]}
        if "openapi.naver.com" in url:
            u = self.users[headers["authorization"].split(":", 1)[1]]
            return {"response": {"id": u["id"], "mobile_e164": u.get("phone"), "name": "네이버님"}}
        if "oauth2.googleapis.com" in url:
            return {"id_token": _jwt({"sub": self.users[data["code"]]["id"], "name": "구글님"})}
        raise AssertionError(url)


@pytest.fixture
def env(monkeypatch):
    for k, v in {"KAKAO_REST_KEY": "k", "KAKAO_CLIENT_SECRET": "ks", "NAVER_CLIENT_ID": "n", "NAVER_CLIENT_SECRET": "ns",
                 "GOOGLE_CLIENT_ID": "g", "GOOGLE_CLIENT_SECRET": "gs", "AIP_PUBLIC_API": "https://api.noddot.app",
                 "AIP_APP_ORIGINS": "https://app.noddot.app", "AIP_USER_AUTH": "required"}.items():
        monkeypatch.setenv(k, v)
    fake = FakeProviders()
    monkeypatch.setattr(auth, "HTTP", fake)
    auth.DEV_OUTBOX.clear()
    gw = Gateway()
    with TestClient(build_app(gw, store=False, photo_store=False), follow_redirects=False) as c:
        yield gw, c, fake


def login(c, fake, provider, code, user) -> dict:
    fake.users[code] = user
    r = c.get(f"/auth/{provider}/start", params={"redirect": APP})
    assert r.status_code == 302, r.text
    state = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)["state"][0]
    r = c.get(f"/auth/{provider}/callback", params={"code": code, "state": state})
    assert r.status_code == 303
    q = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)
    assert r.headers["location"].startswith(APP)
    assert "login_code" in q, q
    r = c.post("/auth/exchange", json={"login_code": q["login_code"][0]}, headers={"x-device-id": "dev_TEST"})
    assert r.status_code == 200, r.text
    return r.json()


def rpc(c, token, method, params=None):
    h = {"authorization": f"Bearer {token}"} if token else {}
    return c.post("/rpc", json={"jsonrpc": "2.0", "id": 1, "method": method, "params": params or {}}, headers=h)


def register(c, token, key, barcode="8801234567897"):
    return rpc(c, token, "registration.create", {"images": [{"upload_ref": f"upl_{key}", "kind": "front"}],
                                                  "barcode": barcode, "idempotency_key": key}).json()


def test_login_required_on_real_server(env):
    _, c, _ = env
    assert rpc(c, None, "registration.list").status_code == 401
    assert rpc(c, "wrong-token", "registration.list").status_code == 401
    assert c.get("/").json()["login_required"] is True


def test_kakao_login_with_phone_can_register_and_sees_only_own_data(env):
    gw, c, fake = env
    s = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})
    assert s["user"]["phone_verified"] is True and s["user"]["phone_last4"] == "5678"
    tok = s["token"]
    assert rpc(c, tok, "auth.me").json()["result"]["user"]["providers"] == ["kakao"]
    assert rpc(c, tok, "registration.list").json()["result"]["registrations"] == []  # 데모 사용자 것은 안 보임
    assert rpc(c, tok, "reorder.list").json()["result"]["items"] == []
    assert rpc(c, tok, "confirmation.list").json()["result"]["confirmations"] == []
    reg = register(c, tok, "kakao-reg-0001")["result"]["registration"]
    assert [r["registration_id"] for r in rpc(c, tok, "registration.list").json()["result"]["registrations"]] == [reg["registration_id"]]
    assert gw.users[s["user"]["user_id"]]["device_id"] == "dev_TEST"
    # 요청이 끝나면 에이전트·데모 기준 사용자로 돌아온다
    assert gw.user_id == seed.USER_ID
    # 번호 원문은 저장하지 않는다
    assert "01012345678" not in json.dumps(gw.users[s["user"]["user_id"]], default=str)


def test_same_phone_on_naver_joins_the_same_account(env):
    _, c, fake = env
    a = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})
    b = login(c, fake, "naver", "n1", {"id": "naverid", "phone": "+821012345678"})
    assert a["user"]["user_id"] == b["user"]["user_id"]
    assert b["user"]["providers"] == ["kakao", "naver"]


def test_google_user_needs_sms_before_registering(env):
    gw, c, fake = env
    s = login(c, fake, "google", "g1", {"id": "gsub"})
    tok = s["token"]
    assert s["user"]["phone_verified"] is False
    err = register(c, tok, "google-reg-0001")["error"]["data"]
    assert err["reason"] == "PERMISSION_DENIED" and "휴대폰" in err["message"]
    assert "result" in rpc(c, tok, "auth.phone.start", {"phone": "010-9999-8888"}).json()
    code = auth.DEV_OUTBOX[-1][1].split("인증번호 ")[1][:6]
    bad = rpc(c, tok, "auth.phone.verify", {"code": "000000" if code != "000000" else "111111"}).json()
    assert bad["error"]["data"]["reason"] == "INVALID_REQUEST"
    ok = rpc(c, tok, "auth.phone.verify", {"code": code}).json()["result"]
    assert ok["user"]["phone_verified"] is True
    assert "result" in register(c, tok, "google-reg-0002")


def test_sms_number_of_existing_account_logs_into_that_account(env):
    """웹에서 카카오로 가입·문자 확인 → 앱에서 새 계정이 생겨도, 같은 번호를 문자로 확인하면 원래 계정으로 들어간다."""
    gw, c, fake = env
    first = login(c, fake, "kakao", "c1", {"id": 111})
    t1, uid = first["token"], first["user"]["user_id"]
    assert "result" in rpc(c, t1, "auth.phone.start", {"phone": "010-1234-5678"}).json()
    code = auth.DEV_OUTBOX[-1][1].split("인증번호 ")[1][:6]
    assert rpc(c, t1, "auth.phone.verify", {"code": code}).json()["result"]["user"]["phone_verified"]
    assert "result" in register(c, t1, "web-reg-0001")

    gw.identities.pop("kakao:111")  # 어떤 이유로든 카카오 연결이 이 계정을 못 찾는 경우
    g = login(c, fake, "kakao", "c2", {"id": 111})
    assert g["user"]["user_id"] != uid and not g["user"]["phone_verified"]
    assert "result" in rpc(c, g["token"], "auth.phone.start", {"phone": "01012345678"}).json()
    code = auth.DEV_OUTBOX[-1][1].split("인증번호 ")[1][:6]
    r = rpc(c, g["token"], "auth.phone.verify", {"code": code}).json()["result"]
    assert r["merged"] is True and r["user"]["user_id"] == uid and r["user"]["phone_verified"]
    me = rpc(c, g["token"], "auth.me").json()["result"]["user"]  # 앱의 토큰이 원래 계정을 가리킨다
    assert me["user_id"] == uid
    assert gw.identities["kakao:111"] == uid
    assert len(rpc(c, g["token"], "registration.list").json()["result"]["registrations"]) >= 1
    # 다음 로그인은 바로 원래 계정
    assert login(c, fake, "kakao", "c3", {"id": 111})["user"]["user_id"] == uid
    # 구글로 들어와 같은 번호를 확인해도 같은 계정 (로그인 방법이 늘어남)
    gg = login(c, fake, "google", "g1", {"id": "gsub"})
    rpc(c, gg["token"], "auth.phone.start", {"phone": "01012345678"})
    code = auth.DEV_OUTBOX[-1][1].split("인증번호 ")[1][:6]
    assert rpc(c, gg["token"], "auth.phone.verify", {"code": code}).json()["result"]["user"]["user_id"] == uid
    assert set(gw.users[uid]["providers"]) == {"kakao", "google"}


def test_sms_number_of_suspended_account_is_refused(env):
    gw, c, fake = env
    a = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})
    gw.users[a["user"]["user_id"]]["status"] = "suspended"
    g = login(c, fake, "google", "g1", {"id": "gsub"})["token"]
    err = rpc(c, g, "auth.phone.start", {"phone": "01012345678"}).json()["error"]["data"]
    assert err["reason"] == "ACCOUNT_SUSPENDED"


def test_sms_send_limit(env):
    _, c, fake = env
    g = login(c, fake, "google", "g1", {"id": "gsub"})["token"]
    for _ in range(auth.OTP_SENDS_PER_HOUR):
        assert "result" in rpc(c, g, "auth.phone.start", {"phone": "01055556666"}).json()
    assert rpc(c, g, "auth.phone.start", {"phone": "01055556666"}).json()["error"]["data"]["reason"] == "RATE_LIMITED"


def test_login_code_is_single_use_and_state_is_checked(env):
    _, c, fake = env
    fake.users["c9"] = {"id": 9, "phone": "+82 10-1111-2222"}
    r = c.get("/auth/kakao/start", params={"redirect": APP})
    state = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)["state"][0]
    assert c.get("/auth/naver/callback", params={"code": "c9", "state": state}).status_code == 400  # 다른 제공자
    assert c.get("/auth/kakao/callback", params={"code": "c9", "state": state + "x"}).status_code == 400
    loc = c.get("/auth/kakao/callback", params={"code": "c9", "state": state}).headers["location"]
    code = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)["login_code"][0]
    assert c.post("/auth/exchange", json={"login_code": code}).status_code == 200
    assert c.post("/auth/exchange", json={"login_code": code}).status_code == 400


def test_redirect_must_be_allowed_app(env):
    _, c, _ = env
    assert c.get("/auth/kakao/start", params={"redirect": "https://evil.example/"}).status_code == 400
    assert c.get("/auth/apple/start", params={"redirect": APP}).status_code == 404  # 설정 안 된 제공자
    assert [p["id"] for p in c.get("/auth/providers").json()["providers"]] == ["kakao", "naver", "google"]


def test_cancelled_login_goes_back_with_error(env):
    _, c, _ = env
    r = c.get("/auth/kakao/start", params={"redirect": APP})
    state = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)["state"][0]
    loc = c.get("/auth/kakao/callback", params={"error": "access_denied", "state": state}).headers["location"]
    assert "login_error" in loc


def test_suspended_user_token_stops_working(env):
    gw, c, fake = env
    s = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})
    gw.users[s["user"]["user_id"]]["status"] = "suspended"
    assert rpc(c, s["token"], "registration.list").status_code == 401


def test_logout(env):
    _, c, fake = env
    tok = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})["token"]
    assert rpc(c, tok, "auth.logout").json()["result"]["ok"] is True
    assert rpc(c, tok, "registration.list").status_code == 401


def test_demo_server_without_login_still_works(monkeypatch):
    monkeypatch.delenv("AIP_USER_AUTH", raising=False)
    with TestClient(build_app(Gateway(), store=False, photo_store=False)) as c:
        assert rpc(c, None, "registration.list").status_code == 200


def test_normalize_phone():
    assert auth.normalize_phone("+82 10-1234-5678") == "01012345678"
    assert auth.normalize_phone("010-123-4567") == "0101234567"
    assert auth.normalize_phone("+1 415 555 0100") is None


def test_apple_client_secret_is_es256_jwt(monkeypatch):
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    key = ec.generate_private_key(ec.SECP256R1())
    pem = key.private_bytes(serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
                            serialization.NoEncryption()).decode()
    for k, v in {"APPLE_TEAM_ID": "TEAM", "APPLE_KEY_ID": "KID", "APPLE_SERVICES_ID": "app.noddot.signin",
                 "APPLE_PRIVATE_KEY": pem}.items():
        monkeypatch.setenv(k, v)
    tok = auth.apple_client_secret(now=1_700_000_000)
    head, payload = (json.loads(base64.urlsafe_b64decode(p + "==")) for p in tok.split(".")[:2])
    assert head == {"alg": "ES256", "kid": "KID"}
    assert payload["iss"] == "TEAM" and payload["sub"] == "app.noddot.signin"
    from cryptography.hazmat.primitives import hashes
    from cryptography.hazmat.primitives.asymmetric.utils import encode_dss_signature
    sig = base64.urlsafe_b64decode(tok.split(".")[2] + "==")
    der = encode_dss_signature(int.from_bytes(sig[:32], "big"), int.from_bytes(sig[32:], "big"))
    key.public_key().verify(der, ".".join(tok.split(".")[:2]).encode(), ec.ECDSA(hashes.SHA256()))


def test_policy_readable_before_login(env):
    _, c, _ = env
    assert c.get("/policy").json()["operational"]["reward"]["first_registration"]["amount"] > 0


def test_apple_pem_accepts_any_paste_shape():
    from cryptography.hazmat.primitives import serialization
    from cryptography.hazmat.primitives.asymmetric import ec
    pem = ec.generate_private_key(ec.SECP256R1()).private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8, serialization.NoEncryption()).decode()
    body = "".join(pem.strip().splitlines()[1:-1])
    for raw in (pem, pem.replace("\n", "\\n"), pem.replace("\n", ""), pem.replace("\n", " "), body):
        serialization.load_pem_private_key(auth.apple_pem(raw), password=None)


def test_review_phone_skips_sms_and_allows_many_accounts(env, monkeypatch):
    """앱 심사원은 한국 문자를 못 받는다: 심사용 번호는 정해 둔 번호로 통과, 여러 계정 가능."""
    gw, c, fake = env
    monkeypatch.setenv("AIP_REVIEW_PHONE", "010-0000-1234")
    monkeypatch.setenv("AIP_REVIEW_CODE", "246810")
    for code in ("r1", "r2"):
        tok = login(c, fake, "google", code, {"id": f"review-{code}"})["token"]
        before = len(auth.DEV_OUTBOX)
        assert "result" in rpc(c, tok, "auth.phone.start", {"phone": "01000001234"}).json()
        assert len(auth.DEV_OUTBOX) == before  # 문자 안 보냄
        ok = rpc(c, tok, "auth.phone.verify", {"code": "246810"}).json()["result"]
        assert ok["user"]["phone_verified"] is True
    assert sum(1 for u in gw.users.values() if u.get("review_account")) == 2
    monkeypatch.delenv("AIP_REVIEW_CODE")  # 심사 끝나고 지우면 보통 번호처럼 문자를 보낸다
    tok = login(c, fake, "google", "r3", {"id": "review-r3"})["token"]
    assert "result" in rpc(c, tok, "auth.phone.start", {"phone": "01000001234"}).json()
    assert len(auth.DEV_OUTBOX) == before + 1


def test_suspended_login_goes_back_with_reason(env):
    gw, c, fake = env
    s = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})
    gw.users[s["user"]["user_id"]]["status"] = "suspended"
    r = c.get("/auth/kakao/start", params={"redirect": APP})
    state = urllib.parse.parse_qs(urllib.parse.urlparse(r.headers["location"]).query)["state"][0]
    fake.users["c2"] = {"id": 111, "phone": "+82 10-1234-5678"}
    loc = c.get("/auth/kakao/callback", params={"code": "c2", "state": state}).headers["location"]
    q = urllib.parse.parse_qs(urllib.parse.urlparse(loc).query)
    assert q["login_reason"] == ["ACCOUNT_SUSPENDED"] and "login_code" not in q


def test_solapi_sender_signs_and_sends(monkeypatch):
    import hashlib, hmac, io, re as _re
    monkeypatch.setenv("SOLAPI_API_KEY", "KEY1")
    monkeypatch.setenv("SOLAPI_API_SECRET", "SEC1")
    monkeypatch.setenv("SOLAPI_SEND_NO", "010-1234-5678")
    seen = {}

    class R(io.BytesIO):
        def __enter__(self): return self
        def __exit__(self, *a): return False

    def fake(req, timeout=0):
        seen["url"], seen["auth"], seen["body"] = req.full_url, req.headers["Authorization"], json.loads(req.data)
        return R(json.dumps(seen.get("res", {"groupInfo": {}, "failedMessageList": []})).encode())

    monkeypatch.setattr(auth.urllib.request, "urlopen", fake)
    send = auth.sms_sender_from_env()
    send("01099998888", "[nod.] 인증번호 123456")
    assert seen["url"] == "https://api.solapi.com/messages/v4/send-many/detail"
    assert seen["body"] == {"messages": [{"to": "01099998888", "from": "01012345678", "text": "[nod.] 인증번호 123456"}]}
    m = _re.fullmatch(r"HMAC-SHA256 ApiKey=KEY1, Date=(\S+), salt=(\w+), signature=(\w+)", seen["auth"])
    assert m and m[3] == hmac.new(b"SEC1", (m[1] + m[2]).encode(), hashlib.sha256).hexdigest()
    seen["res"] = {"failedMessageList": [{"statusCode": "1062"}]}
    with pytest.raises(auth.GatewayError):
        send("01099998888", "x")


def test_new_user_tabs_load_without_errors(env):
    """새로 가입한 사용자: 내 정보(결제 한도)·재구매·리워드·알림함 등 읽기 화면이 오류 없이 열린다."""
    _, c, fake = env
    tok = login(c, fake, "kakao", "new1", {"id": 777})["token"]
    m = rpc(c, tok, "mandate.get", {}).json()["result"]["mandate"]
    assert m["status"] == "active" and m["per_order"]["amount"] == 0 and m["allowed_categories"] == []
    # 앱(rpc_gateway.dart)이 인자 없이 부르는 읽기 메서드 전부
    reads = ["auth.agents.list", "auth.me", "confirmation.list", "family.list", "invite.get", "mandate.get",
             "notify.inbox.list", "notify.prefs.get", "profile.region.get", "registration.list", "reorder.list",
             "reward.ledger"]
    failed = {}
    for meth in reads:
        r = rpc(c, tok, meth, {}).json()
        err = (r.get("error") or {}).get("data") or {}
        if err:
            failed[meth] = err
    assert not failed, failed


def test_new_account_needs_signup_consent_once(env):
    """첫 화면 '이미 회원이에요'로 동의 없이 로그인한 새 계정: 앱이 가입 동의를 받고 auth.consent로 남긴다."""
    gw, c, fake = env
    s = login(c, fake, "kakao", "cc1", {"id": 501, "phone": "+82 10-5555-0501"})
    assert s["user"]["consent_needed"] is True
    tok = s["token"]
    r = rpc(c, tok, "auth.consent").json()["result"]["user"]
    assert r["consent_needed"] is False
    first = gw.users[r["user_id"]]["signup_consent_at"]
    assert first is not None
    rpc(c, tok, "auth.consent")  # 두 번 불러도 처음 시각 유지
    assert gw.users[r["user_id"]]["signup_consent_at"] == first
    # 같은 사람이 다시 로그인하면 더 묻지 않는다
    assert login(c, fake, "kakao", "cc2", {"id": 501, "phone": "+82 10-5555-0501"})["user"]["consent_needed"] is False


def test_old_accounts_without_consent_field_are_not_asked(env):
    gw, c, fake = env
    s = login(c, fake, "kakao", "cc3", {"id": 502, "phone": "+82 10-5555-0502"})
    gw.users[s["user"]["user_id"]].pop("signup_consent_at")  # 이 기능 전에 가입한 계정
    assert rpc(c, s["token"], "auth.me").json()["result"]["user"]["consent_needed"] is False


def test_session_extends_while_used_and_expires_after_30_idle_days(env):
    gw, c, fake = env
    tok = login(c, fake, "kakao", "c1", {"id": 111, "phone": "+82 10-1234-5678"})["token"]
    for _ in range(3):  # 25일마다 쓰면 75일이 지나도 로그인 유지
        gw.clock.advance(25 * 86400)
        assert rpc(c, tok, "registration.list").status_code == 200
    gw.clock.advance(31 * 86400)  # 31일 안 쓰면 만료
    assert rpc(c, tok, "registration.list").status_code == 401
