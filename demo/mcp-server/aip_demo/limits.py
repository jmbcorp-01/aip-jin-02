"""기본 보호: 요청 횟수 제한과 본문 크기 제한 (서버 1대, 메모리 카운터).

- 묶음별 1분 한도 (AIP_RATE_<묶음> 으로 바꿀 수 있음). 누구 기준인지: 토큰이 있으면 토큰, 없으면 접속 IP.
  rpc 120, events 60, upload 30, auth 60(로그인 한 번에 약 4회, 통신사 공용 IP 대비), admin 600, seller 300, mcp 300
- 본문 최대 1MB (사진 /upload는 photos.py가 따로 8MB로 검사)
- 한도를 넘으면 429 + Retry-After. JSON-RPC 경로는 RATE_LIMITED 오류 모양으로 답한다.

IP는 Caddy가 붙이는 X-Forwarded-For의 첫 값을 쓴다(api 컨테이너는 Caddy 뒤에서만 열려 있고, Caddy는 믿지 않는
곳에서 온 X-Forwarded-For를 버리고 실제 접속 IP로 바꾼다).
토큰을 마구 바꿔 한도를 피하지 못하게, 토큰 기준과 별도로 같은 IP 전체에 한도의 IP_FACTOR배를 건다.
로그인(auth) 묶음은 토큰과 상관없이 IP 기준이다.
"""
from __future__ import annotations

import hashlib
import json
import os
import time
from collections import defaultdict, deque

DEFAULTS = {"rpc": 120, "events": 60, "upload": 30, "auth": 60, "admin": 600, "seller": 300, "mcp": 300}
MAX_BODY = 1024 * 1024
IP_FACTOR = 5  # 한 IP(회사·통신사 NAT 뒤 여러 사람)에 거는 한도 = 묶음 한도 × 이 값


def group_for(path: str) -> str | None:
    if path == "/rpc":
        return "rpc"
    if path == "/upload":
        return "upload"
    if path == "/events":
        return "events"
    if path.startswith(("/auth/", "/oauth/", "/offer/", "/invite/")) or path in ("/authorize", "/token", "/register", "/revoke"):
        return "auth"
    if path == "/admin/rpc":
        return "admin"
    if path == "/seller/rpc":
        return "seller"
    if path.startswith("/mcp"):
        return "mcp"
    return None


class RateLimiter:
    def __init__(self, limits: dict[str, int] | None = None, window: float = 60.0, clock=time.monotonic):
        self.limits = dict(DEFAULTS)
        for g in DEFAULTS:
            if v := os.environ.get(f"AIP_RATE_{g.upper()}", "").strip():
                self.limits[g] = int(v)
        self.limits.update(limits or {})
        self.window = window
        self.clock = clock
        self.hits: dict[tuple[str, str], deque] = defaultdict(deque)

    def check(self, group: str, who: str) -> float | None:
        """허용이면 None, 막으면 다시 시도할 수 있는 초. "<묶음>:ip"는 그 묶음 한도 × IP_FACTOR."""
        base, _, per_ip = group.partition(":")
        limit = self.limits.get(base)
        if limit and per_ip:
            limit *= IP_FACTOR
        if not limit:
            return None
        now = self.clock()
        q = self.hits[(group, who)]
        while q and q[0] <= now - self.window:
            q.popleft()
        if len(q) >= limit:
            return max(1.0, q[0] + self.window - now)
        q.append(now)
        if len(self.hits) > 50_000:  # 오래된 키 정리
            for k in [k for k, v in self.hits.items() if not v or v[-1] <= now - self.window]:
                del self.hits[k]
        return None


def _who(scope, group: str | None = None) -> str:
    headers = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
    auth = headers.get("authorization", "")
    if group != "auth" and auth.startswith("Bearer ") and len(auth) > 12:
        return "t:" + hashlib.sha256(auth.encode()).hexdigest()[:24]
    return _ip(headers, scope)


def _ip(headers: dict, scope) -> str:
    xff = headers.get("x-forwarded-for", "")
    ip = xff.split(",")[0].strip() if xff else (scope.get("client") or ("?",))[0]
    return "ip:" + ip


class ProtectMiddleware:
    def __init__(self, app, limiter: RateLimiter | None = None):
        self.app = app
        self.limiter = limiter or RateLimiter()

    async def __call__(self, scope, receive, send):
        if scope["type"] != "http" or scope["method"] == "OPTIONS":
            return await self.app(scope, receive, send)
        path = scope["path"]
        group = group_for(path)
        if group:
            who = _who(scope, group)
            wait = self.limiter.check(group, who)
            if wait is None and who.startswith("t:"):
                headers = {k.decode().lower(): v.decode() for k, v in scope.get("headers", [])}
                wait = self.limiter.check(group + ":ip", _ip(headers, scope))
            if wait is not None:
                return await _reply(send, 429, {
                    "jsonrpc": "2.0", "id": None, "error": {"code": -32000, "message": "RATE_LIMITED", "data": {
                        "reason": "RATE_LIMITED", "retryable": True, "message": "요청이 너무 많아요. 잠시 뒤 다시 해 주세요.",
                        "next_actions": [{"type": "retry_after", "seconds": int(wait) + 1}]}}},
                    [(b"retry-after", str(int(wait) + 1).encode())])
        if path != "/upload" and scope["method"] in ("POST", "PUT", "PATCH"):
            headers = dict(scope.get("headers", []))
            if int(headers.get(b"content-length", b"0") or 0) > MAX_BODY:
                return await _reply(send, 413, {"error": {"reason": "INVALID_REQUEST", "message": "요청이 너무 큽니다."}})
            received = 0

            async def limited_receive():
                nonlocal received
                msg = await receive()
                if msg["type"] == "http.request":
                    received += len(msg.get("body", b""))
                    if received > MAX_BODY:
                        raise BodyTooLarge
                return msg
            try:
                return await self.app(scope, limited_receive, send)
            except BodyTooLarge:
                return await _reply(send, 413, {"error": {"reason": "INVALID_REQUEST", "message": "요청이 너무 큽니다."}})
        return await self.app(scope, receive, send)


class BodyTooLarge(Exception):
    pass


async def _reply(send, status: int, body: dict, extra_headers: list | None = None) -> None:
    data = json.dumps(body, ensure_ascii=False).encode()
    await send({"type": "http.response.start", "status": status,
                "headers": [(b"content-type", b"application/json; charset=utf-8"),
                            (b"content-length", str(len(data)).encode()), *(extra_headers or [])]})
    await send({"type": "http.response.body", "body": data})
