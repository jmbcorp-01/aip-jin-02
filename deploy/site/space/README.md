# 우리 집 3D 공간 (noddot.app/space/)

사용자 앱의 "우리 집에서 보기"가 앱 안 창(WebView)으로 여는 화면. 앱은 `?app=1`로 열고,
`window.nodLoad({products, space, map, fallback, bigText})`로 재구매 목록·공간 상태·분류→방 표를 넘긴다.
화면은 `NodApp.postMessage`(앱) 또는 `parent.postMessage`(앱 웹 빌드의 iframe)로 알린다:
`ready`, `save`(space), `open`(product_id, 다시 사기), `back`.

- `rooms/<방 종류>.json`: 블렌더에서 가구·바닥을 만들고 빛을 구운 glTF(JSON, 이미지 포함). 화면은 지금 보이는 방만 받는다.
  만드는 법: `tools/space3d/`(extract.mjs로 이 화면의 가구 배치를 뽑고, room.py를 블렌더(pip bpy)로 돌려 굽는다).
- 벽은 화면이 실시간으로 그린다(카메라 쪽 벽 자동 낮춤). 굽지 못한 방은 코드로 만든 방으로 대신 보여 준다(`?proc`도 같음).
- `vendor/`: three.js 0.160.0 (MIT, vendor/LICENSE) 중 쓰는 파일만.
- 디자인 시안: "nod. 디자인 시안 (최종 모음)"의 "3D 내 공간 · 내 등록 (시안 12/19)".
