# nod. 앱 스토어 출시 가이드

사용자 앱(`apps/user_app_flutter`)을 구글 플레이와 앱 스토어에 올리는 순서. 코드 쪽 준비는 끝났고, 아래는 콘솔에서 사람이 하는 일이다.

| 항목 | 값 |
|---|---|
| 앱 이름 | nod. |
| 안드로이드 패키지 / iOS 번들 ID | `app.noddot.user` |
| 애플 팀 | `3U34CQC5NT` |
| 버전 | `pubspec.yaml`의 `version: 1.0.0+1` (+ 뒤 숫자 = 빌드 번호, 스토어에 올릴 때마다 올림) |
| 개인정보처리방침 | https://noddot.app/privacy |
| 계정 삭제 안내 (구글 플레이 필수) | https://noddot.app/account-delete |
| 이용약관 | https://noddot.app/terms |
| 앱 로그인 복귀 주소 | `noddot://auth` (서버가 이 주소만 허용) |

## 코드에서 해 둔 것

- 안드로이드·iOS 프로젝트를 저장소에 넣음. 아이콘은 `docs/brand/logo/nod-app-icon-1024.png`에서 생성.
- 휴대폰 앱 로그인: 시스템 브라우저(안드로이드 Custom Tab, iOS 인증 창)로 서버 로그인 → `noddot://auth?login_code=…`로 앱에 돌아옴.
- 카메라·사진 권한 문구(한국어), 암호화 수출 신고 불필요 표시(`ITSAppUsesNonExemptEncryption=false`).
- 앱 안 탈퇴(내 정보 > 탈퇴하기): 카카오 연결 끊기, 애플 토큰 회수(앱 스토어 규정 5.1.1(v)), 올린 사진 파일 삭제.
- 심사용 번호: 심사원은 한국 문자를 못 받는다. 비밀에 `AIP_REVIEW_PHONE`·`AIP_REVIEW_CODE`를 넣으면 그 번호는 문자 없이 정해 둔 인증번호로 통과한다.
- CI: PR마다 안드로이드 빌드 확인. 출시는 Actions > **App release build** (손으로 실행): 안드로이드 서명 → Play 테스트 트랙, iOS는 GitHub의 Mac(macos-26, Xcode 26)에서 서명 → TestFlight. Mac이 따로 필요 없다.
- 안드로이드 target SDK 36 (Flutter 기본값). 구글 플레이는 2026-08-31부터 새 앱·업데이트에 Android 16(API 36) 이상을 요구한다.

## 1. 구글 플레이

### 1-1. 업로드 키 만들기 (한 번만, PC에서)

Java가 있는 PC 터미널에서:

```
keytool -genkey -v -keystore nod-upload.jks -keyalg RSA -keysize 2048 -validity 10000 -alias upload
```

비밀번호 두 개(키스토어·키)를 정하고 이름 등은 회사 정보로 채운다. `nod-upload.jks`와 비밀번호는 안전한 곳(비밀번호 관리자 등)에 보관한다. 잃어버려도 플레이 앱 서명을 쓰므로 구글에 업로드 키 재설정을 요청할 수 있다.

base64로 바꾼다.

- macOS: `base64 -i nod-upload.jks | pbcopy` (클립보드에 복사됨)
- Windows PowerShell: `[Convert]::ToBase64String([IO.File]::ReadAllBytes("nod-upload.jks")) | Set-Clipboard`

### 1-2. GitHub 비밀 넣기 (안드로이드 서명)

저장소 > Settings > Secrets and variables > Actions > New repository secret 에 네 개:

| 이름 | 값 |
|---|---|
| `ANDROID_KEYSTORE_BASE64` | 위에서 복사한 base64 |
| `ANDROID_KEYSTORE_PASSWORD` | 키스토어 비밀번호 |
| `ANDROID_KEY_ALIAS` | `upload` |
| `ANDROID_KEY_PASSWORD` | 키 비밀번호 |

### 1-3. 출시 빌드 만들기

Actions > App release build > Run workflow (브랜치 main, platforms `android`, play_track `none`). 끝나면 실행 화면 아래 Artifacts의 `nod-android-aab`를 내려받아 압축을 풀면 `app-release.aab`가 나온다. **첫 번째 파일은 구글 규칙상 Play Console에서 손으로 올려야 한다** (1-4의 4번).

### 1-3-1. 자동 업로드 연결 (두 번째부터)

1. Google Cloud 콘솔(로그인 때 만든 프로젝트 그대로 써도 됨) > IAM 및 관리자 > 서비스 계정 > 만들기 (이름 `play-upload`), 역할은 비워 둔다.
2. 만든 서비스 계정 > 키 > 키 추가 > JSON → 파일이 내려받아진다.
3. 같은 프로젝트에서 API 및 서비스 > 라이브러리 > **Google Play Android Developer API** 사용 설정.
4. Play Console > 사용자 및 권한 > 새 사용자 초대 > 서비스 계정 메일(`play-upload@…iam.gserviceaccount.com`) 입력 → 앱 nod. 에 "출시 관리"(테스트 트랙에 출시) 권한.
5. GitHub 비밀 `PLAY_SERVICE_ACCOUNT_JSON` 에 JSON 파일 내용을 통째로 붙여 넣는다.

이후엔 Run workflow 한 번이면 내부 테스트(internal) 트랙까지 올라간다. 빌드 번호는 매번 커져야 한다(비워 두면 실행 번호를 쓴다).

### 1-4. Play Console

1. **앱 만들기**: 이름 nod., 기본 언어 한국어, 앱, 무료.
2. **테스트 요건 확인**: 2023-11-13 이후 만든 *개인* 개발자 계정이면 정식 출시 전에 비공개 테스트(테스터 12명 이상, 14일 연속)가 필요하다. *조직* 계정이면 이 요건이 적용되지 않는 것으로 알려져 있으니 Play Console 대시보드에 뜨는 안내를 확인한다.
3. **앱 콘텐츠** (정책 > 앱 콘텐츠):
   - 개인정보처리방침: https://noddot.app/privacy
   - 앱 액세스 권한: "일부 기능 제한" → 심사용 안내 (아래 "심사 안내 문구")
   - 광고: 없음
   - 콘텐츠 등급: 설문 작성 (폭력·도박 등 없음, 사용자 간 소통 없음)
   - 타겟층: 만 14세 미만 가입 불가 → 16세 이상 연령대 선택
   - **데이터 보안** (아래 표대로)
   - 계정 삭제: 앱 안 삭제 있음 + 웹 주소 https://noddot.app/account-delete
4. **내부 테스트** 트랙에 `app-release.aab` 업로드 → 본인 기기로 설치해 로그인·촬영·탈퇴 확인.
5. 비공개 테스트(필요하면) → 프로덕션 출시 신청.

#### 데이터 보안 응답

| 데이터 유형 | 수집 | 공유 | 목적 | 필수 |
|---|---|---|---|---|
| 이름 (별명) | 예 | 아니요 | 계정 관리 | 선택 (제공자가 줄 때만) |
| 전화번호 | 예 | 아니요 | 계정 관리, 사기 방지 | 필수 |
| 사진 | 예 | 아니요 | 앱 기능 | 필수 |
| 앱 활동 (앱 내 작업) | 예 | 아니요 | 앱 기능, 분석 | 필수 |
| 기기 또는 기타 ID | 예 | 아니요 | 사기 방지 | 필수 |

- 전송 중 암호화: 예. 삭제 요청: 예.
- 사진 인식에 쓰는 Anthropic은 회사를 대신해 처리하는 "서비스 제공업체"라 구글 기준 "공유"가 아니다(개인정보처리방침에는 국외 이전으로 적어 둠).

## 2. 앱 스토어 (iOS)

### 2-1. App Store Connect에 앱 만들기

1. developer.apple.com > Identifiers 에 App ID `app.noddot.user`가 있는지 확인 (이미 만듦).
2. App Store Connect > 앱 > + 새로운 앱: 플랫폼 iOS, 이름 nod., 기본 언어 한국어, 번들 ID `app.noddot.user`, SKU `nod-user`.

### 2-2. 빌드 올리기

애플은 2026-04-28부터 Xcode 26 이상, iOS 26 SDK로 만든 빌드만 받는다. GitHub의 macos-26 실행기가 Xcode 26이라 Mac 없이 된다.

1. App Store Connect > 사용자 및 액세스 > 통합 > App Store Connect API > 팀 키 > **키 생성**. 이름 `github-release`, 액세스 **관리자(Admin)**. 배포 인증서를 애플 클라우드에서 자동으로 만들고 쓰려면 관리자 권한이 필요하다.
2. `.p8` 파일 내려받기(한 번만 받을 수 있음), 화면의 **키 ID**와 위쪽 **발급자 ID(Issuer ID)** 를 적어 둔다.
3. GitHub 비밀 세 개:

| 이름 | 값 |
|---|---|
| `ASC_KEY_ID` | 키 ID |
| `ASC_ISSUER_ID` | 발급자 ID |
| `ASC_KEY_P8` | `.p8` 파일을 메모장으로 열어 BEGIN~END 줄까지 통째로 |

4. Actions > App release build > Run workflow (platforms `ios` 또는 `both`). 서명 인증서·프로필은 처음 실행 때 자동으로 만들어지고, 끝나면 TestFlight에 빌드가 보인다(처리 10~30분).

로그인용 애플 키(`APPLE_PRIVATE_KEY`, Sign in with Apple)와는 다른 키다. 섞지 않는다.

<details><summary>Mac에서 직접 올리는 방법 (참고)</summary>

- **Mac이 있으면**: Xcode 26 설치 → 저장소 받기 → `cd apps/user_app_flutter && flutter build ipa --release` → 생긴 `build/ios/ipa/*.ipa`를 Transporter 앱으로 업로드. 처음 한 번은 Xcode에서 `ios/Runner.xcworkspace`를 열어 Signing & Capabilities에서 팀(3U34CQC5NT)이 잡혔는지 본다. 애플 로그인은 서버 웹 로그인(Services ID `app.noddot.signin`)을 쓰므로 앱에 별도 기능을 켤 필요는 없다.
</details>

### 2-3. 앱 정보 입력

- 개인정보처리방침 URL: https://noddot.app/privacy
- **앱 개인정보 보호 (개인정보 라벨)**: 연락처 정보(전화번호, 이름), 사용자 콘텐츠(사진), 식별자(기기 ID), 사용 데이터(제품 상호작용). 모두 "사용자에게 연결됨", "추적 안 함", 목적은 앱 기능·사기 방지.
- 연령 등급: 4+ (단, 가입은 만 14세 이상)
- 카테고리: 쇼핑 (보조: 라이프스타일)
- 수출 규정: 이미 Info.plist에 "면제 암호화 아님" 표시 → 묻지 않음.

### 2-4. TestFlight → 심사 제출

업로드 뒤 처리(10~30분)가 끝나면 TestFlight 내부 테스트로 본인 기기에서 확인하고, 버전 화면에서 빌드를 골라 심사 제출한다.

## 3. 심사 안내 문구

심사 전에 비밀 `noddot/alpha/app-tokens-login`에 두 값을 넣고 배포한다(값은 임의로 정함, 예: 번호 `010-0000-0000`, 인증번호 6자리).

- `AIP_REVIEW_PHONE`
- `AIP_REVIEW_CODE`

심사 메모(App Review Information > Notes, Play는 앱 액세스 권한)에 적을 내용:

```
Sign in with Apple or Google. After sign-in the app asks for a Korean mobile number
(one number per account, used to prevent reward abuse). For review, enter
phone 010-0000-0000 and verification code ######. No SMS is sent for this number.
Account deletion: My info (내 정보) tab > 탈퇴하기 at the bottom.
The app registers products you own by photographing the barcode and the product.
```

(`010-0000-0000`, `######`는 실제로 넣은 값으로 바꾼다.) 심사가 끝나면 두 값을 비밀에서 지우고 다시 배포한다. 심사용 번호로 만든 계정은 관제에서 `review_account`로 표시된다.

## 4. 출시 전 마지막 확인

- [ ] 로그인 켜기: 비밀에 `AIP_USER_AUTH=required` (카카오 전화번호 동의항목 승인·문자 서비스 준비 뒤)
- [ ] 카카오·네이버·구글·애플 콘솔에 Redirect `https://api.noddot.app/auth/{제공자}/callback` 등록 확인
- [ ] 약관·개인정보처리방침 법률 검토
- [ ] 스크린숏: iPhone 6.9인치(1320×2868) 최소 3장, 안드로이드 폰 최소 2장 + 그래픽 이미지 1024×500
- [ ] 지원 URL·문의 메일
