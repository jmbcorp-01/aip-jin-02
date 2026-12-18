"""빌드가 남긴 애플 개발 인증서 정리.

클라우드 Mac에서 자동 서명으로 archive하면 실행마다 'Created via API' 개발 인증서가 새로 생긴다.
쌓이면 애플 한도에 걸려 빌드가 멈추므로, 빌드 앞뒤로 이 이름의 개발 인증서만 지운다.
배포 인증서, 사람이 Xcode로 만든 개발 인증서, 푸시 키(APNs)는 건드리지 않는다.

환경 변수: ASC_KEY_ID, ASC_ISSUER_ID, ASC_KEY_PATH(.p8 파일)
"""
import json
import os
import sys
import time
import urllib.request

import jwt  # PyJWT

API = "https://api.appstoreconnect.apple.com/v1"
DEV_TYPES = {"DEVELOPMENT", "IOS_DEVELOPMENT"}
MARK = "Created via API"


def token() -> str:
    with open(os.environ["ASC_KEY_PATH"]) as f:
        key = f.read()
    now = int(time.time())
    return jwt.encode(
        {"iss": os.environ["ASC_ISSUER_ID"], "iat": now, "exp": now + 600, "aud": "appstoreconnect-v1"},
        key,
        algorithm="ES256",
        headers={"kid": os.environ["ASC_KEY_ID"], "typ": "JWT"},
    )


def call(method: str, url: str, tok: str):
    req = urllib.request.Request(url, method=method, headers={"Authorization": f"Bearer {tok}"})
    with urllib.request.urlopen(req, timeout=30) as r:
        body = r.read()
        return json.loads(body) if body else None


def main() -> int:
    tok = token()
    url = f"{API}/certificates?limit=200&fields[certificates]=name,displayName,certificateType,expirationDate"
    certs = []
    while url:
        page = call("GET", url, tok)
        certs += page.get("data", [])
        url = page.get("links", {}).get("next")
    targets = [
        c for c in certs
        if c["attributes"].get("certificateType") in DEV_TYPES
        and MARK in (c["attributes"].get("name") or "") + " " + (c["attributes"].get("displayName") or "")
    ]
    print(f"인증서 {len(certs)}개 중 빌드가 만든 개발 인증서 {len(targets)}개를 지웁니다.")
    failed = 0
    for c in targets:
        a = c["attributes"]
        try:
            call("DELETE", f"{API}/certificates/{c['id']}", tok)
            print(f"  지움: {a.get('certificateType')} {a.get('displayName') or a.get('name')} (만료 {a.get('expirationDate')})")
        except Exception as e:  # 하나 실패해도 나머지는 계속
            failed += 1
            print(f"  실패: {c['id']}: {e}")
    return 1 if failed else 0


if __name__ == "__main__":
    sys.exit(main())
