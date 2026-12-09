import 'package:flutter/material.dart';

import '../api/aip_api.dart';
import '../main.dart';

/// 앱 전체 색: 해바라기 노랑 + 검정. 버튼은 크게, 한 화면에 주 버튼 하나.
class Palette {
  static const sun = Color(0xFFFFD23F);
  static const sunPale = Color(0xFFFFF4C2);
  static const ink = Color(0xFF141414);
  static const coral = Color(0xFFFF5A36);
  static const mute = Color(0xFF6B675E);
}

ThemeData buildTheme(Brightness b) {
  final dark = b == Brightness.dark;
  final scheme = ColorScheme.fromSeed(seedColor: Palette.sun, brightness: b).copyWith(
    primary: dark ? Palette.sun : Palette.ink,
    onPrimary: dark ? Palette.ink : Colors.white,
    secondary: Palette.sun,
    onSecondary: Palette.ink,
    error: Palette.coral,
    surface: dark ? const Color(0xFF151515) : Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: scheme.surface,
    appBarTheme: AppBarTheme(backgroundColor: scheme.surface, elevation: 0, scrolledUnderElevation: 0, centerTitle: false),
    textTheme: const TextTheme(
      headlineMedium: TextStyle(fontSize: 28, fontWeight: FontWeight.w800, height: 1.25),
      titleMedium: TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      bodyLarge: TextStyle(fontSize: 17, height: 1.5),
      bodyMedium: TextStyle(fontSize: 15, height: 1.5),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size.fromHeight(58),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size.fromHeight(58),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        textStyle: const TextStyle(fontSize: 18, fontWeight: FontWeight.w700),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(minimumSize: const Size.fromHeight(48), textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
    ),
    inputDecorationTheme: InputDecorationTheme(
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(14)),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 18),
    ),
  );
}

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
              if (primaryLabel != null) FilledButton(onPressed: onPrimary, child: Text(primaryLabel!)),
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

/// 노란 쿠폰 모양 금액 카드
class Coupon extends StatelessWidget {
  const Coupon({super.key, required this.label, required this.amount, this.note});
  final String label;
  final String amount;
  final String? note;

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.all(22),
      decoration: BoxDecoration(color: Palette.sun, borderRadius: BorderRadius.circular(22)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: const TextStyle(color: Palette.ink, fontSize: 15)),
          const SizedBox(height: 4),
          FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.centerLeft,
            child: Text(amount, style: const TextStyle(color: Palette.ink, fontSize: 46, fontWeight: FontWeight.w900, height: 1.1)),
          ),
          if (note != null) ...[
            const SizedBox(height: 6),
            Text(note!, style: const TextStyle(color: Palette.ink, fontSize: 14)),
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
        CircleAvatar(radius: 46, backgroundColor: color, child: Icon(icon, size: 48, color: Palette.ink)),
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
    backgroundColor: Palette.coral,
    behavior: SnackBarBehavior.floating,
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
