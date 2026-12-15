import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' show Vertices;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';

/// 젤리 도트의 모습
enum JellyPose {
  hello, // 처음 인사: 눈 뜨고 가끔 끄덕
  nod, // 등록 완료: 웃는 눈, 신나게 끄덕
  reward, // 리워드 적립: 웃는 눈, 머리 위 동전
  think, // 확인 중: 갸웃, 위를 봄
  sleep, // 빈 화면: 납작하게 퍼져서 잠
  oops, // 안 됐을 때: 축 처짐, 아래를 봄
}

/// 콕(젤리 도트): 사용자 앱 캐릭터. 로고의 빨간 점(.)에서 나온 말랑한 점.
///
/// 그림 파일이 아니라 앱 안에서 직접 그리는 실시간 3D 모델이다(외부 패키지 없음).
/// 숨 쉬고, 끄덕이고, 눈을 깜빡인다. 누르면 출렁이고, 옆으로 밀면 몸을 돌렸다가 돌아온다.
/// 사용자 앱에서만 쓴다(등록 결과, 리워드, 빈 화면). 소개 사이트·콘솔에는 쓰지 않는다.
/// 움직임 줄이기를 켠 사람에게는 가만히 있다.
class Jelly extends StatefulWidget {
  const Jelly(this.pose, {super.key, this.size = 140, this.onTap});
  final JellyPose pose;
  final double size;

  /// 누르면 출렁인 뒤 부를 일 (하단 메뉴 가운데 콕: 카메라 열기)
  final VoidCallback? onTap;

  /// 테스트처럼 화면이 멈춰야 할 때 false (계속 움직이면 pumpAndSettle이 끝나지 않는다)
  static bool motion = true;

  @override
  State<Jelly> createState() => _JellyState();
}

class _JellyState extends State<Jelly> with SingleTickerProviderStateMixin {
  late final Ticker _ticker = createTicker(_tick);
  final _anim = _JellyAnim();
  Duration _last = Duration.zero;

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final still = !Jelly.motion || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (still && _ticker.isActive) _ticker.stop();
    if (!still && !_ticker.isActive) _ticker.start();
  }

  void _tick(Duration now) {
    final dt = ((now - _last).inMicroseconds / 1e6).clamp(0.0, 0.05);
    _last = now;
    setState(() => _anim.step(dt));
  }

  @override
  void dispose() {
    _ticker.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ExcludeSemantics(
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () {
          setState(_anim.poke);
          widget.onTap?.call();
        },
        onPanUpdate: (d) => setState(() => _anim.drag(d.delta.dx / widget.size)),
        onPanEnd: (_) => _anim.dragging = false,
        child: RepaintBoundary(
          child: CustomPaint(size: Size.square(widget.size), painter: _JellyPainter(widget.pose, _anim)),
        ),
      ),
    );
  }
}

/// 시간과 손가락으로 바뀌는 값들
class _JellyAnim {
  double t = 0;
  double poked = -10; // 마지막으로 누른 시각
  double yaw = 0;
  bool dragging = false;

  void step(double dt) {
    t += dt;
    if (!dragging) yaw *= math.exp(-5 * dt); // 손을 떼면 제자리로
  }

  void poke() => poked = t;

  void drag(double dx) {
    dragging = true;
    yaw = (yaw + dx * 3).clamp(-1.1, 1.1);
  }

  /// 누른 뒤 출렁임 (줄어드는 진동)
  double get jiggle {
    final a = t - poked;
    return a < 0 || a > 2.5 ? 0 : 0.18 * math.exp(-3.2 * a) * math.sin(17 * a);
  }
}

class _V {
  _V(this.x, this.y, this.z);
  double x, y, z;
}

class _JellyPainter extends CustomPainter {
  _JellyPainter(this.pose, this.a) : t = a.t, jig = a.jiggle, yaw = a.yaw;
  final JellyPose pose;
  final _JellyAnim a;
  final double t, jig, yaw;

  static const _rings = 30, _segs = 44;
  static final List<_V> _dirs = [
    for (var i = 0; i <= _rings; i++)
      for (var j = 0; j <= _segs; j++)
        _V(
          math.sin(math.pi * i / _rings) * math.cos(2 * math.pi * j / _segs),
          math.cos(math.pi * i / _rings),
          math.sin(math.pi * i / _rings) * math.sin(2 * math.pi * j / _segs),
        ),
  ];
  static final Uint16List _tris = () {
    final out = <int>[];
    for (var i = 0; i < _rings; i++) {
      for (var j = 0; j < _segs; j++) {
        final a = i * (_segs + 1) + j, b = a + _segs + 1;
        out.addAll([a, b, a + 1, a + 1, b, b + 1]);
      }
    }
    return Uint16List.fromList(out);
  }();

  /// 방향 → 몸 표면. 위는 둥근 지붕, 아래는 넓게 퍼지고 바닥은 판판하다 (찹쌀떡처럼).
  /// 바닥이 y=0, 꼭대기가 약 1.7.
  static _V shape(double dx, double dy, double dz) {
    var y = dy >= 0 ? 1.08 * dy : 0.8 * dy;
    final k = dy >= 0 ? 1.0 - 0.10 * dy : 1.0 + 0.14 * -dy;
    const floor = -0.6, soft = 0.07;
    y = floor + soft * math.log(1 + math.exp((y - floor) / soft));
    return _V(dx * k, y - floor, dz * k * 0.92);
  }

  // 모습마다 다른 기본값
  double get _tall => switch (pose) { JellyPose.think => 1.1, JellyPose.sleep => 0.8, JellyPose.oops => 0.9, _ => 1.0 };

  @override
  void paint(Canvas canvas, Size size) {
    final s = size.width;
    final scale = s / 2.8;
    final cx = s / 2, cy = s * 0.54;

    // 움직임: 숨쉬기, 끄덕임, 출렁임, 갸웃
    final breathe = pose == JellyPose.sleep ? 0.035 * math.sin(t * 2 * math.pi / 3.6) : 0.018 * math.sin(t * 2 * math.pi / 2.4);
    final every = switch (pose) { JellyPose.nod => 1.6, JellyPose.reward => 2.2, JellyPose.hello => 3.4, _ => 0.0 };
    var nodPitch = 0.0, nodSquash = 0.0;
    if (every > 0) {
      final ph = (t % every) / 0.9; // 0.9초 동안 두 번 끄덕
      if (ph < 1) {
        final w = math.sin(ph * 2 * math.pi * 2) * math.sin(ph * math.pi);
        nodPitch = (pose == JellyPose.hello ? 0.16 : 0.24) * math.max(0, w);
        nodSquash = 0.07 * math.max(0, w);
      }
    }
    final squash = breathe + nodSquash + jig;
    final sy = _tall * (1 - squash), sxz = (pose == JellyPose.sleep ? 1.12 : 1.0) * (1 + squash * 0.6);
    final roll = switch (pose) {
          JellyPose.think => 0.14 + 0.05 * math.sin(t * 1.3),
          JellyPose.oops => 0.04 * math.sin(t * 0.9),
          _ => 0.0,
        } +
        jig * 0.6;
    final pitch = nodPitch + (pose == JellyPose.oops ? 0.12 : 0) + jig * 0.3;
    final ry = yaw + 0.08 * math.sin(t * 0.7); // 살짝씩 둘러봄
    const view = 0.16; // 카메라가 살짝 위에서 내려다봄

    final cp = math.cos(pitch), sp = math.sin(pitch), cr = math.cos(roll), sr = math.sin(roll);
    final cyw = math.cos(ry), syw = math.sin(ry), cv = math.cos(view), sv = math.sin(view);
    // 몸 좌표(바닥 가운데가 원점) → 화면 앞쪽 좌표
    _V xf(double x, double y, double z) {
      x *= sxz;
      y *= sy;
      z *= sxz;
      // 끄덕(x축), 갸웃(z축), 둘러보기(y축), 카메라 각도
      var y1 = y * cp - z * sp, z1 = y * sp + z * cp;
      final x2 = x * cr - y1 * sr;
      y1 = x * sr + y1 * cr;
      final x3 = x2 * cyw + z1 * syw, z3 = -x2 * syw + z1 * cyw;
      return _V(x3, y1 * cv - z3 * sv, y1 * sv + z3 * cv);
    }

    Offset proj(_V p) {
      final k = 7 / (7 - p.z);
      return Offset(cx + p.x * scale * k, cy - (p.y - 0.8) * scale * k);
    }

    // 바닥 그림자
    final ground = proj(xf(0, 0, 0));
    canvas.drawOval(
      Rect.fromCenter(center: ground + Offset(0, s * 0.01), width: s * 0.74 * sxz, height: s * 0.11),
      Paint()..shader = RadialGradient(colors: [const Color(0x33000000), const Color(0x00000000)]).createShader(Rect.fromCenter(center: ground, width: s * 0.74 * sxz, height: s * 0.11)),
    );

    // 몸: 꼭짓점 변형 → 면 법선 → 조명 → 뒤에서부터 칠하기
    final n = _dirs.length;
    final pts = List<_V>.generate(n, (i) {
      final d = _dirs[i];
      final p = shape(d.x, d.y, d.z);
      // 눌렸을 때 옆구리가 물결치듯
      final wob = jig * 0.25 * math.sin(p.y * 4 + t * 9);
      return xf(p.x * (1 + wob), p.y, p.z * (1 + wob));
    });
    final nx = Float64List(n), ny = Float64List(n), nz = Float64List(n);
    for (var i = 0; i < _tris.length; i += 3) {
      final p0 = pts[_tris[i]], p1 = pts[_tris[i + 1]], p2 = pts[_tris[i + 2]];
      final ax = p1.x - p0.x, ay = p1.y - p0.y, az = p1.z - p0.z;
      final bx = p2.x - p0.x, by = p2.y - p0.y, bz = p2.z - p0.z;
      final fx = ay * bz - az * by, fy = az * bx - ax * bz, fz = ax * by - ay * bx;
      for (var k = 0; k < 3; k++) {
        final v = _tris[i + k];
        nx[v] -= fx;
        ny[v] -= fy;
        nz[v] -= fz;
      }
    }
    final pos = Float32List(n * 2);
    final cols = Int32List(n);
    final lx = -0.45, ly = 0.75, lz = 0.5, ll = math.sqrt(lx * lx + ly * ly + lz * lz);
    final hx = lx / ll, hy = ly / ll, hz = lz / ll + 1, hl = math.sqrt(hx * hx + hy * hy + hz * hz);
    for (var i = 0; i < n; i++) {
      final l = math.sqrt(nx[i] * nx[i] + ny[i] * ny[i] + nz[i] * nz[i]) + 1e-9;
      final ux = nx[i] / l, uy = ny[i] / l, uz = nz[i] / l;
      final o = proj(pts[i]);
      pos[i * 2] = o.dx;
      pos[i * 2 + 1] = o.dy;
      // 감싸는 확산광(젤리 속으로 빛이 스며든 느낌) + 가장자리 투과광 + 좁은 반사광
      final dif = ((ux * lx + uy * ly + uz * lz) / ll + 0.55) / 1.55;
      final d = dif.clamp(0.0, 1.0);
      final rim = math.pow(1 - uz.clamp(0.0, 1.0), 2.2).toDouble();
      final nh = ((ux * hx + uy * hy + uz * hz) / hl).clamp(0.0, 1.0);
      final spec = 0.22 * math.pow(nh, 36) + 0.07 * math.pow(nh, 6);
      // 젤리 속으로 들어온 빛이 아래쪽 가장자리에서 비쳐 나옴
      final glow = (rim * (0.5 - 0.5 * uy)).clamp(0.0, 1.0);
      final low = (_dirs[i].y < -0.55) ? 0.82 : 1.0; // 바닥 쪽은 조금 어둡게
      var r = (0.50 + 0.36 * d + 0.18 * glow) * low;
      var g = (0.04 + 0.07 * d + 0.06 * glow) * low;
      var b = (0.06 + 0.08 * d + 0.06 * glow) * low;
      r += spec;
      g += spec;
      b += spec;
      cols[i] = (0xFF << 24) | (_c(r) << 16) | (_c(g) << 8) | _c(b);
    }
    // 앞을 보는 면만, 먼 것부터
    final front = <int>[];
    final depth = <double>[];
    for (var i = 0; i < _tris.length; i += 3) {
      final a0 = _tris[i] * 2, a1 = _tris[i + 1] * 2, a2 = _tris[i + 2] * 2;
      final cross = (pos[a1] - pos[a0]) * (pos[a2 + 1] - pos[a0 + 1]) - (pos[a1 + 1] - pos[a0 + 1]) * (pos[a2] - pos[a0]);
      if (cross <= 0) continue;
      front.add(i);
      depth.add(pts[_tris[i]].z + pts[_tris[i + 1]].z + pts[_tris[i + 2]].z);
    }
    final order = List<int>.generate(front.length, (i) => i)..sort((p, q) => depth[p].compareTo(depth[q]));
    final idx = Uint16List(front.length * 3);
    for (var k = 0; k < order.length; k++) {
      final i = front[order[k]];
      idx[k * 3] = _tris[i];
      idx[k * 3 + 1] = _tris[i + 1];
      idx[k * 3 + 2] = _tris[i + 2];
    }
    canvas.drawVertices(
      Vertices.raw(VertexMode.triangles, pos, colors: cols, indices: idx),
      BlendMode.dst,
      Paint()..isAntiAlias = true,
    );

    // 눈: 몸 표면에 붙어 같이 움직인다
    final look = switch (pose) {
      JellyPose.think => const Offset(0.07, 0.07),
      JellyPose.oops => const Offset(0, -0.08),
      _ => Offset.zero,
    };
    final blink = (t % 4.3) < 0.13 && (pose == JellyPose.hello || pose == JellyPose.think);
    for (final side in [-1.0, 1.0]) {
      final dx = side * 0.27 + look.dx, dy = 0.1 + look.dy;
      final dz = math.sqrt(math.max(0, 1 - dx * dx - dy * dy));
      final p = shape(dx, dy, dz);
      final c = xf(p.x, p.y, p.z + 0.01);
      // 표면이 화면을 얼마나 보고 있는지 (옆으로 돌면 눈이 납작해지고 사라짐)
      final nn = xf(dx, dy / _tall, dz);
      final o = xf(0, 0, 0);
      final fz = (nn.z - o.z);
      if (fz < 0.35) continue;
      final e = proj(c);
      final w = s * 0.036 * fz.clamp(0.0, 1.0), h = s * 0.056;
      canvas.save();
      canvas.translate(e.dx, e.dy);
      canvas.rotate(-roll);
      final ink = Paint()..color = const Color(0xFF0A0A0A);
      final line = Paint()
        ..color = const Color(0xFF0A0A0A)
        ..style = PaintingStyle.stroke
        ..strokeCap = StrokeCap.round
        ..strokeWidth = s * 0.016;
      switch (pose) {
        case JellyPose.nod || JellyPose.reward:
          // 웃는 눈 ∩
          canvas.drawArc(Rect.fromCenter(center: Offset(0, h * 0.25), width: w * 2.1, height: h * 0.9), math.pi * 1.1, math.pi * 0.8, false, line);
        case JellyPose.sleep:
          // 감은 눈 ‿
          canvas.drawArc(Rect.fromCenter(center: Offset(0, -h * 0.2), width: w * 2.3, height: h * 0.7), math.pi * 0.15, math.pi * 0.7, false, line);
        case _ when blink:
          canvas.drawLine(Offset(-w * 0.8, 0), Offset(w * 0.8, 0), line);
        case _:
          final small = pose == JellyPose.oops ? 0.75 : 1.0;
          canvas.drawOval(Rect.fromCenter(center: Offset.zero, width: w * 2 * small, height: h * 1.25 * small), ink);
          canvas.drawCircle(Offset(-w * 0.35, -h * 0.28), s * 0.009, Paint()..color = const Color(0xCCFFFFFF));
      }
      canvas.restore();
    }

    // 리워드: 머리 위에서 도는 동전
    if (pose == JellyPose.reward) {
      final top = proj(xf(0, 1.7 + 0.26 + 0.05 * math.sin(t * 3), 0));
      final spin = math.cos(t * 2.4);
      final r = s * 0.13;
      final face = Rect.fromCenter(center: top, width: 2 * r * spin.abs().clamp(0.08, 1.0), height: r * 0.62);
      canvas.drawOval(face.shift(Offset(0, s * 0.018)), Paint()..color = const Color(0xFFBDBDBD));
      canvas.drawOval(
        face,
        Paint()
          ..shader = LinearGradient(
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
            colors: [const Color(0xFFFFFFFF), const Color(0xFFE3E3E3)],
          ).createShader(face),
      );
    }
  }

  static int _c(double v) => (v.clamp(0.0, 1.0) * 255).round();

  @override
  bool shouldRepaint(_JellyPainter old) => true;
}
