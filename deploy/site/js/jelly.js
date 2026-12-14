// 콕(젤리 도트): nod. 캐릭터. 로고의 빨간 점(.)에서 나온 말랑한 점.
// 사용자 앱(apps/user_app_flutter/lib/ui/jelly.dart)과 같은 모양·움직임을 WebGL로 그린다. 외부 라이브러리 없음.
// 쓰는 법: const j = NodJelly.mount(el, { size: 96 }); j.wake();  (깨어나기 전에는 눈 감은 작은 점)
(function () {
  'use strict';
  const RINGS = 30, SEGS = 44;

  // 방향 → 몸 표면 (앱과 같은 식). 바닥 y=0, 꼭대기 약 1.7
  function shape(dx, dy, dz) {
    let y = dy >= 0 ? 1.08 * dy : 0.8 * dy;
    const k = dy >= 0 ? 1 - 0.1 * dy : 1 + 0.14 * -dy;
    const floor = -0.6, soft = 0.07;
    y = floor + soft * Math.log(1 + Math.exp((y - floor) / soft));
    return [dx * k, y - floor, dz * k * 0.92];
  }

  const dirs = [];
  for (let i = 0; i <= RINGS; i++) for (let j = 0; j <= SEGS; j++) {
    const th = Math.PI * i / RINGS, ph = 2 * Math.PI * j / SEGS;
    dirs.push([Math.sin(th) * Math.cos(ph), Math.cos(th), Math.sin(th) * Math.sin(ph)]);
  }
  const tris = [];
  for (let i = 0; i < RINGS; i++) for (let j = 0; j < SEGS; j++) {
    const a = i * (SEGS + 1) + j, b = a + SEGS + 1;
    tris.push(a, b, a + 1, a + 1, b, b + 1);
  }
  const base = dirs.map((d) => shape(d[0], d[1], d[2]));

  const VS = `attribute vec3 p; attribute vec3 n; uniform vec2 sc; uniform float cy; varying vec3 vn; varying float vy;
    void main(){ float k = 7.0/(7.0-p.z); vn = n; vy = p.y; gl_Position = vec4(p.x*sc.x*k, (p.y-0.8)*sc.y*k + cy, -p.z*0.1, 1.0); }`;
  // 감싸는 확산광(젤리 속으로 스며든 빛) + 아래 가장자리 투과광 + 넓고 부드러운 반사광
  const FS = `precision mediump float; varying vec3 vn; varying float vy;
    void main(){ vec3 n = normalize(vn); vec3 L = normalize(vec3(-0.45,0.75,0.5)); vec3 H = normalize(L+vec3(0.,0.,1.));
      float d = clamp((dot(n,L)+0.55)/1.55,0.,1.); float rim = pow(1.0-clamp(n.z,0.,1.),2.2);
      float glow = clamp(rim*(0.5-0.5*n.y),0.,1.); float nh = clamp(dot(n,H),0.,1.);
      float spec = 0.22*pow(nh,36.0)+0.07*pow(nh,6.0); float low = vy < 0.12 ? 0.85 : 1.0;
      vec3 c = vec3(0.50+0.36*d+0.18*glow, 0.04+0.07*d+0.06*glow, 0.06+0.08*d+0.06*glow)*low + spec;
      gl_FragColor = vec4(c,1.0); }`;

  function mount(host, opt) {
    const size = (opt && opt.size) || 96;
    const reduced = matchMedia('(prefers-reduced-motion: reduce)').matches;
    host.style.position = 'relative';
    host.style.width = host.style.height = size + 'px';
    host.style.flex = '0 0 auto';
    host.setAttribute('aria-hidden', 'true');
    const dpr = Math.min(2, devicePixelRatio || 1);
    const mk = (tag) => { const c = document.createElement(tag); Object.assign(c.style, { position: 'absolute', inset: '0', width: size + 'px', height: size + 'px' }); c.width = c.height = Math.round(size * dpr); host.appendChild(c); return c; };
    const shadow = mk('canvas'), cv = mk('canvas'), ov = mk('canvas');
    const gl = cv.getContext('webgl', { antialias: true, premultipliedAlpha: true, alpha: true });
    if (!gl) { host.remove(); return { wake() {} }; }
    const prog = gl.createProgram();
    [[gl.VERTEX_SHADER, VS], [gl.FRAGMENT_SHADER, FS]].forEach(([t, src]) => { const s = gl.createShader(t); gl.shaderSource(s, src); gl.compileShader(s); gl.attachShader(prog, s); });
    gl.linkProgram(prog); gl.useProgram(prog);
    const pb = gl.createBuffer(), nb = gl.createBuffer(), ib = gl.createBuffer();
    gl.bindBuffer(gl.ELEMENT_ARRAY_BUFFER, ib); gl.bufferData(gl.ELEMENT_ARRAY_BUFFER, new Uint16Array(tris), gl.STATIC_DRAW);
    const ap = gl.getAttribLocation(prog, 'p'), an = gl.getAttribLocation(prog, 'n');
    const uSc = gl.getUniformLocation(prog, 'sc'), uCy = gl.getUniformLocation(prog, 'cy');
    gl.enable(gl.DEPTH_TEST); gl.enable(gl.CULL_FACE); gl.cullFace(gl.BACK); gl.frontFace(gl.CW);
    const P = new Float32Array(dirs.length * 3), N = new Float32Array(dirs.length * 3);
    const g2 = ov.getContext('2d'), sh = shadow.getContext('2d');

    const st = { t: 0, awake: 0, wakeAt: -1, poked: -10, yaw: 0, yawTo: 0 };
    host.addEventListener('pointerenter', () => { st.poked = st.t; });
    host.addEventListener('click', () => { st.poked = st.t; });
    addEventListener('pointermove', (e) => { const r = host.getBoundingClientRect(); st.yawTo = Math.max(-0.7, Math.min(0.7, (e.clientX - (r.left + r.width / 2)) / 500)); });

    function frame(t) {
      const S = size * dpr;
      // 깨어남: 0 = 작은 점(마침표), 1 = 젤리 도트
      const w = st.wakeAt < 0 ? 0 : Math.min(1, (t - st.wakeAt) / 1.1);
      const grow = w < 1 ? 1 - Math.pow(1 - w, 3) * (1 + 2.2 * w) : 1; // 살짝 넘쳤다 돌아옴
      const g = 0.16 + 0.84 * Math.max(0, grow);
      const blob = Math.min(1, w * 1.4); // 동그란 점 → 찹쌀떡 모양
      const jigA = t - st.poked, jig = jigA < 0 || jigA > 2.5 ? 0 : 0.18 * Math.exp(-3.2 * jigA) * Math.sin(17 * jigA);
      let nodP = 0, nodS = 0;
      const since = t - st.wakeAt - 1.0;
      if (w >= 1 && since > 0) { const ph = (since % 3.4) / 0.9; if (ph < 1) { const v = Math.sin(ph * 4 * Math.PI) * Math.sin(ph * Math.PI); nodP = 0.22 * Math.max(0, v); nodS = 0.07 * Math.max(0, v); } }
      const squash = 0.018 * Math.sin(t * 2 * Math.PI / 2.4) * blob + nodS + jig;
      const sy = (1 - squash) * g, sxz = (1 + squash * 0.6) * g;
      const roll = jig * 0.6, pitch = nodP + jig * 0.3;
      st.yaw += (st.yawTo * blob - st.yaw) * 0.06;
      const ry = st.yaw + 0.08 * Math.sin(t * 0.7) * blob, view = 0.16;
      const cp = Math.cos(pitch), sp = Math.sin(pitch), cr = Math.cos(roll), sr = Math.sin(roll), cyw = Math.cos(ry), syw = Math.sin(ry), cvv = Math.cos(view), svv = Math.sin(view);
      const xf = (x, y, z) => { x *= sxz; y *= sy; z *= sxz; let y1 = y * cp - z * sp; const z1 = y * sp + z * cp; const x2 = x * cr - y1 * sr; y1 = x * sr + y1 * cr; const x3 = x2 * cyw + z1 * syw, z3 = -x2 * syw + z1 * cyw; return [x3, y1 * cvv - z3 * svv, y1 * svv + z3 * cvv]; };
      // 점일 때는 공 모양(중심 0.8 높이), 깨어나며 몸 모양으로
      for (let i = 0; i < dirs.length; i++) {
        const d = dirs[i], b = base[i];
        const wob = jig * 0.25 * Math.sin(b[1] * 4 + t * 9);
        const x = (d[0] * 0.8 * (1 - blob) + b[0] * blob) * (1 + wob), y = (d[1] * 0.8 + 0.8) * (1 - blob) + b[1] * blob, z = (d[2] * 0.8 * (1 - blob) + b[2] * blob) * (1 + wob);
        const v = xf(x, y, z); P[i * 3] = v[0]; P[i * 3 + 1] = v[1]; P[i * 3 + 2] = v[2];
      }
      N.fill(0);
      for (let i = 0; i < tris.length; i += 3) {
        const a = tris[i] * 3, b = tris[i + 1] * 3, c = tris[i + 2] * 3;
        const ax = P[b] - P[a], ay = P[b + 1] - P[a + 1], az = P[b + 2] - P[a + 2], bx = P[c] - P[a], by = P[c + 1] - P[a + 1], bz = P[c + 2] - P[a + 2];
        const fx = ay * bz - az * by, fy = az * bx - ax * bz, fz = ax * by - ay * bx;
        for (const k of [a, b, c]) { N[k] -= fx; N[k + 1] -= fy; N[k + 2] -= fz; }
      }
      gl.viewport(0, 0, S, S); gl.clearColor(0, 0, 0, 0); gl.clear(gl.COLOR_BUFFER_BIT | gl.DEPTH_BUFFER_BIT);
      gl.bindBuffer(gl.ARRAY_BUFFER, pb); gl.bufferData(gl.ARRAY_BUFFER, P, gl.DYNAMIC_DRAW); gl.enableVertexAttribArray(ap); gl.vertexAttribPointer(ap, 3, gl.FLOAT, false, 0, 0);
      gl.bindBuffer(gl.ARRAY_BUFFER, nb); gl.bufferData(gl.ARRAY_BUFFER, N, gl.DYNAMIC_DRAW); gl.enableVertexAttribArray(an); gl.vertexAttribPointer(an, 3, gl.FLOAT, false, 0, 0);
      const scale = 2 / 2.8; gl.uniform2f(uSc, scale, scale); gl.uniform1f(uCy, -0.08);
      gl.drawElements(gl.TRIANGLES, tris.length, gl.UNSIGNED_SHORT, 0);

      const proj = (v) => { const k = 7 / (7 - v[2]); return [S / 2 + v[0] * S / 2.8 * k, S * 0.54 - (v[1] - 0.8) * S / 2.8 * k]; };
      // 바닥 그림자
      sh.clearRect(0, 0, S, S);
      const gp = proj(xf(0, 0, 0)), gw = S * 0.37 * sxz, gh = S * 0.055;
      const grd = sh.createRadialGradient(0, 0, 0, 0, 0, 1); grd.addColorStop(0, 'rgba(0,0,0,.22)'); grd.addColorStop(1, 'rgba(0,0,0,0)');
      sh.save(); sh.translate(gp[0], gp[1] + S * 0.01); sh.scale(gw, gh); sh.fillStyle = grd; sh.beginPath(); sh.arc(0, 0, 1, 0, 7); sh.fill(); sh.restore();
      // 눈
      g2.clearRect(0, 0, S, S);
      const open = Math.max(0, Math.min(1, (w - 0.55) / 0.3)) * (((t % 4.3) < 0.13 && w >= 1) ? 0.08 : 1);
      for (const side of [-1, 1]) {
        const dx = side * 0.27, dy = 0.1, dz = Math.sqrt(1 - dx * dx - dy * dy);
        const bp = shape(dx, dy, dz), sp0 = [dx * 0.8, dy * 0.8 + 0.8, dz * 0.8];
        const c = xf(sp0[0] * (1 - blob) + bp[0] * blob, sp0[1] * (1 - blob) + bp[1] * blob, (sp0[2] * (1 - blob) + bp[2] * blob) + 0.01);
        const nn = xf(dx, dy, dz), o = xf(0, 0, 0), fz = (nn[2] - o[2]) / g;
        if (fz < 0.35) continue;
        const e = proj(c), ew = S * 0.036 * Math.min(1, fz) * g, eh = S * 0.056 * g;
        g2.save(); g2.translate(e[0], e[1]); g2.rotate(-roll); g2.fillStyle = g2.strokeStyle = '#0A0A0A';
        if (open < 0.2) { g2.lineWidth = S * 0.014 * g; g2.lineCap = 'round'; g2.beginPath(); g2.moveTo(-ew * 0.8, 0); g2.lineTo(ew * 0.8, 0); g2.stroke(); }
        else {
          g2.beginPath(); g2.ellipse(0, 0, ew, eh * 0.625 * open, 0, 0, 7); g2.fill();
          g2.fillStyle = 'rgba(255,255,255,.8)'; g2.beginPath(); g2.arc(-ew * 0.35, -eh * 0.28 * open, S * 0.009 * g, 0, 7); g2.fill();
        }
        g2.restore();
      }
    }

    let last = performance.now();
    function loop(now) {
      st.t += Math.min(0.05, (now - last) / 1000); last = now;
      frame(st.t);
      if (!reduced) requestAnimationFrame(loop);
    }
    if (reduced) { st.wakeAt = -10; st.t = 0; frame(0); }
    else requestAnimationFrame(loop);
    return {
      wake() { if (st.wakeAt < 0) { st.wakeAt = st.t; if (reduced) { st.wakeAt = -10; frame(0); } } },
    };
  }

  window.NodJelly = { mount };
})();
