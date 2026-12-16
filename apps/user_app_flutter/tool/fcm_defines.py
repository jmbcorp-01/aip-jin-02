"""앱 빌드용 Firebase 값(--dart-define-from-file)을 만든다. lib/push.dart가 읽는다.

GitHub 비밀 FIREBASE_ANDROID_JSON(google-services.json 내용), FIREBASE_IOS_PLIST(GoogleService-Info.plist 내용)를
환경 변수로 받아 build/fcm.json에 필요한 값만 쓴다. 비밀이 없으면 빈 {}: 앱은 푸시 없이 빌드된다.
사용: python3 tool/fcm_defines.py android|ios  → build/fcm.json
"""
import json
import os
import plistlib
import sys

BUNDLE = "app.noddot.user"


def android(raw: str) -> dict:
    d = json.loads(raw)
    p = d["project_info"]
    c = next(c for c in d["client"] if c["client_info"]["android_client_info"]["package_name"] == BUNDLE)
    return {"FCM_PROJECT_ID": p["project_id"], "FCM_SENDER_ID": p["project_number"],
            "FCM_ANDROID_APP_ID": c["client_info"]["mobilesdk_app_id"],
            "FCM_ANDROID_API_KEY": c["api_key"][0]["current_key"]}


def ios(raw: str) -> dict:
    d = plistlib.loads(raw.encode())
    if d.get("BUNDLE_ID") != BUNDLE:
        raise SystemExit(f"GoogleService-Info.plist의 BUNDLE_ID가 {BUNDLE}가 아닙니다")
    return {"FCM_PROJECT_ID": d["PROJECT_ID"], "FCM_SENDER_ID": d["GCM_SENDER_ID"],
            "FCM_IOS_APP_ID": d["GOOGLE_APP_ID"], "FCM_IOS_API_KEY": d["API_KEY"]}


def main() -> None:
    platform = sys.argv[1]
    raw = os.environ.get("FIREBASE_ANDROID_JSON" if platform == "android" else "FIREBASE_IOS_PLIST", "").strip()
    out = (android if platform == "android" else ios)(raw) if raw else {}
    os.makedirs("build", exist_ok=True)
    with open("build/fcm.json", "w") as f:
        json.dump(out, f)
    print(f"푸시(Firebase): {'켜짐' if out else '비밀 없음, 푸시 없이 빌드'}")
    if out and platform == "ios" and os.environ.get("GITHUB_ENV"):
        with open(os.environ["GITHUB_ENV"], "a") as f:
            f.write("PUSH_ENTITLEMENTS=CODE_SIGN_ENTITLEMENTS=Runner/Runner.entitlements\n")


if __name__ == "__main__":
    main()
