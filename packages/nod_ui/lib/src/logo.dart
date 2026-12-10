import 'package:flutter/material.dart';

import 'tokens.dart';

/// nod. 워드마크. 글꼴이 아니라 윤곽선(InterDisplay ExtraBold, OFL)으로 그려서
/// 어느 기기에서나 똑같이 보인다. 원본: docs/brand/logo/nod-logo.svg
class NodLogo extends StatelessWidget {
  const NodLogo({super.key, this.height = 24, this.inverse, this.semanticLabel = 'nod.'});

  /// 글자 'd'의 꼭대기부터 바닥까지 높이(px).
  final double height;

  /// 어두운 바탕용(밝은 글자, 밝은 레드 점). 비워 두면 테마의 낮·밤을 따른다.
  /// 콘솔 사이드바처럼 낮에도 검정인 곳에서는 true.
  final bool? inverse;
  final String semanticLabel;

  static const aspectRatio = 2.5736;

  @override
  Widget build(BuildContext context) {
    final onDark = inverse ?? (Theme.of(context).brightness == Brightness.dark);
    final night = Theme.of(context).brightness == Brightness.dark;
    return Semantics(
      label: semanticLabel,
      image: true,
      child: SizedBox(
        width: height * aspectRatio,
        height: height,
        child: CustomPaint(
          painter: _MarkPainter(
            word: _word,
            dot: _dot,
            ink: onDark ? (night ? NodColors.darkInk : NodColors.white) : NodColors.black,
            accent: onDark ? NodColors.redOnDark : NodColors.red,
          ),
        ),
      ),
    );
  }
}

/// 앱 아이콘 모양(검정 정사각형 안에 n.). 원본: docs/brand/logo/nod-app-icon.svg
class NodMark extends StatelessWidget {
  const NodMark({super.key, this.size = 48});
  final double size;

  static const _ar = 1.3960;

  @override
  Widget build(BuildContext context) {
    final h = size * 0.56 / _ar;
    final night = Theme.of(context).brightness == Brightness.dark;
    return Container(
      width: size,
      height: size,
      color: night ? const Color(0xFF000000) : NodColors.black,
      alignment: Alignment.center,
      child: SizedBox(
        width: h * _ar,
        height: h,
        child: CustomPaint(
          painter: _MarkPainter(word: _word2, dot: _dot2, ink: night ? NodColors.darkInk : NodColors.white, accent: NodColors.redOnDark),
        ),
      ),
    );
  }
}

class _MarkPainter extends CustomPainter {
  _MarkPainter({required this.word, required this.dot, required this.ink, required this.accent});
  final Path word;
  final Path dot;
  final Color ink;
  final Color accent;

  @override
  void paint(Canvas canvas, Size size) {
    final m = Matrix4.diagonal3Values(size.height, size.height, 1).storage;
    canvas.drawPath(word.transform(m), Paint()..color = ink);
    canvas.drawPath(dot.transform(m), Paint()..color = accent);
  }

  @override
  bool shouldRepaint(_MarkPainter old) => old.ink != ink || old.accent != accent;
}

// 아래 좌표는 높이 1.0으로 맞춘 글리프 윤곽선. docs/brand/logo/gen_logo.py로 다시 만든다.
final Path _word = Path()
  ..moveTo(0.2272, 0.6050)
  ..lineTo(0.2272, 0.9841)
  ..lineTo(0.0000, 0.9841)
  ..lineTo(0.0000, 0.2867)
  ..lineTo(0.2246, 0.2867)
  ..lineTo(0.2246, 0.3996)
  ..quadraticBezierTo(0.2596, 0.3402, 0.3137, 0.3058)
  ..quadraticBezierTo(0.3679, 0.2715, 0.4465, 0.2715)
  ..quadraticBezierTo(0.5601, 0.2715, 0.6232, 0.3441)
  ..quadraticBezierTo(0.6863, 0.4168, 0.6863, 0.5456)
  ..lineTo(0.6863, 0.9841)
  ..lineTo(0.4590, 0.9841)
  ..lineTo(0.4590, 0.5931)
  ..quadraticBezierTo(0.4590, 0.5310, 0.4293, 0.4983)
  ..quadraticBezierTo(0.3996, 0.4657, 0.3454, 0.4657)
  ..quadraticBezierTo(0.2919, 0.4657, 0.2596, 0.4997)
  ..quadraticBezierTo(0.2272, 0.5337, 0.2272, 0.6050)
  ..close()
  ..moveTo(1.1174, 1.0000)
  ..quadraticBezierTo(1.0078, 1.0000, 0.9252, 0.9551)
  ..quadraticBezierTo(0.8427, 0.9102, 0.7964, 0.8283)
  ..quadraticBezierTo(0.7502, 0.7464, 0.7502, 0.6354)
  ..quadraticBezierTo(0.7502, 0.5258, 0.7964, 0.4435)
  ..quadraticBezierTo(0.8427, 0.3613, 0.9252, 0.3161)
  ..quadraticBezierTo(1.0078, 0.2708, 1.1174, 0.2708)
  ..quadraticBezierTo(1.2264, 0.2708, 1.3093, 0.3161)
  ..quadraticBezierTo(1.3922, 0.3613, 1.4381, 0.4435)
  ..quadraticBezierTo(1.4840, 0.5258, 1.4840, 0.6354)
  ..quadraticBezierTo(1.4840, 0.7464, 1.4381, 0.8279)
  ..quadraticBezierTo(1.3922, 0.9095, 1.3093, 0.9548)
  ..quadraticBezierTo(1.2264, 1.0000, 1.1174, 1.0000)
  ..close()
  ..moveTo(1.1174, 0.8190)
  ..quadraticBezierTo(1.1769, 0.8190, 1.2155, 0.7715)
  ..quadraticBezierTo(1.2542, 0.7239, 1.2542, 0.6354)
  ..quadraticBezierTo(1.2542, 0.5469, 1.2155, 0.4993)
  ..quadraticBezierTo(1.1769, 0.4518, 1.1174, 0.4518)
  ..quadraticBezierTo(1.0580, 0.4518, 1.0194, 0.4993)
  ..quadraticBezierTo(0.9807, 0.5469, 0.9807, 0.6354)
  ..quadraticBezierTo(0.9807, 0.7239, 1.0190, 0.7715)
  ..quadraticBezierTo(1.0573, 0.8190, 1.1174, 0.8190)
  ..close()
  ..moveTo(1.8207, 0.9993)
  ..quadraticBezierTo(1.7289, 0.9993, 1.6612, 0.9541)
  ..quadraticBezierTo(1.5935, 0.9089, 1.5562, 0.8266)
  ..quadraticBezierTo(1.5189, 0.7444, 1.5189, 0.6341)
  ..quadraticBezierTo(1.5189, 0.5277, 1.5572, 0.4458)
  ..quadraticBezierTo(1.5955, 0.3639, 1.6629, 0.3177)
  ..quadraticBezierTo(1.7303, 0.2715, 1.8188, 0.2715)
  ..quadraticBezierTo(1.9535, 0.2715, 2.0189, 0.3804)
  ..lineTo(2.0196, 0.3804)
  ..lineTo(2.0196, 0.0000)
  ..lineTo(2.2474, 0.0000)
  ..lineTo(2.2474, 0.9841)
  ..lineTo(2.0222, 0.9841)
  ..lineTo(2.0222, 0.8765)
  ..lineTo(2.0215, 0.8765)
  ..quadraticBezierTo(1.9945, 0.9379, 1.9419, 0.9686)
  ..quadraticBezierTo(1.8894, 0.9993, 1.8207, 0.9993)
  ..close()
  ..moveTo(1.8841, 0.8177)
  ..quadraticBezierTo(1.9489, 0.8177, 1.9888, 0.7678)
  ..quadraticBezierTo(2.0288, 0.7180, 2.0288, 0.6341)
  ..quadraticBezierTo(2.0288, 0.5515, 1.9888, 0.5020)
  ..quadraticBezierTo(1.9489, 0.4524, 1.8841, 0.4524)
  ..quadraticBezierTo(1.8214, 0.4524, 1.7854, 0.5007)
  ..quadraticBezierTo(1.7494, 0.5489, 1.7494, 0.6341)
  ..quadraticBezierTo(1.7494, 0.7199, 1.7854, 0.7688)
  ..quadraticBezierTo(1.8214, 0.8177, 1.8841, 0.8177)
  ..close();

final Path _dot = Path()
  ..moveTo(2.4494, 0.9967)
  ..quadraticBezierTo(2.3979, 0.9967, 2.3616, 0.9604)
  ..quadraticBezierTo(2.3252, 0.9240, 2.3252, 0.8719)
  ..quadraticBezierTo(2.3252, 0.8203, 2.3616, 0.7840)
  ..quadraticBezierTo(2.3979, 0.7477, 2.4494, 0.7477)
  ..quadraticBezierTo(2.5009, 0.7477, 2.5373, 0.7840)
  ..quadraticBezierTo(2.5736, 0.8203, 2.5736, 0.8719)
  ..quadraticBezierTo(2.5736, 0.9240, 2.5373, 0.9604)
  ..quadraticBezierTo(2.5009, 0.9967, 2.4494, 0.9967)
  ..close();

final Path _word2 = Path()
  ..moveTo(0.3133, 0.4599)
  ..lineTo(0.3133, 0.9827)
  ..lineTo(0.0000, 0.9827)
  ..lineTo(0.0000, 0.0209)
  ..lineTo(0.3097, 0.0209)
  ..lineTo(0.3097, 0.1767)
  ..quadraticBezierTo(0.3579, 0.0947, 0.4326, 0.0474)
  ..quadraticBezierTo(0.5073, 0.0000, 0.6157, 0.0000)
  ..quadraticBezierTo(0.7723, 0.0000, 0.8593, 0.1002)
  ..quadraticBezierTo(0.9463, 0.2004, 0.9463, 0.3780)
  ..lineTo(0.9463, 0.9827)
  ..lineTo(0.6330, 0.9827)
  ..lineTo(0.6330, 0.4435)
  ..quadraticBezierTo(0.6330, 0.3579, 0.5920, 0.3128)
  ..quadraticBezierTo(0.5510, 0.2678, 0.4763, 0.2678)
  ..quadraticBezierTo(0.4026, 0.2678, 0.3579, 0.3147)
  ..quadraticBezierTo(0.3133, 0.3616, 0.3133, 0.4599)
  ..close();

final Path _dot2 = Path()
  ..moveTo(1.2248, 1.0000)
  ..quadraticBezierTo(1.1537, 1.0000, 1.1036, 0.9499)
  ..quadraticBezierTo(1.0536, 0.8998, 1.0536, 0.8279)
  ..quadraticBezierTo(1.0536, 0.7568, 1.1036, 0.7067)
  ..quadraticBezierTo(1.1537, 0.6566, 1.2248, 0.6566)
  ..quadraticBezierTo(1.2958, 0.6566, 1.3459, 0.7067)
  ..quadraticBezierTo(1.3960, 0.7568, 1.3960, 0.8279)
  ..quadraticBezierTo(1.3960, 0.8998, 1.3459, 0.9499)
  ..quadraticBezierTo(1.2958, 1.0000, 1.2248, 1.0000)
  ..close();
