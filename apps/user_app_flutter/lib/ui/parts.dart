import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart' show won;
import 'jelly.dart';

/// 한글 낱말이 줄 끝에서 반으로 잘리지 않게(CSS word-break: keep-all 처럼) 글자 사이에 줄바꿈 금지 표시를 넣는다.
/// 띄어쓰기에서만 줄이 바뀐다. 테스트는 글자 그대로 찾도록 끈다.
bool keepKoreanWords = true;
final _hangulPair = RegExp(r'(?<=[\uAC00-\uD7A3])(?=[\uAC00-\uD7A3])');
String kw(String s) => keepKoreanWords && isKorean ? s.replaceAll(_hangulPair, '\u2060') : s;


/// 2026-12 내부 화면 부품 (시안: 사용자 앱 내부 화면·하단 메뉴 2차).
/// 회색 바닥 위 흰 카드, 화면마다 중심 블록 하나, 20 구역 제목, 아이콘 칸, 큰 숫자.

/// 흰 카드 (반경 20). [dark]면 검정 면에 흰 글자 (화면의 중심 블록에 한 번만).
class NodCard extends StatelessWidget {
  const NodCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.margin = const EdgeInsets.symmetric(horizontal: 20),
    this.onTap,
    this.dark = false,
    this.radius = NodRadius.card,
  });
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final VoidCallback? onTap;
  final bool dark;
  final double radius;

  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    final fg = dark ? cs.surface : context.nod.ink;
    // 누르면 살짝 작아지고 톡 진동 (Pressable). 물결 효과는 쓰지 않는다.
    return Padding(
      padding: margin,
      child: Pressable(
        onTap: onTap,
        child: Material(
          color: dark ? context.nod.ink : cs.surface,
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(radius)),
          clipBehavior: Clip.antiAlias,
          child: Padding(
            padding: padding,
            child: DefaultTextStyle.merge(style: TextStyle(color: fg), child: IconTheme.merge(data: IconThemeData(color: fg), child: child)),
          ),
        ),
      ),
    );
  }
}

/// 검정 카드 안의 보조 글자 색
Color onDarkMute(BuildContext context) => context.nod.dark ? NodColors.gray600 : const Color(0xFFBDBDBD);

/// 탭 화면 머리: 큰 제목(또는 로고) + 오른쪽 버튼들
class TabHeader extends StatelessWidget {
  const TabHeader({super.key, this.title, this.leading, this.actions = const []});
  final String? title;
  final Widget? leading;
  final List<Widget> actions;

  @override
  Widget build(BuildContext context) => SizedBox(
        height: 56,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 8, 0),
          child: Row(children: [
            Expanded(
              child: Align(
                alignment: Alignment.centerLeft,
                child: leading ?? Text(title ?? '', style: const TextStyle(fontSize: 24, fontWeight: NodType.bold, letterSpacing: -0.6)),
              ),
            ),
            ...actions,
          ]),
        ),
      );
}

/// 구역 제목 (20, 굵게) + 빨간 개수 + 오른쪽 링크
class SectionTitle extends StatelessWidget {
  const SectionTitle(this.text, {super.key, this.count, this.action, this.onAction, this.actionKey, this.small = false});
  final String text;
  final int? count;
  final String? action;
  final VoidCallback? onAction;
  final Key? actionKey;

  /// 카드 묶음 사이의 작은 회색 머리 (이번 주 · 이번 달)
  final bool small;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.fromLTRB(20, small ? 20 : 32, action == null ? 20 : 8, small ? 8 : 12),
      // 긴 언어·큰 글자: 제목과 오른쪽 버튼이 각자 줄을 바꾼다 (넘치지 않게).
      // 오른쪽 버튼은 오른쪽 끝에 붙고, 넓이는 절반까지만 (Flexible로 나누면 버튼이 가운데로 밀린다)
      child: LayoutBuilder(builder: (context, box) => Row(children: [
        Expanded(
          child: Row(children: [
            Flexible(
              child: Semantics(
                header: !small,
                child: Text(text,
                    style: small
                        ? TextStyle(fontSize: 14, fontWeight: NodType.strong, color: context.nod.mute)
                        : const TextStyle(fontSize: 20, fontWeight: NodType.bold, letterSpacing: -0.4)),
              ),
            ),
            if (count != null && count! > 0) ...[const SizedBox(width: 8), CountBadge(count!)],
          ]),
        ),
        if (action != null)
          ConstrainedBox(
            constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
            child: TextButton(
              key: actionKey,
              onPressed: onAction,
              style: TextButton.styleFrom(foregroundColor: context.nod.mute, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)),
              child: Text(action!, textAlign: TextAlign.end, style: const TextStyle(fontSize: 14, fontWeight: NodType.strong)),
            ),
          ),
      ])),
    );
  }
}

/// 빨간 동그라미 숫자 (할 일 개수)
class CountBadge extends StatelessWidget {
  const CountBadge(this.count, {super.key});
  final int count;
  @override
  Widget build(BuildContext context) => Container(
        constraints: const BoxConstraints(minWidth: 22),
        height: 22,
        padding: const EdgeInsets.symmetric(horizontal: 6),
        alignment: Alignment.center,
        decoration: BoxDecoration(color: context.nod.red, borderRadius: BorderRadius.circular(11)),
        child: Text('$count', style: const TextStyle(fontSize: 13, fontWeight: NodType.strong, color: Colors.white, fontFeatures: NodType.tabular)),
      );
}

/// 회색 네모 안의 선 아이콘
class IconTile extends StatelessWidget {
  const IconTile(this.icon, {super.key, this.size = 44});
  final Widget icon;
  final double size;
  @override
  Widget build(BuildContext context) => Container(
        width: size,
        height: size,
        alignment: Alignment.center,
        decoration: BoxDecoration(color: context.nod.dark ? context.nod.fill : NodGray.g50, borderRadius: BorderRadius.circular(size >= 44 ? 14 : 12)),
        child: IconTheme.merge(data: IconThemeData(size: size >= 44 ? 22 : 20, color: context.nod.ink), child: icon),
      );
}

/// 흰 카드 하나에 여러 줄 (2026-12-18: 줄 사이 선 없이, 줄 높이로 나눔)
class ListGroup extends StatelessWidget {
  const ListGroup({super.key, required this.children, this.margin = const EdgeInsets.fromLTRB(20, 0, 20, 12)});
  final List<Widget> children;
  final EdgeInsets margin;
  @override
  Widget build(BuildContext context) {
    final rows = children.where((w) => w is! SizedBox || w.child != null).toList();
    return NodCard(
      margin: margin,
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: rows),
    );
  }
}

/// ListGroup 안의 한 줄: 아이콘 칸 · 제목(+설명) · 오른쪽 값 · ›
class GroupRow extends StatelessWidget {
  const GroupRow({super.key, required this.title, this.icon, this.sub, this.value, this.trailing, this.onTap, this.external = false, this.muted = false});
  final String title;
  final Widget? icon;
  final String? sub;
  final String? value;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool external;
  final bool muted;

  @override
  Widget build(BuildContext context) {
    final mute = context.nod.mute;
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      child: ConstrainedBox(
        constraints: const BoxConstraints(minHeight: 64),
        child: Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 10),
          child: LayoutBuilder(builder: (context, box) => Row(children: [
            if (icon != null) ...[IconTile(icon!, size: 40), const SizedBox(width: 14)],
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                Text(kw(title), semanticsLabel: title, style: TextStyle(fontSize: 16, fontWeight: NodType.strong, letterSpacing: -0.1, color: muted ? mute : null)),
                if (sub != null) Padding(padding: const EdgeInsets.only(top: 3), child: Text(kw(sub!), semanticsLabel: sub!, style: TextStyle(fontSize: 14, height: 1.4, color: mute))),
              ]),
            ),
            // 오른쪽 값이 긴 언어(몽골어 등)는 줄을 바꾼다 (절반 넘게 차지하지 않고, 오른쪽 끝에 붙는다)
            if (value != null)
              ConstrainedBox(
                constraints: BoxConstraints(maxWidth: box.maxWidth / 2),
                child: Padding(padding: const EdgeInsets.only(left: 8), child: Text(value!, textAlign: TextAlign.end, style: TextStyle(fontSize: 15, color: mute, fontFeatures: NodType.tabular))),
              ),
            if (trailing != null)
              ConstrainedBox(constraints: BoxConstraints(maxWidth: box.maxWidth / 2), child: Padding(padding: const EdgeInsets.only(left: 8), child: trailing!)),
            if (onTap != null) Padding(padding: const EdgeInsets.only(left: 4), child: Icon(external ? Icons.north_east : Icons.chevron_right, size: external ? 16 : 20, color: NodGray.g400)),
          ])),
        ),
      ),
    );
  }
}

/// 남은 양 막대 (1 = 가득, 0 = 다 씀)
class RemainBar extends StatelessWidget {
  const RemainBar(this.left, {super.key, this.strong = true});
  final double left;
  final bool strong;
  @override
  Widget build(BuildContext context) => ClipRRect(
        borderRadius: BorderRadius.circular(3),
        child: SizedBox(
          height: 5,
          child: Stack(children: [
            Container(color: context.nod.fill),
            FractionallySizedBox(
              widthFactor: left.clamp(0.0, 1.0).toDouble(),
              child: Container(color: strong ? context.nod.ink : context.nod.faint),
            ),
          ]),
        ),
      );
}

/// 큰 숫자 + 작은 단위 ("2일", "13일 뒤")
Text bigNumber(String number, String unit, {double size = 26, Color? color, Key? key}) => Text.rich(
      TextSpan(children: [
        TextSpan(text: number, style: TextStyle(fontSize: size, fontWeight: NodType.strong, letterSpacing: -0.5, fontFeatures: NodType.tabular)),
        TextSpan(text: unit, style: TextStyle(fontSize: size * 0.54, fontWeight: NodType.medium)),
      ]),
      key: key,
      style: TextStyle(color: color, height: 1.1),
    );

/// 하단 메뉴·머리에 쓰는 얇은 선 아이콘 (머티리얼 기본 아이콘 대신)
enum NodGlyph { home, reorder, coins, person, bell }

class NodIcon extends StatelessWidget {
  const NodIcon(this.glyph, {super.key, this.size = 24, this.color});
  final NodGlyph glyph;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) => CustomPaint(
        size: Size.square(size),
        painter: _GlyphPainter(glyph, color ?? IconTheme.of(context).color ?? context.nod.ink),
      );
}

class _GlyphPainter extends CustomPainter {
  _GlyphPainter(this.glyph, this.color);
  final NodGlyph glyph;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.scale(size.width / 24);
    final p = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.7
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    final path = Path();
    switch (glyph) {
      case NodGlyph.home:
        path
          ..moveTo(4, 10.5)
          ..lineTo(12, 4)
          ..lineTo(20, 10.5)
          ..lineTo(20, 20)
          ..lineTo(14.5, 20)
          ..lineTo(14.5, 14.5)
          ..lineTo(9.5, 14.5)
          ..lineTo(9.5, 20)
          ..lineTo(4, 20)
          ..close();
      case NodGlyph.reorder:
        path
          ..addArc(Rect.fromCircle(center: const Offset(12, 12), radius: 7.5), 0, 1.75 * math.pi)
          ..moveTo(19.5, 4.5)
          ..lineTo(19.5, 8.3)
          ..lineTo(15.7, 8.3);
      case NodGlyph.coins:
        path.addOval(Rect.fromCenter(center: const Offset(12, 7), width: 14, height: 5.6));
        for (final y in [12.0, 17.0]) {
          path
            ..moveTo(5, y - 5)
            ..lineTo(5, y)
            ..moveTo(19, y - 5)
            ..lineTo(19, y)
            ..addArc(Rect.fromCenter(center: Offset(12, y), width: 14, height: 5.6), 0, math.pi);
        }
      case NodGlyph.person:
        path
          ..addOval(Rect.fromCircle(center: const Offset(12, 8.5), radius: 3.6))
          ..moveTo(5, 20)
          ..cubicTo(6.2, 16.6, 8.9, 15, 12, 15)
          ..cubicTo(15.1, 15, 17.8, 16.6, 19, 20);
      case NodGlyph.bell:
        path
          ..moveTo(6, 16)
          ..lineTo(6, 11)
          ..arcToPoint(const Offset(18, 11), radius: const Radius.circular(6))
          ..lineTo(18, 16)
          ..lineTo(19.5, 18)
          ..lineTo(4.5, 18)
          ..lineTo(6, 16)
          ..moveTo(10, 20.5)
          ..arcToPoint(const Offset(14, 20.5), radius: const Radius.circular(2), clockwise: false);
    }
    canvas.drawPath(path, p);
  }

  @override
  bool shouldRepaint(_GlyphPainter old) => old.glyph != glyph || old.color != color;
}

/// 빈 화면에서 구석으로 빼꼼 내다보는 콕 (몸 절반은 화면 밖)
class KokPeek extends StatelessWidget {
  const KokPeek({super.key, this.size = 150});
  final double size;
  @override
  Widget build(BuildContext context) => Align(
        alignment: Alignment.centerRight,
        child: ClipRect(
          child: Align(
            alignment: Alignment.centerLeft,
            widthFactor: 0.62,
            child: Transform.rotate(angle: -0.22, child: Jelly(JellyPose.hello, size: size)),
          ),
        ),
      );
}

/// 큰 금액: 숫자는 크게, "원"은 작게 붙여 숫자가 먼저 읽힌다
class BigWon extends StatelessWidget {
  const BigWon(this.amount, {super.key, this.size = 36, this.color});
  final int amount;
  final double size;
  final Color? color;
  @override
  Widget build(BuildContext context) {
    final w = won(amount);
    final (n, unit, unitFirst) = formatWonParts(amount);
    final u = TextSpan(text: unitFirst ? unit : (isKorean ? unit : ' $unit'), style: TextStyle(fontSize: size * 0.56, fontWeight: NodType.strong, letterSpacing: 0));
    return Text.rich(
      TextSpan(children: [
        if (unitFirst) u,
        TextSpan(text: n),
        if (!unitFirst) u,
      ]),
      semanticsLabel: w,
      style: TextStyle(fontSize: size, fontWeight: NodType.bold, letterSpacing: -1.2, height: 1.2, color: color, fontFeatures: NodType.tabular),
    );
  }
}
