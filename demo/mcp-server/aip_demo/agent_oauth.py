"""AI 비서 연결 (/mcp OAuth). 우리 서버가 인증 서버와 리소스 서버를 함께 맡는다.

MCP 인증 규격(2026-07-28판)을 따른다:
- 보호 리소스 메타데이터 `/.well-known/oauth-protected-resource/mcp` (RFC 9728)
- 인증 서버 메타데이터 `/.well-known/oauth-authorization-server` (RFC 8414)
- PKCE S256 필수, resource 지시자(RFC 8707)
- 클라이언트 등록: Client ID 메타데이터 문서(client_id가 https 주소) 기본, 예전 비서를 위해 동적 등록(/register)도

흐름: 비서가 /authorize → 우리 연결 화면(/oauth/consent) → 앱과 같은 소셜 로그인 → 맡길 일과 한도 → 연결
→ 인가 코드 → /token 에서 접근 토큰(1시간)·갱신 토큰(30일, 쓸 때마다 새로). 30일 쓰지 않으면 연결이 끊긴다.

비서는 사용자 이름으로 일하지만, 한도는 연결(grant)마다 따로 둔다(비서별 위임). 구매 확인 승인·한도 올리기·
리워드 출금은 비서 도구에 없다. 검색·상세·판매 조건 도구는 로그인 없이 쓸 수 있다(사용자 결정 2026-12-14).
켜기: 환경 AIP_AGENT_OAUTH=1, 또는 앱 로그인을 켠 서버(AIP_USER_AUTH=required).
"""
from __future__ import annotations

import contextvars
import html
import ipaddress
import json
import os
import secrets
import socket
import time
import urllib.parse
import urllib.request
from datetime import timedelta
from typing import Any

from mcp.server.auth.provider import (AccessToken, AuthorizationCode, AuthorizationParams,
                                      OAuthAuthorizationServerProvider, RefreshToken, TokenError)
from mcp.shared.auth import OAuthClientInformationFull

from . import accounts, auth
from .gateway import Gateway, GatewayError, invalid, new_id

SCOPE = "shop"
PUBLIC_TOOLS = frozenset({"catalog_search", "catalog_get", "offers_list"})
ACCESS_SECONDS = 3600
REFRESH_SECONDS = 30 * 86400
IDLE_SECONDS = 30 * 86400  # 30일 쓰지 않으면 끊김
CODE_SECONDS = 300
PENDING_SECONDS = 600
MAX_CLIENTS = 2000  # 동적 등록 남용 막기
CIMD_TTL = 86400
CIMD_MAX_BYTES = 64 * 1024

PER_ORDER_CHOICES = (10000, 30000, 50000, 100000)
MONTHLY_CHOICES = (50000, 100000, 300000, 500000)
BUTTON_NAMES = {"kakao": "카카오", "naver": "네이버", "apple": "Apple", "google": "Google"}
CATEGORY_NAMES = {"household": "생활용품", "health": "건강", "beauty": "뷰티", "appliance": "가전"}
DEFAULT_LIMITS = {"per_order": 30000, "monthly": 100000, "categories": ["household", "health"]}

# 비서(제3자)에게 주는 정보 중 사용자가 고르는 항목. 기본은 꺼짐(동의는 사용자가 직접 켠다).
# 주문을 처리하는 데 꼭 필요한 정보(이 비서가 한 주문의 상태·배송)는 연결 자체에 포함된다.
SHARE_ITEMS = {
    "reorder": ("내 집 제품과 재구매 주기", "등록한 제품 이름, 마지막 구매일, 주기, 떨어질 날, 자동 주문 여부"),
    "reviews": ("내가 쓴 사용기", "제품을 고른 이유, 아쉬운 점, 바뀌었으면 하는 점, 또 살지와 주기 (내 취향에 맞는 추천에만)"),
}
SHARE_PURPOSE = "떨어질 때에 맞춰 주문을 제안하거나, 내가 정한 한도 안에서 대신 주문"
NEVER_SHARED = "앱 사용 기록, 사진, 내 동네, 휴대폰 번호, 리워드 내역"


def share_of(g: dict) -> dict:
    """연결의 제공 항목. 이 기능 전에 맺은 연결은 그때 동의 화면에 '재구매 목록 보기'가 있었으므로 켜진 것으로 본다."""
    sh = g.get("share")
    if sh is None:  # 그때 동의 화면에 없던 항목(사용기 등)은 꺼짐
        return {k: k == "reorder" for k in SHARE_ITEMS} | {"changed_at": None}
    return {k: bool(sh.get(k)) for k in SHARE_ITEMS} | {"changed_at": sh.get("changed_at")}


def require_share(g: dict | None, item: str) -> None:
    """비서 요청이면 그 항목을 사용자가 켰는지 확인한다. 연결 없는 데모 요청은 통과."""
    if g is not None and not share_of(g).get(item):
        name = SHARE_ITEMS[item][0]
        raise GatewayError("PERMISSION_DENIED",
                           f"사용자가 '{name}'을(를) 이 비서에게 주는 데 동의하지 않았습니다. "
                           "사용자가 nod. 앱 '연결된 AI 비서'에서 켤 수 있습니다.")


def set_limits(gw: Gateway, uid: str, grant_id: str, per_order, monthly, categories) -> dict:
    """앱 '연결된 AI 비서'에서 그 비서의 한도를 바꾼다 (다시 연결하지 않아도 됨). 고를 수 있는 값은 연결 화면과 같다."""
    _state(gw)
    g = gw.agent_grants.get(grant_id)
    if not g or g["user_id"] != uid or g.get("revoked_at"):
        raise GatewayError("NOT_FOUND", "그런 연결이 없습니다.")
    m = g["mandate"]
    per_order = m["per_order"] if per_order is None else per_order
    monthly = m["monthly"] if monthly is None else monthly
    categories = list(m["allowed_categories"]) if categories is None else categories
    if (not isinstance(per_order, int) or not isinstance(monthly, int) or per_order not in PER_ORDER_CHOICES
            or monthly not in MONTHLY_CHOICES):
        raise invalid(f"한 번에 {PER_ORDER_CHOICES}, 한 달 {MONTHLY_CHOICES} 중에서 골라 주세요.")
    if per_order > monthly:
        raise invalid("한 번에 쓸 금액이 한 달 한도보다 클 수 없습니다.")
    if (not isinstance(categories, list) or not categories
            or any(c not in CATEGORY_NAMES for c in categories)):
        raise invalid(f"살 수 있는 것({', '.join(CATEGORY_NAMES)})을 하나 이상 골라 주세요.")
    m.update(per_order=per_order, monthly=monthly, allowed_categories=list(dict.fromkeys(categories)))
    return next(a for a in grants_for(gw, uid) if a["grant_id"] == grant_id)


def set_share(gw: Gateway, uid: str, grant_id: str, changes: dict) -> dict:
    """앱 '연결된 AI 비서'에서 항목별로 켜고 끈다. 바꾼 시각을 남긴다(동의·철회 기록)."""
    _state(gw)
    g = gw.agent_grants.get(grant_id)
    if not g or g["user_id"] != uid or g.get("revoked_at"):
        raise GatewayError("NOT_FOUND", "그런 연결이 없습니다.")
    if not isinstance(changes, dict) or not changes or any(k not in SHARE_ITEMS or not isinstance(v, bool)
                                                         for k, v in changes.items()):
        raise invalid(f"바꿀 항목({', '.join(SHARE_ITEMS)})을 true/false로 보내 주세요.")
    cur = share_of(g)
    g["share"] = {k: changes.get(k, cur[k]) for k in SHARE_ITEMS} | {"changed_at": int(NOW())}
    return {"grant_id": grant_id, "share": share_of(g)}

# 이번 /mcp 요청의 연결 (rpc_http 미들웨어가 넣고, server._result 가 읽는다). MCP SDK는 요청을 보낸 쪽의
# contextvars로 도구를 실행하므로 요청마다 따로 보인다.
CURRENT: contextvars.ContextVar[dict | None] = contextvars.ContextVar("nod_agent_grant", default=None)

NOW = time.time


def enabled() -> bool:
    return os.environ.get("AIP_AGENT_OAUTH", "").strip() == "1" or accounts.production()


def issuer() -> str:
    return (os.environ.get("AIP_PUBLIC_API") or "http://127.0.0.1:8080").rstrip("/")


def resource_url() -> str:
    return issuer() + "/mcp"


def resource_metadata_url() -> str:
    return issuer() + "/.well-known/oauth-protected-resource/mcp"


def _state(gw: Gateway) -> None:
    auth._auth_state(gw)
    for k in ("oauth_clients", "oauth_pending", "oauth_codes", "oauth_access", "oauth_refresh", "agent_grants"):
        if not hasattr(gw, k):
            setattr(gw, k, {})


def _h(gw: Gateway, purpose: str, value: str) -> str:
    return auth._h(gw, "oauth-" + purpose, value)


# ---------------------------------------------------------------- 클라이언트 (CIMD · 동적 등록)

def _public_host(host: str) -> bool:
    """메타데이터 문서를 가져와도 되는 곳인지: 내부 주소(SSRF) 거절."""
    try:
        infos = socket.getaddrinfo(host, 443, proto=socket.IPPROTO_TCP)
    except OSError:
        return False
    for info in infos:
        ip = ipaddress.ip_address(info[4][0])
        if ip.is_private or ip.is_loopback or ip.is_link_local or ip.is_reserved or ip.is_multicast:
            return False
    return True


def fetch_cimd(url: str) -> dict:
    """Client ID 메타데이터 문서 가져오기. 실패하면 ValueError."""
    p = urllib.parse.urlparse(url)
    if p.scheme != "https" or not p.hostname or p.fragment or p.username or p.path in ("", "/"):
        raise ValueError("client_id는 경로가 있는 https 주소여야 합니다.")
    if not _public_host(p.hostname):
        raise ValueError("내부 주소의 클라이언트는 받지 않습니다.")
    req = urllib.request.Request(url, headers={"accept": "application/json", "user-agent": "nod-oauth/1"})
    with urllib.request.urlopen(req, timeout=5) as r:  # noqa: S310 - https만
        body = r.read(CIMD_MAX_BYTES + 1)
    if len(body) > CIMD_MAX_BYTES:
        raise ValueError("메타데이터 문서가 너무 큽니다.")
    doc = json.loads(body)
    if not isinstance(doc, dict) or doc.get("client_id") != url:
        raise ValueError("메타데이터 문서의 client_id가 주소와 다릅니다.")
    uris = doc.get("redirect_uris")
    if not isinstance(uris, list) or not uris or not all(isinstance(u, str) for u in uris):
        raise ValueError("redirect_uris가 없습니다.")
    return doc


def _client_from_doc(doc: dict) -> OAuthClientInformationFull:
    return OAuthClientInformationFull(
        client_id=doc["client_id"], redirect_uris=doc["redirect_uris"],
        client_name=str(doc.get("client_name") or "")[:80] or None,
        client_uri=doc.get("client_uri") if isinstance(doc.get("client_uri"), str) else None,
        token_endpoint_auth_method="none", grant_types=["authorization_code", "refresh_token"],
        response_types=["code"], scope=SCOPE)


def client_label(client: OAuthClientInformationFull | dict) -> tuple[str, str]:
    """(이름, 도메인). 도메인은 돌아갈 주소에서 뽑아 사용자에게 보인다 (이름은 비서가 스스로 적은 값이라 믿지 않는다)."""
    c = client if isinstance(client, dict) else client.model_dump(mode="json")
    uris = c.get("redirect_uris") or []
    host = urllib.parse.urlparse(str(uris[0])).hostname if uris else None
    cid = str(c.get("client_id") or "")
    if cid.startswith("https://"):
        host = urllib.parse.urlparse(cid).hostname or host
    return (c.get("client_name") or host or "AI 비서")[:60], host or "-"


# ---------------------------------------------------------------- 연결(grant)과 위임 한도

def _mandate(gw: Gateway, limits: dict) -> dict:
    return {"mandate_id": new_id("mdt"), "status": "active", "per_order": int(limits["per_order"]),
            "monthly": int(limits["monthly"]), "allowed_categories": list(limits["categories"]),
            "valid_days": 365, "spent_this_month": 0,
            "first_purchase_from_seller_requires_confirmation": True,
            "expires_at": gw.clock.now() + timedelta(days=365)}


def make_grant(gw: Gateway, uid: str, client: OAuthClientInformationFull, limits: dict) -> dict:
    """같은 사용자·같은 비서면 다시 연결할 때 한도·제공 항목만 바꾸고 이어 쓴다."""
    _state(gw)
    name, host = client_label(client)
    share = {k: bool((limits.get("share") or {}).get(k)) for k in SHARE_ITEMS} | {"changed_at": int(NOW())}
    for g in gw.agent_grants.values():
        if g["user_id"] == uid and g["client_id"] == client.client_id and not g.get("revoked_at"):
            g["mandate"].update(per_order=int(limits["per_order"]), monthly=int(limits["monthly"]),
                                allowed_categories=list(limits["categories"]))
            g.update(client_name=name, client_host=host, share=share)
            return g
    gid = new_id("agc")
    g = {"grant_id": gid, "user_id": uid, "client_id": client.client_id, "client_name": name, "client_host": host,
         "agent_id": "agt_" + gid[4:], "created_at": NOW(), "last_used_at": NOW(), "last_action": None,
         "revoked_at": None, "mandate": _mandate(gw, limits), "share": share}
    gw.agent_grants[gid] = g
    return g


def _alive(g: dict | None) -> bool:
    return bool(g) and not g.get("revoked_at") and g["last_used_at"] > NOW() - IDLE_SECONDS


def grants_for(gw: Gateway, uid: str) -> list[dict]:
    """앱 '연결된 AI 비서' 목록."""
    _state(gw)
    out = []
    for g in gw.agent_grants.values():
        if g["user_id"] != uid or not _alive(g):
            continue
        m = g["mandate"]
        orders = [o for o in gw.orders.values() if o.agent_id == g["agent_id"]]
        out.append({"grant_id": g["grant_id"], "client_name": g["client_name"], "client_host": g["client_host"],
                    "connected_at": int(g["created_at"]), "last_used_at": int(g["last_used_at"]),
                    "last_action": g.get("last_action"),
                    "limits": {"per_order": m["per_order"], "monthly": m["monthly"],
                               "categories": list(m["allowed_categories"])},
                    "spent_this_month": m["spent_this_month"], "orders": len(orders),
                    "share": share_of(g)})
    out.sort(key=lambda x: -x["last_used_at"])
    return out


def revoke_grant(gw: Gateway, uid: str, grant_id: str) -> dict:
    _state(gw)
    g = gw.agent_grants.get(grant_id)
    if not g or g["user_id"] != uid:
        raise GatewayError("NOT_FOUND", "그런 연결이 없습니다.")
    _revoke(gw, g)
    return {"grant_id": grant_id, "revoked": True}


def _revoke(gw: Gateway, g: dict) -> None:
    g["revoked_at"] = g.get("revoked_at") or NOW()
    g["mandate"]["status"] = "revoked"
    for table in (gw.oauth_access, gw.oauth_refresh):
        for k in [k for k, v in table.items() if v["grant_id"] == g["grant_id"]]:
            table.pop(k, None)


def revoke_user(gw: Gateway, uid: str) -> None:
    """탈퇴할 때: 그 사용자의 모든 연결을 끊는다."""
    _state(gw)
    for g in gw.agent_grants.values():
        if g["user_id"] == uid:
            _revoke(gw, g)


def grant_for_token(gw: Gateway, token: str | None) -> dict | None:
    """/mcp 요청의 Bearer 토큰 → 살아 있는 연결. 쓸 때마다 마지막 사용 시각을 갱신한다."""
    if not token:
        return None
    _state(gw)
    t = gw.oauth_access.get(_h(gw, "at", token))
    if not t or t["exp"] < NOW():
        return None
    g = gw.agent_grants.get(t["grant_id"])
    if not _alive(g) or gw.users.get(g["user_id"], {}).get("status") != "active":
        return None
    g["last_used_at"] = NOW()
    return g


def _issue(gw: Gateway, g: dict, scopes: list[str], resource: str | None) -> dict:
    at, rt = "nod_at_" + secrets.token_urlsafe(32), "nod_rt_" + secrets.token_urlsafe(32)
    gw.oauth_access[_h(gw, "at", at)] = {"grant_id": g["grant_id"], "client_id": g["client_id"],
                                          "scopes": scopes, "exp": NOW() + ACCESS_SECONDS, "resource": resource}
    gw.oauth_refresh[_h(gw, "rt", rt)] = {"grant_id": g["grant_id"], "client_id": g["client_id"],
                                           "scopes": scopes, "exp": NOW() + REFRESH_SECONDS, "resource": resource}
    return {"access_token": at, "token_type": "Bearer", "expires_in": ACCESS_SECONDS,
            "refresh_token": rt, "scope": " ".join(scopes)}


def _sweep(gw: Gateway) -> None:
    now = NOW()
    for table in (gw.oauth_pending, gw.oauth_codes, gw.oauth_access, gw.oauth_refresh):
        for k in [k for k, v in table.items() if v["exp"] < now]:
            table.pop(k, None)


# ---------------------------------------------------------------- MCP SDK 인증 서버 공급자

class NodOAuthProvider(OAuthAuthorizationServerProvider):
    """MCP SDK의 /authorize·/token·/register·/revoke 처리기가 부르는 저장소."""

    def __init__(self, gw: Gateway, fetch=fetch_cimd):
        self.gw = gw
        self.fetch = fetch
        _state(gw)

    async def get_client(self, client_id: str) -> OAuthClientInformationFull | None:
        gw = self.gw
        c = gw.oauth_clients.get(client_id)
        if client_id.startswith("https://") and (c is None or c.get("fetched_at", 0) < NOW() - CIMD_TTL):
            import anyio.to_thread
            try:
                doc = await anyio.to_thread.run_sync(self.fetch, client_id)
            except Exception:  # noqa: BLE001 - 못 가져오면 모르는 클라이언트
                return None
            info = _client_from_doc(doc)
            gw.oauth_clients[client_id] = c = {"info": info.model_dump(mode="json"), "fetched_at": NOW(), "kind": "cimd"}
        return OAuthClientInformationFull.model_validate(c["info"]) if c else None

    async def register_client(self, client_info: OAuthClientInformationFull) -> None:
        gw = self.gw
        if len(gw.oauth_clients) >= MAX_CLIENTS:
            old = sorted((v.get("created_at", 0), k) for k, v in gw.oauth_clients.items() if v.get("kind") == "dcr")
            for _, k in old[: max(1, len(old) // 10)]:
                gw.oauth_clients.pop(k, None)
        client_info.scope = SCOPE
        gw.oauth_clients[client_info.client_id] = {"info": client_info.model_dump(mode="json"),
                                                    "created_at": NOW(), "kind": "dcr"}

    async def authorize(self, client: OAuthClientInformationFull, params: AuthorizationParams) -> str:
        gw = self.gw
        _sweep(gw)
        rid = secrets.token_urlsafe(18)
        gw.oauth_pending[rid] = {"client_id": client.client_id, "state": params.state,
                                 "code_challenge": params.code_challenge, "redirect_uri": str(params.redirect_uri),
                                 "explicit": params.redirect_uri_provided_explicitly, "resource": params.resource,
                                 "user_id": None, "csrf": secrets.token_urlsafe(18), "exp": NOW() + PENDING_SECONDS}
        return f"{issuer()}/oauth/consent?req={rid}"

    async def load_authorization_code(self, client, authorization_code: str) -> AuthorizationCode | None:
        c = self.gw.oauth_codes.get(_h(self.gw, "code", authorization_code))
        if not c or c["client_id"] != client.client_id or c["exp"] < NOW():
            return None
        return AuthorizationCode(code=authorization_code, scopes=[SCOPE], expires_at=c["exp"],
                                 client_id=c["client_id"], code_challenge=c["code_challenge"],
                                 redirect_uri=c["redirect_uri"], redirect_uri_provided_explicitly=c["explicit"],
                                 resource=c["resource"], subject=c["grant_id"])

    async def exchange_authorization_code(self, client, authorization_code: AuthorizationCode):
        from mcp.shared.auth import OAuthToken
        gw = self.gw
        c = gw.oauth_codes.pop(_h(gw, "code", authorization_code.code), None)
        g = gw.agent_grants.get(c["grant_id"]) if c else None
        if not _alive(g):
            raise TokenError("invalid_grant", "연결이 끊겼습니다.")
        return OAuthToken(**_issue(gw, g, [SCOPE], c["resource"]))

    async def load_refresh_token(self, client, refresh_token: str) -> RefreshToken | None:
        r = self.gw.oauth_refresh.get(_h(self.gw, "rt", refresh_token))
        if not r or r["client_id"] != client.client_id or r["exp"] < NOW():
            return None
        return RefreshToken(token=refresh_token, client_id=r["client_id"], scopes=r["scopes"], expires_at=int(r["exp"]),
                            resource=r["resource"], subject=r["grant_id"])

    async def exchange_refresh_token(self, client, refresh_token: RefreshToken, scopes: list[str]):
        from mcp.shared.auth import OAuthToken
        gw = self.gw
        r = gw.oauth_refresh.pop(_h(gw, "rt", refresh_token.token), None)  # 갱신 토큰은 한 번만
        g = gw.agent_grants.get(r["grant_id"]) if r else None
        if not _alive(g):
            raise TokenError("invalid_grant", "연결이 끊겼습니다.")
        return OAuthToken(**_issue(gw, g, [SCOPE], r["resource"]))

    async def load_access_token(self, token: str) -> AccessToken | None:
        t = self.gw.oauth_access.get(_h(self.gw, "at", token))
        if not t or t["exp"] < NOW() or not _alive(self.gw.agent_grants.get(t["grant_id"])):
            return None
        return AccessToken(token=token, client_id=t["client_id"], scopes=t["scopes"], expires_at=int(t["exp"]),
                           resource=t["resource"], subject=t["grant_id"])

    async def revoke_token(self, token) -> None:
        gw = self.gw
        for table, p in ((gw.oauth_access, "at"), (gw.oauth_refresh, "rt")):
            gid = (table.get(_h(gw, p, token.token)) or {}).get("grant_id")
            if gid and gw.agent_grants.get(gid):
                _revoke(gw, gw.agent_grants[gid])


# ---------------------------------------------------------------- 연결 화면 (/oauth/consent)

def pending(gw: Gateway, rid: str) -> dict:
    _state(gw)
    _sweep(gw)
    p = gw.oauth_pending.get(rid or "")
    if not p:
        raise invalid("연결 요청 시간이 지났습니다. AI 비서에서 다시 연결해 주세요.")
    return p


def attach_user(gw: Gateway, rid: str, login_code: str) -> dict:
    """소셜 로그인에서 돌아온 login_code를 이 연결 요청의 사용자로 붙인다."""
    p = pending(gw, rid)
    c = gw.login_codes.pop(auth._h(gw, "code", login_code or ""), None)
    if not c or c["exp"] < auth._now(gw):
        raise invalid("로그인 시간이 지났습니다. 다시 로그인해 주세요.")
    p["user_id"] = c["user_id"]
    return p


def parse_limits(form: dict) -> dict:
    try:
        per_order, monthly = int(form.get("per_order", "")), int(form.get("monthly", ""))
    except ValueError:
        raise invalid("한도를 골라 주세요.") from None
    cats = [c for c in form.get("categories", []) if c in CATEGORY_NAMES]
    if per_order not in PER_ORDER_CHOICES or monthly not in MONTHLY_CHOICES or not cats:
        raise invalid("한도와 살 수 있는 것을 골라 주세요.")
    if per_order > monthly:
        raise invalid("한 번에 쓸 금액이 한 달 한도보다 클 수 없습니다.")
    share = {k: k in form.get("share", []) for k in SHARE_ITEMS}
    return {"per_order": per_order, "monthly": monthly, "categories": cats, "share": share}


def approve(gw: Gateway, rid: str, csrf: str, limits: dict, client: OAuthClientInformationFull) -> str:
    """'연결' → 인가 코드를 만들고 비서의 돌아갈 주소를 준다."""
    p = pending(gw, rid)
    if not secrets.compare_digest(p["csrf"], csrf or "") or not p["user_id"]:
        raise GatewayError("PERMISSION_DENIED", "연결 요청이 올바르지 않습니다. 처음부터 다시 해 주세요.")
    g = make_grant(gw, p["user_id"], client, limits)
    g["last_used_at"] = NOW()
    code = secrets.token_urlsafe(32)
    gw.oauth_codes[_h(gw, "code", code)] = {"grant_id": g["grant_id"], "client_id": p["client_id"],
                                            "code_challenge": p["code_challenge"], "redirect_uri": p["redirect_uri"],
                                            "explicit": p["explicit"], "resource": p["resource"],
                                            "exp": NOW() + CODE_SECONDS}
    gw.oauth_pending.pop(rid, None)
    return _redirect(p, code=code)


def deny(gw: Gateway, rid: str, csrf: str) -> str:
    p = pending(gw, rid)
    if not secrets.compare_digest(p["csrf"], csrf or ""):
        raise GatewayError("PERMISSION_DENIED", "연결 요청이 올바르지 않습니다.")
    gw.oauth_pending.pop(rid, None)
    return _redirect(p, error="access_denied", error_description="사용자가 연결을 거절했습니다.")


def _redirect(p: dict, **params) -> str:
    if p.get("state"):
        params["state"] = p["state"]
    url = p["redirect_uri"]
    return url + ("&" if "?" in url else "?") + urllib.parse.urlencode(params)


# 화면: 사용자 앱과 같은 색(그레이·검정·흰색, 포인트 레드), 시스템 글꼴, 직각에 가까운 모서리.
_CSS = """
:root{--ink:#0A0A0A;--ink2:#5C5C5C;--mute:#8A8A8A;--line:#E3E3E3;--line2:#EEEEEE;--line3:#CFCFCF;--page:#FFFFFF;--sunk:#F7F7F7;--red:#D7191F}
@media (prefers-color-scheme:dark){:root{--ink:#EDEDED;--ink2:#A8A8A8;--mute:#8A8A8A;--line:#2A2A2A;--line2:#222;--line3:#3A3A3A;--page:#151515;--sunk:#0B0B0B;--red:#FF3B3B}}
*{box-sizing:border-box}body{margin:0;background:var(--page);color:var(--ink);font:15px/1.55 -apple-system,BlinkMacSystemFont,'Apple SD Gothic Neo','Malgun Gothic',system-ui,sans-serif}
main{max-width:440px;margin:0 auto;padding:28px 24px 32px;display:flex;flex-direction:column;gap:14px;min-height:100vh}
.logo{font-weight:600;font-size:18px;letter-spacing:-.02em}.logo i{font-style:normal;color:var(--red)}
h1{font-size:22px;font-weight:600;line-height:1.35;margin:8px 0 0}.note{font-size:13px;color:var(--ink2)}
.box{border:1px solid var(--line);padding:12px 14px;display:grid;grid-template-columns:auto 1fr;gap:6px 14px;font-size:13px}
.box span:nth-child(odd){color:var(--mute)}.mono{font-family:ui-monospace,Menlo,Consolas,monospace;overflow-wrap:anywhere}
.lbl{font-size:11px;font-weight:500;letter-spacing:.04em;color:var(--mute);margin-top:6px}
.it{display:flex;gap:10px;padding:10px 0;border-bottom:1px solid var(--line2)}.it b{width:18px;flex:none}.it.no b{color:var(--red)}
.it small{display:block;font-size:12px;color:var(--mute)}
a.btn,button{display:flex;align-items:center;justify-content:center;height:52px;border:1px solid var(--line3);border-radius:4px;background:transparent;color:var(--ink);font:inherit;text-decoration:none;cursor:pointer;width:100%}
button.primary{background:var(--ink);color:var(--page);border:0;font-weight:600;height:56px}button.ghost{border:0;color:var(--ink2);height:44px}
select{height:36px;border:1px solid var(--line3);border-radius:2px;background:var(--page);color:var(--ink);font:inherit;padding:0 8px}
.lim{border:1px solid var(--line);padding:12px 14px;display:grid;grid-template-columns:1fr auto;gap:10px;align-items:center;font-size:14px}
.cats{display:flex;flex-wrap:wrap;gap:12px;font-size:14px}.err{color:var(--red);font-size:13px}.grow{flex:1}
.share{display:flex;flex-direction:column;gap:10px}.share label.it{align-items:flex-start;cursor:pointer}
.share input{width:18px;height:18px;margin:2px 0 0;accent-color:var(--red)}
.foot{font-size:12px;color:var(--mute);text-align:center}
"""


def _page(title: str, body: str) -> str:
    return (f'<!doctype html><html lang="ko"><head><meta charset="utf-8"><meta name="viewport" '
            f'content="width=device-width,initial-scale=1"><meta name="referrer" content="no-referrer">'
            f'<title>{html.escape(title)}</title><style>{_CSS}</style></head><body><main>'
            f'<div class="logo">nod<i>.</i></div>{body}</main></body></html>')


def login_page(rid: str, client: OAuthClientInformationFull, redirect_uri: str, providers: list[str],
               demo: bool, error: str | None = None) -> str:
    name, host = client_label(client)
    here = f"{issuer()}/oauth/consent?req={urllib.parse.quote(rid)}"
    buttons = "".join(
        f'<a class="btn" href="/auth/{p}/start?redirect={urllib.parse.quote(here, safe="")}">'
        f'{html.escape(BUTTON_NAMES[p])}로 계속</a>'
        for p in providers)
    if demo:
        buttons += f'<a class="btn" href="{html.escape(here)}&amp;demo=1">데모 사용자로 계속</a>'
    return _page("AI 비서 연결", f"""
<h1>{html.escape(name)}이(가) nod.에<br>연결하려고 해요</h1>
<div class="note">nod. 앱에서 쓰는 계정으로 로그인해 주세요. 로그인만으로는 아무것도 열리지 않아요. 다음 화면에서 무엇을 맡길지 정합니다.</div>
<div class="box"><span>요청한 곳</span><span class="mono">{html.escape(host)}</span>
<span>돌아갈 주소</span><span class="mono">{html.escape(redirect_uri)}</span></div>
{f'<div class="err">{html.escape(error)}</div>' if error else ''}
<div class="grow"></div>{buttons or '<div class="err">지금은 로그인할 수 없습니다.</div>'}
<div class="foot">처음이면 nod. 앱에서 먼저 가입해 주세요 · 메일 로그인 없음</div>""")


def consent_page(rid: str, p: dict, client: OAuthClientInformationFull, who: str, error: str | None = None) -> str:
    name, host = client_label(client)
    opt = lambda vals, cur: "".join(  # noqa: E731
        f'<option value="{v}"{" selected" if v == cur else ""}>{v:,}원</option>' for v in vals)
    cats = "".join(f'<label><input type="checkbox" name="categories" value="{k}"'
                   f'{" checked" if k in DEFAULT_LIMITS["categories"] else ""}> {v}</label>'
                   for k, v in CATEGORY_NAMES.items())
    shares = "".join(f'<label class="it"><input type="checkbox" name="share" value="{k}"> '
                     f'<div>{html.escape(t)} <small>선택 · {html.escape(d)}</small></div></label>'
                     for k, (t, d) in SHARE_ITEMS.items())
    it = lambda t, s="", no=False: (f'<div class="it{" no" if no else ""}"><b>{"✕" if no else "✓"}</b>'  # noqa: E731
                                    f'<div>{t}{f"<small>{s}</small>" if s else ""}</div></div>')
    return _page("AI 비서 연결", f"""
<h1>{html.escape(name)}에게 맡길 일</h1>
<div class="note">{html.escape(who)} · 요청한 곳 <span class="mono">{html.escape(host)}</span></div>
<div><div class="lbl">할 수 있어요</div>
{it("재구매 목록 보기", "아래에서 '내 집 제품과 재구매 주기'를 켰을 때만")}
{it("한도 안에서 주문하기", "한도를 넘으면 앱에서 내가 확인할 때까지 멈춰요")}
{it("주문 조회 · 출고 전 취소 · 반품 요청")}</div>
<div><div class="lbl">할 수 없어요</div>
{it("구매 확인 승인, 한도 올리기", "항상 앱에서 내가 직접", True)}
{it("리워드 출금, 내 정보 바꾸기", "", True)}</div>
<form method="post" action="/oauth/consent" style="display:contents">
<input type="hidden" name="req" value="{html.escape(rid)}"><input type="hidden" name="csrf" value="{html.escape(p['csrf'])}">
<div class="lim"><span>한 번에</span><select name="per_order">{opt(PER_ORDER_CHOICES, DEFAULT_LIMITS['per_order'])}</select>
<span>한 달에</span><select name="monthly">{opt(MONTHLY_CHOICES, DEFAULT_LIMITS['monthly'])}</select></div>
<div class="lbl">살 수 있는 것</div><div class="cats">{cats}</div>
<div class="lbl">{html.escape(name)}에게 주는 정보</div>
<div class="share">
<div class="it"><b>✓</b><div>이 비서로 한 주문의 상태·배송 <small>필수 · 주문을 처리하는 데 필요해요</small></div></div>
{shares}
<div class="it no"><b>✕</b><div>주지 않아요 <small>{html.escape(NEVER_SHARED)}</small></div></div>
<div class="box"><span>받는 곳</span><span>{html.escape(name)} ({html.escape(host)})</span>
<span>목적</span><span>{html.escape(SHARE_PURPOSE)}</span>
<span>보관</span><span>연결을 끊을 때까지 주고, 받은 정보는 그 회사의 개인정보처리방침에 따라 보관돼요</span>
<span>거부</span><span>선택 항목은 켜지 않아도 연결돼요. 대신 비서가 떨어질 때를 미리 알 수 없어요. 앱 '연결된 AI 비서'에서 언제든 바꿀 수 있어요</span></div>
</div>
{f'<div class="err">{html.escape(error)}</div>' if error else ''}
<div class="grow"></div>
<button class="primary" name="action" value="allow">연결</button>
<button class="ghost" name="action" value="deny">취소</button></form>""")


def message_page(title: str, text: str) -> str:
    return _page(title, f'<h1>{html.escape(title)}</h1><div class="note">{html.escape(text)}</div>')


def who_label(gw: Gateway, uid: str) -> str:
    u = gw.users.get(uid) or {}
    names = [auth.PROVIDER_NAMES.get(p, p) for p in u.get("providers", [])]
    return f"{u.get('display') or '사용자'} 님 계정" + (f" · {', '.join(names)} 로그인" if names else "")


def metadata_extra() -> dict[str, Any]:
    """SDK 메타데이터에 더하는 값: CIMD 지원 표시."""
    return {"client_id_metadata_document_supported": True}
