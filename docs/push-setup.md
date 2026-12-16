# 푸시 알림 켜기 (Firebase)

서버(`aip_demo/notify.py`)와 앱(`apps/user_app_flutter/lib/push.dart`)은 준비돼 있다. 아래 값이 들어가면 켜진다.
사람 손이 필요한 단계별 안내는 Claude Doc "nod. 푸시 알림 준비 가이드 (Firebase)"에 있다.

| 무엇 | 어디에 | 쓰는 곳 |
|---|---|---|
| google-services.json 내용 (패키지 `app.noddot.user`) | GitHub 비밀 `FIREBASE_ANDROID_JSON` | 앱 출시 빌드 (`tool/fcm_defines.py android`) |
| GoogleService-Info.plist 내용 (번들 `app.noddot.user`) | GitHub 비밀 `FIREBASE_IOS_PLIST` | 앱 출시 빌드 (`tool/fcm_defines.py ios`, 푸시 권한 entitlements도 이때 붙음) |
| 서비스 계정 JSON | AWS Secrets Manager `noddot/alpha/app-tokens-login`의 `FIREBASE_SERVICE_ACCOUNT` | 서버 배포(`deploy.yml`)가 .env로 넣음 |
| APNs 인증 키(.p8) | Firebase 콘솔 > 프로젝트 설정 > 클라우드 메시징 | 아이폰 전달 |

비밀을 파일에서 바로 넣기 (내용이 화면에 나오지 않음):

```
gh secret set FIREBASE_ANDROID_JSON --repo jmbcorp-01/aip-jin-02 < google-services.json
gh secret set FIREBASE_IOS_PLIST --repo jmbcorp-01/aip-jin-02 < GoogleService-Info.plist
```

비밀이 없으면 앱은 푸시 없이 빌드되고, 알림 설정 맨 위에 "이 버전은 휴대폰 알림을 아직 못 받아요"가 보인다. 앱 안 알림함은 항상 쌓인다.
켜진 뒤: 홈에 들어오면 알림 허용을 묻고 토큰을 `notify.device.register`로 등록한다. 거부하면 알림 설정에 "휴대폰 설정 > 알림에서 켜 주세요"가 보인다.
