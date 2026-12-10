# noddot.app 랜딩 이미지 원본

`deploy/site/img/*.webp` 는 여기 있는 3D 장면(three.js)을 렌더링해 만든 정지 이미지입니다. 사이트에는 이미지 파일만 올라가고 three.js는 올라가지 않습니다.

다시 만들려면:

1. 아무 폴더에서 `npm i three@0.187.0 esbuild`
2. `npx esbuild deploy/site-src/entry.js --bundle --minify --format=iife --outfile=deploy/site-src/shelf.bundle.js --alias:three=<그 폴더>/node_modules/three`
3. `deploy/site-src` 를 정적 서버로 열고 `render.html?shot=product&i=0..4&t=<회전>` (투명 바탕 한 제품) 또는 `render.html?shot=grid` (위에서 본 진열)을 브라우저에서 캡처
4. 투명 여백을 잘라 webp로 저장

`shelf.bundle.js` 는 빌드 결과라 저장소에 넣지 않습니다.
