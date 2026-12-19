import fs from 'fs';
const NM = process.env.NM;
const THREE = await import(NM + 'three/build/three.module.js');
const { RoundedBoxGeometry } = await import(NM + 'three/examples/jsm/geometries/RoundedBoxGeometry.js');
const html = fs.readFileSync(new URL('../../deploy/site/space/index.html', import.meta.url), 'utf8');
let code = html.slice(html.indexOf('// ---------- 재질 ----------'), html.indexOf('// ---------- 제품 모양 ----------'));
// 구운 방 불러오기(BAKED…)부터는 화면에서만 쓴다
if (code.includes('\nconst BAKED')) code = code.slice(0, code.indexOf('\nconst BAKED'));
code = code.replace(/function texCanvas\(draw, n = 512\) \{[^\n]*\n/, 'function texCanvas() { return new THREE.Texture(); }\n');
code = code.replace(/geoCache\[k\] = new RoundedBoxGeometry\(([^;]*?)\)\)\); \}/, (m) => m);
code = code.replace('function rb(w, h, d, r) {', 'function rb(w, h, d, r) { const G = rb0(w, h, d, r); G.userData.rb = [w, h, d, r]; return G; }\nfunction rb0(w, h, d, r) {');
code = code.replace('function plant(g, x, z, s = 1) {', 'function plant(g, x, z, s = 1) { const o = new THREE.Object3D(); o.position.set(x, 0, z); o.userData.plant = s; g.add(o); return; ');
const fn = new Function('THREE', 'RoundedBoxGeometry', code + '\nreturn { BUILD, FLOOR, mats };');
const { BUILD, FLOOR, mats } = fn(THREE, RoundedBoxGeometry);
const keyOf = { get: (m) => Object.entries(mats).find(([k, v]) => v === m)?.[0] };
const W1 = { living: 2, desk: 2 };
const out = {};
for (const type of Object.keys(BUILD)) {
  const g = new THREE.Group(); const slots = [];
  const W = (W1[type] || 1) * 4, D = 4;
  BUILD[type](g, W, D, slots);
  g.updateMatrixWorld(true);
  const prims = [];
  g.traverse((o) => {
    if (o.userData.plant) { prims.push({ k: 'plant', s: o.userData.plant, m: o.matrixWorld.elements }); return; }
    if (!o.isMesh) return;
    const mat = o.material; const key = keyOf.get(mat) || 'unknown';
    const col = '#' + mat.color.getHexString(); const p = { mat: key, col, op: mat.opacity, em: mat.emissive ? mat.emissiveIntensity : 0, m: o.matrixWorld.elements };
    const geo = o.geometry;
    if (geo.userData.rb) { p.k = 'box'; [p.w, p.h, p.d, p.r] = geo.userData.rb; }
    else if (geo.type === 'CylinderGeometry') { p.k = 'cyl'; const q = geo.parameters; p.rt = q.radiusTop; p.rb = q.radiusBottom; p.h = q.height; p.seg = q.radialSegments; }
    else if (geo.type === 'SphereGeometry') { p.k = 'sph'; p.r = geo.parameters.radius; }
    else { p.k = geo.type; }
    prims.push(p);
  });
  out[type] = { W, D, floor: FLOOR[type] || 'wood', prims, slots };
}
fs.writeFileSync(process.argv[2], JSON.stringify(out));
console.log(Object.entries(out).map(([k, v]) => k + ':' + v.prims.length).join(' '));
