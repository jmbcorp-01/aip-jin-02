import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';

import '../a11y.dart';
import '../api/aip_api.dart';
import '../main.dart';
import '../ui/jelly.dart';
import 'onboarding.dart';

/// 앱을 처음 켰을 때 한 번 보는 콕 소개 예고편 (23초).
///
/// 영상(assets/intro/kok_intro.mp4)에는 3D 장면과 소리(목소리·음악·효과음)만 들어 있고,
/// 글자(자막·금액·이름표)는 모두 이 화면이 언어에 맞춰 위에 얹는다.
/// 영상은 390×844 화면 기준으로 그려져 있어서, 글자 자리도 같은 좌표로 적는다.
class IntroPage extends StatefulWidget {
  const IntroPage({super.key, this.replay = false});

  /// 내 정보 > 콕 소개 다시 보기: 끝 버튼이 '닫기'가 된다
  final bool replay;

  /// 시험에서는 영상 없이 시계만 돌린다
  static bool useVideo = true;

  /// 화면 캡처용: 영상 대신 깔 그림과 시작 시각 (앱에서는 쓰지 않는다)
  static Widget Function(double t)? backdrop;
  static double startAt = 0;

  /// 이 휴대폰에서 예고편을 본 적이 있나 (main에서 읽어 둔다)
  static bool seen = false;
  static const seenKey = 'nod.intro.seen';

  static Future<void> load() async => seen = (await SharedPreferences.getInstance()).getBool(seenKey) ?? false;

  static Future<void> markSeen() async {
    seen = true;
    await (await SharedPreferences.getInstance()).setBool(seenKey, true);
  }

  @override
  State<IntroPage> createState() => _IntroPageState();
}

const double _w = 390, _h = 844, _end = 22.8, _skipTo = 19.3;

class _IntroPageState extends State<IntroPage> with SingleTickerProviderStateMixin {
  VideoPlayerController? _video;
  late final Ticker _ticker;
  double _t = IntroPage.startAt; // 지금 몇 초째
  Duration _clockBase = Duration.zero; // 영상이 없을 때 쓰는 시계
  double _clockFrom = IntroPage.startAt;
  Duration _lastNow = Duration.zero;
  bool _still = false;
  bool _muted = false;
  bool _paused = false;

  /// 글로 보기: 화면낭독기를 쓰거나, 내 정보 › 접근성에서 "소개 영상 자동 재생"을 끈 사람
  bool _text = false;
  bool _textDecided = false;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_tick);
    if (IntroPage.useVideo) {
      _video = VideoPlayerController.asset('assets/intro/kok_intro.mp4')
        ..initialize().then((_) {
          if (!mounted) return;
          setState(() {});
          if (_text) return; // 글로 보는 사람에게는 소리가 저절로 나오지 않게
          if (_still) {
            _video!.seekTo(const Duration(milliseconds: 22000));
          } else {
            _video!.play();
          }
        }).catchError((_) {
          // 영상을 못 틀면 끝 화면(끝인사와 시작하기)만 보여 준다
          if (mounted) setState(() => _t = _end);
        });
    }
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 움직임 줄이기: 영상을 틀지 않고 끝인사 장면에 멈춰 둔다
    _still = MediaQuery.maybeDisableAnimationsOf(context) ?? false;
    if (!_textDecided) {
      _textDecided = true;
      _text = (MediaQuery.maybeAccessibleNavigationOf(context) ?? false) || !A11ySettings.introAuto.value;
    }
    if (_text) {
      _ticker.stop();
      return;
    }
    if (_still) {
      _t = _end;
      _ticker.stop();
    } else if (!_ticker.isActive) {
      _ticker.start();
    }
  }

  void _tick(Duration now) {
    _lastNow = now;
    double t;
    final v = _video;
    if (v != null) {
      if (!v.value.isInitialized) return;
      t = v.value.position.inMilliseconds / 1000;
    } else {
      t = _clockFrom + (now - _clockBase).inMilliseconds / 1000;
    }
    t = math.min(t, _end);
    if (t != _t) setState(() => _t = t);
  }

  /// 글로 보다가 "영상으로 보기"
  void _watch() {
    setState(() {
      _text = false;
      _t = 0;
      _clockFrom = 0;
      _clockBase = _lastNow;
    });
    final v = _video;
    if (v != null && v.value.isInitialized && !_still) {
      v.seekTo(Duration.zero);
      v.play();
    }
    if (!_still && !_ticker.isActive) _ticker.start();
    if (_still) setState(() => _t = _end);
  }

  void _toggleMute() {
    setState(() => _muted = !_muted);
    _video?.setVolume(_muted ? 0 : 1);
  }

  /// 멈춤·다시 재생. 멈추면 자막도 그 자리에 멈춘다.
  void _togglePause() {
    final v = _video;
    setState(() => _paused = !_paused);
    if (v != null) {
      _paused ? v.pause() : v.play();
    } else if (_paused) {
      _ticker.stop();
    } else {
      _clockFrom = _t;
      _clockBase = Duration.zero;
      _ticker.start();
    }
  }

  void _skip() {
    final v = _video;
    if (v != null) {
      v.seekTo(Duration(milliseconds: (_skipTo * 1000).round()));
      v.play();
    } else {
      _clockFrom = _skipTo;
      _clockBase = _lastNow;
    }
    setState(() => _t = _skipTo);
  }

  Future<void> _done() async {
    _video?.pause();
    if (widget.replay) {
      Navigator.of(context).pop();
      return;
    }
    unawaited(IntroPage.markSeen());
    // 끝나면 바로 로그인으로 (시작 화면을 다시 거치지 않는다)
    Navigator.of(context).push(MaterialPageRoute(builder: (c) => startFlowPage(c)));
  }

  @override
  void dispose() {
    _ticker.dispose();
    _video?.dispose();
    super.dispose();
  }

  // ---- 시간 도구 (웹 시안과 같은 계산) ----
  double _p(double a, double b) => ((_t - a) / (b - a)).clamp(0.0, 1.0);
  double _win(double a, double b, [double f = 0.3]) => _t < a || _t >= b ? 0 : math.min(_p(a, a + f), 1 - _p(b - f, b));
  static double _out3(double x) => 1 - math.pow(1 - x, 3).toDouble();
  static double _back(double x) {
    const c = 1.6;
    return 1 + (c + 1) * math.pow(x - 1, 3) + c * math.pow(x - 1, 2);
  }

  /// 시간에 맞춰 나타났다 사라지는 글자 한 줄 (아래에서 살짝 올라온다)
  Widget _cue(String text, double a, double b, {required double top, double size = 24, Color? color, double left = 24, double right = 24, TextAlign align = TextAlign.center, double maxH = 110}) {
    final o = _win(a, b);
    if (o <= 0) return const SizedBox.shrink();
    final ink = color ?? const Color(0xFF141416);
    final width = _w - left - right;
    return Positioned(
      left: left,
      top: top,
      width: width,
      height: maxH,
      child: Opacity(
        opacity: o,
        child: Transform.translate(
          offset: Offset(0, 14 * (1 - _out3(_p(a, a + 0.4)))),
          child: Align(
            alignment: align == TextAlign.center ? Alignment.topCenter : Alignment.topLeft,
            // 긴 언어(러시아어 등)는 넘치지 않게 작아진다
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: align == TextAlign.center ? Alignment.topCenter : Alignment.topLeft,
              child: SizedBox(
                width: width,
                child: _redTail(text, TextStyle(fontSize: size, fontWeight: FontWeight.w800, letterSpacing: -0.03 * size, height: 1.3, color: ink), align),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 끝의 마침표·쉼표만 빨간 점으로
  static Widget _redTail(String s, TextStyle st, TextAlign align) {
    const marks = '.,。、，';
    if (s.isNotEmpty && marks.contains(s[s.length - 1])) {
      return Text.rich(
        TextSpan(style: st, children: [TextSpan(text: s.substring(0, s.length - 1)), TextSpan(text: s[s.length - 1], style: const TextStyle(color: Color(0xFFD7191F)))]),
        textAlign: align,
      );
    }
    return Text(s, style: st, textAlign: align);
  }

  Widget _roundButton({required Key key, required IconData icon, required String label, required VoidCallback onTap}) {
    final dark = _t < 2.9;
    return Semantics(
      button: true,
      label: label,
      excludeSemantics: true,
      child: Tooltip(
        message: label,
        child: InkResponse(
          key: key,
          onTap: onTap,
          radius: 24,
          child: SizedBox(
            width: 48,
            height: 48,
            child: Center(
              child: Container(
                width: 36,
                height: 36,
                decoration: BoxDecoration(shape: BoxShape.circle, color: dark ? const Color(0x33FFFFFF) : const Color(0xFFF0F0F2)),
                child: Icon(icon, size: 20, color: dark ? Colors.white : const Color(0xFF141416)),
              ),
            ),
          ),
        ),
      ),
    );
  }

  /// 영상 속 말을 그대로 적은 글 (화면낭독기가 읽는다)
  static List<String> get lines => [
        tr('우리 집에는') + ' ' + tr('놓치고 있던 돈이 있어요.'),
        tr('안녕하세요!\n저는 nod.의 콕이에요').replaceAll('\n', ' '),
        tr('같이 찾아볼까요?'),
        tr('집에 있는 제품을 찍어 올리면,\n놓치던 돈이 하나둘 모이고요,').replaceAll('\n', ' '),
        tr('다 떨어질 때쯤엔,') + ' ' + tr('제가 제조사와\n바로 이어 드려요').replaceAll('\n', ' '),
        tr('모든 제품이, 여기에!') + ' nod.',
        tr('오늘도\n행복하세요!').replaceAll('\n', ' '),
      ];

  Widget _textView(BuildContext context) {
    const ink = Color(0xFF141416);
    return Scaffold(
      backgroundColor: Colors.white,
      body: SafeArea(
        child: ListView(
          key: const Key('intro-text'),
          padding: const EdgeInsets.fromLTRB(24, 32, 24, 24),
          children: [
            const Align(alignment: Alignment.centerLeft, child: SizedBox(width: 56, height: 56, child: FittedBox(child: Jelly(JellyPose.hello, size: 56)))),
            const SizedBox(height: 16),
            Semantics(header: true, child: Text(tr('콕 소개'), style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w800, color: ink))),
            const SizedBox(height: 16),
            for (final (i, l) in lines.indexed)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text('${i + 1}. $l', style: const TextStyle(fontSize: 17, height: 1.5, color: ink)),
              ),
            const SizedBox(height: 20),
            SizedBox(
                height: 52,
                child: OutlinedButton(
                  key: const Key('intro-watch'),
                  onPressed: _watch,
                  style: OutlinedButton.styleFrom(foregroundColor: ink, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                  child: Text(tr('영상으로 보기 (소리 있음)'), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ),
              ),
            const SizedBox(height: 10),
            SizedBox(
              height: 56,
              child: FilledButton(
                key: const Key('intro-go'),
                onPressed: _done,
                style: FilledButton.styleFrom(backgroundColor: ink, foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                child: Text(widget.replay ? tr('닫기') : tr('시작하기'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_text) return _textView(context);
    final st = gateway.reward('starter_bonus');
    final count = ((st['count'] as num?) ?? 10).toInt().clamp(1, 12);
    final total = (st['amount'] as num?) ?? 5000;
    final per = (total / count).round();
    const snaps = [8.3, 9.0, 9.7];
    double fillAt(int j) => j < 3 ? snaps[j] : 10.1 + (j - 3) * (0.84 / math.max(1, count - 3));
    final filled = [for (var j = 0; j < count; j++) if (_t >= fillAt(j)) j].length;
    final amount = filled >= count ? total : filled * per;
    const plusAt = [Offset(108, 300), Offset(215, 300), Offset(325, 292)];
    const labelAt = {'home': Offset(65, 479), 'kok': Offset(195, 490), 'fac': Offset(325, 479)};
    final v = _video;
    final videoReady = v != null && v.value.isInitialized;
    final showGo = _t >= 21.5 || _still;

    Widget label(String text, Offset at, double o) => Positioned(
          left: at.dx - 60,
          top: at.dy + 14,
          width: 120,
          child: Opacity(
            opacity: o,
            child: Text(text, textAlign: TextAlign.center, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: Color(0xFF141416))),
          ),
        );

    final scene = SizedBox(
      width: _w,
      height: _h,
      child: Stack(clipBehavior: Clip.hardEdge, children: [
        // 영상 (영상이 없거나 준비 전이면 첫 장면처럼 검은 화면)
        Positioned.fill(child: videoReady ? VideoPlayer(v) : IntroPage.backdrop?.call(_t) ?? ColoredBox(color: _t < 2.9 ? const Color(0xFF0B0B0C) : Colors.white)),
        // 여는 검은 화면의 두 줄
        _cue(tr('우리 집에는'), 0.3, 2.75, top: 330, size: 30, color: Colors.white, left: 32, right: 32, align: TextAlign.left, maxH: 44),
        _cue(tr('놓치고 있던 돈이 있어요.'), 1.15, 2.75, top: 372, size: 30, color: Colors.white, left: 32, right: 32, align: TextAlign.left, maxH: 84),
        // 인사
        _cue(tr('안녕하세요!\n저는 nod.의 콕이에요'), 3.6, 6.1, top: 610, size: 24, maxH: 100),
        _cue(tr('같이 찾아볼까요?'), 6.1, 7.5, top: 620, size: 26, maxH: 80),
        // 찍기: 금액·칸·+금액
        if (_t >= 8.3 && _t < 11.6)
          Positioned(
            left: 0,
            right: 0,
            top: 112,
            child: Opacity(
              opacity: _win(8.0, 11.6, 0.35),
              child: Transform.scale(
                scale: 1 + 0.06 * math.sin(math.pi * ((_t - 10.95) / 0.3).clamp(0.0, 1.0)),
                child: Text('+${won(amount)}', key: const Key('intro-amount'), textAlign: TextAlign.center, style: const TextStyle(fontSize: 48, fontWeight: FontWeight.w800, letterSpacing: -2, color: Color(0xFF141416))),
              ),
            ),
          ),
        if (_win(8.0, 11.6, 0.35) > 0)
          Positioned(
            left: 0,
            right: 0,
            top: 600,
            child: Opacity(
              opacity: _win(8.0, 11.6, 0.35),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                for (var j = 0; j < count; j++)
                  Container(
                    width: 22,
                    height: 22,
                    margin: const EdgeInsets.symmetric(horizontal: 5),
                    decoration: const BoxDecoration(color: Color(0xFFECECEE), shape: BoxShape.circle),
                    alignment: Alignment.center,
                    child: Transform.scale(
                      scale: _t >= fillAt(j) ? math.min(1.2, _back(_p(fillAt(j), fillAt(j) + 0.25))) : 0,
                      child: Container(width: 14, height: 14, decoration: const BoxDecoration(color: Color(0xFFD7191F), shape: BoxShape.circle)),
                    ),
                  ),
              ]),
            ),
          ),
        for (var i = 0; i < 3; i++)
          if (_t >= snaps[i] && _t < snaps[i] + 1)
            Positioned(
              left: plusAt[i].dx - 60,
              top: plusAt[i].dy - 40 * _p(snaps[i], snaps[i] + 0.9),
              width: 120,
              child: Opacity(
                opacity: 1 - _p(snaps[i] + 0.55, snaps[i] + 0.95),
                child: Text('+${won(per)}', textAlign: TextAlign.center, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w800, color: Color(0xFFD7191F))),
              ),
            ),
        _cue(tr('집에 있는 제품을 찍어 올리면,\n놓치던 돈이 하나둘 모이고요,'), 7.6, 11.6, top: 672, size: 24, maxH: 100),
        // AI 비서가 잇는 장면
        _cue(tr('다 떨어질 때쯤엔,'), 11.9, 13.3, top: 650, size: 30, maxH: 84),
        if (_win(12.6, 15.9) > 0)
          Positioned(
            left: 40,
            right: 40,
            top: 150 + 10 * (1 - _p(12.6, 12.9)),
            child: Opacity(
              opacity: _win(12.6, 15.9),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                decoration: BoxDecoration(color: const Color(0xFFF4F4F5), borderRadius: BorderRadius.circular(18)),
                child: Row(children: [
                  Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFD7191F), shape: BoxShape.circle)),
                  const SizedBox(width: 12),
                  Expanded(child: Text(tr('주방세제가 떨어질 때쯤이에요'), maxLines: 2, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF141416)))),
                ]),
              ),
            ),
          ),
        if (_win(12.4, 15.9) > 0) ...[
          label(tr('우리 집'), labelAt['home']!, _win(12.4, 15.9)),
          label(tr('AI 비서'), labelAt['kok']!, _win(12.4, 15.9)),
          label(tr('제조사'), labelAt['fac']!, _win(12.4, 15.9)),
        ],
        _cue(tr('제가 제조사와\n바로 이어 드려요'), 13.3, 15.9, top: 640, size: 24, maxH: 100),
        // 제목
        _cue(tr('모든 제품이, 여기에!'), 16.2, 19.3, top: 150, size: 26, maxH: 40),
        _cue('nod.', 18.35, 19.3, top: 190, size: 58, maxH: 80),
        // 끝인사
        _cue(tr('오늘도\n행복하세요!'), 20.35, 99, top: 600, size: 34, maxH: 110),
      ]),
    );

    return Scaffold(
      backgroundColor: _t < 2.9 ? const Color(0xFF0B0B0C) : Colors.white,
      body: Stack(children: [
        // 화면 비율이 달라도 장면을 꽉 채운다 (위아래나 양옆이 조금 잘릴 수 있다)
        Positioned.fill(child: ClipRect(child: FittedBox(fit: BoxFit.cover, child: scene))),
        // 진행 막대
        Positioned(left: 0, top: 0, right: 0, child: Align(alignment: Alignment.centerLeft, child: FractionallySizedBox(widthFactor: (_t / _end).clamp(0.0, 1.0), child: Container(height: 3, color: const Color(0xFFD7191F))))),
        SafeArea(
          child: Stack(children: [
            if (!showGo)
              Positioned(
                top: 6,
                right: 6,
                child: TextButton(
                  key: const Key('intro-skip'),
                  onPressed: _skip,
                  // 흰 바탕에서도 글자 대비 4.5:1 이상 (#4A4A50)
                  style: TextButton.styleFrom(minimumSize: const Size(64, 48), foregroundColor: _t < 2.9 ? const Color(0xFFCACACE) : const Color(0xFF4A4A50)),
                  child: Text(tr('건너뛰기'), style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                ),
              ),
            // 소리 끄기·멈춤 (영상이 저절로 소리를 내므로 누구나 멈출 수 있어야 한다)
            if (!showGo)
              Positioned(
                top: 6,
                left: 6,
                child: Row(children: [
                  _roundButton(
                    key: const Key('intro-mute'),
                    icon: _muted ? Icons.volume_off_outlined : Icons.volume_up_outlined,
                    label: _muted ? tr('소리 켜기') : tr('소리 끄기'),
                    onTap: _toggleMute,
                  ),
                  const SizedBox(width: 4),
                  _roundButton(
                    key: const Key('intro-pause'),
                    icon: _paused ? Icons.play_arrow_rounded : Icons.pause_rounded,
                    label: _paused ? tr('다시 재생') : tr('멈춤'),
                    onTap: _togglePause,
                  ),
                ]),
              ),
            if (showGo)
              Positioned(
                left: 24,
                right: 24,
                bottom: 24,
                child: Opacity(
                  opacity: _still ? 1 : _p(21.5, 21.9),
                  child: SizedBox(
                    height: 56,
                    child: FilledButton(
                      key: const Key('intro-go'),
                      onPressed: _done,
                      style: FilledButton.styleFrom(backgroundColor: const Color(0xFF141416), foregroundColor: Colors.white, shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
                      child: Text(widget.replay ? tr('닫기') : tr('시작하기'), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
                    ),
                  ),
                ),
              ),
          ]),
        ),
      ]),
    );
  }
}
