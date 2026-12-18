import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 제조사 관리 (`admin.company.*`, 시안 AdminMakers·AdminMakerDetail).
/// '제조사 후보'에서 확정한 회사를 제안 → 가입 → 판매까지 따라간다.
/// 판매자 가입 확인·API 키도 여기 회사 상세에서 한다 (예전 '계정' 화면에서 옮김, 2026-12-18).
class CompaniesPage extends StatefulWidget {
  const CompaniesPage({super.key, required this.api, this.openMakers});
  final AdminApi api;
  final VoidCallback? openMakers;

  @override
  State<CompaniesPage> createState() => _CompaniesPageState();
}

const stageOrder = ['confirmed', 'sent', 'opened', 'joining', 'pending', 'selling', 'stopped', 'opted_out'];
const stageText = {
  'confirmed': '확정',
  'sent': '제안 보냄',
  'opened': '열어 봄',
  'joining': '가입 중',
  'pending': '가입 확인 대기',
  'selling': '판매 중',
  'stopped': '멈춤',
  'opted_out': '수신 거부',
};

Widget stagePill(String s) => switch (s) {
  'pending' || 'stopped' => Pill.warn(stageText[s] ?? s),
  'selling' => Pill.ok(stageText[s] ?? s),
  'opted_out' => Pill.mute(stageText[s] ?? s),
  _ => Pill(stageText[s] ?? s),
};

class _CompaniesPageState extends State<CompaniesPage> {
  final q = TextEditingController();
  String? stage;
  int? staleDays;
  int offset = 0;
  String? open;

  AdminApi get api => widget.api;

  @override
  void dispose() {
    q.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (open != null) return CompanyDetail(api: api, companyKey: open!, onBack: () => setState(() => open = null));
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Row(
          children: [
            Expanded(
              child: Text("'제조사 후보'에서 확정한 회사부터 보입니다. 제안 → 가입 → 판매까지 따라갑니다.", style: TextStyle(color: context.nod.mute, fontSize: 13)),
            ),
            if (widget.openMakers != null) OutlinedButton(onPressed: widget.openMakers, child: const Text('제조사 후보로')),
          ],
        ),
        const SizedBox(height: 12),
        Loaded(
          api: api,
          load: () => api.read('admin.company.list', {
            if (q.text.trim().isNotEmpty) 'q': q.text.trim(),
            'stage': ?stage,
            'stale_days': ?staleDays,
            'offset': offset,
            'limit': 50,
          }),
          builder: (context, d) => _list(context, d),
        ),
      ],
    );
  }

  Widget _list(BuildContext context, Json d) {
    final p = context.nod;
    final counts = d['stage_counts'] as Json;
    final items = [for (final i in d['items'] as List) i as Json];
    final total = d['total'] as int;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Container(
          decoration: BoxDecoration(border: Border.all(color: p.line), borderRadius: BorderRadius.circular(4)),
          child: Wrap(
            children: [
              for (final s in stageOrder.where((s) => s != 'joining' || (counts[s] ?? 0) > 0))
                InkWell(
                  key: Key('stage-$s'),
                  onTap: () => setState(() {
                    stage = stage == s ? null : s;
                    offset = 0;
                  }),
                  child: Container(
                    width: 132,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    color: stage == s ? p.line : null,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(stageText[s]!, style: TextStyle(color: p.mute, fontSize: 12)),
                        Text(
                          '${counts[s] ?? 0}',
                          style: TextStyle(
                            fontSize: 22,
                            fontWeight: NodType.strong,
                            fontFeatures: NodType.tabular,
                            color: s == 'pending' && (counts[s] ?? 0) > 0 ? p.red : null,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                controller: q,
                decoration: const InputDecoration(labelText: '찾기', hintText: '회사 이름 · 사업자번호', isDense: true),
                onSubmitted: (_) => setState(() => offset = 0),
              ),
            ),
            SizedBox(
              width: 160,
              child: DropdownButtonFormField<int?>(
                initialValue: staleDays,
                isDense: true,
                isExpanded: true,
                decoration: const InputDecoration(labelText: '마지막 연락'),
                items: const [
                  DropdownMenuItem(value: null, child: Text('전체')),
                  DropdownMenuItem(value: 7, child: Text('7일 넘음')),
                  DropdownMenuItem(value: 14, child: Text('14일 넘음')),
                ],
                onChanged: (v) => setState(() {
                  staleDays = v;
                  offset = 0;
                }),
              ),
            ),
          ],
        ),
        const SizedBox(height: 12),
        if (items.isEmpty)
          const EmptyState('조건에 맞는 회사가 없습니다.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              columns: const [
                DataColumn(label: Text('회사')),
                DataColumn(label: Text('사업자번호')),
                DataColumn(label: Text('제품 · 가구')),
                DataColumn(label: Text('단계')),
                DataColumn(label: Text('마지막 연락')),
                DataColumn(label: Text('다음 할 일')),
                DataColumn(label: Text('담당')),
              ],
              rows: [
                for (final c in items)
                  DataRow(
                    key: ValueKey('company-${c['key']}'),
                    cells: [
                      DataCell(
                        Text('${c['company'] ?? '-'}', style: const TextStyle(decoration: TextDecoration.underline)),
                        onTap: () => setState(() => open = c['key'] as String),
                      ),
                      DataCell(Text(brn(c['brn']), style: const TextStyle(fontFeatures: NodType.tabular))),
                      DataCell(Text('${c['products']} · ${c['households']}')),
                      DataCell(stagePill('${c['stage']}')),
                      DataCell(Text(when(c['last_contact_at']))),
                      DataCell(Text('${c['next_action'] == '' ? '-' : c['next_action']}')),
                      DataCell(Text('${c['owner_name'] ?? '-'}')),
                    ],
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('$total곳 중 ${total == 0 ? 0 : offset + 1}–${offset + items.length} · 할 일 급한 순', style: TextStyle(color: p.mute, fontSize: 12)),
            const Spacer(),
            TextButton(onPressed: offset == 0 ? null : () => setState(() => offset = (offset - 50).clamp(0, total)), child: const Text('‹ 이전')),
            TextButton(onPressed: offset + 50 >= total ? null : () => setState(() => offset += 50), child: const Text('다음 ›')),
          ],
        ),
      ],
    );
  }
}

String brn(Object? b) {
  final s = '${b ?? ''}';
  if (s.isEmpty) return '-';
  return s.length == 10 ? '${s.substring(0, 3)}-${s.substring(3, 5)}-${s.substring(5)}' : s;
}

/// 회사 한 곳: 단계, 회사 정보, 판매자 계정(가입 확인·API 키), 연결 제품, 보낸 제안, 메모·기록.
class CompanyDetail extends StatelessWidget {
  const CompanyDetail({super.key, required this.api, required this.companyKey, required this.onBack});
  final AdminApi api;
  final String companyKey;
  final VoidCallback onBack;

  @override
  Widget build(BuildContext context) => Loaded(
    key: ValueKey(companyKey),
    api: api,
    load: () => api.read('admin.company.get', {'key': companyKey}),
    builder: (context, d) => _body(context, d),
  );

  Widget _body(BuildContext context, Json d) {
    final p = context.nod;
    final c = d['company'] as Json;
    final sellers = [for (final s in d['sellers'] as List) s as Json];
    final keys = [for (final k in d['keys'] as List) k as Json];
    final products = [for (final x in d['products'] as List) x as Json];
    final offers = [for (final x in d['offers'] as List) x as Json];
    final notes = [for (final x in d['notes'] as List) x as Json];
    final history = [for (final x in d['history'] as List) x as Json];
    final st = '${c['stage']}';
    final reached = stageOrder.indexOf(st);
    final steps = ['confirmed', 'sent', 'opened', 'pending', 'selling'];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: onBack, child: const Text('‹ 제조사 관리'))),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('${c['company'] ?? '-'}', style: const TextStyle(fontSize: 22, fontWeight: NodType.strong)),
            stagePill(st),
            const SizedBox(width: 12),
            guarded(api, 'reviewer', (on) => OutlinedButton(onPressed: on ? () => _note(context) : null, child: const Text('메모'))),
            guarded(api, 'reviewer', (on) => OutlinedButton(onPressed: on ? () => _owner(context) : null, child: const Text('담당 바꾸기'))),
            if (sellers.isNotEmpty)
              guarded(
                api,
                'trust_safety',
                (on) => OutlinedButton(
                  onPressed: on ? () => _pause(context, st != 'stopped') : null,
                  child: Text(st == 'stopped' ? '판매 다시 켜기' : '판매 멈춤', style: TextStyle(color: on && st != 'stopped' ? p.red : null)),
                ),
              ),
          ],
        ),
        Text('제품 ${c['products']} · 등록 가구 ${c['households']} · 담당 ${c['owner_name'] ?? '없음'}', style: TextStyle(color: p.mute, fontSize: 13)),
        const SizedBox(height: 12),
        if (st != 'stopped' && st != 'opted_out')
          Row(
            children: [
              for (final s in steps)
                Expanded(
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(0, 6, 8, 0),
                    decoration: BoxDecoration(
                      border: Border(top: BorderSide(width: 3, color: stageOrder.indexOf(s) <= reached ? (s == st && s == 'pending' ? p.red : p.ink) : p.line)),
                    ),
                    child: Text(stageText[s]!, style: TextStyle(fontSize: 12, color: stageOrder.indexOf(s) <= reached ? p.ink : p.mute)),
                  ),
                ),
            ],
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            SizedBox(
              width: 400,
              child: Section(
                title: '회사',
                child: Column(
                  children: [
                    KV('회사', '${c['company'] ?? '-'}'),
                    KV('사업자번호', brn(c['brn'])),
                    KV('확정', c['confirmed_at'] == null ? '-' : when(c['confirmed_at'])),
                    KV('연락처', c['contact'] ?? '-'),
                    KV('다음 할 일', '${c['next_action'] == '' ? '-' : c['next_action']}'),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 520,
              child: Section(
                title: '판매자 계정',
                child: sellers.isEmpty
                    ? Text('아직 가입한 판매자가 없습니다. 제안서는 제조사 후보 화면에서 보냅니다.', style: TextStyle(color: p.mute, fontSize: 13))
                    : Column(children: [for (final s in sellers) SellerAccountPanel(api: api, seller: s, keys: keys.where((k) => k['seller_id'] == s['seller_id']).toList())]),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Section(
          title: '연결된 제품',
          child: products.isEmpty
              ? const EmptyState('확정한 제품 묶음이 없습니다.')
              : SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  child: DataTable(
                    columns: const [
                      DataColumn(label: Text('제품')),
                      DataColumn(label: Text('바코드')),
                      DataColumn(label: Text('등록 가구'), numeric: true),
                      DataColumn(label: Text('판매 조건')),
                    ],
                    rows: [
                      for (final x in products)
                        DataRow(
                          cells: [
                            DataCell(Text('${x['title'] ?? '-'}')),
                            DataCell(Text('${x['gtin'] == '' ? '바코드 없음' : x['gtin']}', style: const TextStyle(fontFeatures: NodType.tabular))),
                            DataCell(Text('${x['households']}')),
                            DataCell(Text(x['price'] == null ? (x['offer_status'] == null ? '입력 전' : '${x['offer_status']}') : won(x['price']))),
                          ],
                        ),
                    ],
                  ),
                ),
        ),
        const SizedBox(height: 16),
        Section(
          title: '보낸 제안 · 연락·조치 기록',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              for (final o in offers)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('제안 ${o['attempt']}번째 · ${o['channel'] == 'email' ? '메일' : '전화·문자'} ${o['to'] ?? ''}'),
                  subtitle: Text('${o['days']}일 전 보냄 · ${stageText[o['stage']] ?? o['stage']}'),
                ),
              for (final n in notes.reversed)
                ListTile(dense: true, contentPadding: EdgeInsets.zero, title: Text('메모 · ${n['text']}'), subtitle: Text('${when(n['at'])} · ${n['by_name']}')),
              for (final a in history)
                ListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  title: Text('${a['action']}${a['reason'] == null ? '' : ' · ${a['reason']}'}'),
                  subtitle: Text('${when(a['at'])} · ${a['operator_name']}'),
                ),
              if (offers.isEmpty && notes.isEmpty && history.isEmpty) const EmptyState('기록이 없습니다.'),
            ],
          ),
        ),
      ],
    );
  }

  Future<void> _note(BuildContext context) async {
    final text = await askReason(context, title: '회사 메모', hint: '예: 전화로 입점 담당자 확인, 다음 주 회신', action: '남기기');
    if (text == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.company.note', {'key': companyKey, 'text': text}), done: '남겼습니다.');
  }

  Future<void> _owner(BuildContext context) async {
    final me = api.operator?['operator_id'] as String?;
    final pick = await showDialog<String>(
      context: context,
      builder: (context) => SimpleDialog(
        title: const Text('담당'),
        children: [
          if (me != null) SimpleDialogOption(onPressed: () => Navigator.pop(context, me), child: Text('나 (${api.operator?['name']})')),
          SimpleDialogOption(onPressed: () => Navigator.pop(context, ''), child: const Text('담당 없음')),
        ],
      ),
    );
    if (pick == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.company.owner', {'key': companyKey, 'operator_id': pick == '' ? null : pick}), done: '바꿨습니다.');
  }

  Future<void> _pause(BuildContext context, bool pause) async {
    final why = await askReason(
      context,
      title: pause ? '판매 멈춤' : '판매 다시 켜기',
      hint: pause ? '까닭 (예: 가품 신고, 분쟁 확인 중). 판매 조건도 함께 멈추고 긴급 차단에 남습니다.' : '다시 켜는 까닭',
      action: pause ? '멈춤' : '다시 켜기',
    );
    if (why == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.company.pause', {'key': companyKey, 'pause': pause, 'reason': why}), done: pause ? '멈췄습니다.' : '다시 켰습니다.');
  }
}

/// 판매자 한 곳의 가입 확인과 API 키 (예전 '계정' 화면의 '가입 확인 대기'·'판매자 API 키').
class SellerAccountPanel extends StatelessWidget {
  const SellerAccountPanel({super.key, required this.api, required this.seller, required this.keys});
  final AdminApi api;
  final Json seller;
  final List<Json> keys;

  static const _ntsState = {'01': '계속사업자', '02': '휴업자', '03': '폐업자'};

  Object? _b(String k) => (seller['business'] as Json? ?? const {})[k];

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final s = seller;
    final pending = s['status'] == 'pending_review';
    final nts = _b('nts');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        KV('상태', pending ? Pill.warn('가입 확인 대기') : Pill.status('${s['status']}')),
        KV('판매자', '${s['name'] ?? s['seller_id']} (${s['seller_id']})'),
        if (s['email'] != null) ...[
          KV('가입 메일', '${s['email']} · ${when(s['joined_at'])}'),
          KV('상호 · 대표', '${_b('company') ?? '-'} · ${_b('ceo') ?? '-'}'),
          KV('사업자번호', brn(_b('brn'))),
          KV('국세청', nts is Json ? ((nts['code'] == '01') ? Pill.ok(_ntsState['01']!) : Pill.warn(_ntsState['${nts['code']}'] ?? '${nts['status'] ?? '알 수 없음'}')) : '조회 안 함'),
          KV('통신판매업', '${_b('mail_order_no') ?? '-'}'),
          KV('고객 문의', '${_b('cs_phone') ?? '-'}'),
        ],
        if (pending) ...[
          const SizedBox(height: 8),
          Text('사업자 정보와 국세청 상태를 보고 확인하면 판매가 켜집니다. 확인 전에는 주문되지 않습니다.', style: TextStyle(color: p.mute, fontSize: 12)),
          const SizedBox(height: 6),
          Align(
            alignment: Alignment.centerLeft,
            child: guarded(
              api,
              'trust_safety',
              (on) => FilledButton(key: Key('approve-${s['seller_id']}'), onPressed: on ? () => _approve(context) : null, child: const Text('가입 확인')),
            ),
          ),
        ],
        const SizedBox(height: 12),
        Row(
          children: [
            Text('API 키', style: const TextStyle(fontWeight: NodType.strong)),
            const Spacer(),
            guarded(api, 'policy_admin', (on) => TextButton(onPressed: on && !pending ? () => _issue(context) : null, child: const Text('키 발급'))),
          ],
        ),
        if (keys.isEmpty)
          Text(pending ? '가입 확인 뒤 발급할 수 있습니다.' : '발급한 키가 없습니다. 판매자 콘솔은 이 키나 메일 로그인으로 들어갑니다.', style: TextStyle(color: p.mute, fontSize: 12))
        else
          for (final k in keys)
            Row(
              children: [
                Expanded(child: Text('${k['label']} · ${k['prefix']}… · ${k['last_used_at'] == null ? '안 씀' : '최근 사용'}', style: const TextStyle(fontSize: 13))),
                Pill.status('${k['status']}'),
                if (k['status'] == 'active')
                  guarded(api, 'policy_admin', (on) => TextButton(onPressed: on ? () => _revoke(context, k) : null, child: Text('폐기', style: TextStyle(color: on ? p.red : null)))),
              ],
            ),
        const Divider(height: 24),
      ],
    );
  }

  Future<void> _approve(BuildContext context) async {
    final why = await askReason(context, title: '${_b('company') ?? seller['name']} 판매 시작', hint: '확인한 내용 (예: 국세청 계속사업자, 통신판매업 번호 정부24 조회 일치)', action: '확인');
    if (why == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.seller.approve', {'seller_id': seller['seller_id'], 'reason': why}), done: '확인했습니다. 이제 판매할 수 있습니다.');
  }

  Future<void> _issue(BuildContext context) async {
    final f = await formDialog(context, title: '키 발급', action: '발급', fields: const [FormFieldSpec('label', '이름표 (예: 사무실 PC)', required: false)]);
    if (f == null || !context.mounted) return;
    Json? out;
    await runAction(context, () async {
      out = await api.write('admin.seller.key.issue', {'seller_id': seller['seller_id'], 'label': f['label']});
    });
    if (out == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('발급한 키'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('지금 복사해 판매자에게 안전하게 전달하세요. 이 창을 닫으면 다시 볼 수 없습니다.'),
              const SizedBox(height: 12),
              SelectableText('${out!['key']}', style: const TextStyle(fontFeatures: NodType.tabular)),
            ],
          ),
        ),
        actions: [
          TextButton(onPressed: () => Clipboard.setData(ClipboardData(text: '${out!['key']}')), child: const Text('복사')),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        ],
      ),
    );
  }

  Future<void> _revoke(BuildContext context, Json k) async {
    final why = await askReason(context, title: '키 폐기 (${k['prefix']}…)', action: '폐기');
    if (why == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.seller.key.revoke', {'key_id': k['key_id'], 'reason': why}), done: '폐기했습니다. 이 키로는 더 들어올 수 없습니다.');
  }
}
