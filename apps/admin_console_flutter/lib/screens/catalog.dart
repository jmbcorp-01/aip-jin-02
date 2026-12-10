import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/admin_api.dart';
import '../ui/download.dart';
import '../ui/kit.dart';

/// 상품 조회: 상품이 많아도 버티도록 필터로 먼저 좁히고 50개씩 본다.
/// 고른 상품 또는 '지금 필터에 걸린 전부'를 한 번에 처리하고(판매 중지·카테고리 변경), 결과는 작업 기록으로 남는다.
class CatalogPage extends StatefulWidget {
  const CatalogPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<CatalogPage> createState() => _CatalogPageState();
}

/// 자주 쓰는 조건. 탭 하나가 필터 묶음 하나다.
class CatalogView {
  const CatalogView(this.label, this.filter);
  final String label;
  final Json filter;
}

const catalogViews = [
  CatalogView('전체', {}),
  CatalogView('판매 중지됨', {'status': 'suspended'}),
  CatalogView('판매자 0명 · 보유 100+', {'seller_count_max': 0, 'min_owners': 100}),
  CatalogView('보유 1,000+', {'min_owners': 1000}),
];

const catalogSorts = {'owners_desc': '보유 사용자 많은 순', 'price_asc': '최저가 낮은 순', 'title': '이름 순', 'recent': '최근 변경 순'};
const catalogStatuses = {'approved': '판매 가능', 'pending': '검수 중', 'suspended': '판매 중지'};
const pageSize = 50;

class _CatalogPageState extends State<CatalogPage> {
  final query = TextEditingController();
  int view = 0;
  String? category;
  String? status;
  String sort = 'owners_desc';

  /// 지금 페이지의 시작 커서들. 뒤로 가기용.
  final List<String?> cursors = [null];
  Json? data;
  Object? error;
  bool loading = false;
  final Set<String> picked = {};
  bool allMatching = false;
  List<Json> jobs = [];
  int _rev = -1;

  Json get filter => {
    ...catalogViews[view].filter,
    if (query.text.trim().isNotEmpty) 'query': query.text.trim(),
    if (category != null) 'category': category,
    if (status != null) 'status': status,
  };

  @override
  void initState() {
    super.initState();
    widget.api.addListener(_onApi);
    _load(reset: true);
  }

  @override
  void dispose() {
    widget.api.removeListener(_onApi);
    query.dispose();
    super.dispose();
  }

  void _onApi() {
    if (_rev != widget.api.revision) _load();
  }

  Future<void> _load({bool reset = false}) async {
    _rev = widget.api.revision;
    if (reset) {
      cursors
        ..clear()
        ..add(null);
      picked.clear();
      allMatching = false;
    }
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final r = await widget.api.read('admin.catalog.search', {
        ...filter,
        'sort': sort,
        'limit': pageSize,
        if (cursors.last != null) 'cursor': cursors.last,
      });
      List<Json> j = jobs;
      try {
        j = [
          for (final x in (await widget.api.read('admin.job.list', {'limit': 3}))['items'] as List) x as Json,
        ];
      } on RpcError {
        // 작업 기록을 못 읽어도 조회는 보여 준다.
      }
      if (!mounted) return;
      setState(() {
        data = r;
        jobs = j;
        loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        error = e;
        loading = false;
      });
    }
  }

  void _next() {
    final c = data?['next_cursor'] as String?;
    if (c == null) return;
    cursors.add(c);
    _load();
  }

  void _prev() {
    if (cursors.length < 2) return;
    cursors.removeLast();
    _load();
  }

  int get total => (data?['total'] as int?) ?? 0;
  int get selectedCount => allMatching ? total : picked.length;

  Future<void> _bulk(String action) async {
    String? cat;
    if (action == 'set_category') {
      final r = await formDialog(
        context,
        title: '카테고리 변경 · $selectedCount개',
        fields: const [FormFieldSpec('category', '새 카테고리 경로 (예: household/paper/wipes)'), FormFieldSpec('reason', '사유 (감사 로그에 남습니다)')],
        action: '바꾸기',
      );
      if (r == null) return;
      cat = r['category'] as String;
      await _send(action, r['reason'] as String, cat);
      return;
    }
    final why = await askReason(context, title: '판매 중지 · $selectedCount개', action: '판매 중지');
    if (why == null) return;
    await _send(action, why, null);
  }

  Future<void> _send(String action, String reason, String? cat) async {
    final api = widget.api;
    await runAction(context, () async {
      final r = await api.write('admin.catalog.bulk', {
        'action': action,
        'reason': reason,
        if (cat != null) 'category': cat,
        if (allMatching) 'filter': filter else 'product_ids': picked.toList(),
      });
      final job = r['job'] as Json;
      if (mounted) {
        setState(() {
          picked.clear();
          allMatching = false;
        });
      }
      if (job['done'] == 0 && (job['failed'] as List).isEmpty) return;
    }, done: '일괄 처리를 마쳤습니다. 아래 작업 기록에서 결과를 확인하세요.');
  }

  Future<void> _export() async {
    final why = await askReason(context, title: '내보내기 · 결과 ${fmtInt(total)}개', hint: '사유 (누가 왜 내보냈는지 감사 로그에 남습니다)', action: '내보내기');
    if (why == null || !mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await runAction(context, () async {
      final r = await widget.api.write('admin.catalog.export', {'filter': filter, 'sort': sort, 'reason': why});
      final saved = saveTextFile(r['file_name'] as String, r['csv'] as String);
      messenger.showSnackBar(
        SnackBar(
          content: Text(
            '${fmtInt((r['job'] as Json)['requested'] as int)}행을 내보냈습니다'
            '${saved ? ' (${r['file_name']})' : ''}',
          ),
        ),
      );
    });
  }

  Future<void> _undo(Json job) async {
    final why = await askReason(context, title: '되돌리기 · ${jobName(job)} ${fmtInt(job['done'] as int)}개', action: '되돌리기');
    if (why == null || !mounted) return;
    await runAction(context, () async {
      final r = await widget.api.write('admin.job.undo', {'job_id': job['job_id'], 'reason': why});
      final skipped = r['skipped'] as int;
      if (!mounted) return;
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text('${fmtInt(r['restored'] as int)}개를 되돌렸습니다${skipped > 0 ? ' · 그 뒤 또 바뀐 $skipped개는 그대로' : ''}')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final items = [for (final i in (data?['items'] as List? ?? const [])) i as Json];
    final cats = [for (final c in (data?['categories'] as List? ?? const [])) c as Json];
    final start = (cursors.length - 1) * pageSize;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 저장한 보기
        Container(
          decoration: BoxDecoration(
            color: Theme.of(context).colorScheme.surface,
            border: Border(bottom: BorderSide(color: p.line)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Text('저장한 보기', style: TextStyle(fontSize: 11, color: p.mute)),
              const SizedBox(width: 8),
              for (final (i, v) in catalogViews.indexed)
                ViewTab(
                  label: v.label,
                  selected: i == view,
                  onTap: () {
                    setState(() => view = i);
                    _load(reset: true);
                  },
                ),
            ],
          ),
        ),
        // 필터
        Container(
          color: Theme.of(context).colorScheme.surface,
          padding: const EdgeInsets.fromLTRB(16, 10, 16, 10),
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SizedBox(
                width: 300,
                child: TextField(
                  controller: query,
                  decoration: const InputDecoration(hintText: '바코드, 상품명, 브랜드 (쉼표로 여러 개)', prefixIcon: Icon(Icons.search, size: 18)),
                  onSubmitted: (_) => _load(reset: true),
                ),
              ),
              _Drop<String?>(
                label: '분류',
                value: category,
                items: {null: '전체', for (final c in cats) c['category'] as String: '${c['category']} ${c['count']}'},
                onChanged: (v) {
                  setState(() => category = v);
                  _load(reset: true);
                },
              ),
              _Drop<String?>(
                label: '상태',
                value: status,
                items: {null: '전체', ...catalogStatuses},
                onChanged: (v) {
                  setState(() => status = v);
                  _load(reset: true);
                },
              ),
              _Drop<String>(
                label: '정렬',
                value: sort,
                items: catalogSorts,
                onChanged: (v) {
                  setState(() => sort = v);
                  _load(reset: true);
                },
              ),
              FilledButton(onPressed: () => _load(reset: true), child: const Text('찾기')),
              if (data != null)
                Text(
                  '결과 ${fmtInt(total)}개',
                  style: TextStyle(color: p.mute, fontFeatures: NodType.tabular),
                ),
              if (data != null)
                OutlinedButton.icon(
                  onPressed: total == 0 || total > 10000 ? null : _export,
                  icon: const Icon(Icons.download_outlined, size: 16),
                  label: Text(total > 10000 ? '내보내기 (1만 개 이하로 좁히기)' : '내보내기'),
                ),
            ],
          ),
        ),
        Divider(height: 1, color: p.line),
        // 일괄 처리 바
        if (selectedCount > 0)
          Container(
            color: p.dark ? p.fill : NodColors.black,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
            child: Row(
              children: [
                Text(
                  '${fmtInt(selectedCount)}개 선택${allMatching ? ' (필터 결과 전부)' : ''}',
                  style: TextStyle(color: p.dark ? p.ink : NodColors.white, fontFeatures: NodType.tabular),
                ),
                const SizedBox(width: 12),
                if (!allMatching && picked.length < total)
                  TextButton(
                    style: TextButton.styleFrom(foregroundColor: p.dark ? p.mute : const Color(0xFFBDBDBD)),
                    onPressed: () => setState(() => allMatching = true),
                    child: Text('결과 전체 ${fmtInt(total)}개 선택'),
                  ),
                TextButton(
                  style: TextButton.styleFrom(foregroundColor: p.dark ? p.mute : const Color(0xFFBDBDBD)),
                  onPressed: () => setState(() {
                    picked.clear();
                    allMatching = false;
                  }),
                  child: const Text('선택 해제'),
                ),
                const Spacer(),
                guarded(
                  widget.api,
                  'reviewer',
                  (ok) => OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      foregroundColor: p.dark ? p.ink : NodColors.white,
                      side: BorderSide(color: p.dark ? p.line : const Color(0xFF444444)),
                    ),
                    onPressed: ok ? () => _bulk('set_category') : null,
                    child: const Text('카테고리 변경'),
                  ),
                ),
                const SizedBox(width: 8),
                guarded(
                  widget.api,
                  'trust_safety',
                  (ok) => FilledButton(
                    style: nodDecisionButtonStyle(context),
                    onPressed: ok ? () => _bulk('suspend') : null,
                    child: const Text('판매 중지'),
                  ),
                ),
              ],
            ),
          ),
        Expanded(
          child: error != null
              ? Center(child: Text(error is RpcError ? (error as RpcError).message : '$error'))
              : data == null
              ? const Center(child: CircularProgressIndicator())
              : items.isEmpty
              ? const EmptyState('조건에 맞는 상품이 없습니다.')
              : Stack(
                  children: [
                    _CatalogTable(
                      items: items,
                      picked: picked,
                      allMatching: allMatching,
                      onToggle: (id) => setState(() {
                        allMatching = false;
                        picked.contains(id) ? picked.remove(id) : picked.add(id);
                      }),
                      onTogglePage: (on) => setState(() {
                        allMatching = false;
                        for (final i in items) {
                          on ? picked.add(i['product_id'] as String) : picked.remove(i['product_id']);
                        }
                      }),
                    ),
                    if (loading) const LinearProgressIndicator(minHeight: 2),
                  ],
                ),
        ),
        // 페이지와 작업 기록
        Container(
          decoration: BoxDecoration(
            border: Border(top: BorderSide(color: p.line)),
          ),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          child: Wrap(
            spacing: 12,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              Text(
                total == 0 ? '0개' : '${fmtInt(start + 1)}–${fmtInt(start + items.length)} / ${fmtInt(total)}',
                style: const TextStyle(fontFeatures: NodType.tabular),
              ),
              OutlinedButton(onPressed: cursors.length > 1 && !loading ? _prev : null, child: const Text('이전')),
              OutlinedButton(onPressed: data?['next_cursor'] != null && !loading ? _next : null, child: const Text('다음 50개')),
              const SizedBox(width: 16),
              for (final j in jobs)
                _JobChip(
                  job: j,
                  onUndo:
                      j['undoable'] == true &&
                          j['status'] == 'done' &&
                          widget.api.can(j['action'] == 'suspend' ? 'trust_safety' : 'reviewer')
                      ? () => _undo(j)
                      : null,
                ),
            ],
          ),
        ),
      ],
    );
  }
}

String fmtInt(int n) => won(n).replaceAll('원', '');

class ViewTab extends StatelessWidget {
  const ViewTab({super.key, required this.label, required this.selected, required this.onTap});
  final String label;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: selected ? p.ink : Colors.transparent, width: 2)),
        ),
        child: Text(
          label,
          style: TextStyle(color: selected ? p.ink : p.mute, fontWeight: selected ? NodType.medium : NodType.regular),
        ),
      ),
    );
  }
}

class _Drop<T> extends StatelessWidget {
  const _Drop({required this.label, required this.value, required this.items, required this.onChanged, super.key});
  final String label;
  final T value;
  final Map<T, String> items;
  final ValueChanged<T> onChanged;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return Container(
      height: 40,
      padding: const EdgeInsets.symmetric(horizontal: 10),
      decoration: BoxDecoration(
        border: Border.all(color: p.line),
        borderRadius: BorderRadius.circular(NodRadius.sm),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text('$label ', style: TextStyle(color: p.mute, fontSize: 13)),
          DropdownButton<T>(
            value: items.containsKey(value) ? value : null,
            underline: const SizedBox.shrink(),
            isDense: true,
            style: TextStyle(color: p.ink, fontSize: 13, fontWeight: NodType.medium),
            items: [for (final e in items.entries) DropdownMenuItem<T>(value: e.key, child: Text(e.value))],
            onChanged: (v) => onChanged(v as T),
          ),
        ],
      ),
    );
  }
}

class _CatalogTable extends StatelessWidget {
  const _CatalogTable({
    required this.items,
    required this.picked,
    required this.allMatching,
    required this.onToggle,
    required this.onTogglePage,
  });
  final List<Json> items;
  final Set<String> picked;
  final bool allMatching;
  final ValueChanged<String> onToggle;
  final ValueChanged<bool> onTogglePage;

  static const cols = [
    ('바코드', 140.0, false),
    ('상품명', 0.0, false),
    ('분류', 200.0, false),
    ('판매자', 70.0, true),
    ('최저가', 90.0, true),
    ('보유 사용자', 100.0, true),
    ('상태', 90.0, false),
  ];

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final pageAll = items.every((i) => allMatching || picked.contains(i['product_id']));
    final head = TextStyle(fontSize: 11, color: p.mute, fontWeight: NodType.medium);
    Widget cell(int c, Widget child) {
      final (_, w, right) = cols[c];
      final a = Align(alignment: right ? Alignment.centerRight : Alignment.centerLeft, child: child);
      return w == 0 ? Expanded(child: a) : SizedBox(width: w, child: a);
    }

    return Column(
      children: [
        Container(
          height: 34,
          color: p.fill,
          padding: const EdgeInsets.symmetric(horizontal: 8),
          child: Row(
            children: [
              SizedBox(
                width: 36,
                child: Checkbox(value: pageAll, onChanged: (v) => onTogglePage(v ?? false)),
              ),
              for (final (c, col) in cols.indexed)
                cell(
                  c,
                  Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 6),
                    child: Text(col.$1, style: head),
                  ),
                ),
            ],
          ),
        ),
        Expanded(
          // 화면에 보이는 줄만 그린다.
          child: ListView.builder(
            itemCount: items.length,
            itemExtent: 36,
            itemBuilder: (context, n) {
              final i = items[n];
              final id = i['product_id'] as String;
              final on = allMatching || picked.contains(id);
              final st = i['catalog_status'] as String;
              final mono = TextStyle(fontSize: 13, fontFeatures: NodType.tabular, color: p.mute);
              final num = TextStyle(fontSize: 13, fontFeatures: NodType.tabular, color: p.ink);
              return InkWell(
                onTap: () => onToggle(id),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  decoration: BoxDecoration(
                    color: on ? p.fill : null,
                    border: Border(bottom: BorderSide(color: p.line)),
                  ),
                  child: Row(
                    children: [
                      SizedBox(
                        width: 36,
                        child: Checkbox(value: on, onChanged: (_) => onToggle(id)),
                      ),
                      cell(0, _pad(Text(i['gtin'] as String, style: mono))),
                      cell(1, _pad(Text(i['title'] as String, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)))),
                      cell(
                        2,
                        _pad(
                          Text(
                            i['category'] as String,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(fontSize: 13, color: p.mute),
                          ),
                        ),
                      ),
                      cell(3, _pad(Text('${i['seller_count']}', style: num))),
                      cell(4, _pad(Text(i['best_total'] == null ? '—' : fmtInt(i['best_total'] as int), style: num))),
                      cell(5, _pad(Text(fmtInt(i['verified_owners'] as int), style: num))),
                      cell(
                        6,
                        _pad(
                          Text(
                            catalogStatuses[st] ?? st,
                            style: TextStyle(fontSize: 13, color: st == 'suspended' ? p.red : (st == 'approved' ? p.ink : p.mute)),
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _pad(Widget w) => Padding(padding: const EdgeInsets.symmetric(horizontal: 6), child: w);
}

String jobName(Json job) => switch (job['action']) {
  'suspend' => '판매 중지',
  'set_category' => '카테고리 변경',
  'export' => '내보내기',
  _ => '${job['action']}',
};

class _JobChip extends StatelessWidget {
  const _JobChip({required this.job, this.onUndo});
  final Json job;
  final VoidCallback? onUndo;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final failed = (job['failed'] as List).length;
    final undone = job['status'] == 'undone';
    return Tooltip(
      message: '${job['reason']}${failed > 0 ? '\n실패 $failed개' : ''}${undone ? '\n${when(job['undone_at'])} 되돌림' : ''}',
      child: Container(
        padding: EdgeInsets.fromLTRB(10, 0, onUndo == null ? 10 : 0, 0),
        height: 32,
        decoration: BoxDecoration(border: Border.all(color: p.line)),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '${jobName(job)} ${fmtInt(job['done'] as int)}/${fmtInt(job['requested'] as int)}'
              '${job['skipped'] != 0 ? ' · 건너뜀 ${fmtInt(job['skipped'] as int)}' : ''}'
              '${failed > 0 ? ' · 실패 $failed' : ''} · ${when(job['created_at'])}${undone ? ' · 되돌림' : ''}',
              style: TextStyle(
                fontSize: 12,
                color: failed > 0 ? p.red : p.mute,
                fontFeatures: NodType.tabular,
                decoration: undone ? TextDecoration.lineThrough : null,
              ),
            ),
            if (onUndo != null)
              TextButton(
                key: Key('undo-${job['job_id']}'),
                onPressed: onUndo,
                child: const Text('되돌리기', style: TextStyle(fontSize: 12)),
              ),
          ],
        ),
      ),
    );
  }
}
