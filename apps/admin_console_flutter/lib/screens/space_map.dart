import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 설정 > 3D 공간 표: 사용자 앱 "우리 집"에서 제품이 들어갈 방을 분류로 정한다.
/// 분류 앞부분이 가장 길게 맞는 줄이 이긴다(beauty/hair가 beauty보다 먼저). 표에 없는 분류는 기본 방.
/// policy_admin 한 사람이 사유를 남기고 바로 바꾼다 (새 정책 버전 + 감사 로그). 사용자가 직접 옮긴 제품은 그대로.
class SpaceMapSettings extends StatelessWidget {
  const SpaceMapSettings({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) => Loaded(
        api: api,
        load: () => api.read('admin.space.get'),
        builder: (context, d) => _SpaceMapEditor(key: ValueKey(d.hashCode), api: api, data: d),
      );
}

class _Row {
  _Row(String key, this.room) : c = TextEditingController(text: key);
  final TextEditingController c;
  String room;
}

class _SpaceMapEditor extends StatefulWidget {
  const _SpaceMapEditor({super.key, required this.api, required this.data});
  final AdminApi api;
  final Json data;

  @override
  State<_SpaceMapEditor> createState() => _SpaceMapEditorState();
}

class _SpaceMapEditorState extends State<_SpaceMapEditor> {
  String preset = 'home';
  late final rows = {
    for (final p in const ['home', 'office'])
      p: [for (final e in ((widget.data['map'] as Json)[p] as Json).entries) _Row(e.key, e.value as String)],
  };
  final reason = TextEditingController();

  Json get d => widget.data;
  List<Json> rooms(String p) => [for (final r in (d['rooms'] as Json)[p] as List) r as Json];
  String roomName(String p, String type) => rooms(p).firstWhere((r) => r['type'] == type, orElse: () => {'name': type})['name'] as String;

  @override
  void dispose() {
    for (final l in rows.values) {
      for (final r in l) {
        r.c.dispose();
      }
    }
    reason.dispose();
    super.dispose();
  }

  Future<void> _save({bool reset = false}) async {
    final map = <String, String>{};
    String? bad;
    for (final r in rows[preset]!) {
      final k = r.c.text.trim().toLowerCase();
      if (k.isEmpty) continue;
      if (map.containsKey(k)) bad = '같은 분류가 두 줄 있어요: $k';
      map[k] = r.room;
    }
    await runAction(context, () async {
      if (bad != null) throw RpcError('INVALID_REQUEST', bad);
      await widget.api.write('admin.space.update', {
        'preset': preset,
        if (!reset) 'map': map,
        'reset': reset,
        'reason': reason.text.trim(),
      });
    }, done: reset ? '기본 표로 되돌렸습니다' : '저장했습니다. 사용자가 3D 화면을 다음에 열 때부터 적용됩니다');
  }

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final mute = TextStyle(color: p.mute, fontSize: 12, height: 1.4);
    final custom = (d['custom'] as Json)[preset] == true;
    final fallback = (d['fallback'] as Json)[preset] as String;
    final cats = [for (final c in d['categories'] as List) c as Json];
    final list = rows[preset]!;
    return guarded(
      widget.api,
      'policy_admin',
      (ok) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Section(
            title: '분류 → 방',
            trailing: custom ? Pill('고친 표') : Pill.mute('기본 표'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('사용자 앱 "우리 집" 3D 화면에서 제품이 처음 들어갈 방이에요. 분류 앞부분이 가장 길게 맞는 줄을 써요 '
                    '(예: household/kitchen이 household보다 먼저). 표에 없는 분류는 ${roomName(preset, fallback)}(으)로 가요. '
                    '사용자가 직접 옮긴 제품은 그대로예요.', style: mute),
                const SizedBox(height: 12),
                Wrap(spacing: 8, children: [
                  for (final (k, label) in const [('home', '집'), ('office', '사무실')])
                    ChoiceChip(key: Key('space-preset-$k'), label: Text(label), selected: preset == k, onSelected: (_) => setState(() => preset = k)),
                ]),
                const SizedBox(height: 12),
                for (final (i, r) in list.indexed)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: Row(children: [
                      SizedBox(
                        width: 260,
                        child: TextField(
                          key: Key('space-row-$i-key'),
                          enabled: ok,
                          controller: r.c,
                          decoration: const InputDecoration(isDense: true, hintText: '분류 (예: beauty/hair)'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Icon(Icons.arrow_forward, size: 16),
                      const SizedBox(width: 12),
                      SizedBox(
                        width: 160,
                        child: DropdownButtonFormField<String>(
                          key: Key('space-row-$i-room'),
                          initialValue: r.room,
                          isDense: true,
                          items: [for (final x in rooms(preset)) DropdownMenuItem(value: x['type'] as String, child: Text(x['name'] as String))],
                          onChanged: ok ? (v) => setState(() => r.room = v ?? r.room) : null,
                        ),
                      ),
                      IconButton(
                        key: Key('space-row-$i-remove'),
                        tooltip: '이 줄 빼기',
                        onPressed: ok ? () => setState(() => list.removeAt(i)) : null,
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ]),
                  ),
                Wrap(spacing: 8, children: [
                  OutlinedButton.icon(
                    key: const Key('space-row-add'),
                    onPressed: ok ? () => setState(() => list.add(_Row('', fallback))) : null,
                    icon: const Icon(Icons.add),
                    label: const Text('줄 더하기'),
                  ),
                ]),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '지금 카탈로그 분류가 들어가는 방',
            trailing: Pill.mute('저장한 표 기준'),
            child: cats.isEmpty
                ? Text('아직 카탈로그에 제품이 없어요.', style: mute)
                : WideTable(
                    child: DataTable(
                      columns: const [DataColumn(label: Text('분류')), DataColumn(label: Text('제품'), numeric: true), DataColumn(label: Text('방')), DataColumn(label: Text('맞은 줄'))],
                      rows: [
                        for (final c in cats)
                          DataRow(cells: [
                            DataCell(Text(c['category'] as String)),
                            DataCell(Text('${c['products']}')),
                            DataCell(Text(roomName(preset, (c[preset] as Json)['room'] as String))),
                            DataCell((c[preset] as Json)['by'] == null
                                ? Text('표에 없음 → 기본 방', style: TextStyle(color: p.red, fontSize: 13))
                                : Text((c[preset] as Json)['by'] as String, style: TextStyle(color: p.mute, fontSize: 13))),
                          ]),
                      ],
                    ),
                  ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '저장',
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SizedBox(
                  width: 420,
                  child: TextField(
                    key: const Key('space-reason'),
                    enabled: ok,
                    controller: reason,
                    decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
                  ),
                ),
                FilledButton(key: const Key('space-save'), onPressed: ok ? _save : null, child: Text('${preset == 'home' ? '집' : '사무실'} 표 저장')),
                if (custom)
                  OutlinedButton(key: const Key('space-reset'), onPressed: ok ? () => _save(reset: true) : null, child: const Text('기본 표로 되돌리기')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
