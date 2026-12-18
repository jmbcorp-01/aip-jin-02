import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'home.dart';
import 'mission.dart';
import 'register.dart';

/// 승인 축하: 관제에서 등록이 승인되면, 앱을 켜거나 푸시를 눌러 들어올 때 콕이 전체 화면으로 축하한다.
/// 시안: "nod. 디자인 시안 (최종 모음)" 캔버스 "승인 축하 콕 (시안 12/18)".
///
/// - 서버(celebrate.pending)가 "마지막으로 본 뒤 승인된 것"을 묶어 준다. 본 뒤 celebrate.seen으로 적는다.
/// - kind: one(한 개) · many(여러 개를 한 화면에) · big(처음 등록 보너스·레벨업, 검은 특별판).
/// - full이 false면(오늘 이미 전체 화면을 봄) 위에서 내려오는 토스트 한 줄로.
/// - 금액·기준 개수는 서버가 관제 설정값으로 계산해 준 그대로 쓴다.
/// - 움직임 줄이기를 켠 사람에게는 처음부터 다 놓인 화면을 보여 준다.
class ApprovalCelebrate extends StatefulWidget {
  const ApprovalCelebrate({super.key});

  /// 테스트에서 끌 때 false
  static bool enabled = true;

  /// 푸시를 눌러 들어왔을 때 다시 확인하게 (push.dart)
  static final recheck = ValueNotifier<int>(0);

  static Completer<void>? _active;

  /// 지금 축하 중이면 끝날 때까지 기다린다 (다른 알림이 겹치지 않게)
  static Future<void> idle() =>
      (_active?.future ?? Future.value()).timeout(const Duration(seconds: 15), onTimeout: () {});

  /// 테스트: 이전 테스트에서 남은 상태를 지운다
  @visibleForTesting
  static void reset() => _active = null;

  @override
  State<ApprovalCelebrate> createState() => _ApprovalCelebrateState();
}

class _ApprovalCelebrateState extends State<ApprovalCelebrate> {
  AppLifecycleListener? _life;

  @override
  void initState() {
    super.initState();
    if (!ApprovalCelebrate.enabled) return;
    _check();
    _life = AppLifecycleListener(onResume: _check);
    ApprovalCelebrate.recheck.addListener(_check);
  }

  @override
  void dispose() {
    _life?.dispose();
    ApprovalCelebrate.recheck.removeListener(_check);
    super.dispose();
  }

  Future<void> _check() async {
    if (ApprovalCelebrate._active != null) return;
    final done = ApprovalCelebrate._active = Completer<void>();
    try {
      final p = await gateway.celebratePending();
      if (p['show'] != true || !mounted) return;
      final full = p['full'] != false;
      if (full) {
        final next = await Navigator.of(context).push<String>(PageRouteBuilder(
          opaque: true,
          transitionDuration: NodMotion.quick,
          reverseTransitionDuration: NodMotion.quick,
          pageBuilder: (_, __, ___) => CelebratePage(data: p),
          transitionsBuilder: (_, a, __, child) => FadeTransition(opacity: a, child: child),
        ));
        gateway.celebrateSeen(p['as_of'] as String?, full: true).catchError((_) => <String, dynamic>{});
        if (!mounted) return;
        switch (next) {
          case 'scan':
            startRegistration(context);
          case 'rewards':
            homeTab.value = 2;
          case 'reviews':
            openReviews(context);
        }
      } else {
        showNodToast(context, toastText(p), key: const Key('celebrate-toast'), icon: const Jelly(JellyPose.nod, size: 28));
        NodHaptics.success();
        gateway.celebrateSeen(p['as_of'] as String?, full: false).catchError((_) => <String, dynamic>{});
      }
    } catch (_) {
      // 축하는 덤: 못 불러오면 다음에
    } finally {
      ApprovalCelebrate._active = null;
      done.complete();
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

int _amt(Object? m) => ((m as Map?)?['amount'] as num? ?? 0).toInt();

/// 오늘 두 번째부터: 토스트 한 줄
String toastText(Json p) {
  final n = p['count'] as int? ?? 0;
  final total = _amt(p['total']);
  final head = n > 1 ? tr('{0}개가 확인됐어요', [n]) : tr('확인됐어요');
  return total > 0 ? tr('{0} · 들어올 리워드 +{1}', [head, won(total)]) : head;
}

/// "12월 25일부터 쓸 수 있어요"
String? fromText(Json p) {
  final s = p['available_from'] as String?;
  if (s == null) return null;
  final d = DateTime.tryParse(s)?.toLocal();
  return d == null ? null : tr('{0}월 {1}일부터', [d.month, d.day]);
}

/// 축하 전체 화면. 닫힐 때 다음에 갈 곳을 돌려준다 (scan · rewards · reviews · null).
class CelebratePage extends StatefulWidget {
  const CelebratePage({super.key, required this.data});
  final Json data;

  @override
  State<CelebratePage> createState() => _CelebratePageState();
}

class _CelebratePageState extends State<CelebratePage> with SingleTickerProviderStateMixin {
  late final String kind = widget.data['kind'] as String? ?? 'one';
  late final double _seconds = switch (kind) { 'many' => 5.0, 'big' => 6.0, _ => 4.0 };
  late final AnimationController _c =
      AnimationController(vsync: this, duration: Duration(milliseconds: (_seconds * 1000).round()));
  bool _still = false;
  bool _buzzed = false;
  bool _closed = false;
  Timer? _auto;

  @override
  void initState() {
    super.initState();
    _c.addListener(_onTick);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (_c.isAnimating || _c.value > 0 || _auto != null) return;
    _still = !Jelly.motion || (MediaQuery.maybeDisableAnimationsOf(context) ?? false);
    if (_still) {
      _c.value = 1; // 움직임 없이 다 놓인 화면
      _auto = Timer(Duration(milliseconds: (_seconds * 1000).round()), () => _close(null));
    } else {
      _c.forward().whenComplete(() => _close(null));
    }
  }

  void _onTick() {
    final t = _c.value * _seconds;
    if (!_buzzed && t >= 0.5) {
      _buzzed = true;
      NodHaptics.success(); // 콕이 착지할 때 한 번
    }
  }

  void _close(String? next) {
    if (_closed || !mounted) return;
    _closed = true;
    _auto?.cancel();
    Navigator.of(context).pop(next);
  }

  @override
  void dispose() {
    _auto?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final dark = kind == 'big';
    final bg = dark ? NodGray.g900 : Theme.of(context).colorScheme.surface;
    return Scaffold(
      key: Key('celebrate-$kind'),
      backgroundColor: bg,
      body: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _close(null),
        child: AnimatedBuilder(
          animation: _c,
          builder: (context, _) {
            final t = _c.value * _seconds;
            return Stack(children: [
              if (dark) Positioned.fill(child: IgnorePointer(child: CustomPaint(painter: _Confetti(t, _still)))),
              SafeArea(
                child: Column(children: [
                  _Bar(value: _still ? 1 : _c.value, dark: dark, onClose: () => _close(null)),
                  Expanded(
                    child: switch (kind) {
                      'many' => _Many(data: widget.data, t: t),
                      'big' => _Big(data: widget.data, t: t),
                      _ => _One(data: widget.data, t: t),
                    },
                  ),
                  Padding(padding: const EdgeInsets.fromLTRB(20, 8, 20, 20), child: _buttons(context, dark)),
                ]),
              ),
            ]);
          },
        ),
      ),
    );
  }

  Widget _buttons(BuildContext context, bool dark) {
    final nod = context.nod;
    switch (kind) {
      case 'many':
        return Row(children: [
          Expanded(
            child: FilledButton.tonal(
              key: const Key('celebrate-history'),
              onPressed: () => _close('rewards'),
              child: Text(tr('내역 보기')),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: FilledButton(key: const Key('celebrate-ok'), onPressed: () => _close(null), child: Text(tr('좋아요')))),
        ]);
      case 'big':
        final lv = widget.data['level_up'] as Map?;
        final review = lv != null && ((lv['slots_per_review'] as num?) ?? 0) > 0;
        final white = FilledButton.styleFrom(backgroundColor: Colors.white, foregroundColor: NodGray.g900);
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          FilledButton(
            key: const Key('celebrate-ok'),
            style: white,
            onPressed: () => _close(review ? 'reviews' : null),
            child: Text(review ? tr('사용기 쓰고 칸 열기') : tr('좋아요')),
          ),
          if (review)
            TextButton(
              key: const Key('celebrate-later'),
              style: TextButton.styleFrom(foregroundColor: NodGray.g400),
              onPressed: () => _close(null),
              child: Text(tr('나중에')),
            ),
        ]);
      default:
        return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('화면을 누르면 닫혀요'), textAlign: TextAlign.center, style: TextStyle(color: nod.mute, fontSize: 13)),
          const SizedBox(height: 12),
          FilledButton(key: const Key('celebrate-scan'), onPressed: () => _close('scan'), child: Text(tr('하나 더 찍기'))),
        ]);
    }
  }
}

/// 위 얇은 줄(다 차면 닫힘) + 닫기
class _Bar extends StatelessWidget {
  const _Bar({required this.value, required this.dark, required this.onClose});
  final double value;
  final bool dark;
  final VoidCallback onClose;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    return Column(children: [
      SizedBox(
        height: 3,
        child: Stack(children: [
          Positioned.fill(child: ColoredBox(color: dark ? NodGray.g800 : nod.line)),
          FractionallySizedBox(
            widthFactor: value.clamp(0.0, 1.0),
            child: ColoredBox(color: dark ? Colors.white : nod.ink, child: const SizedBox.expand()),
          ),
        ]),
      ),
      Align(
        alignment: Alignment.centerRight,
        child: IconButton(
          key: const Key('celebrate-close'),
          tooltip: tr('닫기'),
          onPressed: onClose,
          icon: Icon(Icons.close, color: dark ? NodGray.g400 : nod.mute),
        ),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ 움직임 (시간 t초 → 값)

double _ease(double x) => 1 - math.pow(1 - x.clamp(0.0, 1.0), 3).toDouble();
double _span(double t, double from, double len) => ((t - from) / len).clamp(0.0, 1.0);

/// 콕이 위에서 떨어져 출렁 착지 (0~0.9초). 그다음 [after]: 끄덕·통통·춤
Widget _kok(double t, double size, JellyPose pose, {String after = 'nod'}) {
  final d = _span(t, 0, 0.9);
  double y, sx = 1, sy = 1;
  if (d < 0.55) {
    final f = d / 0.55;
    y = -320 * (1 - f * f);
    sx = 0.9 + 0.1 * f;
    sy = 1.1 - 0.1 * f;
  } else if (d < 0.7) {
    final f = (d - 0.55) / 0.15;
    y = -26 * math.sin(f * math.pi / 2);
    sx = 1.18 - 0.24 * f;
    sy = 0.8 + 0.26 * f;
  } else if (d < 0.85) {
    final f = (d - 0.7) / 0.15;
    y = -26 * math.cos(f * math.pi / 2);
    sx = 0.94 + 0.12 * f;
    sy = 1.06 - 0.11 * f;
  } else {
    final f = (d - 0.85) / 0.15;
    y = 0;
    sx = 1.06 - 0.06 * f;
    sy = 0.95 + 0.05 * f;
  }
  double rot = 0;
  switch (after) {
    case 'nod': // 1초부터 두 번 끄덕
      final n = _span(t, 1.0, 1.4);
      if (n > 0 && n < 1) rot = -0.1 * math.sin(n * math.pi * 2);
    case 'bob': // 0.6~2.2초 통통
      final n = _span(t, 0.9, 1.6);
      if (n > 0 && n < 1) y -= 14 * math.sin(n * math.pi * 4).abs();
    case 'dance': // 0.9~3.9초 좌우로 춤
      final n = _span(t, 0.9, 3.0);
      if (n > 0 && n < 1) {
        rot = 0.17 * math.sin(n * math.pi * 6);
        y -= 28 * math.sin(n * math.pi * 6).abs();
      }
  }
  return Transform.translate(
    offset: Offset(0, y),
    child: Transform.rotate(
      angle: rot,
      alignment: Alignment.bottomCenter,
      child: Transform(
        alignment: Alignment.bottomCenter,
        transform: Matrix4.diagonal3Values(sx, sy, 1),
        child: Jelly(pose, size: size),
      ),
    ),
  );
}

/// 아래에서 살짝 올라오며 나타남
Widget _rise(double t, double from, Widget child) {
  final f = _ease(_span(t, from, 0.45));
  return Opacity(opacity: f, child: Transform.translate(offset: Offset(0, 18 * (1 - f)), child: child));
}

String _plus(int v) => '+${won(v)}';

class _Amount extends StatelessWidget {
  const _Amount(this.value, {required this.size, required this.color});
  final int value;
  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final (number, unit, unitFirst) = formatWonParts(value);
    final unitSpan = TextSpan(text: unit, style: TextStyle(fontSize: size * 0.65));
    return Text.rich(
      TextSpan(children: [
        const TextSpan(text: '+'),
        if (unitFirst) unitSpan,
        TextSpan(text: number),
        if (!unitFirst) unitSpan,
      ]),
      key: const Key('celebrate-amount'),
      style: TextStyle(color: color, fontSize: size, fontWeight: NodType.bold, letterSpacing: -1.2, fontFeatures: NodType.tabular),
    );
  }
}

// ------------------------------------------------------------------ ① 한 개

class _One extends StatelessWidget {
  const _One({required this.data, required this.t});
  final Json data;
  final double t;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final item = ((data['items'] as List?) ?? const []).cast<Json>().lastOrNull ?? const {};
    final first = item['first'] == true;
    final total = _amt(data['total']);
    final from = fromText(data);
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(children: [
        const SizedBox(height: 56),
        SizedBox(
          width: 220,
          height: 200,
          child: Stack(clipBehavior: Clip.none, alignment: Alignment.center, children: [
            CustomPaint(size: const Size(220, 200), painter: _Rays(_span(t, 0.45, 0.7))),
            _kok(t, 190, JellyPose.nod),
          ]),
        ),
        const SizedBox(height: 20),
        _rise(t, 0.5, Text(tr('확인됐어요!'), style: TextStyle(color: nod.ink, fontSize: 30, fontWeight: NodType.bold, letterSpacing: -0.8))),
        const SizedBox(height: 22),
        _rise(
          t,
          0.7,
          Container(
            width: 310,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
            decoration: BoxDecoration(color: nod.fill, borderRadius: BorderRadius.circular(20)),
            child: Row(children: [
              _Tile(category: item['category'] as String?, size: 44, onCard: true),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(kw(item['title'] as String? ?? tr('등록한 제품')),
                      maxLines: 2, overflow: TextOverflow.ellipsis, style: TextStyle(color: nod.ink, fontSize: 16, fontWeight: NodType.strong)),
                  const SizedBox(height: 3),
                  Text(first ? tr('처음 올린 제품이에요') : tr('먼저 올린 분이 있는 제품이에요'),
                      style: TextStyle(color: first ? nod.red : nod.mute, fontSize: 13, fontWeight: NodType.strong)),
                ]),
              ),
            ]),
          ),
        ),
        const SizedBox(height: 26),
        _rise(
          t,
          0.9,
          total > 0
              ? Column(children: [
                  Text(tr('들어올 리워드'), style: TextStyle(color: nod.mute, fontSize: 14)),
                  _Amount((total * _ease(_span(t, 0.9, 0.8))).round(), size: 46, color: nod.ink),
                  if (from != null) Text(tr('{0} 쓸 수 있어요', [from]), style: TextStyle(color: nod.mute, fontSize: 14)),
                ])
              : Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 40),
                  child: Text(kw(tr('먼저 올린 분이 있어 최초 등록 리워드는 없어요. 재구매 알림은 그대로 챙겨 드려요.')),
                      textAlign: TextAlign.center, style: TextStyle(color: nod.mute, fontSize: 14, height: 1.5)),
                ),
        ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ ② 여러 개

class _Many extends StatelessWidget {
  const _Many({required this.data, required this.t});
  final Json data;
  final double t;

  static const _start = 0.6, _step = 0.08;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final items = ((data['items'] as List?) ?? const []).cast<Json>();
    final more = data['more'] as int? ?? 0;
    final count = data['count'] as int? ?? items.length;
    // 칸이 생긴 만큼 숫자와 금액이 같이 올라간다 (더 있는 것은 마지막에 한꺼번에)
    var shown = 0, sum = 0;
    for (var i = 0; i < items.length; i++) {
      if (t >= _start + i * _step + 0.15) {
        shown++;
        sum += _amt(items[i]['amount']);
      }
    }
    final allIn = shown == items.length;
    final n = allIn ? count : shown;
    final total = _amt(data['total']);
    final amount = allIn ? total : sum;
    final firsts = items.where((i) => i['first'] == true).toList();
    final others = items.where((i) => i['first'] != true).toList();
    final firstSum = firsts.fold<int>(0, (a, i) => a + _amt(i['amount']));
    final otherSum = others.fold<int>(0, (a, i) => a + _amt(i['amount']));
    final from = fromText(data);
    final rowStyle = TextStyle(color: nod.ink, fontSize: 15, fontWeight: NodType.strong, fontFeatures: NodType.tabular);
    Widget row(Color dot, String label, int v) => Row(children: [
          Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
          const SizedBox(width: 8),
          Expanded(child: Text(label, style: TextStyle(color: nod.mute, fontSize: 15))),
          Text(_plus(v), style: rowStyle),
        ]);
    final tiles = [
      for (var i = 0; i < items.length; i++)
        _pop(t, _start + i * _step, _Tile(category: items[i]['category'] as String?, size: 56, first: items[i]['first'] == true)),
      if (more > 0) _pop(t, _start + items.length * _step, _MoreTile(more)),
    ];
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(children: [
        const SizedBox(height: 8),
        _kok(t, 116, JellyPose.nod, after: 'bob'),
        const SizedBox(height: 14),
        _rise(
          t,
          0.5,
          Text.rich(
            TextSpan(children: [
              TextSpan(text: tr('확인됐어요 ')),
              TextSpan(text: '$n', style: TextStyle(color: nod.red)),
              TextSpan(text: tr('개')),
            ]),
            key: const Key('celebrate-count'),
            style: TextStyle(color: nod.ink, fontSize: 28, fontWeight: NodType.bold, letterSpacing: -0.8, fontFeatures: NodType.tabular),
          ),
        ),
        const SizedBox(height: 4),
        _rise(t, 0.5, Text(tr('올린 제품이 한꺼번에 확인됐어요'), style: TextStyle(color: nod.mute, fontSize: 15))),
        const SizedBox(height: 18),
        SizedBox(
          width: 320,
          child: Wrap(spacing: 10, runSpacing: 10, children: [for (final w in tiles) SizedBox(width: 56, height: 56, child: w)]),
        ),
        const SizedBox(height: 18),
        _rise(
          t,
          _start + items.length * _step + 0.2,
          SizedBox(
            width: 320,
            child: Column(children: [
              if (firsts.isNotEmpty) row(nod.red, tr('처음 올린 제품 {0}개', [firsts.length]), firstSum),
              if (firsts.isNotEmpty && others.isNotEmpty) const SizedBox(height: 8),
              if (others.isNotEmpty) row(NodGray.g300, tr('다른 제품 {0}개', [others.length + more]), otherSum),
              const SizedBox(height: 12),
              Divider(height: 1, color: nod.line),
              const SizedBox(height: 12),
              Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('들어올 리워드'), style: TextStyle(color: nod.mute, fontSize: 15)),
                    if (from != null) Text(tr('{0} 쓸 수 있어요', [from]), style: TextStyle(color: nod.mute, fontSize: 13)),
                  ]),
                ),
                _Amount(amount, size: 32, color: nod.ink),
              ]),
            ]),
          ),
        ),
      ]),
    );
  }

  static Widget _pop(double t, double at, Widget child) {
    final f = _span(t, at, 0.35);
    final s = f < 0.7 ? 0.3 + (1.12 - 0.3) * (f / 0.7) : 1.12 - 0.12 * ((f - 0.7) / 0.3);
    return Opacity(opacity: (f * 1.6).clamp(0.0, 1.0), child: Transform.scale(scale: f == 0 ? 0.3 : s, child: child));
  }
}

class _MoreTile extends StatelessWidget {
  const _MoreTile(this.more);
  final int more;

  @override
  Widget build(BuildContext context) => Container(
        alignment: Alignment.center,
        decoration: BoxDecoration(color: context.nod.fill, borderRadius: BorderRadius.circular(14)),
        child: Text('+$more', style: TextStyle(color: context.nod.ink, fontSize: 15, fontWeight: NodType.bold)),
      );
}

/// 제품 칸: 분류별 얇은 선 아이콘. [first]면 오른쪽 위 빨간 점 (처음 올린 제품)
class _Tile extends StatelessWidget {
  const _Tile({required this.category, required this.size, this.first = false, this.onCard = false});
  final String? category;
  final double size;
  final bool first;
  final bool onCard;

  static IconData icon(String? c) => switch ((c ?? '').split(RegExp(r'[/.]')).first) {
        'beauty' => Icons.spa_outlined,
        'health' => Icons.medication_outlined,
        'household' => Icons.cleaning_services_outlined,
        'appliance' => Icons.blender_outlined,
        'electronics' => Icons.headphones_outlined,
        'food' => Icons.restaurant_outlined,
        _ => Icons.inventory_2_outlined,
      };

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    return SizedBox(
      width: size,
      height: size,
      child: Stack(children: [
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              color: onCard ? Theme.of(context).colorScheme.surface : nod.fill,
              borderRadius: BorderRadius.circular(size * 0.26),
            ),
            child: Icon(icon(category), size: size * 0.44, color: nod.mute),
          ),
        ),
        if (first)
          Positioned(
            top: 5,
            right: 5,
            child: Container(
              width: 9,
              height: 9,
              decoration: BoxDecoration(
                color: nod.red,
                shape: BoxShape.circle,
                border: Border.all(color: Theme.of(context).colorScheme.surface, width: 2),
              ),
            ),
          ),
      ]),
    );
  }
}

// ------------------------------------------------------------------ ③ 큰 순간 (검은 특별판)

class _Big extends StatelessWidget {
  const _Big({required this.data, required this.t});
  final Json data;
  final double t;

  @override
  Widget build(BuildContext context) {
    final bonus = data['bonus'] as Map?;
    final lv = data['level_up'] as Map?;
    final total = _amt(data['total']);
    final from = fromText(data);
    final badge = lv != null ? tr('Lv.{0} 달성', [lv['level']]) : tr('보너스');
    final title = bonus != null ? tr('{0}개를 다 채웠어요!', [bonus['count']]) : tr('{0}이 됐어요!', [lv?['level_name'] ?? tr('레벨업')]);
    const mute = NodGray.g400;
    final spr = (lv?['slots_per_review'] as num?)?.toInt() ?? 0;
    final badgeScale = () {
      final f = _span(t, 0.3, 0.5);
      if (f == 0) return 0.4;
      return f < 0.6 ? 0.4 + 0.75 * (f / 0.6) : 1.15 - 0.15 * ((f - 0.6) / 0.4);
    }();
    return SingleChildScrollView(
      physics: const NeverScrollableScrollPhysics(),
      child: Column(children: [
        const SizedBox(height: 28),
        Opacity(
          opacity: _span(t, 0.3, 0.2),
          child: Transform.scale(
            scale: badgeScale,
            child: Container(
              key: const Key('celebrate-badge'),
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
              decoration: BoxDecoration(color: NodColors.red, borderRadius: BorderRadius.circular(16)),
              child: Text(badge, style: const TextStyle(color: Colors.white, fontSize: 15, fontWeight: NodType.bold)),
            ),
          ),
        ),
        const SizedBox(height: 18),
        _kok(t, 210, JellyPose.reward, after: 'dance'),
        const SizedBox(height: 22),
        _rise(t, 0.5, Text(title, style: const TextStyle(color: Colors.white, fontSize: 28, fontWeight: NodType.bold, letterSpacing: -0.8))),
        const SizedBox(height: 10),
        if (bonus != null) ...[
          _rise(t, 0.7, Text(tr('처음 등록 보너스'), style: TextStyle(color: mute, fontSize: 15))),
          _rise(
            t,
            0.7,
            Text.rich(
              TextSpan(children: [
                const TextSpan(text: '+', style: TextStyle(color: NodColors.redOnDark)),
                if (formatWonParts(0).$3) TextSpan(text: formatWonParts(0).$2, style: const TextStyle(fontSize: 30)),
                TextSpan(text: formatWonParts((_amt(bonus['amount']) * _ease(_span(t, 0.9, 1.1))).round()).$1),
                if (!formatWonParts(0).$3) TextSpan(text: isKorean ? '원' : ' ₩', style: const TextStyle(fontSize: 30)),
              ]),
              key: const Key('celebrate-amount'),
              style: const TextStyle(color: Colors.white, fontSize: 48, fontWeight: NodType.bold, letterSpacing: -1.4, fontFeatures: NodType.tabular),
            ),
          ),
        ] else if (lv != null)
          _rise(t, 0.7, Text(kw(tr('등록 칸을 다 채웠어요. 이제 사용기로 칸을 열어요.')), textAlign: TextAlign.center, style: const TextStyle(color: mute, fontSize: 15))),
        if (total > 0) ...[
          const SizedBox(height: 4),
          _rise(
            t,
            0.9,
            Text(tr('이번에 들어올 리워드 모두 {0}{1}', [won(total), from != null ? ' · $from' : '']),
                style: const TextStyle(color: mute, fontSize: 14)),
          ),
        ],
        if (lv != null && spr > 0) ...[
          const SizedBox(height: 22),
          _rise(
            t,
            1.6,
            Container(
              width: 330,
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: const Color(0xFF232327), borderRadius: BorderRadius.circular(20)),
              child: Row(children: [
                Container(
                  width: 44,
                  height: 44,
                  decoration: BoxDecoration(color: NodGray.g800, borderRadius: BorderRadius.circular(12)),
                  child: const Icon(Icons.edit_note_outlined, color: Colors.white, size: 24),
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(tr('다음은 사용기예요'), style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: NodType.strong)),
                    const SizedBox(height: 3),
                    Text(tr('하나 쓸 때마다 등록 칸이 {0}개씩 열려요', [spr]), style: const TextStyle(color: mute, fontSize: 13)),
                  ]),
                ),
              ]),
            ),
          ),
        ],
      ]),
    );
  }
}

/// 빛줄기: 콕이 착지할 때 퍼졌다 사라진다
class _Rays extends CustomPainter {
  _Rays(this.f);
  final double f;

  @override
  void paint(Canvas canvas, Size size) {
    if (f <= 0 || f >= 1) return;
    final o = f < 0.4 ? f / 0.4 : 1 - (f - 0.4) / 0.6;
    final c = Offset(size.width / 2, size.height * 0.5);
    for (var i = 0; i < 8; i++) {
      if (i == 4) continue; // 아래(바닥)는 비운다
      final a = i * math.pi / 4 - math.pi / 2;
      final len = (i.isEven ? 28.0 : 20.0) * (0.3 + 0.7 * o);
      final r = 130.0 + 20 * f;
      final p1 = c + Offset(math.cos(a), math.sin(a)) * r;
      final p2 = c + Offset(math.cos(a), math.sin(a)) * (r + len);
      canvas.drawLine(
          p1,
          p2,
          Paint()
            ..color = (i.isEven ? NodColors.red : NodGray.g900).withValues(alpha: o.clamp(0.0, 1.0))
            ..strokeWidth = 4
            ..strokeCap = StrokeCap.round);
    }
  }

  @override
  bool shouldRepaint(_Rays old) => old.f != f;
}

/// 꽃가루: 위에서 내려와 화면 가장자리에 흩어진다
class _Confetti extends CustomPainter {
  _Confetti(this.t, this.still);
  final double t;
  final bool still;

  static const _colors = [NodColors.red, Colors.white, NodGray.g600, NodColors.redOnDark, NodGray.g300];

  @override
  void paint(Canvas canvas, Size size) {
    for (var i = 0; i < 24; i++) {
      final edge = i % 3;
      final x = edge == 0
          ? 10 + (i * 53) % (size.width - 20)
          : edge == 1
              ? 6 + (i * 7) % 30
              : size.width - 36 + (i * 11) % 30;
      final y = edge == 0 ? 60 + (i * 29) % 70.0 : 140 + (i * 97) % (size.height - 260);
      final f = still ? 1.0 : _ease(_span(t, (i % 7) * 0.12, 1.6));
      final sway = still ? 0.0 : math.sin(t * 3 + i) * 0.3 * f;
      final dy = -size.height * (1 - f);
      canvas.save();
      canvas.translate(x.toDouble(), y + dy);
      canvas.rotate((i * 37 % 180) * math.pi / 180 + (1 - f) * -3.5 + sway);
      final w = i % 3 == 0 ? 6.0 : 10.0, h = i % 3 == 0 ? 14.0 : 6.0;
      canvas.drawRRect(RRect.fromRectAndRadius(Rect.fromCenter(center: Offset.zero, width: w, height: h), const Radius.circular(2)),
          Paint()..color = _colors[i % _colors.length]);
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_Confetti old) => old.t != t;
}
