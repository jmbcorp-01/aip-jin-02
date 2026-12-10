// noddot.app 첫 화면의 3D 선반. 빌드: deploy/site-src/README.md
// 흑백 제품 다섯 개가 선반에 놓여 있고, 스크롤하면 곧 떨어질 제품(유산균)으로 다가간다.
// ?shot=grid 이면 판매자 구역에 쓰는 위에서 본 제품 진열 이미지를 그린다(정적 캡처용).
import * as THREE from 'three';
import { RoomEnvironment } from 'three/examples/jsm/environments/RoomEnvironment.js';
import { RoundedBoxGeometry } from 'three/examples/jsm/geometries/RoundedBoxGeometry.js';

const FONT = '"Apple SD Gothic Neo", "Malgun Gothic", "Noto Sans CJK KR", "Noto Sans KR", sans-serif';
const WALL = 0xededed;

function labelTexture(lines, { w = 512, h = 512, bg = '#ffffff', fg = '#1a1a1a', sub = '#8a8a8a', bars = true } = {}) {
  const c = document.createElement('canvas');
  c.width = w; c.height = h;
  const g = c.getContext('2d');
  g.fillStyle = bg; g.fillRect(0, 0, w, h);
  g.fillStyle = fg;
  g.font = `600 ${Math.round(w * 0.13)}px ${FONT}`;
  g.textBaseline = 'top';
  g.fillText(lines[0], w * 0.12, h * 0.30);
  g.fillStyle = sub;
  g.font = `500 ${Math.round(w * 0.07)}px ${FONT}`;
  if (lines[1]) g.fillText(lines[1], w * 0.12, h * 0.50);
  if (bars) {
    g.fillStyle = sub;
    g.fillRect(w * 0.12, h * 0.70, w * 0.5, h * 0.025);
    g.fillRect(w * 0.12, h * 0.76, w * 0.32, h * 0.025);
  }
  const t = new THREE.CanvasTexture(c);
  t.colorSpace = THREE.SRGBColorSpace;
  t.anisotropy = 8;
  return t;
}

const mat = {
  white: () => new THREE.MeshPhysicalMaterial({ color: 0xfafafa, roughness: 0.42, clearcoat: 0.3, clearcoatRoughness: 0.4 }),
  matte: () => new THREE.MeshStandardMaterial({ color: 0xf4f4f4, roughness: 0.85 }),
  black: () => new THREE.MeshPhysicalMaterial({ color: 0x161616, roughness: 0.28, clearcoat: 0.8, clearcoatRoughness: 0.15 }),
  dark: () => new THREE.MeshStandardMaterial({ color: 0x2b2b2b, roughness: 0.5 }),
  gray: () => new THREE.MeshStandardMaterial({ color: 0xbdbdbd, roughness: 0.5 }),
};

function lathe(points, segs = 64) {
  return new THREE.LatheGeometry(points.map(([r, y]) => new THREE.Vector2(r, y)), segs);
}

// 둥근 원통 옆면에 붙는 라벨
function wrapLabel(radius, y0, height, tex, arc = 1.6) {
  const geo = new THREE.CylinderGeometry(radius, radius, height, 48, 1, true, -arc / 2, arc);
  geo.translate(0, y0 + height / 2, 0);
  const m = new THREE.Mesh(geo, new THREE.MeshPhysicalMaterial({ map: tex, roughness: 0.5, clearcoat: 0.2 }));
  return m;
}

function shadowAll(o) {
  o.traverse((m) => { if (m.isMesh) { m.castShadow = true; m.receiveShadow = true; } });
  return o;
}

// 제품 ---------------------------------------------------------------
function dishSoap() {
  const g = new THREE.Group();
  const body = new THREE.Mesh(lathe([[0, 0], [0.5, 0], [0.56, 0.08], [0.57, 1.7], [0.5, 2.05], [0.3, 2.3], [0.22, 2.36], [0, 2.36]]), mat.white());
  body.scale.z = 0.62;
  g.add(body);
  const lab = wrapLabel(0.575, 0.45, 1.05, labelTexture(['주방세제', '1L']), 1.7);
  lab.scale.z = 0.62;
  g.add(lab);
  const cap = new THREE.Mesh(lathe([[0, 2.34], [0.24, 2.34], [0.24, 2.62], [0.18, 2.7], [0, 2.7]]), mat.dark());
  g.add(cap);
  return { g, top: 2.7 };
}

function handCream() {
  const g = new THREE.Group();
  const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.3, 0.3, 0.46, 48), mat.black());
  cap.position.y = 0.23;
  g.add(cap);
  const h = 2.0;
  const geo = lathe([[0.3, 0], [0.42, 0.05], [0.5, 0.4], [0.56, 1.2], [0.6, 1.8], [0.6, h], [0, h]], 64);
  const p = geo.attributes.position;
  for (let i = 0; i < p.count; i++) {
    const t = Math.min(1, p.getY(i) / h);
    p.setZ(i, p.getZ(i) * (1 - 0.88 * Math.pow(t, 0.9)));
    p.setX(i, p.getX(i) * (0.85 + 0.3 * t));
  }
  geo.computeVertexNormals();
  const body = new THREE.Mesh(geo, mat.white());
  body.position.y = 0.46;
  g.add(body);
  const crimp = new THREE.Mesh(new THREE.BoxGeometry(1.26, 0.16, 0.08), mat.white());
  crimp.position.y = 0.46 + h + 0.06;
  g.add(crimp);
  return { g, top: 0.46 + h + 0.14 };
}

function probiotics() {
  const g = new THREE.Group();
  const front = labelTexture(['유산균', '30포'], { w: 512, h: 440 });
  const side = labelTexture([''], { w: 256, h: 440, bars: false });
  const white = mat.matte();
  const box = new THREE.Mesh(new RoundedBoxGeometry(1.7, 1.45, 1.05, 4, 0.035), [
    new THREE.MeshStandardMaterial({ map: side, roughness: 0.85 }),
    new THREE.MeshStandardMaterial({ map: side, roughness: 0.85 }),
    white, white,
    new THREE.MeshStandardMaterial({ map: front, roughness: 0.85 }),
    white,
  ]);
  box.position.y = 0.725;
  g.add(box);
  const lid = new THREE.Mesh(new THREE.BoxGeometry(1.72, 0.012, 1.07), mat.gray());
  lid.position.y = 1.25;
  g.add(lid);
  return { g, top: 1.45 };
}

function shampoo() {
  const g = new THREE.Group();
  const body = new THREE.Mesh(lathe([[0, 0], [0.55, 0], [0.62, 0.1], [0.62, 1.9], [0.5, 2.2], [0.2, 2.35], [0, 2.35]]), mat.black());
  body.scale.z = 0.78;
  g.add(body);
  const lab = wrapLabel(0.625, 0.7, 0.8, labelTexture(['샴푸', '500ml'], { bg: '#161616', fg: '#f2f2f2', sub: '#7a7a7a' }), 1.3);
  lab.scale.z = 0.78;
  lab.material.roughness = 0.3;
  g.add(lab);
  const collar = new THREE.Mesh(new THREE.CylinderGeometry(0.22, 0.24, 0.2, 32), mat.dark());
  collar.position.y = 2.42;
  const stem = new THREE.Mesh(new THREE.CylinderGeometry(0.08, 0.08, 0.32, 24), mat.dark());
  stem.position.y = 2.68;
  const head = new THREE.Mesh(new RoundedBoxGeometry(0.34, 0.2, 0.34, 3, 0.04), mat.black());
  head.position.y = 2.9;
  const nozzle = new THREE.Mesh(new THREE.CylinderGeometry(0.05, 0.05, 0.5, 16), mat.black());
  nozzle.rotation.z = Math.PI / 2;
  nozzle.position.set(-0.38, 2.92, 0);
  g.add(collar, stem, head, nozzle);
  return { g, top: 3.0 };
}

function laundry() {
  const g = new THREE.Group();
  const front = labelTexture(['세탁세제', '3L'], { w: 512, h: 512 });
  const white = mat.white();
  const body = new THREE.Mesh(new RoundedBoxGeometry(1.75, 2.0, 1.1, 6, 0.22), white);
  body.position.y = 1.0;
  g.add(body);
  const lab = new THREE.Mesh(new THREE.PlaneGeometry(1.05, 1.05), new THREE.MeshStandardMaterial({ map: front, roughness: 0.6 }));
  lab.position.set(-0.18, 0.85, 0.552);
  g.add(lab);
  const neck = new THREE.Mesh(new THREE.CylinderGeometry(0.26, 0.26, 0.16, 32), white);
  neck.position.set(0.5, 2.06, 0);
  const cap = new THREE.Mesh(new THREE.CylinderGeometry(0.3, 0.3, 0.34, 40), mat.black());
  cap.position.set(0.5, 2.28, 0);
  const handle = new THREE.Mesh(new THREE.TorusGeometry(0.34, 0.09, 16, 40, Math.PI), white);
  handle.position.set(-0.35, 1.95, 0);
  g.add(neck, cap, handle);
  return { g, top: 2.45 };
}

export const PRODUCTS = [
  { make: dishSoap, x: -4.9, name: '주방세제 1L', left: 52, fill: 0.74 },
  { make: handCream, x: -2.45, name: '핸드크림 50ml', left: 45, fill: 0.62 },
  { make: probiotics, x: 0, name: '유산균 30포', left: 3, fill: 0.08, low: true },
  { make: shampoo, x: 2.45, name: '샴푸 500ml', left: 31, fill: 0.43, ry: -0.25 },
  { make: laundry, x: 4.9, name: '세탁세제 3L', left: 64, fill: 0.88, ry: 0.18 },
];

export function start(canvas, { onFrame, shot, productIndex = 0, turn = -0.35 } = {}) {
  const state0 = { top: 2 };
  let renderer;
  try {
    renderer = new THREE.WebGLRenderer({ canvas, antialias: true, alpha: shot === 'product', preserveDrawingBuffer: !!shot });
  } catch (e) {
    return null;
  }
  renderer.setPixelRatio(Math.min(window.devicePixelRatio, 2));
  renderer.outputColorSpace = THREE.SRGBColorSpace;
  renderer.toneMapping = THREE.NeutralToneMapping;
  renderer.toneMappingExposure = 1.0;
  renderer.shadowMap.enabled = true;
  renderer.shadowMap.type = THREE.VSMShadowMap;

  const scene = new THREE.Scene();
  scene.background = new THREE.Color(WALL);
  const pmrem = new THREE.PMREMGenerator(renderer);
  scene.environment = pmrem.fromScene(new RoomEnvironment(), 0.04).texture;
  scene.environmentIntensity = 0.55;

  scene.add(new THREE.HemisphereLight(0xffffff, 0xdddddd, 0.6));
  const sun = new THREE.DirectionalLight(0xffffff, 2.0);
  sun.position.set(-5, 9, 7);
  sun.castShadow = true;
  sun.shadow.mapSize.set(2048, 2048);
  sun.shadow.radius = 10;
  sun.shadow.blurSamples = 16;
  sun.shadow.bias = -0.0004;
  Object.assign(sun.shadow.camera, { left: -9, right: 9, top: 7, bottom: -3, near: 1, far: 30 });
  scene.add(sun);

  const wall = new THREE.Mesh(new THREE.PlaneGeometry(80, 40), new THREE.MeshStandardMaterial({ color: WALL, roughness: 1 }));
  wall.position.set(0, 4, -1.4);
  wall.receiveShadow = true;
  scene.add(wall);

  const anchors = [];
  if (shot === 'product') {
    // 한 제품만, 투명 바탕 + 바닥 그림자 (첫 화면 떠 있는 타일용)
    scene.background = null;
    wall.visible = false;
    const ground = new THREE.Mesh(new THREE.PlaneGeometry(20, 20), new THREE.ShadowMaterial({ opacity: 0.16 }));
    ground.rotation.x = -Math.PI / 2;
    ground.receiveShadow = true;
    scene.add(ground);
    const def = PRODUCTS[productIndex];
    const { g, top } = def.make();
    g.rotation.y = (def.ry || 0) + turn;
    scene.add(shadowAll(g));
    state0.top = top;
  } else if (shot === 'grid') {
    // 위에서 본 진열: 판매자 구역 이미지
    const floor = new THREE.Mesh(new THREE.PlaneGeometry(80, 80), new THREE.MeshStandardMaterial({ color: WALL, roughness: 1 }));
    floor.rotation.x = -Math.PI / 2;
    floor.receiveShadow = true;
    scene.add(floor);
    wall.visible = false;
    const cols = 9, rows = 5;
    let k = 0;
    for (let r = 0; r < rows; r++) {
      for (let c = 0; c < cols; c++) {
        const def = PRODUCTS[(c * 2 + r * 3 + (r % 2)) % PRODUCTS.length];
        const { g } = def.make();
        g.position.set((c - (cols - 1) / 2) * 2.5 + (r % 2) * 0.4, 0, (r - (rows - 1) / 2) * 2.6);
        g.rotation.y = ((k * 37) % 9 - 4) * 0.05 + (def.ry || 0);
        scene.add(shadowAll(g));
        k++;
      }
    }
  } else {
    const board = new THREE.Mesh(new THREE.BoxGeometry(40, 0.14, 1.9), new THREE.MeshStandardMaterial({ color: 0xffffff, roughness: 0.7 }));
    board.position.set(0, -0.07, -0.45);
    shadowAll(board);
    scene.add(board);
    for (const def of PRODUCTS) {
      const { g, top } = def.make();
      g.position.x = def.x;
      g.rotation.y = def.ry || 0;
      scene.add(shadowAll(g));
      anchors.push({ def, p: new THREE.Vector3(def.x, top + 0.45, 0) });
    }
  }

  const camera = new THREE.PerspectiveCamera(28, 1, 0.1, 200);
  const look = new THREE.Vector3();
  const state = { p: 0, mx: 0, my: 0, tx: 0, ty: 0, dirty: true };

  function size() {
    const w = canvas.clientWidth, h = canvas.clientHeight;
    renderer.setSize(w, h, false);
    camera.aspect = w / h;
    camera.updateProjectionMatrix();
    state.dirty = true;
  }

  const ease = (t) => t * t * (3 - 2 * t);
  function place() {
    if (shot === 'product') {
      camera.fov = 24;
      camera.position.set(2.2, state0.top * 0.5 + 3.2, 11.5);
      look.set(0, state0.top * 0.5, 0);
    } else if (shot === 'grid') {
      camera.fov = 30;
      camera.position.set(0, 26, 15);
      look.set(0, 0, 0.6);
    } else {
      const narrow = camera.aspect < 0.9;
      // 넓은 화면에선 선반 전체, 좁은 화면에선 가운데 세 개
      const wideDist = narrow ? 20 / Math.max(camera.aspect, 0.45) * 0.62 : Math.max(17, 24 / camera.aspect);
      const t = ease(Math.min(1, Math.max(0, state.p)));
      const from = new THREE.Vector3(0, 2.6, wideDist);
      const to = new THREE.Vector3(narrow ? 0 : -0.9, 1.5, narrow ? 9.5 : 6.4);
      camera.position.lerpVectors(from, to, t);
      camera.position.x += state.mx * 0.5 * (1 - t * 0.6);
      camera.position.y += state.my * 0.3;
      look.set(0, THREE.MathUtils.lerp(narrow ? 0.4 : 1.5, 0.9, t), 0);
      if (!narrow) look.y -= (1 - t) * 0.9;
    }
    camera.lookAt(look);
  }

  const v = new THREE.Vector3();
  function frame() {
    state.mx += (state.tx - state.mx) * 0.08;
    state.my += (state.ty - state.my) * 0.08;
    if (Math.abs(state.tx - state.mx) > 0.001 || Math.abs(state.ty - state.my) > 0.001) state.dirty = true;
    if (state.dirty) {
      place();
      renderer.render(scene, camera);
      if (onFrame) {
        const w = canvas.clientWidth, h = canvas.clientHeight;
        onFrame(anchors.map((a) => {
          v.copy(a.p).project(camera);
          return { def: a.def, x: (v.x * 0.5 + 0.5) * w, y: (-v.y * 0.5 + 0.5) * h };
        }), state.p);
      }
      state.dirty = false;
    }
    requestAnimationFrame(frame);
  }

  size();
  window.addEventListener('resize', size);
  requestAnimationFrame(frame);

  return {
    setProgress(p) { if (p !== state.p) { state.p = p; state.dirty = true; } },
    pointer(x, y) { state.tx = x; state.ty = y; },
  };
}
