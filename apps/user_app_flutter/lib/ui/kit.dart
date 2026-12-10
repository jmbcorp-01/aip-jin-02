import 'package:flutter/material.dart';

import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';

/// 색은 nod. 디자인 시스템(packages/nod_ui)에서 온다. 여기서는 화면에서 쓰는 이름만 붙인다.
class Palette {
  static const ink = NodColors.black;
  static const mute = NodColors.gray600;
  static const fill = NodColors.gray100; // 강조 바탕
  static const line = NodColors.gray200;
  static const red = NodColors.red; // 결정·오류에만
}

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
  });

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
          if (step != null)
            Padding(padding: const EdgeInsets.only(right: 20), child: Center(child: Text(step!, style: t.bodyMedium?.copyWith(color: Palette.mute)))),
        ],
      ),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(title, style: t.headlineMedium),
              if (subtitle != null) ...[
                const SizedBox(height: 10),
                Text(subtitle!, style: t.bodyLarge?.copyWith(color: Palette.mute)),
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

/// 금액 카드: 큰 숫자 하나. 색 대신 숫자로 말한다.
class Coupon extends StatelessWidget {
  const Coupon({super.key, required this.label, required this.amount, this.note});
  final String label;
  final String amount;
  final String? note;

  @override
  Widget build(BuildContext context) {
    final ink = Theme.of(context).colorScheme.onSurface;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(border: Border.all(color: ink, width: 1.5)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Palette.mute, fontSize: 14)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(amount, style: TextStyle(color: ink, fontSize: 44, fontWeight: NodType.strong, height: 1.1, fontFeatures: NodType.tabular)),
          ),
          if (note != null) ...[
            const SizedBox(height: 6),
            Text(note!, style: const TextStyle(color: Palette.mute, fontSize: 14)),
          ],
        ],
      ),
    );
  }
}

/// 결과 화면 가운데 큰 아이콘 + 문장
class BigMessage extends StatelessWidget {
  const BigMessage({super.key, required this.icon, required this.color, this.lines = const []});
  final IconData icon;
  final Color color;
  final List<String> lines;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Container(
          width: 88,
          height: 88,
          color: color,
          alignment: Alignment.center,
          child: Icon(icon, size: 44, color: color == Palette.ink ? Colors.white : Palette.ink),
        ),
        const SizedBox(height: 22),
        for (final l in lines)
          Padding(
            padding: const EdgeInsets.only(bottom: 6),
            child: Text(l, textAlign: TextAlign.center, style: Theme.of(context).textTheme.bodyLarge),
          ),
      ],
    );
  }
}

void showError(BuildContext context, Object e) {
  ScaffoldMessenger.of(context).showSnackBar(SnackBar(
    content: Text(e is RpcError ? e.message : '$e'),
    backgroundColor: Palette.red,
  ));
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
            Text(_error is RpcError ? (_error as RpcError).message : '$_error', textAlign: TextAlign.center),
            const SizedBox(height: 12),
            OutlinedButton(onPressed: _reload, child: const Text('다시 시도')),
          ]),
        ),
      );
    }
    return const Center(child: CircularProgressIndicator());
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
