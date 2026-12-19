# 3D 방 굽기 (deploy/site/space/rooms)

1. `NM=<three@0.160.0이 있는 node_modules/> node extract.mjs prims.json`: 화면(deploy/site/space/index.html)의 BUILD 가구 배치를 뽑는다.
2. `pip install bpy` (블렌더 5.x, 파이썬 3.13) 뒤 `python room.py <방 종류>`: 블렌더로 모서리·쿠션·식물을 다듬고
   Cycles로 빛을 구워 `out/<방 종류>.json`(glTF, 이미지 포함)을 만든다. 거실처럼 두 칸짜리는 2048px, 나머지 1536px.
   `python room.py <방 종류> preview`는 굽지 않고 미리보기 그림만.
3. `out/*.json`을 `deploy/site/space/rooms/`로 옮긴다. 화면의 가구 배치(BUILD)를 바꾸면 그 방을 다시 굽는다.

방 하나 굽는 데 4코어 CPU로 3~6분.
