import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/admin_api.dart';
import '../ui/download.dart';
import '../ui/kit.dart';
import 'catalog.dart' show fmtInt;

/// 통계: 앱 사용(가명 로그) · 데이터(등록·리워드·주문 등) · 지역·제품(5명 미만 칸 숨김).
/// 개인 단위 값은 서버가 내려 주지 않는다. 외부 제공용 내보내기는 정책 관리자만, 감사 로그에 남는다.
class StatsPage extends StatefulWidget {
  const StatsPage({super.key, required this.api});
  final AdminApi api;
  @override
  State<StatsPage> createState() => _StatsPageState();
}

enum _View { usage, data, regional }

const _viewNames = {_View.usage: '앱 사용', _View.data: '데이터', _View.regional: '지역·제품'};

class _StatsPageState extends State<StatsPage> {
  _View view = _View.usage;
  int days = 7;
  String level = 'sido';

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final periods = view == _View.usage ? const [1, 7, 30, 90] : const [7, 30, 90, 365];
    if (!periods.contains(days)) days = periods[1];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
          child: Wrap(
            spacing: 16,
            runSpacing: 8,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              SegmentedButton<_View>(
                key: const Key('stats-view'),
                showSelectedIcon: false,
                segments: [for (final v in _View.values) ButtonSegment(value: v, label: Text(_viewNames[v]!))],
                selected: {view},
                onSelectionChanged: (s) => setState(() => view = s.first),
              ),
              SegmentedButton<int>(
                key: const Key('stats-days'),
                showSelectedIcon: false,
                segments: [for (final d in periods) ButtonSegment(value: d, label: Text(d == 1 ? '오늘' : '$d일'))],
                selected: {days},
                onSelectionChanged: (s) => setState(() => days = s.first),
              ),
              if (view == _View.regional)
                SegmentedButton<String>(
                  showSelectedIcon: false,
                  segments: const [ButtonSegment(value: 'sido', label: Text('시·도')), ButtonSegment(value: 'sigungu', label: Text('시·군·구'))],
                  selected: {level},
                  onSelectionChanged: (s) => setState(() => level = s.first),
                ),
            ],
          ),
        ),
        Expanded(
          child: switch (view) {
            _View.usage => Loaded(
                key: ValueKey('u$days'),
                api: api,
                load: () => api.read('admin.stats.usage', {'days': days}),
                builder: (context, d) => _Usage(d: d),
              ),
            _View.data => Loaded(
                key: ValueKey('d$days'),
                api: api,
                load: () => api.read('admin.stats.data', {'days': days}),
                builder: (context, d) => _Data(d: d['data'] as Json),
              ),
            _View.regional => Loaded(
                key: ValueKey('r$days$level'),
                api: api,
                load: () => api.read('admin.stats.regional', {'days': days, 'level': level}),
                builder: (context, d) => _Regional(d: d['regional'] as Json, api: api, days: days, level: level),
              ),
          },
        ),
      ],
    );
  }
}

String pct(num? r) => r == null ? '-' : '${(r * 100).toStringAsFixed(r < 0.1 && r > 0 ? 1 : 0)}%';
int _i(Object? v) => (v as num?)?.toInt() ?? 0;

/// 숫자 칸 하나 (대시보드 타일보다 작게)
class _Num extends StatelessWidget {
  const _Num(this.label, this.value, {this.note});
  final String label;
  final String value;
  final String? note;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: 200,
    child: Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label, style: TextStyle(color: context.nod.mute, fontSize: 13)),
            const SizedBox(height: 4),
            Text(value, style: const TextStyle(fontSize: 26, fontWeight: FontWeight.w600, fontFeatures: NodType.tabular)),
            if (note != null) Text(note!, style: TextStyle(fontSize: 12, color: context.nod.mute)),
          ],
        ),
      ),
    ),
  );
}

/// 가로 막대 줄: 이름 · 막대 · 값
class _Bar extends StatelessWidget {
  const _Bar(this.label, this.ratio, this.value, {this.accent = false});
  final String label;
  final double ratio;
  final String value;
  final bool accent;
  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Row(
        children: [
          SizedBox(width: 150, child: Text(label, style: const TextStyle(fontSize: 13), overflow: TextOverflow.ellipsis)),
          Expanded(
            child: LayoutBuilder(
              builder: (context, c) => Align(
                alignment: Alignment.centerLeft,
                child: Container(
                  height: 10,
                  width: (c.maxWidth * ratio.clamp(0, 1)).toDouble(),
                  color: accent ? p.red : p.ink.withValues(alpha: 0.75),
                ),
              ),
            ),
          ),
          SizedBox(
            width: 130,
            child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 13, fontFeatures: NodType.tabular)),
          ),
        ],
      ),
    );
  }
}

Widget _bars(List<Json> rows, String Function(Json) label, int Function(Json) value, {String Function(Json)? text}) {
  if (rows.isEmpty) return const EmptyState('아직 기록이 없습니다.');
  final top = rows.map(value).fold<int>(1, (a, b) => a > b ? a : b);
  return Column(children: [for (final r in rows) _Bar(label(r), value(r) / top, text?.call(r) ?? fmtInt(value(r)))]);
}

const _screenNames = {
  'welcome': '시작', 'sms': '휴대폰 확인', 'home': '홈', 'scan': '촬영', 'scan_result': '찍은 제품 정리', 'reorder': '재구매',
  'rewards': '리워드', 'me': '내 정보', 'notify': '알림 설정', 'inbox': '알림함', 'agent': '비서 결제 한도', 'agents': '연결된 AI 비서',
  'region': '내 동네', 'registrations': '등록 목록', 'other': '기타',
};
const _resultNames = {'approved': '승인', 'pending_review': '검수 대기', 'needs_photo': '바코드 필요', 'rejected': '반려', 'processing': '처리 중', 'error': '오류'};
const _stepNames = {'camera': '촬영 화면', 'photos': '사진 찍은 뒤', 'intent': '다시 살지 고르기', 'submit': '보낸 뒤'};

class _Usage extends StatelessWidget {
  const _Usage({required this.d});
  final Json d;
  @override
  Widget build(BuildContext context) {
    final u = d['usage'] as Json;
    final r = d['retention'] as Json;
    final ph = r['photos'] as Json;
    final funnel = [for (final s in u['funnel'] as List) s as Json];
    final active = [for (final a in u['active'] as List) a as Json];
    final api = u['api'] as Json;
    final bc = u['barcode'] as Json;
    final mute = TextStyle(fontSize: 12, color: context.nod.mute);
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(spacing: 12, runSpacing: 12, children: [
          _Num('사용자 (가명 키)', fmtInt(_i(u['active_total'])), note: '${u['from']} ~ ${u['to']}'),
          _Num('등록 완료 / 촬영 시작', pct(funnel.isEmpty ? null : funnel.last['of_start'] as num?),
              note: '세션 ${_i(funnel.isEmpty ? 0 : funnel.last['sessions'])} / ${_i(funnel.isEmpty ? 0 : funnel.first['sessions'])}'),
          _Num('바코드 인식 실패', pct(bc['fail_ratio'] as num?), note: '실패 ${_i(bc['fail'])} · 성공 ${_i(bc['ok'])}'),
          _Num('서버 응답 p95', api['p95_ms'] == null ? '-' : '${api['p95_ms']}ms', note: '중간값 ${api['p50_ms'] ?? '-'}ms'),
          _Num('기록 수', fmtInt(_i(u['events']))),
        ]),
        const SizedBox(height: 16),
        Section(
          title: '등록 단계',
          trailing: Text('세션 기준 · 앞 단계 대비', style: mute),
          child: Column(children: [
            for (final s in funnel)
              _Bar('${s['label']}', (s['of_start'] as num).toDouble(),
                  '${fmtInt(_i(s['sessions']))} · ${pct(s['of_prev'] as num?)}', accent: s == funnel.last),
            const SizedBox(height: 10),
            Align(alignment: Alignment.centerLeft, child: Text('중간에 그만둔 곳', style: mute)),
            for (final a in u['abandon'] as List)
              KV(_stepNames[(a as Json)['step']] ?? '${a['step']}', fmtInt(_i(a['count']))),
            const SizedBox(height: 6),
            Align(alignment: Alignment.centerLeft, child: Text('등록 결과', style: mute)),
            for (final e in (u['registration_results'] as Json).entries) KV(_resultNames[e.key] ?? e.key, fmtInt(_i(e.value))),
          ]),
        ),
        const SizedBox(height: 16),
        Section(
          title: '하루 사용자',
          child: _bars(active, (a) => '${a['day']}'.substring(5), (a) => _i(a['users'])),
        ),
        const SizedBox(height: 16),
        Section(
          title: '화면',
          trailing: Text('본 횟수 · 머문 시간 중간값', style: mute),
          child: _bars([for (final s in u['screens'] as List) s as Json], (s) => _screenNames[s['screen']] ?? '${s['screen']}',
              (s) => _i(s['views']), text: (s) => '${fmtInt(_i(s['views']))} · ${s['median_seconds'] == null ? '-' : '${s['median_seconds']}초'}'),
        ),
        const SizedBox(height: 16),
        Section(
          title: '오류',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('서버 호출 실패 (메서드 · 이유)', style: mute),
            _bars([for (final e in api['errors'] as List) e as Json], (e) => '${e['key']}', (e) => _i(e['count'])),
            const SizedBox(height: 8),
            Text('앱 오류 (종류 · 이름)', style: mute),
            _bars([for (final e in u['app_errors'] as List) e as Json], (e) => '${e['key']}', (e) => _i(e['count'])),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 16, runSpacing: 16, children: [
          SizedBox(
            width: 420,
            child: Section(title: 'OS', child: _bars([for (final e in u['os'] as List) e as Json], (e) => '${e['key']}', (e) => _i(e['count']), text: (e) => pct(e['ratio'] as num?))),
          ),
          SizedBox(
            width: 420,
            child: Section(
                title: '앱 버전',
                child: _bars([for (final e in u['app_versions'] as List) e as Json], (e) => '${e['key']}', (e) => _i(e['count']), text: (e) => pct(e['ratio'] as num?))),
          ),
        ]),
        const SizedBox(height: 16),
        Section(
          title: '보관 기간',
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            KV('사용 로그', '${r['events_keep_days']}일 뒤 자동 삭제 · 저장 ${r['events_store']}'),
            KV('원본 사진', '승인·반려 ${ph['keep_days_after_decision']}일 뒤 삭제, 등록에 안 쓴 사진 ${ph['orphan_hours']}시간 뒤 삭제'),
            KV('사진 현황', '보관 ${fmtInt(_i(ph['kept']))}장 · 삭제 ${fmtInt(_i(ph['deleted']))}장'),
            KV('지역 통계 기준', '사용자 ${r['min_users']}명 미만 칸은 숨김'),
            Text('로그에는 서버가 만든 가명 키만 붙습니다. 회원 번호·전화번호·기기 고유번호·광고 ID·IP·위치는 저장하지 않습니다.', style: mute),
          ]),
        ),
      ],
    );
  }
}

const _catNames = {'beauty': '화장품', 'health': '건강식품', 'household': '생활용품', 'appliance': '소형가전', 'electronics': '전자기기', 'food': '식품', 'unknown': '분류 대기'};
const _rewardNames = {
  'first_registration': '아무도 안 올린 제품',
  'starter_bonus': '첫 등록 묶음',
  'extra_registration': '11~20번째',
  'referral_bonus': '초대',
  'sale_share': '판매 적립',
  'claim_bonus': '판매자 연결 (옛 구성)',
  'first_order_bonus': '첫 거래 (옛 구성)',
  'adjustment': '조정',
};
const _rewardStatus = {'pending': '지급 대기', 'granted': '지급', 'revoked': '회수'};
const _intentNames = {'yes': '다시 산다', 'no': '안 산다', 'unknown': '모름'};

class _Data extends StatelessWidget {
  const _Data({required this.d});
  final Json d;
  @override
  Widget build(BuildContext context) {
    final reg = d['registrations'] as Json;
    final prod = d['products'] as Json;
    final rw = d['rewards'] as Json;
    final ro = d['reorder'] as Json;
    final ord = d['orders'] as Json;
    final mute = TextStyle(fontSize: 12, color: context.nod.mute);
    Json m(Object? o) => (o as Map).cast<String, dynamic>();
    List<Json> entries(Object? o, Map<String, String> names) =>
        [for (final e in m(o).entries) {'k': names[e.key] ?? e.key, 'v': e.value}];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Wrap(spacing: 12, runSpacing: 12, children: [
          _Num('등록', fmtInt(_i(reg['total'])), note: '최근 ${d['days']}일 · 사용자 ${fmtInt(_i(reg['users']))}명'),
          _Num('가구당 등록', '${reg['per_user_avg']}개'),
          _Num('승인율', pct(reg['approval_ratio'] as num?), note: '처음 등록 ${fmtInt(_i(reg['first_registrations']))}건'),
          _Num('카탈로그 상품', fmtInt(_i(prod['total'])), note: '판매 조건 있음 ${fmtInt(_i(prod['with_offer']))} · 제조사 확인 ${fmtInt(_i(prod['maker_verified']))}'),
          _Num('등록 1건당 리워드', '${fmtInt(_i(rw['per_registration']))}원'),
          _Num('주문', fmtInt(_i(ord['total'])), note: '${fmtInt(_i(ord['amount']))}원 · 역주문 ${_i(ord['proxy'])}'),
          _Num('연결된 AI 비서', fmtInt(_i(m(d['agents'])['connected']))),
        ]),
        const SizedBox(height: 16),
        Wrap(spacing: 16, runSpacing: 16, children: [
          SizedBox(
            width: 460,
            child: Section(
              title: '가구별 등록 수',
              trailing: Text('승인된 등록 기준, 전체 기간', style: mute),
              child: _bars([for (final b in reg['households_by_count'] as List) b as Json], (b) => '${b['bucket']}개', (b) => _i(b['users']),
                  text: (b) => '${fmtInt(_i(b['users']))}가구'),
            ),
          ),
          SizedBox(
            width: 460,
            child: Section(
              title: '카테고리',
              child: _bars(entries(reg['by_category'], _catNames), (e) => '${e['k']}', (e) => _i(e['v'])),
            ),
          ),
          SizedBox(
            width: 460,
            child: Section(title: '등록 상태', child: _bars(entries(reg['by_status'], _resultNames), (e) => '${e['k']}', (e) => _i(e['v']))),
          ),
          SizedBox(
            width: 460,
            child: Section(title: '다 쓰면 다시 살지', child: _bars(entries(reg['repurchase_intent'], _intentNames), (e) => '${e['k']}', (e) => _i(e['v']))),
          ),
          SizedBox(
            width: 460,
            child: Section(
              title: '리워드',
              child: Column(children: [
                for (final e in m(rw['by_type']).entries)
                  KV(_rewardNames[e.key] ?? e.key, '${fmtInt(_i(m(e.value)['count']))}건 · ${fmtInt(_i(m(e.value)['amount']))}원'),
                const Divider(),
                for (final e in m(rw['amount_by_status']).entries) KV(_rewardStatus[e.key] ?? e.key, '${fmtInt(_i(e.value))}원'),
              ]),
            ),
          ),
          SizedBox(
            width: 460,
            child: Section(
              title: '재구매·판매자',
              child: Column(children: [
                KV('재구매 목록', '${fmtInt(_i(ro['items']))}개 · ${fmtInt(_i(ro['users']))}명'),
                KV('비서 자동 주문', '${fmtInt(_i(ro['auto_order']))}개'),
                for (final e in m(ord['by_status']).entries) KV('주문 ${e.key}', fmtInt(_i(e.value))),
                for (final e in m(d['sellers']).entries) KV('판매자 ${e.key}', fmtInt(_i(e.value))),
              ]),
            ),
          ),
        ]),
      ],
    );
  }
}

const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

class _Regional extends StatelessWidget {
  const _Regional({required this.d, required this.api, required this.days, required this.level});
  final Json d;
  final AdminApi api;
  final int days;
  final String level;

  Future<void> _export(BuildContext context) async {
    final why = await askReason(context, title: '외부 제공용 통계 내보내기', hint: '누구에게 왜 주는지 (감사 로그에 남습니다)', action: '내보내기');
    if (why == null || !context.mounted) return;
    final messenger = ScaffoldMessenger.of(context);
    await runAction(context, () async {
      final r = await api.write('admin.stats.export', {'reason': why, 'days': days, 'level': level});
      final saved = saveTextFile(r['filename'] as String, r['csv'] as String);
      messenger.showSnackBar(SnackBar(content: Text(saved ? '${r['filename']} 내려받음 · 감사 로그에 남았습니다' : '내보냈습니다 · 감사 로그에 남았습니다')));
    });
  }

  @override
  Widget build(BuildContext context) {
    final cells = [for (final c in d['cells'] as List) c as Json];
    final prods = [for (final p in d['products'] as List) p as Json];
    final wh = [for (final w in d['weekday_hour'] as List) w as Json];
    final mute = TextStyle(fontSize: 12, color: context.nod.mute);
    final maxWh = wh.fold<int>(1, (a, w) => _i(w['registrations']) > a ? _i(w['registrations']) : a);
    final grid = {for (final w in wh) '${w['weekday']}:${w['hour']}': _i(w['registrations'])};
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(children: [
          Expanded(
            child: Text(
              '승인된 등록 기준 · 사용자 ${d['min_users']}명 미만 칸 ${d['hidden_cells']}개 숨김 · '
              '동네를 고른 사용자 ${fmtInt(_i(d['users_with_region']))}명 / 등록한 사용자 ${fmtInt(_i(d['users_with_registrations']))}명',
              style: mute,
            ),
          ),
          guarded(api, 'policy_admin', (ok) => OutlinedButton.icon(
                key: const Key('stats-export'),
                onPressed: ok ? () => _export(context) : null,
                icon: const Icon(Icons.download, size: 18),
                label: const Text('외부 제공용 CSV'),
              )),
        ]),
        const SizedBox(height: 16),
        Section(
          title: '지역 × 카테고리',
          child: cells.isEmpty
              ? const EmptyState('보여 줄 수 있는 칸이 없습니다 (사람 수가 기준보다 적음).')
              : DataTable(
                  headingRowHeight: 36,
                  dataRowMinHeight: 32,
                  dataRowMaxHeight: 36,
                  columns: const [
                    DataColumn(label: Text('지역')),
                    DataColumn(label: Text('카테고리')),
                    DataColumn(label: Text('등록'), numeric: true),
                    DataColumn(label: Text('사용자'), numeric: true),
                  ],
                  rows: [
                    for (final c in cells)
                      DataRow(cells: [
                        DataCell(Text('${c['region']}')),
                        DataCell(Text(_catNames[c['category']] ?? '${c['category']}')),
                        DataCell(Text(fmtInt(_i(c['registrations'])))),
                        DataCell(Text(fmtInt(_i(c['users'])))),
                      ]),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        Section(
          title: '많이 가진 제품',
          trailing: Text('보유 가구 ${d['min_users']}명 이상만', style: mute),
          child: prods.isEmpty
              ? const EmptyState('아직 없습니다.')
              : DataTable(
                  headingRowHeight: 36,
                  dataRowMinHeight: 32,
                  dataRowMaxHeight: 36,
                  columns: const [
                    DataColumn(label: Text('제품')),
                    DataColumn(label: Text('GTIN')),
                    DataColumn(label: Text('카테고리')),
                    DataColumn(label: Text('보유 가구'), numeric: true),
                  ],
                  rows: [
                    for (final p in prods.take(30))
                      DataRow(cells: [
                        DataCell(Text('${p['title'] ?? '-'}')),
                        DataCell(Text('${p['gtin'] ?? '-'}', style: const TextStyle(fontFeatures: NodType.tabular))),
                        DataCell(Text(_catNames[p['category']] ?? '${p['category']}')),
                        DataCell(Text(fmtInt(_i(p['owners'])))),
                      ]),
                  ],
                ),
        ),
        const SizedBox(height: 16),
        Section(
          title: '요일·시간대 등록',
          trailing: Text('한국 시간', style: mute),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                const SizedBox(width: 24),
                for (var h = 0; h < 24; h++) SizedBox(width: 22, child: Text(h % 3 == 0 ? '$h' : '', style: mute)),
              ]),
              for (var wd = 0; wd < 7; wd++)
                Row(children: [
                  SizedBox(width: 24, child: Text(_weekdays[wd], style: mute)),
                  for (var h = 0; h < 24; h++)
                    Container(
                      width: 20,
                      height: 16,
                      margin: const EdgeInsets.all(1),
                      color: (grid['$wd:$h'] ?? 0) == 0
                          ? context.nod.fill
                          : context.nod.ink.withValues(alpha: 0.15 + 0.85 * (grid['$wd:$h']! / maxWh)),
                    ),
                ]),
            ]),
          ),
        ),
      ],
    );
  }
}
