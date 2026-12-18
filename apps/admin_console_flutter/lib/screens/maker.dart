import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

part 'maker_offer.dart';

/// 제조사 후보 (`admin.maker.*`, spec/v0.2/admin.md): 같은 회사 제품을 등록한 가구 수로 입점 제안 대상을 고른다.
/// 회사 찾기 결과는 추정이고, 운영자가 근거를 적고 확정해야 제안할 수 있다. 제안 발송은 운영자가 직접 한다.
class MakerPage extends StatefulWidget {
  const MakerPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<MakerPage> createState() => _MakerPageState();
}

enum MakerView { ready, confirmed, sent, unknown, all }

const makerRoles = {'brand_owner': '브랜드 소유', 'manufacturer': '제조원', 'importer': '수입원', 'distributor': '판매원'};

/// 'foodsafety:C005' → '식약처', 'gemini_search' → '구글 검색 AI'
String makerSource(Object? s) {
  final v = '${s ?? ''}';
  if (v.startsWith('foodsafety')) return '식약처';
  if (v.startsWith('gemini') || v.startsWith('web_ai')) return '구글 검색 AI';
  if (v == 'operator') return '운영자';
  return v.isEmpty ? '—' : v;
}

List<Json> makerProducts(Json g) => [for (final p in g['products'] as List) p as Json];

/// 찾을 대상: 바코드가 있으면 번호, 없으면 브랜드 묶음 키 (서버가 사진 AI가 읽은 포장 글자로 찾는다)
String? makerTarget(Json pr) {
  final g = pr['gtin'] as String;
  if (g.isNotEmpty) return g;
  return (pr['maker'] as Json)['brand_key'] as String?;
}

/// 포장 뒷면에서 읽은 표시 사항: "판매원 ○○ · 고객센터 080-… · 품목보고 1987…"
String makerPackage(Json? pk) {
  if (pk == null) return '';
  return [
    if (pk['seller'] != null) '판매원 ${pk['seller']}',
    if (pk['importer'] != null) '수입원 ${pk['importer']}',
    if (pk['contact_phone'] != null) '고객센터 ${pk['contact_phone']}',
    if (pk['report_no'] != null) '품목보고 ${pk['report_no']}',
  ].join(' · ');
}

/// 묶음 안 제품들의 출처를 "식약처 2 · 구글 검색 AI 10" 처럼 센다.
String makerSources(Json g) {
  final n = <String, int>{};
  for (final p in makerProducts(g)) {
    final m = p['maker'] as Json;
    if (m['status'] == 'unknown' || m['status'] == 'not_found') continue;
    final s = makerSource(m['source']);
    n[s] = (n[s] ?? 0) + 1;
  }
  return n.isEmpty ? '—' : n.entries.map((e) => '${e.key} ${e.value}').join(' · ');
}

bool makerInView(Json g, MakerView v) => switch (v) {
  MakerView.ready => g['threshold_met'] == true && g['status'] != 'confirmed',
  MakerView.confirmed => g['status'] == 'confirmed',
  MakerView.unknown => g['company'] == null,
  MakerView.all => true,
  MakerView.sent => false, // 보낸 제안은 따로 그린다
};

class _MakerPageState extends State<MakerPage> {
  MakerView view = MakerView.ready;
  String? selected;

  /// 바코드는 번호로, 바코드 없는 묶음(brand:...)은 사진 AI가 읽은 포장 글자로 찾는다. 합쳐 20개까지.
  Future<void> _lookup(BuildContext context, List<String> targets, {bool force = false}) async {
    final pick = targets.take(20).toList();
    await runAction(
      context,
      () => widget.api.write('admin.maker.lookup', {
        'gtins': [for (final t in pick) if (!t.startsWith('brand:')) t],
        'brand_keys': [for (final t in pick) if (t.startsWith('brand:')) t],
        'force': force,
      }),
      done: '회사 찾기를 마쳤습니다. 결과는 추정이라 확인 후 확정해 주세요.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final p = context.nod;
    return Loaded(
      api: api,
      load: () async => {
        ...await api.read('admin.maker.candidates', {'limit': 500}),
        'offers': await api.read('admin.maker.offer.list'),
      },
      builder: (context, d) {
        final groups = [for (final g in d['groups'] as List) g as Json];
        final threshold = d['threshold'] as int;
        final lookupOn = d['lookup_enabled'] == true;
        final rows = groups.where((g) => makerInView(g, view)).toList();
        final current = rows.where((g) => g['group_key'] == selected).firstOrNull ?? rows.firstOrNull;
        final unknownGtins = <String>{
          for (final g in rows)
            for (final pr in makerProducts(g))
              if ((pr['maker'] as Json)['status'] == 'unknown') ?makerTarget(pr),
        }.toList();
        final offers = d['offers'] as Json;
        int count(MakerView v) =>
            v == MakerView.sent ? (offers['items'] as List).length : groups.where((g) => makerInView(g, v)).length;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Container(
              padding: const EdgeInsets.fromLTRB(24, 12, 16, 0),
              decoration: BoxDecoration(
                color: Theme.of(context).colorScheme.surface,
                border: Border(bottom: BorderSide(color: p.line)),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            style: TextStyle(color: p.mute, fontSize: 13),
                            children: [
                              const TextSpan(text: '같은 회사 제품을 등록한 가구가 '),
                              TextSpan(text: '$threshold', style: TextStyle(color: p.ink, fontFeatures: NodType.tabular)),
                              const TextSpan(text: '곳 이상이면 입점 제안 대상'),
                            ],
                          ),
                        ),
                      ),
                      guarded(
                        api,
                        'reviewer',
                        (ok) => Tooltip(
                          message: lookupOn ? '이 목록의 회사 모르는 제품을 많이 등록된 순으로 20개까지 찾습니다 (바코드 없는 제품은 포장 글자로)' : '서버에 회사 찾기 키(식약처·Gemini)가 없습니다',
                          child: OutlinedButton(
                            key: const Key('maker-lookup-unknown'),
                            onPressed: ok && lookupOn && unknownGtins.isNotEmpty ? () => _lookup(context, unknownGtins) : null,
                            child: Text('회사 모르는 제품 찾기${unknownGtins.isEmpty ? '' : ' (${unknownGtins.length > 20 ? 20 : unknownGtins.length})'}'),
                          ),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      for (final (v, label) in const [
                        (MakerView.ready, '기준 넘음'),
                        (MakerView.confirmed, '확정됨'),
                        (MakerView.sent, '보낸 제안'),
                        (MakerView.unknown, '회사 모름'),
                        (MakerView.all, '전체'),
                      ])
                        _Tab(
                          label: label,
                          n: count(v),
                          hot: v == MakerView.ready,
                          on: view == v,
                          onTap: () => setState(() {
                            view = v;
                            selected = null;
                          }),
                        ),
                    ],
                  ),
                ],
              ),
            ),
            Expanded(
              child: view == MakerView.sent
                  ? OffersView(api: api, data: offers)
                  : rows.isEmpty
                  ? EmptyState(switch (view) {
                      MakerView.ready => '기준을 넘었는데 확정하지 않은 회사가 없습니다.',
                      MakerView.confirmed => '확정한 회사가 없습니다.',
                      MakerView.unknown => '회사를 모르는 묶음이 없습니다.',
                      MakerView.all => '등록된 바코드가 없습니다.',
                      MakerView.sent => '',
                    })
                  : LayoutBuilder(
                      builder: (context, c) {
                        final table = _GroupTable(
                          rows: rows,
                          current: current?['group_key'] as String?,
                          onSelect: (k) => setState(() => selected = k),
                        );
                        final detail = _Detail(
                          key: ValueKey(current!['group_key']),
                          api: api,
                          g: current,
                          lookupOn: lookupOn,
                          onLookup: (gtins) => _lookup(context, gtins, force: true),
                        );
                        if (c.maxWidth < 980) {
                          return ListView(children: [table, Divider(height: 1, color: p.line), detail]);
                        }
                        return Row(
                          crossAxisAlignment: CrossAxisAlignment.stretch,
                          children: [
                            Expanded(child: SingleChildScrollView(child: table)),
                            VerticalDivider(width: 1, color: p.line),
                            SizedBox(width: 440, child: SingleChildScrollView(child: detail)),
                          ],
                        );
                      },
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _Tab extends StatelessWidget {
  const _Tab({required this.label, required this.n, required this.on, required this.onTap, this.hot = false});
  final String label;
  final int n;
  final bool on;
  final bool hot;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return InkWell(
      onTap: onTap,
      child: Container(
        height: 38,
        padding: const EdgeInsets.symmetric(horizontal: 12),
        decoration: BoxDecoration(border: Border(bottom: BorderSide(color: on ? p.ink : Colors.transparent, width: 2))),
        alignment: Alignment.center,
        child: Text.rich(
          TextSpan(
            children: [
              TextSpan(text: '$label ', style: TextStyle(color: on ? p.ink : p.mute, fontWeight: on ? NodType.medium : NodType.regular)),
              TextSpan(
                text: '$n',
                style: TextStyle(color: hot && n > 0 ? p.red : (on ? p.ink : p.mute), fontFeatures: NodType.tabular),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

Widget makerStatus(Json g) => switch (g['status']) {
  'confirmed' => Pill.ok('확정'),
  'estimated' when g['threshold_met'] == true => Pill.warn('확정 필요'),
  'estimated' => Pill.mute('추정'),
  'not_found' => Pill.mute('못 찾음'),
  _ => Pill.mute('찾기 전'),
};

/// 회사 목록 표. 열: 회사 · 상태 · 등록 가구 · 다시 살 가구 · 제품 · 바코드 앞자리 · 어디서 찾았나
class _GroupTable extends StatelessWidget {
  const _GroupTable({required this.rows, required this.current, required this.onSelect});
  final List<Json> rows;
  final String? current;
  final ValueChanged<String> onSelect;

  static const _flex = [30, 16, 9, 10, 7, 12, 16];

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final num = TextStyle(fontFeatures: NodType.tabular, color: p.ink);
    Widget cells(List<Widget> cs, {double h = 46}) => SizedBox(
      height: h,
      child: Row(
        children: [
          for (var i = 0; i < cs.length; i++)
            Expanded(
              flex: _flex[i],
              child: Padding(padding: const EdgeInsets.symmetric(horizontal: 10), child: cs[i]),
            ),
        ],
      ),
    );
    Widget head(String t, {bool right = false}) => Align(
      alignment: right ? Alignment.centerRight : Alignment.centerLeft,
      child: Text(t, style: TextStyle(fontSize: 11, color: p.mute, letterSpacing: .4), overflow: TextOverflow.ellipsis),
    );
    Widget right(Object v) => Align(alignment: Alignment.centerRight, child: Text('$v', style: num));

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          color: p.fill,
          child: cells([
            head('회사'),
            head('상태'),
            head('등록 가구', right: true),
            head('다시 살 가구', right: true),
            head('제품', right: true),
            head('바코드 앞자리'),
            head('어디서 찾았나'),
          ], h: 32),
        ),
        for (final g in rows)
          InkWell(
            key: Key('maker-row-${g['group_key']}'),
            onTap: () => onSelect(g['group_key'] as String),
            child: Container(
              decoration: BoxDecoration(
                color: g['group_key'] == current ? p.fill : null,
                border: Border(
                  bottom: BorderSide(color: p.line),
                  left: BorderSide(color: g['group_key'] == current ? p.red : Colors.transparent, width: 2),
                ),
              ),
              child: cells([
                Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(g['company'] as String? ?? '회사 모름', style: const TextStyle(fontWeight: NodType.medium), overflow: TextOverflow.ellipsis),
                    Text(_sub(g), style: TextStyle(color: p.mute, fontSize: 11), overflow: TextOverflow.ellipsis),
                  ],
                ),
                Align(alignment: Alignment.centerLeft, child: makerStatus(g)),
                right(g['households']),
                right(g['repurchase_households']),
                right(makerProducts(g).length),
                Text((g['prefixes'] as List).join(', '), style: num.copyWith(fontSize: 12), overflow: TextOverflow.ellipsis),
                Text(makerSources(g), style: TextStyle(color: p.mute, fontSize: 11), overflow: TextOverflow.ellipsis),
              ]),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 12, 20, 20),
          child: Text('추정은 아직 사람이 확인하지 않은 회사입니다. 제안은 확정한 회사에만 보낼 수 있습니다.', style: TextStyle(color: p.mute, fontSize: 11)),
        ),
      ],
    );
  }

  static String _sub(Json g) {
    final label = g['photo_label'] as String?;
    if (g['company'] == null) return label != null ? '사진 AI: $label · 바코드 앞자리로 묶음' : '바코드 앞자리로 묶음';
    if ('${g['group_key']}'.startsWith('brand:') && g['status'] == 'unknown') {
      return label != null ? '바코드 없음 · 사진 AI: $label' : '바코드 없음 · 브랜드로 묶음';
    }
    final first = makerProducts(g).map((p) => p['maker'] as Json).firstWhere((m) => m['role'] != 'unknown', orElse: () => const {});
    final role = makerRoles[first['role']] ?? '역할 모름';
    final mf = first['manufacturer'] as String?;
    return mf != null && mf.isNotEmpty ? '$role · 제조 $mf' : role;
  }
}

/// 고른 회사: 많이 등록한 제품, 회사 확정 양식, 입점 제안 안내.
class _Detail extends StatefulWidget {
  const _Detail({super.key, required this.api, required this.g, required this.lookupOn, required this.onLookup});
  final AdminApi api;
  final Json g;
  final bool lookupOn;
  final Future<void> Function(List<String> gtins) onLookup;

  @override
  State<_Detail> createState() => _DetailState();
}

class _DetailState extends State<_Detail> {
  // 회사를 모르면 사진 AI가 포장에서 읽은 제조원을 첫 후보로 넣어 둔다 (확정은 사람이 확인하고 누른다)
  late final company = TextEditingController(text: widget.g['company'] as String? ?? widget.g['photo_label'] as String? ?? '');
  // 연락처도 검색 AI가 찾은 것(확인 전)을 첫 후보로
  late final contact = TextEditingController(text: widget.g['contact'] as String? ?? widget.g['contact_hint'] as String? ?? '');
  final reason = TextEditingController();
  late String role = _guessRole();
  bool all = false;

  String _guessRole() {
    for (final p in makerProducts(widget.g)) {
      final r = (p['maker'] as Json)['role'];
      if (makerRoles.containsKey(r)) return r as String;
    }
    return 'brand_owner';
  }

  @override
  void dispose() {
    company.dispose();
    contact.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> _confirm() async {
    final ok = await runAction(
      context,
      () => widget.api.write('admin.maker.confirm', {
        'group_key': widget.g['group_key'],
        'company': company.text.trim(),
        'role': role,
        'reason': reason.text.trim(),
        if (contact.text.trim().isNotEmpty) 'contact': contact.text.trim(),
      }),
      done: '${company.text.trim()}을(를) 확정했습니다',
    );
    if (ok) reason.clear();
  }

  Future<void> _offer() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(builder: (_) => OfferSendPage(api: widget.api, groupKey: widget.g['group_key'] as String)),
    );
  }

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final g = widget.g;
    final products = makerProducts(g);
    final shown = all ? products : products.take(3).toList();
    final confirmed = g['status'] == 'confirmed';
    final label = TextStyle(fontSize: 11, color: p.mute, letterSpacing: .4, fontWeight: NodType.medium);
    final strong = TextStyle(fontFeatures: NodType.tabular, fontWeight: NodType.strong, color: p.ink);
    Widget block(List<Widget> children) => Container(
      padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: children),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        block([
          Row(
            children: [
              Flexible(
                child: Text(g['company'] as String? ?? '회사 모름', style: const TextStyle(fontSize: 17, fontWeight: NodType.strong)),
              ),
              const SizedBox(width: 8),
              makerStatus(g),
            ],
          ),
          const SizedBox(height: 6),
          Text.rich(
            TextSpan(
              style: TextStyle(color: p.mute),
              children: [
                const TextSpan(text: '등록 '),
                TextSpan(text: '${g['households']}', style: strong),
                const TextSpan(text: '가구 · 다시 살 '),
                TextSpan(text: '${g['repurchase_households']}', style: strong),
                TextSpan(text: '가구 · 제품 ${products.length}개'),
              ],
            ),
          ),
        ]),
        block([
          Text('많이 등록한 제품', style: label),
          const SizedBox(height: 8),
          for (final pr in shown) _ProductLine(pr: pr),
          if (products.length > 3)
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                onPressed: () => setState(() => all = !all),
                child: Text(all ? '접기' : '제품 ${products.length - 3}개 더 보기', style: TextStyle(color: p.mute, fontSize: 12)),
              ),
            ),
        ]),
        block([
          Text(confirmed ? '확정한 회사 (고치려면 다시 확정)' : '회사 확정', style: label),
          const SizedBox(height: 10),
          TextField(
            key: const Key('maker-company'),
            controller: company,
            decoration: const InputDecoration(labelText: '회사명 (사업자등록증 기준)'),
            onChanged: (_) => setState(() {}),
          ),
          if (!confirmed && g['photo_label'] != null)
            Padding(
              key: const Key('maker-photo-label'),
              padding: const EdgeInsets.only(top: 6),
              child: Text('사진 AI가 포장에서 읽은 회사: ${g['photo_label']} (확인 전)', style: TextStyle(color: p.mute, fontSize: 12)),
            ),
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                flex: 2,
                child: DropdownButtonFormField<String>(
                  isExpanded: true,
                  initialValue: role,
                  decoration: const InputDecoration(labelText: '역할'),
                  items: [for (final e in makerRoles.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                  onChanged: (v) => setState(() => role = v ?? role),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                flex: 3,
                child: TextField(
                  controller: contact,
                  decoration: const InputDecoration(labelText: '연락처 (라벨·홈페이지)', hintText: '고객센터 번호, 입점 문의 메일'),
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          TextField(
            key: const Key('maker-reason'),
            controller: reason,
            decoration: const InputDecoration(labelText: '확인한 근거 (감사 로그에 남음)', hintText: '예: 제품 뒷면 라벨 판매원 표기와 일치'),
            onChanged: (_) => setState(() {}),
          ),
          const SizedBox(height: 12),
          guarded(
            widget.api,
            'reviewer',
            (ok) => Wrap(
              spacing: 8,
              children: [
                FilledButton(
                  key: const Key('maker-confirm'),
                  onPressed: ok && company.text.trim().isNotEmpty && reason.text.trim().isNotEmpty ? _confirm : null,
                  child: const Text('확정'),
                ),
                OutlinedButton(
                  key: const Key('maker-relookup'),
                  onPressed: ok && widget.lookupOn && !confirmed
                      ? () => widget.onLookup({for (final pr in products) ?makerTarget(pr)}.toList())
                      : null,
                  child: const Text('다시 찾기'),
                ),
              ],
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 14, 20, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text('입점 제안', style: label),
              const SizedBox(height: 8),
              Text(
                confirmed
                    ? '연락처: ${g['contact'] ?? '없음'}\n제안서는 자동으로 씁니다(등록 가구 수·제품별 수만, 개인 정보 없음). 받는 곳을 확인하고 운영자가 보내기를 눌러야 나갑니다.'
                    : '확정한 회사에만 제안할 수 있습니다. 제안은 운영자가 직접 보내고, 개인 정보는 넣지 않습니다.',
                style: TextStyle(color: p.mute, height: 1.6),
              ),
              if (confirmed) ...[
                const SizedBox(height: 10),
                Align(
                  alignment: Alignment.centerLeft,
                  child: guarded(
                    widget.api,
                    'reviewer',
                    (ok) => FilledButton(
                      key: const Key('maker-offer'),
                      onPressed: _offer,
                      child: const Text('제안서 보기 · 보내기'),
                    ),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}

class _ProductLine extends StatelessWidget {
  const _ProductLine({required this.pr});
  final Json pr;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final m = pr['maker'] as Json;
    final ev = [for (final e in (m['evidence'] as List? ?? const [])) '$e'];
    final where = switch (m['status']) {
      'unknown' => '찾기 전',
      'not_found' => '못 찾음',
      _ => [
        makerSource(m['source']),
        if (ev.isNotEmpty && !'${m['source']}'.startsWith('foodsafety')) ev.length > 1 ? '${ev.first} 외 ${ev.length - 1}' : ev.first,
      ].join(' · '),
    };
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(pr['title'] as String? ?? '(이름 없음)'),
                Text.rich(
                  TextSpan(
                    style: TextStyle(color: p.mute, fontSize: 11),
                    children: [
                      TextSpan(
                        text: (pr['gtin'] as String).isEmpty ? '바코드 없음 · 브랜드 ${pr['brand'] ?? ''}' : '${pr['gtin']}',
                        style: const TextStyle(fontFeatures: NodType.tabular),
                      ),
                      TextSpan(text: ' · $where'),
                      if (pr['photo_label'] != null) TextSpan(text: ' · 사진 AI ${pr['photo_label']}'),
                    ],
                  ),
                ),
                if (makerPackage(pr['package'] as Json?).isNotEmpty)
                  Text('포장 표기: ${makerPackage(pr['package'] as Json?)}', style: TextStyle(color: p.mute, fontSize: 11)),
              ],
            ),
          ),
          Text('${pr['households']}', style: const TextStyle(fontFeatures: NodType.tabular)),
        ],
      ),
    );
  }
}
