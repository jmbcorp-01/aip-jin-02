import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 안내 글: 사용자 앱의 자주 묻는 질문·공지사항·사업자 정보와 웹의 이용약관·개인정보처리방침.
/// 고치면 앱과 noddot.app/terms·/privacy 에 바로 나온다. 모두 사유를 남기고 감사 로그에 쌓인다 (policy_admin).
class ContentPage extends StatefulWidget {
  const ContentPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<ContentPage> createState() => _ContentPageState();
}

class _ContentPageState extends State<ContentPage> {
  int section = 0;
  int reload = 0;

  static const _sections = ['자주 묻는 질문', '공지사항', '사업자 정보', '약관·개인정보처리방침'];

  @override
  Widget build(BuildContext context) {
    return Loaded(
      key: ValueKey(reload),
      api: widget.api,
      load: () => widget.api.read('admin.content.get'),
      builder: (context, d) {
        final c = d['content'] as Json;
        void again() => setState(() => reload++);
        return guarded(
          widget.api,
          'policy_admin',
          (ok) => ListView(
            padding: const EdgeInsets.all(24),
            children: [
              Wrap(spacing: 8, children: [
                for (var i = 0; i < _sections.length; i++)
                  ChoiceChip(
                    key: Key('content-tab-$i'),
                    label: Text(_sections[i]),
                    selected: section == i,
                    onSelected: (_) => setState(() => section = i),
                  ),
              ]),
              const SizedBox(height: 16),
              switch (section) {
                0 => _Faq(key: ValueKey('faq$reload'), api: widget.api, content: c, ok: ok, saved: again),
                1 => _Notices(key: ValueKey('ntc$reload'), api: widget.api, content: c, ok: ok, saved: again),
                2 => _Company(key: ValueKey('co$reload'), api: widget.api, content: c, ok: ok, saved: again),
                _ => _Docs(key: ValueKey('doc$reload'), api: widget.api, content: c, ok: ok, saved: again),
              },
            ],
          ),
        );
      },
    );
  }
}

TextStyle _mute(BuildContext context) => TextStyle(color: context.nod.mute, fontSize: 12, height: 1.4);

/// 사유 칸 + 저장 버튼
class _SaveBar extends StatelessWidget {
  const _SaveBar({required this.id, required this.reason, required this.ok, required this.onSave, this.label = '저장'});
  final String id;
  final TextEditingController reason;
  final bool ok;
  final VoidCallback onSave;
  final String label;

  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(top: 12),
        child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
          SizedBox(
            width: 420,
            child: TextField(
              key: Key('$id-reason'),
              enabled: ok,
              controller: reason,
              decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
            ),
          ),
          FilledButton(key: Key('$id-save'), onPressed: ok ? onSave : null, child: Text(label)),
        ]),
      );
}

// ------------------------------------------------------------------ 자주 묻는 질문

class _Faq extends StatefulWidget {
  const _Faq({super.key, required this.api, required this.content, required this.ok, required this.saved});
  final AdminApi api;
  final Json content;
  final bool ok;
  final VoidCallback saved;
  @override
  State<_Faq> createState() => _FaqState();
}

class _FaqState extends State<_Faq> {
  late final List<(String?, TextEditingController, TextEditingController)> rows = [
    for (final f in (widget.content['faq'] as List).cast<Json>())
      (f['faq_id'] as String, TextEditingController(text: f['q'] as String), TextEditingController(text: f['a'] as String)),
  ];
  final reason = TextEditingController();

  @override
  void dispose() {
    for (final r in rows) {
      r.$2.dispose();
      r.$3.dispose();
    }
    reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final ok = await runAction(
      context,
      () => widget.api.write('admin.content.faq.save', {
        'items': [
          for (final (id, q, a) in rows) {if (id != null) 'faq_id': id, 'q': q.text.trim(), 'a': a.text.trim()},
        ],
        'reason': reason.text.trim(),
      }),
      done: '저장했습니다. 앱에 바로 나옵니다',
    );
    if (ok) widget.saved();
  }

  void _move(int i, int d) => setState(() {
        final r = rows.removeAt(i);
        rows.insert(i + d, r);
      });

  @override
  Widget build(BuildContext context) {
    final tokens = (widget.content['faq_tokens'] as List).cast<Json>();
    final ok = widget.ok;
    return Section(
      title: '자주 묻는 질문',
      trailing: Pill.mute('${rows.length}개'),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('위에서부터 앱에 나와요. 답변에 아래 자리를 쓰면 지금 정책 값으로 바뀌어 나가요(설정에서 금액을 바꾸면 같이 바뀜).', style: _mute(context)),
        const SizedBox(height: 6),
        Wrap(spacing: 6, runSpacing: 6, children: [
          for (final t in tokens) Pill.mute('${t['token']} ${t['label']}'),
        ]),
        const SizedBox(height: 12),
        for (var i = 0; i < rows.length; i++)
          Padding(
            padding: const EdgeInsets.only(bottom: 14),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 28, child: Padding(padding: const EdgeInsets.only(top: 14), child: Text('${i + 1}'))),
              Expanded(
                child: Column(children: [
                  TextField(
                    key: Key('faq-q-$i'),
                    enabled: ok,
                    controller: rows[i].$2,
                    decoration: const InputDecoration(labelText: '질문', isDense: true),
                  ),
                  const SizedBox(height: 6),
                  TextField(
                    key: Key('faq-a-$i'),
                    enabled: ok,
                    controller: rows[i].$3,
                    minLines: 2,
                    maxLines: 6,
                    decoration: const InputDecoration(labelText: '답변', isDense: true),
                  ),
                ]),
              ),
              Column(children: [
                IconButton(tooltip: '위로', onPressed: ok && i > 0 ? () => _move(i, -1) : null, icon: const Icon(Icons.arrow_upward, size: 18)),
                IconButton(
                    tooltip: '아래로',
                    onPressed: ok && i < rows.length - 1 ? () => _move(i, 1) : null,
                    icon: const Icon(Icons.arrow_downward, size: 18)),
                IconButton(
                    key: Key('faq-del-$i'),
                    tooltip: '빼기',
                    onPressed: ok ? () => setState(() => rows.removeAt(i)) : null,
                    icon: const Icon(Icons.delete_outline, size: 18)),
              ]),
            ]),
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton.icon(
            key: const Key('faq-add'),
            onPressed: ok ? () => setState(() => rows.add((null, TextEditingController(), TextEditingController()))) : null,
            icon: const Icon(Icons.add, size: 18),
            label: const Text('질문 더하기'),
          ),
        ),
        _SaveBar(id: 'faq', reason: reason, ok: ok, onSave: _save),
      ]),
    );
  }
}

// ------------------------------------------------------------------ 공지사항

class _Notices extends StatefulWidget {
  const _Notices({super.key, required this.api, required this.content, required this.ok, required this.saved});
  final AdminApi api;
  final Json content;
  final bool ok;
  final VoidCallback saved;
  @override
  State<_Notices> createState() => _NoticesState();
}

class _NoticesState extends State<_Notices> {
  String? editing; // null = 새 글
  final title = TextEditingController();
  final body = TextEditingController();
  final reason = TextEditingController();
  bool pinned = false;

  @override
  void dispose() {
    title.dispose();
    body.dispose();
    reason.dispose();
    super.dispose();
  }

  void _edit(Json? n) => setState(() {
        editing = n?['notice_id'] as String?;
        title.text = n?['title'] as String? ?? '';
        body.text = n?['body'] as String? ?? '';
        pinned = n?['pinned'] == true;
      });

  Future<void> _save() async {
    final ok = await runAction(
      context,
      () => widget.api.write('admin.content.notice.save', {
        if (editing != null) 'notice_id': editing,
        'title': title.text.trim(),
        'body': body.text.trim(),
        'pinned': pinned,
        'reason': reason.text.trim(),
      }),
      done: editing == null ? '공지를 올렸습니다' : '공지를 고쳤습니다',
    );
    if (ok) widget.saved();
  }

  Future<void> _delete(Json n) async {
    if (reason.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('아래 "바꾸는 이유"를 먼저 적어 주세요.')));
      return;
    }
    final ok = await runAction(
      context,
      () => widget.api.write('admin.content.notice.delete', {'notice_id': n['notice_id'], 'reason': reason.text.trim()}),
      done: '공지를 내렸습니다',
    );
    if (ok) widget.saved();
  }

  @override
  Widget build(BuildContext context) {
    final items = (widget.content['notices'] as List).cast<Json>();
    final ok = widget.ok;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Section(
        title: '올린 공지',
        trailing: Pill.mute('${items.length}개'),
        child: Column(children: [
          for (final n in items)
            ListTile(
              key: Key('notice-${n['notice_id']}'),
              contentPadding: EdgeInsets.zero,
              title: Text('${n['pinned'] == true ? '[고정] ' : ''}${n['title']}'),
              subtitle: Text('${(n['created_at'] as String).substring(0, 10)} · ${n['body']}', maxLines: 1, overflow: TextOverflow.ellipsis),
              trailing: Wrap(children: [
                TextButton(onPressed: ok ? () => _edit(n) : null, child: const Text('고치기')),
                TextButton(onPressed: ok ? () => _delete(n) : null, child: const Text('내리기')),
              ]),
            ),
        ]),
      ),
      const SizedBox(height: 16),
      Section(
        title: editing == null ? '새 공지 쓰기' : '공지 고치기',
        trailing: editing == null ? null : TextButton(onPressed: () => _edit(null), child: const Text('새 글로')),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          TextField(key: const Key('notice-title'), enabled: ok, controller: title, decoration: const InputDecoration(labelText: '제목')),
          const SizedBox(height: 8),
          TextField(
            key: const Key('notice-body'),
            enabled: ok,
            controller: body,
            minLines: 4,
            maxLines: 12,
            decoration: const InputDecoration(labelText: '내용'),
          ),
          CheckboxListTile(
            key: const Key('notice-pinned'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: pinned,
            onChanged: ok ? (v) => setState(() => pinned = v ?? false) : null,
            title: const Text('맨 위에 고정 (앱에 "중요"로 표시)', style: TextStyle(fontSize: 14)),
          ),
          _SaveBar(id: 'notice', reason: reason, ok: ok, onSave: _save, label: editing == null ? '올리기' : '고치기'),
        ]),
      ),
    ]);
  }
}

// ------------------------------------------------------------------ 사업자 정보

class _Company extends StatefulWidget {
  const _Company({super.key, required this.api, required this.content, required this.ok, required this.saved});
  final AdminApi api;
  final Json content;
  final bool ok;
  final VoidCallback saved;
  @override
  State<_Company> createState() => _CompanyState();
}

class _CompanyState extends State<_Company> {
  late final rows = (widget.content['company'] as List).cast<Json>();
  late final controllers = {for (final r in rows) r['key'] as String: TextEditingController(text: r['value'] as String)};
  final reason = TextEditingController();

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final changed = {
      for (final r in rows)
        if (controllers[r['key']]!.text.trim() != r['value']) r['key'] as String: controllers[r['key']]!.text.trim(),
    };
    final ok = await runAction(
      context,
      () async {
        if (changed.isEmpty) throw RpcError('INVALID_REQUEST', '바뀐 값이 없습니다.');
        await widget.api.write('admin.content.company.save', {'values': changed, 'reason': reason.text.trim()});
      },
      done: '저장했습니다. 앱 사업자 정보와 약관 페이지 아래에 나옵니다',
    );
    if (ok) widget.saved();
  }

  @override
  Widget build(BuildContext context) {
    return Section(
      title: '사업자 정보',
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('앱 "사업자 정보"와 이용약관·개인정보처리방침 웹 페이지 아래에 나와요. 소개 사이트(noddot.app) 첫 화면 아래 글은 따로 고쳐야 해요.',
            style: _mute(context)),
        const SizedBox(height: 12),
        for (final r in rows)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Row(children: [
              SizedBox(width: 160, child: Text(r['label'] as String, style: const TextStyle(fontSize: 14))),
              Expanded(
                child: TextField(
                  key: Key('company-${r['key']}'),
                  enabled: widget.ok,
                  controller: controllers[r['key']],
                  decoration: const InputDecoration(isDense: true),
                ),
              ),
            ]),
          ),
        _SaveBar(id: 'company', reason: reason, ok: widget.ok, onSave: _save),
      ]),
    );
  }
}

// ------------------------------------------------------------------ 약관·개인정보처리방침

class _Docs extends StatefulWidget {
  const _Docs({super.key, required this.api, required this.content, required this.ok, required this.saved});
  final AdminApi api;
  final Json content;
  final bool ok;
  final VoidCallback saved;
  @override
  State<_Docs> createState() => _DocsState();
}

class _DocsState extends State<_Docs> {
  String doc = 'privacy';
  late final body = TextEditingController(text: _latest['body'] as String? ?? '');
  final summary = TextEditingController();
  final effective = TextEditingController();
  final reason = TextEditingController();
  bool notify = true;

  Json get _doc => (widget.content['docs'] as Json)[doc] as Json;
  Json get _latest => _doc['latest'] as Json;

  @override
  void dispose() {
    body.dispose();
    summary.dispose();
    effective.dispose();
    reason.dispose();
    super.dispose();
  }

  void _pick(String d) => setState(() {
        doc = d;
        body.text = _latest['body'] as String? ?? '';
      });

  Future<void> _publish() async {
    final day = effective.text.trim();
    final ok = await runAction(
      context,
      () async {
        if (day.isNotEmpty && !RegExp(r'^\d{4}-\d{2}-\d{2}$').hasMatch(day)) {
          throw RpcError('INVALID_REQUEST', '시행일은 2026-12-24 처럼 적어 주세요. 비우면 지금부터예요.');
        }
        await widget.api.write('admin.content.doc.publish', {
          'doc': doc,
          'body': body.text,
          'summary': summary.text.trim(),
          if (day.isNotEmpty) 'effective_at': '${day}T00:00:00+09:00',
          'notify': notify,
          'reason': reason.text.trim(),
        });
      },
      done: notify ? '새 버전을 올렸습니다. 공지가 올라가고 앱에서 팝업으로 알립니다' : '새 버전을 올렸습니다',
    );
    if (ok) widget.saved();
  }

  @override
  Widget build(BuildContext context) {
    final d = _doc;
    final versions = (d['versions'] as List).cast<Json>();
    final ok = widget.ok;
    final mute = _mute(context);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Wrap(spacing: 8, children: [
        for (final (k, label) in [('privacy', '개인정보처리방침'), ('terms', '이용약관')])
          ChoiceChip(key: Key('doc-$k'), label: Text(label), selected: doc == k, onSelected: (_) => _pick(k)),
      ]),
      const SizedBox(height: 12),
      Section(
        title: '${d['title']} 버전',
        trailing: Pill.mute('지금 시행 v${d['current_version']}'),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          SelectableText('웹 주소: ${d['url']}  (지난 버전은 ${d['url']}?v=번호)', style: mute),
          const SizedBox(height: 8),
          for (final v in versions)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                'v${v['version']} · ${(v['effective_at'] as String).substring(0, 10)} 시행 · ${v['summary']}'
                '${v['notify'] == true ? ' · 앱 알림' : ''} · ${v['operator'] ?? ''}',
                style: const TextStyle(fontSize: 13),
              ),
            ),
        ]),
      ),
      const SizedBox(height: 16),
      Section(
        title: '개정하기',
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text('지금 최신 본문이 채워져 있어요. 고친 뒤 새 버전으로 올리면 지난 버전은 그대로 남아요. '
              '본문은 HTML(h2·h3·p·table·ul·li·a)로 쓰고, 스크립트 같은 위험한 태그는 서버가 지워요.', style: mute),
          const SizedBox(height: 10),
          TextField(
            key: const Key('doc-body'),
            enabled: ok,
            controller: body,
            minLines: 12,
            maxLines: 24,
            style: const TextStyle(fontFamily: 'monospace', fontSize: 12),
            decoration: const InputDecoration(labelText: '본문 (HTML)', alignLabelWithHint: true),
          ),
          const SizedBox(height: 10),
          Wrap(spacing: 12, runSpacing: 10, children: [
            SizedBox(
              width: 520,
              child: TextField(
                key: const Key('doc-summary'),
                enabled: ok,
                controller: summary,
                decoration: const InputDecoration(labelText: '바뀌는 내용 한 줄 (앱 팝업·공지·웹에 나옴)'),
              ),
            ),
            SizedBox(
              width: 220,
              child: TextField(
                key: const Key('doc-effective'),
                enabled: ok,
                controller: effective,
                decoration: const InputDecoration(labelText: '시행일 (예: 2026-12-24)', hintText: '비우면 지금부터'),
              ),
            ),
          ]),
          CheckboxListTile(
            key: const Key('doc-notify'),
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            value: notify,
            onChanged: ok ? (v) => setState(() => notify = v ?? false) : null,
            title: const Text('회원에게 알리기 (공지 자동 등록 + 앱을 열 때 팝업 한 번)', style: TextStyle(fontSize: 14)),
            subtitle: Text('오타 수정처럼 내용이 그대로면 끄세요. 불리한 변경은 시행 30일 전, 그 밖은 7일 전에 알려야 해요(약관 제10조).', style: mute),
          ),
          _SaveBar(id: 'doc', reason: reason, ok: ok, onSave: _publish, label: '새 버전 올리기'),
        ]),
      ),
    ]);
  }
}
