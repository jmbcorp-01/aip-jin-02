import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'palette.dart';
import 'tokens.dart';
import 'a11y.dart';

/// 진동. 상황마다 종류를 다르게 쓴다 (디자인 기준: 시안 캔버스 2번 '움직임·진동').
abstract final class NodHaptics {
  /// 테스트·웹에서는 끈다
  static bool enabled = true;

  /// 버튼·카드를 눌렀을 때 가볍게 톡
  static void tap() => _run(HapticFeedback.lightImpact);

  /// 탭·선택지를 바꿀 때 틱
  static void select() => _run(HapticFeedback.selectionClick);

  /// 사진 찍기(셔터)
  static void shutter() => _run(HapticFeedback.mediumImpact);

  /// 리워드가 쌓이거나 등록이 끝났을 때 (두 번 톡톡)
  static void success() {
    _run(HapticFeedback.mediumImpact);
    if (enabled) Future<void>.delayed(const Duration(milliseconds: 120), () => _run(HapticFeedback.lightImpact));
  }

  /// 막혔을 때 (잘못된 번호 등)
  static void warning() => _run(HapticFeedback.heavyImpact);

  static void _run(Future<void> Function() f) {
    if (!enabled) return;
    unawaited(f().catchError((_) {}));
  }
}

/// 기기에서 '동작 줄이기'를 켰는지
bool nodReduceMotion(BuildContext context) => MediaQuery.maybeDisableAnimationsOf(context) ?? false;

/// 누르면 살짝 작아지고(0.97배) 어두워지는 감싸개 + 가벼운 진동.
/// 카드·목록 줄·작은 버튼에 쓴다. [onTap]이 없으면 그냥 보여 준다.
class Pressable extends StatefulWidget {
  const Pressable({super.key, required this.child, this.onTap, this.haptic = true, this.scale = NodMotion.pressScale, this.borderRadius, this.semanticLabel});
  final Widget child;
  final VoidCallback? onTap;
  final bool haptic;
  final double scale;
  final BorderRadius? borderRadius;
  final String? semanticLabel;

  @override
  State<Pressable> createState() => _PressableState();
}

class _PressableState extends State<Pressable> {
  bool _down = false;

  void _set(bool v) {
    if (_down != v && mounted) setState(() => _down = v);
  }

  @override
  Widget build(BuildContext context) {
    if (widget.onTap == null) return widget.child;
    final reduce = nodReduceMotion(context);
    return Semantics(
      button: true,
      label: widget.semanticLabel,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTapDown: (_) => _set(true),
        onTapCancel: () => _set(false),
        onTapUp: (_) => _set(false),
        onTap: () {
          if (widget.haptic) NodHaptics.tap();
          widget.onTap!();
        },
        child: AnimatedScale(
          scale: _down && !reduce ? widget.scale : 1,
          duration: NodMotion.press,
          curve: Curves.easeOut,
          child: AnimatedOpacity(
            opacity: _down ? 0.86 : 1,
            duration: NodMotion.press,
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

/// 위에서 내려오는 검정 토스트 한 줄 (2.5초). 화면 아래 막대(SnackBar) 대신 쓴다.
/// [error]면 왼쪽 표시가 빨간 느낌표, 아니면 흰 체크. [icon]을 주면 그것을 쓴다.
void showNodToast(BuildContext context, String message, {Key? key, bool error = false, Widget? icon, Duration duration = const Duration(milliseconds: 2500)}) {
  final overlay = Overlay.maybeOf(context, rootOverlay: true);
  if (overlay == null) return;
  _toast?.remove();
  late OverlayEntry entry;
  entry = OverlayEntry(builder: (_) => _Toast(key: key, message: message, error: error, icon: icon, duration: duration, onDone: () {
        if (_toast == entry) _toast = null;
        if (entry.mounted) entry.remove();
      }));
  _toast = entry;
  overlay.insert(entry);
  if (error) {
    NodHaptics.warning();
  }
}

OverlayEntry? _toast;

/// 지금 떠 있는 토스트 글자 (테스트용)
@visibleForTesting
bool get nodToastShowing => _toast != null;

class _Toast extends StatefulWidget {
  const _Toast({super.key, required this.message, required this.error, required this.icon, required this.duration, required this.onDone});
  final String message;
  final bool error;
  final Widget? icon;
  final Duration duration;
  final VoidCallback onDone;
  @override
  State<_Toast> createState() => _ToastState();
}

class _ToastState extends State<_Toast> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: NodMotion.page);
  Timer? _t;
  bool _held = false;

  Future<void> _close() async {
    _t?.cancel();
    if (!mounted) return;
    await _c.reverse();
    widget.onDone();
  }

  @override
  void initState() {
    super.initState();
    _c.forward();
    // 화면낭독기를 쓰거나 "결과 오래 보여 주기"를 켠 사람: 10초 두고, 눌러서 닫는다
    _held = NodA11y.holding;
    _t = Timer(_held && widget.duration < NodA11y.holdToast ? NodA11y.holdToast : widget.duration, () async {
      if (!mounted) return;
      await _c.reverse();
      widget.onDone();
    });
  }

  @override
  void dispose() {
    _t?.cancel();
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.paddingOf(context).top + 8;
    final mark = widget.icon ??
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: widget.error ? NodColors.redOnDark : Colors.white, shape: BoxShape.circle),
          child: widget.error
              ? const Text('!', style: TextStyle(fontSize: 13, fontWeight: NodType.bold, color: Colors.white, height: 1.1))
              : const Icon(Icons.check_rounded, size: 14, color: NodGray.g900),
        );
    final anim = CurvedAnimation(parent: _c, curve: NodMotion.ease, reverseCurve: Curves.easeIn);
    return Positioned(
      left: 16,
      right: 16,
      top: top,
      // 알림 한 줄은 눌리지 않는다: 아래 화면 버튼을 가리지 않게. 오래 두는 경우만 눌러서 닫는다
      child: IgnorePointer(
        ignoring: !_held,
        child: GestureDetector(
          onTap: _held ? _close : null,
          child: FadeTransition(
          opacity: anim,
          child: SlideTransition(
            position: Tween(begin: const Offset(0, -0.4), end: Offset.zero).animate(anim),
            child: Center(
              child: Material(
                color: NodGray.g800,
                borderRadius: BorderRadius.circular(16),
                child: Semantics(
                  liveRegion: true,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      mark,
                      const SizedBox(width: 10),
                      Flexible(
                        child: Text(widget.message,
                            style: const TextStyle(fontFamily: NodType.family, fontSize: 15, fontWeight: NodType.strong, color: Colors.white, height: 1.4)),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          ),
        ),
        ),
      ),
    );
  }
}

/// 불러오는 동안 보이는 회색 뼈대 (빛이 지나감). [lines]개의 목록 줄 모양.
class NodSkeleton extends StatefulWidget {
  const NodSkeleton({super.key, this.lines = 4, this.padding = const EdgeInsets.fromLTRB(20, 16, 20, 16), this.card = true});
  final int lines;
  final EdgeInsets padding;

  /// 맨 위에 큰 카드 뼈대 하나를 둔다 (홈·리워드의 중심 블록 자리)
  final bool card;

  @override
  State<NodSkeleton> createState() => _NodSkeletonState();
}

class _NodSkeletonState extends State<NodSkeleton> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (nodReduceMotion(context)) {
      _c.stop();
    } else if (!_c.isAnimating) {
      _c.repeat();
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final base = context.nod.dark ? NodColors.darkSunk : NodGray.g100;
    final hi = context.nod.dark ? NodColors.darkLine : NodGray.g50;
    Widget bar(double w, double h, {double r = 8}) => FractionallySizedBox(
          widthFactor: w,
          alignment: Alignment.centerLeft,
          child: Container(height: h, decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(r))),
        );
    final body = Padding(
      padding: widget.padding,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, mainAxisSize: MainAxisSize.min, children: [
        if (widget.card) ...[
          Container(height: 168, decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(NodRadius.panel))),
          const SizedBox(height: 24),
          bar(0.3, 20),
          const SizedBox(height: 16),
        ],
        for (var i = 0; i < widget.lines; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              Container(width: 44, height: 44, decoration: BoxDecoration(color: base, borderRadius: BorderRadius.circular(14))),
              const SizedBox(width: 14),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  bar(i.isEven ? 0.7 : 0.55, 16),
                  const SizedBox(height: 8),
                  bar(i.isEven ? 0.45 : 0.35, 13),
                ]),
              ),
            ]),
          ),
      ]),
    );
    return Semantics(
      label: '불러오는 중',
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) => ShaderMask(
          blendMode: BlendMode.srcATop,
          shaderCallback: (r) => LinearGradient(
            colors: [base, hi, base],
            stops: const [0.0, 0.5, 1.0],
            begin: Alignment(-2.0 + 4 * _c.value - 1, 0),
            end: Alignment(-2.0 + 4 * _c.value + 1, 0),
          ).createShader(r),
          child: child,
        ),
        child: body,
      ),
    );
  }
}

/// 숫자가 굴러 바뀌는 금액 (0.6초). 처음 그릴 때는 굴리지 않고, 값이 바뀔 때만 움직인다.
class CountUp extends StatefulWidget {
  const CountUp(this.value, {super.key, required this.format, this.style});
  final int value;
  final String Function(int) format;
  final TextStyle? style;
  @override
  State<CountUp> createState() => _CountUpState();
}

class _CountUpState extends State<CountUp> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: NodMotion.count);
  late int _from = widget.value;

  @override
  void didUpdateWidget(CountUp old) {
    super.didUpdateWidget(old);
    if (old.value != widget.value) {
      _from = _shown;
      if (nodReduceMotion(context)) {
        _c.value = 1;
      } else {
        _c.forward(from: 0);
      }
    }
  }

  int get _shown => (_from + (widget.value - _from) * NodMotion.ease.transform(_c.isAnimating || _c.value < 1 ? _c.value : 1)).round();

  @override
  void initState() {
    super.initState();
    _c.value = 1;
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => AnimatedBuilder(
        animation: _c,
        builder: (context, _) => Text(widget.format(_shown), semanticsLabel: widget.format(widget.value), style: widget.style),
      );
}
