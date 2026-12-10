# nod. 스타일가이드

> 끄덕이면, 끝.
> AI 비서가 대신 사는 곳. 도메인 **noddot.app**

이 문서가 기준이고, 값은 [`tokens.json`](tokens.json), Flutter 코드는 [`packages/nod_ui`](../../packages/nod_ui)에 있다.
사용자 앱, 관제 콘솔, 판매자 콘솔은 모두 `nod_ui`의 테마와 로고를 쓴다. 앱에서 색 값을 직접 쓰지 않는다.

## 1. 이름

- 표기: **nod.** (소문자, 점 포함). 문장 안에서는 "nod"로 써도 된다.
- 뜻: 고개를 끄덕여 승인한다(nod) + 거래가 오가는 연결점(node).
- 상표: 문자 상표 `NODDOT`(9·35·42류), 도형 상표 `nod.` 로고. 출원 전 "nod" 단독 유사상표 확인 필요.

## 2. 로고

| 파일 | 쓰는 곳 |
|---|---|
| [`logo/nod-logo.svg`](logo/nod-logo.svg) · `.png` | 흰 바탕 |
| [`logo/nod-logo-inverse.svg`](logo/nod-logo-inverse.svg) · `.png` | 검정 바탕 |
| [`logo/nod-app-icon.svg`](logo/nod-app-icon.svg) · 1024/512/192 `.png` | 앱 아이콘, 파비콘 |

- 글꼴로 타이핑하지 않는다. 윤곽선 파일이나 Flutter `NodLogo` / `NodMark` 위젯만 쓴다.
- 빨간 점은 로고에서 유일한 색이다. 점 색을 바꾸거나 점을 빼지 않는다.
- 주변 여백은 최소 글자 높이의 절반. 최소 크기는 높이 16px.
- 늘리기, 기울이기, 그림자, 그라데이션 금지.

## 3. 색

화면의 대부분은 흑백과 그레이. **레드는 '결정' 한 곳에만** 쓴다.

| 이름 | 값 | 쓰는 곳 |
|---|---|---|
| Black | `#0A0A0A` | 글자, 기본 버튼 |
| Gray 800 | `#3A3A3A` | 본문 |
| Gray 600 | `#5C5C5C` | 보조 글자 |
| Gray 400 | `#9A9A9A` | 비활성, 자리 표시 글자 |
| Gray 200 | `#E3E3E3` | 선 |
| Gray 100 | `#F2F2F2` | 면, 선택된 행 |
| White | `#FFFFFF` | 바탕 |
| **Red** | `#D7191F` | 결제·승인 버튼, 긴급 차단, 오류, 로고 점 |

- 레드 버튼은 한 화면에 하나. 일반 주 버튼은 검정이다.
- 상태는 색이 아니라 글자로 말한다(`NodTag`: 완료=검정 테두리, 대기=회색 면, 문제=레드). 초록·노랑은 쓰지 않는다.
- 글자 대비는 흰 바탕에서 4.5:1 이상(테스트로 확인).

### 밤 (다크 모드)

기기 설정을 따른다. 관제·판매자 콘솔은 위쪽 버튼으로 기기 설정 → 낮 → 밤을 직접 고를 수 있다.
순검정·순백 대신 짙은 회색과 밝은 회색을 써서 눈부심을 줄인다.

| 역할 | 낮 | 밤 |
|---|---|---|
| 바탕 | `#FFFFFF` | `#151515` |
| 콘솔 바닥 | `#F2F2F2` | `#0B0B0B` |
| 들어간 면, 선택된 행 | `#F2F2F2` | `#1B1B1B` |
| 글자 | `#0A0A0A` | `#EDEDED` |
| 보조 글자 | `#5C5C5C` | `#A8A8A8` |
| 선 | `#E3E3E3` | `#2A2A2A` |
| 기본 버튼 | 검정 면, 흰 글자 | 밝은 면(`#EDEDED`), 검정 글자 |
| 결정 버튼 | `#D7191F` 면, 흰 글자 | 같음 |
| 레드 글자·점·오류 | `#D7191F` | `#FF3B3B` |
| 주의 바탕 | `#FDF0F0` | `#2A1515` |
| 로고 | 검정 글자, `#D7191F` 점 | `#EDEDED` 글자, `#FF3B3B` 점 |
| 앱 아이콘 | 검정 면 | 더 깊은 검정 면, `#EDEDED` 글자 |

- 콘솔 사이드바처럼 낮에도 검정인 곳은 `NodLogo(inverse: true)`.
- 밤 글자 대비도 4.5:1 이상(테스트로 확인).

## 4. 글자

- 웹폰트를 내려받지 않는다. 기기 기본 글꼴(Apple SD Gothic Neo, 맑은 고딕, Roboto/Noto Sans KR).
- 굵기는 400 · 500 · 600 세 가지만. 로고만 예외.
- 크기: 단계 제목 28, 콘솔 화면 제목 20, 구역 제목 16, 본문 15, 표·보조 13, 캡션 12.
- 금액·수량처럼 세로로 맞춰 읽는 숫자는 고정폭 숫자(`NodType.tabular`).

## 5. 모양

- 모서리: 카드·표·구역 0, 입력칸·콘솔 버튼 2, 사용자 앱 버튼 4. 둥근 카드, 알약 모양 칩 쓰지 않는다.
- 그림자, 그라데이션, 일러스트, 이모지 없음. 구분은 1px 선과 회색 면으로.
- 간격은 4의 배수.
- 사용자 앱: 한 화면 한 동작, 아래쪽에 주 버튼 하나(높이 56).
- 콘솔: 정보 밀도 우선, 표와 가는 선, 버튼 높이 40.

## 6. 말투

사람에게도, AI 비서에게도 같은 말투.

| 원칙 | 이렇게 | 이렇게 쓰지 않는다 |
|---|---|---|
| 짧게: 한 화면 한 문장, 버튼은 동사 하나 | 사진 한 장이면 등록돼요. | 간편하게 제품 사진을 업로드하여 등록을 완료해 보세요! |
| 숫자로: 형용사 대신 금액과 개수 | 처음 등록하면 150원. | 놀라운 리워드 혜택이 기다리고 있어요 |
| 맡기되, 묻는다: 결제 앞에서는 항상 확인 | 이걸로 살까요? 12,900원 | AI가 알아서 최적의 상품을 구매했습니다 |

- 사용자 앱은 "~해요" 체, 콘솔은 짧은 업무 말투("승인", "보류", "사유 필수").
- 느낌표, 이모지 쓰지 않는다.

## 7. 코드에서 쓰기

```dart
import 'package:nod_ui/nod_ui.dart';

MaterialApp(theme: buildNodTheme(density: NodDensity.app));      // 사용자 앱
MaterialApp(theme: buildNodTheme(density: NodDensity.console));  // 콘솔
MaterialApp(                                                     // 낮·밤
  theme: buildNodTheme(),
  darkTheme: buildNodTheme(brightness: Brightness.dark),
  themeMode: ThemeMode.system,
);

context.nod.mute;                   // 낮·밤에 맞는 색 (상수 대신)

const NodLogo(height: 24);          // 워드마크 (테마의 낮·밤을 따른다)
const NodMark(size: 48);            // 앱 아이콘 모양
const NodTag('대기', tone: NodTagTone.waiting);
FilledButton(style: nodDecisionButtonStyle(context), ...); // 레드 결정 버튼
```

시안 보드: https://claude.ai/artifact/Tp4VzMRoEQhmT5CUdx12Y1
