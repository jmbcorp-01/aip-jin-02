import 'package:flutter/material.dart';

import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import 'jelly.dart';
import 'parts.dart';

export 'jelly.dart';
export 'parts.dart';

/// 색은 nod. 디자인 시스템(packages/nod_ui)에서 온다. 여기서는 화면에서 쓰는 이름만 붙인다.
ThemeData buildTheme(Brightness b) => buildNodTheme(density: NodDensity.app, brightness: b);

/// 단계 화면 틀: 큰 제목 한 줄, 짧은 설명, 가운데 내용, 아래 주 버튼 하나.
class StepPage extends StatelessWidget {
  const StepPage({
    super.key,
    required this.title,
    this.subtitle,
    this.step,
    this.child,
    this.primaryLabel,
    this.onPrimary,
    this.secondaryLabel,
    this.onSecondary,
    this.showBack = true,
    this.decision = false,
    this.actions = const [],
  });

  /// 오른쪽 위 버튼 (예: 첫 화면의 언어 고르기)
  final List<Widget> actions;

  final String title;
  final String? subtitle;
  final String? step; // 예: "1/2"
  final Widget? child;
  final String? primaryLabel;
  final VoidCallback? onPrimary;
  final String? secondaryLabel;
  final VoidCallback? onSecondary;
  final bool showBack;

  /// 결제·승인처럼 되돌리기 어려운 결정이면 주 버튼을 레드로.
  final bool decision;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(
        automaticallyImplyLeading: showBack,
        actions: [
          ...actions,
          if (step != null)
            Padding(padding: const EdgeInsets.only(right: 20), child: Center(child: Text(step!, style: t.bodyMedium?.copyWith(color: context.nod.mute)))),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(kw(title), semanticsLabel: title, style: t.headlineMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 10),
                Text(kw(subtitle!), semanticsLabel: subtitle!, style: t.bodyLarge?.copyWith(color: context.nod.mute)),
              ],
              const SizedBox(height: 24),
              Expanded(child: child ?? const SizedBox()),
              if (primaryLabel != null) FilledButton(style: decision ? nodDecisionButtonStyle(context) : null, onPressed: onPrimary, child: Text(primaryLabel!)),
              if (secondaryLabel != null) ...[
                const SizedBox(height: 6),
                TextButton(onPressed: onSecondary, child: Text(secondaryLabel!)),
              ],
            ],
          ),
        ),
      ),
    );
  }
}

/// 결과 화면 가운데 큰 아이콘(또는 젤리 도트) + 문장
class BigMessage extends StatelessWidget {
  const BigMessage({super.key, this.icon = Icons.check, this.color = Colors.transparent, this.jelly, this.lines = const []});
  final IconData icon;
  final Color color;
  final JellyPose? jelly;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        if (jelly != null)
          Padding(padding: const EdgeInsets.only(bottom: 6), child: Jelly(jelly!, size: 150))
        else
        Container(
          width: 88,
          height: 88,
          decoration: BoxDecoration(color: color, shape: BoxShape.circle),
          alignment: Alignment.center,
          child: Icon(icon, size: 44, color: color == context.nod.ink ? Theme.of(context).colorScheme.onPrimary : context.nod.ink),
        ),
        const SizedBox(height: 22),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(kw(l), semanticsLabel: l, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          ),
      ],
    );
  }
}

void showError(BuildContext context, Object e) {
  // 검정 토스트 + 빨간 느낌표 (화면 아래 빨간 막대 대신, 2026-12-18)
  showNodToast(context, e is RpcError ? e.message : '$e', error: true);
}

/// 게이트웨이에서 데이터를 불러와 그리는 틀. 쓰기가 일어나면(게이트웨이 알림) 다시 불러옵니다.
class Loaded extends StatefulWidget {
  const Loaded({super.key, required this.load, required this.builder});
  final Future<Json> Function() load;
  final Widget Function(BuildContext context, Json data) builder;
  @override
  State<Loaded> createState() => _LoadedState();
}

class _LoadedState extends State<Loaded> {
  Json? _data;
  Object? _error;

  @override
  void initState() {
    super.initState();
    gateway.addListener(_reload);
    _reload();
  }

  @override
  void dispose() {
    gateway.removeListener(_reload);
    super.dispose();
  }

  Future<void> _reload() async {
    try {
      final d = await widget.load();
      if (mounted) setState(() {
        _data = d;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_data != null) return widget.builder(context, _data!);
    if (_error != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Text(kw(_error is RpcError ? (_error as RpcError).message : '$_error'), semanticsLabel: _error is RpcError ? (_error as RpcError).message : '$_error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: Text(tr('다시 시도'))),
          ]),
        ),
      );
    }
    // 불러오는 동안 화면 모양대로 회색 뼈대 (빙글 도는 원 대신, 2026-12-18)
    return const SingleChildScrollView(physics: NeverScrollableScrollPhysics(), child: NodSkeleton());
  }
}

/// 비동기 동작을 실행하고 실패하면 아래에 알림
Future<T?> run<T>(BuildContext context, Future<T> Function() fn) async {
  try {
    return await fn();
  } catch (e) {
    if (context.mounted) showError(context, e);
    return null;
  }
}

/// 목록 구역 머리: 작은 회색 이름 + 오른쪽 링크, 아래 선
class SectionHead extends StatelessWidget {
  const SectionHead(this.label, {super.key, this.action, this.onAction, this.trailing});
  final String label;
  final String? action;
  final VoidCallback? onAction;
  final String? trailing;

  @override
  Widget build(BuildContext context) {
    final small = TextStyle(fontSize: 13, fontWeight: FontWeight.w500, color: context.nod.mute);
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 14, 8, 0),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        Expanded(child: Text(label, style: small)),
        if (trailing != null) Padding(padding: const EdgeInsets.only(right: 12), child: Text(trailing!, style: small.copyWith(fontFeatures: NodType.tabular))),
        if (action != null)
          TextButton(
            onPressed: onAction,
            style: TextButton.styleFrom(foregroundColor: context.nod.mute, minimumSize: const Size(0, 36), padding: const EdgeInsets.symmetric(horizontal: 12)),
            child: Text(action!, style: const TextStyle(fontSize: 13)),
          )
        else
          const SizedBox(height: 36),
      ]),
    );
  }
}

/// 목록 한 줄: 굵은 제목 + 회색 설명, 왼쪽 점, 오른쪽 값
class Row2 extends StatelessWidget {
  const Row2({super.key, required this.title, this.sub, this.subColor, this.dot, this.leading, this.trailing, this.onTap, this.strong = true});
  final String title;
  final String? sub;
  final Color? subColor;
  final Color? dot;
  final Widget? leading;
  final Widget? trailing;
  final VoidCallback? onTap;
  final bool strong;

  @override
  Widget build(BuildContext context) {
    return Pressable(
      onTap: onTap,
      scale: 0.98,
      child: Container(
        constraints: const BoxConstraints(minHeight: 64),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
        child: Row(children: [
          if (dot != null) ...[
            Container(width: 8, height: 8, decoration: BoxDecoration(color: dot, shape: BoxShape.circle)),
            const SizedBox(width: 12),
          ],
          if (leading != null) ...[leading!, const SizedBox(width: 12)],
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              Text(title, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 16, fontWeight: strong ? NodType.strong : FontWeight.w500)),
              if (sub != null && sub!.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: subColor ?? context.nod.mute)),
                ),
            ]),
          ),
          if (trailing != null) ...[const SizedBox(width: 12), trailing!],
          if (onTap != null) ...[const SizedBox(width: 6), Icon(Icons.chevron_right, size: 20, color: context.nod.mute)],
        ]),
      ),
    );
  }
}

/// 짧은 가로 선택 (우리 집 · 엄마네, 전체 · 지급 대기). 알약 칩, 선택은 검정.
class Segments extends StatelessWidget {
  const Segments({super.key, required this.labels, required this.selected, required this.onSelect, this.keyPrefix = 'seg'});
  final String keyPrefix;
  final List<String> labels;
  final int selected;
  final ValueChanged<int> onSelect;

  @override
  Widget build(BuildContext context) {
    final ink = context.nod.ink;
    final surface = Theme.of(context).colorScheme.surface;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [
        for (final (i, l) in labels.indexed) ...[
          if (i > 0) const SizedBox(width: 6),
          Material(
            color: i == selected ? ink : surface,
            shape: const StadiumBorder(),
            clipBehavior: Clip.antiAlias,
            child: InkWell(
              key: Key('$keyPrefix-$i'),
              onTap: () {
                if (i != selected) NodHaptics.select();
                onSelect(i);
              },
              child: Container(
                height: 36,
                padding: const EdgeInsets.symmetric(horizontal: 14),
                alignment: Alignment.center,
                child: Text(l,
                    style: TextStyle(
                      fontSize: 14,
                      fontWeight: i == selected ? NodType.strong : FontWeight.w400,
                      color: i == selected ? surface : ink,
                      fontFeatures: NodType.tabular,
                    )),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}

/// 회색 바닥 위의 흰 패널. 관련된 정보를 한 묶음으로 담는다.
class Panel extends StatelessWidget {
  const Panel({super.key, required this.child, this.padding = EdgeInsets.zero, this.color, this.margin = const EdgeInsets.fromLTRB(16, 0, 16, 12)});
  final Widget child;
  final EdgeInsets padding;
  final EdgeInsets margin;
  final Color? color;

  @override
  Widget build(BuildContext context) => Container(
        margin: margin,
        padding: padding,
        clipBehavior: Clip.antiAlias,
        decoration: BoxDecoration(color: color ?? Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(NodRadius.panel)),
        child: child,
      );
}

/// 큰 숫자 + 빨간 마침표 (예: 12,400원.)
class BigAmount extends StatelessWidget {
  const BigAmount(this.text, {super.key, this.label});
  final String text;
  final String? label;

  @override
  Widget build(BuildContext context) {
    final t = Theme.of(context).textTheme;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
      if (label != null) Text(label!, style: t.bodyMedium?.copyWith(color: context.nod.mute)),
      if (label != null) const SizedBox(height: 4),
      Text.rich(TextSpan(children: [TextSpan(text: text), TextSpan(text: '.', style: TextStyle(color: context.nod.red))]), style: t.displaySmall),
    ]);
  }
}

/// 칸 나눈 진행 막대 (첫 10개 등록: 7/10)
class StepBar extends StatelessWidget {
  const StepBar({super.key, required this.done, required this.total, this.on, this.off, this.height = 6});
  final int done;
  final int total;
  final Color? on;
  final Color? off;
  final double height;

  @override
  Widget build(BuildContext context) => Row(children: [
    for (var i = 0; i < total; i++) ...[
      if (i > 0) const SizedBox(width: 3),
      Expanded(child: Container(height: height, color: i < done ? (on ?? context.nod.ink) : (off ?? context.nod.line))),
    ],
  ]);
}

/// 휴대폰 글자를 크게 해 둔 사람인지 (1.3배 넘게). 한 줄에 둘을 나란히 두던 곳을 위아래로 바꿀 때 쓴다.
bool bigText(BuildContext context) => MediaQuery.textScalerOf(context).scale(10) > 13;
