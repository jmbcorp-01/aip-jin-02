import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/admin_api.dart';

/// 사용자 앱과 같은 색(해바라기 노랑 + 검정)을 쓰되, 관제 콘솔은 한 화면에 정보를 많이 담는다.
class Palette {
  static const sun = Color(0xFFFFD23F);
  static const sunPale = Color(0xFFFFF4C2);
  static const ink = Color(0xFF141414);
  static const coral = Color(0xFFFF5A36);
  static const mute = Color(0xFF6B675E);
  static const green = Color(0xFF1F8A4C);
  static const line = Color(0xFFE6E2D6);
}

ThemeData buildTheme() {
  final scheme = ColorScheme.fromSeed(seedColor: Palette.sun).copyWith(
    primary: Palette.ink,
    onPrimary: Colors.white,
    secondary: Palette.sun,
    onSecondary: Palette.ink,
    error: Palette.coral,
    surface: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    colorScheme: scheme,
    scaffoldBackgroundColor: const Color(0xFFFAF8F2),
    visualDensity: VisualDensity.compact,
    appBarTheme: const AppBarTheme(backgroundColor: Colors.white, elevation: 0, scrolledUnderElevation: 0),
    cardTheme: CardThemeData(
      color: Colors.white,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Palette.line),
      ),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
    ),
    inputDecorationTheme: InputDecorationTheme(isDense: true, border: OutlineInputBorder(borderRadius: BorderRadius.circular(10))),
    chipTheme: const ChipThemeData(side: BorderSide.none),
  );
}

// ------------------------------------------------------------------ 형식

String won(Object? money) {
  final a = (money is Map ? money['amount'] : money) as num? ?? 0;
  final s = a.toInt().toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');
  return '$s원';
}

/// "2026-12-09T11:00:00+09:00" → "12/09 11:00"
String when(Object? ts) {
  if (ts is! String || ts.length < 16) return '-';
  return '${ts.substring(5, 7)}/${ts.substring(8, 10)} ${ts.substring(11, 16)}';
}

const signalLabels = {'duplicate_photo': '중복 사진', 'gtin_burst': '단시간 다계정', 'shared_device': '한 기기 여러 계정'};

const rejectionLabels = {
  'not_a_product': '상품 아님',
  'duplicate_photo': '중복 사진',
  'prohibited_category': '금지 카테고리',
  'fraud_suspected': '어뷰징 의심',
  'unreadable': '읽을 수 없음',
};

// ------------------------------------------------------------------ 위젯

class Pill extends StatelessWidget {
  const Pill(this.text, {super.key, this.color = Palette.sunPale, this.fg = Palette.ink});
  final String text;
  final Color color;
  final Color fg;

  factory Pill.warn(String t) => Pill(t, color: const Color(0xFFFFE3DC), fg: const Color(0xFFB3301A));
  factory Pill.ok(String t) => Pill(t, color: const Color(0xFFDDF3E4), fg: Palette.green);
  factory Pill.mute(String t) => Pill(t, color: const Color(0xFFEFEDE6), fg: Palette.mute);

  static Pill status(String s) => switch (s) {
    'pending' || 'pending_review' || 'pending_approval' || 'disputed' => Pill('대기 · $s'),
    'approved' || 'active' || 'refunded' || 'settled' || 'scheduled' => Pill.ok(s),
    'rejected' || 'revoked' || 'suspended' => Pill.warn(s),
    _ => Pill.mute(s),
  };

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(20)),
    child: Text(
      text,
      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: fg),
    ),
  );
}

class Section extends StatelessWidget {
  const Section({super.key, required this.title, this.trailing, required this.child});
  final String title;
  final Widget? trailing;
  final Widget child;

  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700)),
              ),
              ?trailing,
            ],
          ),
          const SizedBox(height: 10),
          child,
        ],
      ),
    ),
  );
}

/// 이름: 값 줄
class KV extends StatelessWidget {
  const KV(this.k, this.v, {super.key});
  final String k;
  final Object? v;

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 2),
    child: Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SizedBox(
          width: 120,
          child: Text(k, style: const TextStyle(color: Palette.mute, fontSize: 13)),
        ),
        Expanded(child: v is Widget ? v as Widget : SelectableText('${v ?? '-'}', style: const TextStyle(fontSize: 13))),
      ],
    ),
  );
}

class EmptyState extends StatelessWidget {
  const EmptyState(this.text, {super.key});
  final String text;
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.all(40),
    child: Center(
      child: Text(text, style: const TextStyle(color: Palette.mute, fontSize: 15)),
    ),
  );
}

/// 읽기 결과를 그린다. 쓰기가 성공해 api.revision이 바뀌면 다시 읽는다.
class Loaded extends StatefulWidget {
  const Loaded({super.key, required this.api, required this.load, required this.builder});
  final AdminApi api;
  final Future<Json> Function() load;
  final Widget Function(BuildContext context, Json data) builder;

  @override
  State<Loaded> createState() => _LoadedState();
}

class _LoadedState extends State<Loaded> {
  late Future<Json> _f;
  int _rev = -1;

  void _reload() {
    _rev = widget.api.revision;
    _f = widget.load();
  }

  @override
  void initState() {
    super.initState();
    _reload();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: widget.api,
      builder: (context, _) {
        if (_rev != widget.api.revision) _reload();
        return FutureBuilder<Json>(
          future: _f,
          builder: (context, snap) {
            if (snap.hasError) {
              final e = snap.error;
              return Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(e is RpcError ? e.message : '$e', textAlign: TextAlign.center),
                    const SizedBox(height: 12),
                    OutlinedButton(onPressed: () => setState(_reload), child: const Text('다시 시도')),
                  ],
                ),
              );
            }
            if (!snap.hasData) return const Center(child: CircularProgressIndicator());
            return widget.builder(context, snap.data!);
          },
        );
      },
    );
  }
}

/// 쓰기 버튼 공통 처리: 실패하면 이유를 보여 주고, 성공하면 짧게 알린다.
Future<bool> runAction(BuildContext context, Future<void> Function() action, {String? done}) async {
  final messenger = ScaffoldMessenger.of(context);
  try {
    await action();
    if (done != null) messenger.showSnackBar(SnackBar(content: Text(done)));
    return true;
  } on RpcError catch (e) {
    messenger.showSnackBar(
      SnackBar(
        backgroundColor: e.reason == 'PREVIEW' ? Palette.ink : Palette.coral,
        content: Text(e.reason == 'PREVIEW' ? e.message : '${e.message} (${e.reason})'),
      ),
    );
    return false;
  }
}

/// 사유 입력 창. 감사 로그에 남는 사유는 비워 둘 수 없다.
Future<String?> askReason(
  BuildContext context, {
  required String title,
  String hint = '사유 (감사 로그에 남습니다)',
  bool required = true,
  String action = '확인',
}) {
  final c = TextEditingController();
  return showDialog<String>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) => AlertDialog(
        title: Text(title),
        content: SizedBox(
          width: 420,
          child: TextField(
            controller: c,
            autofocus: true,
            maxLines: 3,
            decoration: InputDecoration(hintText: hint),
            onChanged: (_) => setState(() {}),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(
            onPressed: required && c.text.trim().isEmpty ? null : () => Navigator.pop(context, c.text.trim()),
            child: Text(action),
          ),
        ],
      ),
    ),
  );
}

/// 역할이 없으면 버튼을 끄고 이유를 툴팁으로 보여 준다.
Widget guarded(AdminApi api, String role, Widget Function(bool enabled) build) {
  final ok = api.can(role);
  final w = build(ok);
  return ok ? w : Tooltip(message: "'$role' 역할이 필요합니다", child: w);
}

/// 짧은 입력 양식의 한 칸.
class FormFieldSpec {
  const FormFieldSpec(this.key, this.label, {this.initial = '', this.digits = false, this.required = true});
  final String key;
  final String label;
  final String initial;
  final bool digits;
  final bool required;
}

/// 몇 칸짜리 입력 창. 값은 칸 key → 문자열, [toggle]이 있으면 'toggle' → bool.
Future<Json?> formDialog(
  BuildContext context, {
  required String title,
  required List<FormFieldSpec> fields,
  String action = '확인',
  (String, bool)? toggle,
}) {
  final cs = {for (final f in fields) f.key: TextEditingController(text: f.initial)};
  var on = toggle?.$2 ?? false;
  return showDialog<Json>(
    context: context,
    builder: (context) => StatefulBuilder(
      builder: (context, setState) {
        final ready = fields.every((f) => !f.required || cs[f.key]!.text.trim().isNotEmpty);
        return AlertDialog(
          title: Text(title),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final f in fields) ...[
                  if (f != fields.first) const SizedBox(height: 12),
                  TextField(
                    controller: cs[f.key],
                    keyboardType: f.digits ? TextInputType.number : null,
                    inputFormatters: f.digits ? [FilteringTextInputFormatter.digitsOnly] : null,
                    decoration: InputDecoration(labelText: f.label),
                    onChanged: (_) => setState(() {}),
                  ),
                ],
                if (toggle != null)
                  SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: Text(toggle.$1),
                    value: on,
                    onChanged: (v) => setState(() => on = v),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
            FilledButton(
              onPressed: ready
                  ? () => Navigator.pop(context, <String, dynamic>{
                      for (final f in fields) f.key: cs[f.key]!.text.trim(),
                      if (toggle != null) 'toggle': on,
                    })
                  : null,
              child: Text(action),
            ),
          ],
        );
      },
    ),
  );
}
