import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 설정 › 옵션 항목: 분류별로 판매자가 꼭 채울 항목(필수)과 고를 수 있는 항목(선택).
/// 판매자가 만든 새 항목은 여러 판매자가 쓰면 승인 대기로 올라온다. 바꾸면 감사 로그에 남는다.
class OptionsPage extends StatefulWidget {
  const OptionsPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<OptionsPage> createState() => _OptionsPageState();
}

class _OptionsPageState extends State<OptionsPage> {
  Json? view;
  List<Json> rows = [];
  final reason = TextEditingController();
  bool dirty = false;

  @override
  void dispose() {
    reason.dispose();
    super.dispose();
  }

  void _take(Json d) {
    view = d;
    rows = [
      for (final t in d['templates'] as List)
        {
          ...(t as Json),
          'required': [...t['required'] as List],
          'optional': [...t['optional'] as List],
          'units': {...?(t['units'] as Json?)},
        },
    ];
    dirty = false;
  }

  Future<void> _approve(Json prop) async {
    final why = await askReason(context, title: "'${prop['name']}'을(를) ${prop['category_name']} 선택 항목으로 올리기", action: '올리기');
    if (why == null || !mounted) return;
    await runAction(context, () async {
      final r = await widget.api.write('admin.options.approve', {'prefix': prop['prefix'], 'name': prop['name'], 'reason': why});
      if (r['templates'] != null) setState(() => _take(r));
    }, done: '선택 항목으로 올렸습니다');
  }

  Future<void> _save() async {
    final ok = await runAction(context, () async {
      if (reason.text.trim().isEmpty) throw RpcError('INVALID_REQUEST', '바꾸는 이유를 적어 주세요.');
      final r = await widget.api.write('admin.options.save', {
        'templates': [
          for (final t in rows)
            {
              'prefix': t['prefix'],
              'name': t['name'],
              'required': t['required'],
              'optional': t['optional'],
              if ((t['units'] as Json).isNotEmpty) 'units': t['units'],
            },
        ],
        'reason': reason.text.trim(),
      });
      if (r['templates'] != null) setState(() => _take(r));
    }, done: '저장했습니다. 판매자가 다음에 저장할 때부터 새 표로 검사합니다');
    if (ok) reason.clear();
  }

  Future<void> _editRow(int i) async {
    final t = rows[i];
    final req = TextEditingController(text: (t['required'] as List).join(', '));
    final opt = TextEditingController(text: (t['optional'] as List).join(', '));
    final out = await showDialog<(List<String>, List<String>)>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${t['name']} 옵션 항목'),
        content: SizedBox(
          width: 460,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('쉼표로 나눠 적습니다. 합쳐서 6개까지. 쓸 수 있는 표준 항목: ${(view!['axes'] as List).join(', ')}',
                  style: TextStyle(fontSize: 12, color: context.nod.mute)),
              const SizedBox(height: 12),
              TextField(key: const Key('opt-req'), controller: req, decoration: const InputDecoration(labelText: '필수 (판매 단위마다 꼭 채움)')),
              const SizedBox(height: 8),
              TextField(key: const Key('opt-opt'), controller: opt, decoration: const InputDecoration(labelText: '선택')),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(
            key: const Key('opt-row-ok'),
            onPressed: () {
              List<String> split(String s) => [for (final x in s.split(',')) if (x.trim().isNotEmpty) x.trim()];
              Navigator.pop(context, (split(req.text), split(opt.text)));
            },
            child: const Text('표에 넣기'),
          ),
        ],
      ),
    );
    if (out == null) return;
    setState(() {
      t['required'] = out.$1;
      t['optional'] = [for (final x in out.$2) if (!out.$1.contains(x)) x];
      dirty = true;
    });
  }

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: widget.api,
      load: () => widget.api.read('admin.options.get'),
      builder: (context, d) {
        if (view == null) _take(d);
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            guarded(widget.api, 'policy_admin', (ok) => _proposals(context, ok)),
            const SizedBox(height: 16),
            guarded(widget.api, 'policy_admin', (ok) => _table(context, ok)),
          ],
        );
      },
    );
  }

  Widget _proposals(BuildContext context, bool ok) {
    final p = context.nod;
    final props = [for (final x in view!['proposals'] as List) x as Json];
    final min = view!['proposal_min'];
    return Section(
      title: '판매자가 만든 새 항목',
      trailing: Pill.mute('$min곳 이상 쓰면 승인 대기'),
      child: props.isEmpty
          ? Text('아직 없습니다.', style: TextStyle(color: p.mute))
          : Column(
              children: [
                for (final x in props)
                  Container(
                    key: Key('prop-${x['prefix']}-${x['name']}'),
                    padding: const EdgeInsets.symmetric(vertical: 8),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                    child: Row(
                      children: [
                        SizedBox(width: 220, child: Text('${x['category_name']}', style: const TextStyle(fontSize: 13))),
                        SizedBox(width: 160, child: Text('${x['name']}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))),
                        Expanded(child: Text('판매자 ${x['sellers']}곳이 씀', style: TextStyle(fontSize: 13, color: p.mute))),
                        if (x['ready'] == true)
                          OutlinedButton(onPressed: ok ? () => _approve(x) : null, child: const Text('선택 항목으로 올리기'))
                        else
                          Text('모으는 중', style: TextStyle(fontSize: 12, color: p.mute)),
                      ],
                    ),
                  ),
              ],
            ),
    );
  }

  Widget _table(BuildContext context, bool ok) {
    final p = context.nod;
    final head = TextStyle(color: p.mute, fontSize: 12);
    Widget chips(List items, {bool strong = false}) => Wrap(
      spacing: 6,
      runSpacing: 4,
      children: [
        for (final x in items)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(border: Border.all(color: strong ? p.ink : p.line)),
            child: Text('$x', style: TextStyle(fontSize: 12, fontWeight: strong ? FontWeight.w600 : FontWeight.w400)),
          ),
      ],
    );
    return Section(
      title: '분류별 옵션 항목',
      trailing: dirty ? Pill.warn('저장 전') : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('판매자 센터의 상품 걸기·대량 등록이 이 표를 읽습니다. 필수 항목이 빠진 판매 단위는 판매를 시작할 수 없고, '
              '확인 안 된 AI 값은 비서에게 보내지 않습니다. 이미 파는 판매 단위는 그대로이고 다음 저장 때 새 표로 검사합니다.',
              style: TextStyle(color: p.mute, fontSize: 12, height: 1.4)),
          const SizedBox(height: 12),
          Row(
            children: [
              SizedBox(width: 220, child: Text('분류', style: head)),
              Expanded(flex: 3, child: Text('필수', style: head)),
              Expanded(flex: 3, child: Text('선택', style: head)),
              const SizedBox(width: 64),
            ],
          ),
          const SizedBox(height: 6),
          for (final (i, t) in rows.indexed)
            Container(
              key: Key('tmpl-${t['prefix'] == '' ? 'other' : t['prefix']}'),
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(border: Border(top: BorderSide(color: p.line))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 220,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${t['name']}', style: const TextStyle(fontSize: 13)),
                        Text(t['prefix'] == '' ? '그 밖의 분류' : '${t['prefix']}', style: TextStyle(fontSize: 11, color: p.mute)),
                      ],
                    ),
                  ),
                  Expanded(flex: 3, child: chips(t['required'] as List, strong: true)),
                  Expanded(flex: 3, child: chips(t['optional'] as List)),
                  SizedBox(
                    width: 64,
                    child: TextButton(key: Key('tmpl-edit-$i'), onPressed: ok ? () => _editRow(i) : null, child: const Text('고치기')),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 12),
          Wrap(
            spacing: 12,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.end,
            children: [
              SizedBox(
                width: 420,
                child: TextField(
                  key: const Key('opt-reason'),
                  enabled: ok,
                  controller: reason,
                  decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
                ),
              ),
              FilledButton(key: const Key('opt-save'), onPressed: ok && dirty ? _save : null, child: const Text('저장')),
            ],
          ),
        ],
      ),
    );
  }
}
