import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/download.dart';
import '../ui/kit.dart';

/// AI 비서 고객사 이용료 (admin.billing.*).
/// 그 달 '재구매 목록 제공'을 켠 채로 비서가 실제로 일한 가구 수 × 단가 + 초과 호출 + 기업 계약 고정액.
/// 무료 기간이 켜져 있으면 측정만 하고 청구는 0원. 끝난 달만 확정할 수 있고, 실결제(PG)는 없다.
class BillingPage extends StatefulWidget {
  const BillingPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<BillingPage> createState() => _BillingPageState();
}

class _BillingPageState extends State<BillingPage> {
  String? month;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Loaded(
      key: ValueKey(month),
      api: api,
      load: () => api.read('admin.billing.overview', {'month': ?month}),
      builder: (context, d) => ListView(
        padding: const EdgeInsets.all(24),
        children: [
          _Header(api: api, d: d, onMonth: (m) => setState(() => month = m)),
          const SizedBox(height: 16),
          _Invoices(api: api, d: d),
          const SizedBox(height: 16),
          _Unassigned(api: api, d: d),
          const SizedBox(height: 16),
          _PriceSettings(key: ValueKey(d['settings']), api: api, d: d),
        ],
      ),
    );
  }
}

String num0(Object? n) => '${(n as num? ?? 0).toInt()}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

class _Header extends StatelessWidget {
  const _Header({required this.api, required this.d, required this.onMonth});
  final AdminApi api;
  final Json d;
  final ValueChanged<String> onMonth;

  @override
  Widget build(BuildContext context) {
    final t = d['totals'] as Json;
    final s = d['settings'] as Json;
    final closed = d['closed'] == true;
    final months = [for (final m in d['months'] as List) m as String];
    final mute = TextStyle(color: context.nod.mute, fontSize: 12, height: 1.4);
    return Section(
      title: 'AI 비서 이용료',
      trailing: Wrap(spacing: 8, children: [
        s['free_period'] == true ? Pill.mute('무료 기간 · 측정만') : Pill.ok('유료 청구 중'),
        closed ? Pill.mute('끝난 달') : Pill('이번 달 · 미리보기'),
      ]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('과금 가구 = 그 달에 "재구매 목록 제공"을 켠 채로 비서가 한 번 이상 일한 가구. 연결만 해 두고 안 쓴 가구, 제공을 끈 가구는 세지 않아요.', style: mute),
          const SizedBox(height: 12),
          Wrap(
            spacing: 24,
            runSpacing: 12,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              DropdownButton<String>(
                key: const Key('billing-month'),
                value: d['month'] as String,
                items: [for (final m in months) DropdownMenuItem(value: m, child: Text(m))],
                onChanged: (m) => m == null ? null : onMonth(m),
              ),
              _Stat('고객사', '${(d['rows'] as List).length}곳'),
              _Stat('과금 가구', '${num0(t['billable_households'])}가구'),
              _Stat('호출', '${num0(t['calls'])}회'),
              _Stat('정상 요금이면', won(t['gross'])),
              _Stat('청구 합계(VAT 포함)', won(t['total'])),
              guarded(
                api,
                'policy_admin',
                (ok) => OutlinedButton.icon(
                  key: const Key('billing-export'),
                  onPressed: ok && closed ? () => _export(context) : null,
                  icon: const Icon(Icons.download, size: 16),
                  label: const Text('세금계산서용 CSV'),
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _export(BuildContext context) async {
    await runAction(context, () async {
      final r = await api.read('admin.billing.export', {'month': d['month']});
      saveTextFile(r['filename'] as String, r['csv'] as String);
    }, done: '확정·입금 청구서를 CSV로 받았습니다');
  }
}

class _Stat extends StatelessWidget {
  const _Stat(this.k, this.v);
  final String k;
  final String v;
  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    mainAxisSize: MainAxisSize.min,
    children: [
      Text(k, style: TextStyle(color: context.nod.mute, fontSize: 12)),
      Text(v, style: const TextStyle(fontSize: 18, fontWeight: NodType.strong)),
    ],
  );
}

const _status = {'preview': '미리보기', 'issued': '확정 · 미입금', 'paid': '입금 확인', 'void': '취소'};

Pill _statusPill(String s) => switch (s) {
  'paid' => Pill.ok(_status[s]!),
  'issued' => Pill(_status[s]!),
  _ => Pill.mute(_status[s] ?? s),
};

class _Invoices extends StatelessWidget {
  const _Invoices({required this.api, required this.d});
  final AdminApi api;
  final Json d;

  @override
  Widget build(BuildContext context) {
    final rows = [for (final r in d['rows'] as List) r as Json];
    return Section(
      title: '고객사별 청구',
      trailing: guarded(
        api,
        'policy_admin',
        (ok) => FilledButton.tonal(
          key: const Key('billing-add-customer'),
          onPressed: ok ? () => editCustomer(context, api) : null,
          child: const Text('고객사 추가'),
        ),
      ),
      child: rows.isEmpty
          ? const EmptyState('아직 고객사가 없어요. 아래 "묶지 않은 비서"에서 바로 만들 수 있어요.')
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                headingRowHeight: 36,
                dataRowMinHeight: 40,
                dataRowMaxHeight: 48,
                columns: const [
                  DataColumn(label: Text('고객사')),
                  DataColumn(label: Text('도메인')),
                  DataColumn(label: Text('과금 / 연결 가구'), numeric: true),
                  DataColumn(label: Text('호출'), numeric: true),
                  DataColumn(label: Text('공급가액'), numeric: true),
                  DataColumn(label: Text('합계'), numeric: true),
                  DataColumn(label: Text('상태')),
                  DataColumn(label: Text('')),
                ],
                rows: [for (final r in rows) _row(context, r)],
              ),
            ),
    );
  }

  DataRow _row(BuildContext context, Json r) {
    final c = r['customer'] as Json;
    final inv = r['invoice'] as Json;
    final u = inv['usage'] as Json;
    final st = inv['status'] as String;
    final closed = d['closed'] == true;
    return DataRow(cells: [
      DataCell(Column(
        mainAxisAlignment: MainAxisAlignment.center,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(c['name'] as String, style: const TextStyle(fontWeight: NodType.strong)),
          if (c['status'] == 'paused')
            Text('청구 멈춤', style: TextStyle(color: context.nod.mute, fontSize: 11))
          else if ((c['enterprise_monthly'] as num? ?? 0) > 0)
            Text('기업 계약 ${won(c['enterprise_monthly'])}/월', style: TextStyle(color: context.nod.mute, fontSize: 11)),
        ],
      )),
      DataCell(Text((c['domains'] as List).join(', '), style: const TextStyle(fontSize: 12))),
      DataCell(Text('${num0(u['billable_households'])} / ${num0(u['connected_households'])}')),
      DataCell(Text(num0(u['calls']))),
      DataCell(Text(won(inv['supply']))),
      DataCell(Text(won(inv['total']), style: const TextStyle(fontWeight: NodType.strong))),
      DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
        _statusPill(st),
        if (inv['free'] == true && st != 'void') ...[const SizedBox(width: 6), Pill.mute('무료')],
      ])),
      DataCell(Row(mainAxisSize: MainAxisSize.min, children: [
        TextButton(onPressed: () => showInvoice(context, inv, c), child: const Text('보기')),
        guarded(api, 'policy_admin', (ok) => Row(mainAxisSize: MainAxisSize.min, children: [
          IconButton(
            tooltip: '고객사 정보 고치기',
            onPressed: ok ? () => editCustomer(context, api, customer: c) : null,
            icon: const Icon(Icons.edit_outlined, size: 18),
          ),
          if (st == 'preview' && closed)
            FilledButton(
              key: Key('billing-issue-${c['customer_id']}'),
              onPressed: ok ? () => _issue(context, c) : null,
              child: const Text('청구서 확정'),
            ),
          if (st == 'issued') ...[
            FilledButton(
              key: Key('billing-paid-${c['customer_id']}'),
              onPressed: ok ? () => _paid(context, inv) : null,
              child: const Text('입금 확인'),
            ),
            TextButton(onPressed: ok ? () => _void(context, inv) : null, child: const Text('취소')),
          ],
        ])),
      ])),
    ]);
  }

  Future<void> _issue(BuildContext context, Json c) async {
    final yes = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${c['name']} ${d['month']} 청구서 확정'),
        content: const Text('확정하면 숫자가 고정되고 청구서 번호가 붙어요. 나중에 요금을 바꿔도 이 청구서는 그대로예요. 틀리면 취소하고 다시 확정할 수 있어요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: const Text('확정')),
        ],
      ),
    );
    if (yes != true || !context.mounted) return;
    await runAction(context, () async {
      await api.write('admin.billing.invoice.issue', {'customer_id': c['customer_id'], 'month': d['month']});
    }, done: '청구서를 확정했습니다');
  }

  Future<void> _paid(BuildContext context, Json inv) async {
    final today = DateTime.now().toIso8601String().substring(0, 10);
    final r = await formDialog(context, title: '${inv['number']} 입금 확인', action: '입금 확인', fields: [
      FormFieldSpec('paid_on', '입금일 (YYYY-MM-DD)', initial: today),
      const FormFieldSpec('note', '메모 (입금자명 등)', required: false),
    ]);
    if (r == null || !context.mounted) return;
    await runAction(context, () async {
      await api.write('admin.billing.invoice.paid', {
        'invoice_id': inv['invoice_id'],
        'paid_on': r['paid_on'],
        if ((r['note'] as String).isNotEmpty) 'note': r['note'],
      });
    }, done: '입금 확인했습니다');
  }

  Future<void> _void(BuildContext context, Json inv) async {
    final why = await askReason(context, title: '${inv['number']} 취소', action: '청구서 취소');
    if (why == null || !context.mounted) return;
    await runAction(context, () async {
      await api.write('admin.billing.invoice.void', {'invoice_id': inv['invoice_id'], 'reason': why});
    }, done: '청구서를 취소했습니다. 다시 확정할 수 있어요');
  }
}

class _Unassigned extends StatelessWidget {
  const _Unassigned({required this.api, required this.d});
  final AdminApi api;
  final Json d;

  @override
  Widget build(BuildContext context) {
    final items = [for (final x in d['unassigned'] as List) x as Json];
    return Section(
      title: '고객사에 묶지 않은 비서',
      trailing: Pill.mute('${items.length}곳'),
      child: items.isEmpty
          ? Text('이 달에 일한 비서는 모두 고객사에 묶여 있어요.', style: TextStyle(color: context.nod.mute, fontSize: 13))
          : DataTable(
              headingRowHeight: 36,
              dataRowMinHeight: 36,
              dataRowMaxHeight: 40,
              columns: const [
                DataColumn(label: Text('비서 도메인')),
                DataColumn(label: Text('과금 가구'), numeric: true),
                DataColumn(label: Text('연결 가구'), numeric: true),
                DataColumn(label: Text('호출'), numeric: true),
                DataColumn(label: Text('마지막')),
                DataColumn(label: Text('')),
              ],
              rows: [
                for (final x in items)
                  DataRow(cells: [
                    DataCell(Text(x['host'] as String)),
                    DataCell(Text(num0(x['billable_households']))),
                    DataCell(Text(num0(x['connected_households']))),
                    DataCell(Text(num0(x['calls']))),
                    DataCell(Text(when(x['last_at']))),
                    DataCell(guarded(api, 'policy_admin', (ok) => TextButton(
                      onPressed: ok ? () => editCustomer(context, api, domain: x['host'] as String) : null,
                      child: const Text('고객사 만들기'),
                    ))),
                  ]),
              ],
            ),
    );
  }
}

/// 고객사 만들기·고치기. 세금계산서에 쓰는 사업자 정보와 비서 도메인(하위 도메인 포함).
Future<void> editCustomer(BuildContext context, AdminApi api, {Json? customer, String? domain}) async {
  final c = customer ?? const {};
  String s(String k) => '${c[k] ?? ''}';
  final r = await formDialog(
    context,
    title: customer == null ? '고객사 추가' : '${c['name']} 정보',
    action: '저장',
    toggle: ('청구함 (끄면 청구 멈춤)', c['status'] != 'paused'),
    fields: [
      FormFieldSpec('name', '회사 이름 (상호)', initial: s('name')),
      FormFieldSpec('domains', '비서 도메인 (쉼표로 여러 개)', initial: domain ?? (c['domains'] as List? ?? const []).join(', ')),
      FormFieldSpec('biz_no', '사업자등록번호', initial: s('biz_no'), required: false),
      FormFieldSpec('ceo_name', '대표자', initial: s('ceo_name'), required: false),
      FormFieldSpec('contact_email', '청구 담당 메일', initial: s('contact_email'), required: false),
      FormFieldSpec('address', '주소', initial: s('address'), required: false),
      FormFieldSpec('enterprise_monthly', '기업 계약 월 고정액 (원, 없으면 0)', initial: '${c['enterprise_monthly'] ?? 0}', digits: true, required: false),
      FormFieldSpec('enterprise_note', '기업 계약 내용 (대량 호출·익명 집계 등)', initial: s('enterprise_note'), required: false),
      FormFieldSpec('free_until', '이 회사만 무료 끝나는 날 (YYYY-MM-DD, 비우면 없음)', initial: s('free_until'), required: false),
      const FormFieldSpec('reason', '바꾸는 이유 (감사 로그)'),
    ],
  );
  if (r == null || !context.mounted) return;
  await runAction(context, () async {
    final data = <String, dynamic>{
      for (final k in ['name', 'biz_no', 'ceo_name', 'contact_email', 'address', 'enterprise_note']) k: r[k],
      'domains': [for (final x in (r['domains'] as String).split(',')) if (x.trim().isNotEmpty) x.trim()],
      'enterprise_monthly': int.tryParse(r['enterprise_monthly'] as String) ?? 0,
      'free_until': (r['free_until'] as String).isEmpty ? null : r['free_until'],
      'status': r['toggle'] == true ? 'active' : 'paused',
    };
    await api.write('admin.billing.customer.save', {
      'customer': data,
      'reason': r['reason'],
      if (customer != null) 'customer_id': customer['customer_id'],
    });
  }, done: '고객사를 저장했습니다');
}

/// 청구서 한 장 (미리보기 또는 확정본).
Future<void> showInvoice(BuildContext context, Json inv, Json customer) {
  final u = inv['usage'] as Json;
  final bt = (inv['bill_to'] as Json?) ?? customer;
  return showDialog<void>(
    context: context,
    builder: (context) {
      final mute = TextStyle(color: context.nod.mute, fontSize: 12);
      return AlertDialog(
        title: Text(inv['number'] as String? ?? '${customer['name']} ${inv['month']} (미리보기)'),
        content: SizedBox(
          width: 560,
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                KV('상태', _statusPill(inv['status'] as String)),
                KV('공급받는자', '${bt['name']} · ${(bt['biz_no'] as String?)?.isNotEmpty == true ? bt['biz_no'] : '사업자번호 없음'} · ${bt['ceo_name'] ?? ''}'),
                KV('청구 메일', bt['contact_email']),
                if (inv['issued_on'] != null) KV('청구일 · 기한', '${inv['issued_on']} · ${inv['due_on']}까지'),
                if (inv['paid_on'] != null) KV('입금일', '${inv['paid_on']} ${inv['paid_note'] ?? ''}'),
                if (inv['void_reason'] != null) KV('취소 사유', inv['void_reason']),
                KV('측정', '과금 ${num0(u['billable_households'])}가구 / 연결 ${num0(u['connected_households'])}가구 · 호출 ${num0(u['calls'])}회 (포함 ${num0(u['included_calls'])}회)'),
                KV('비서 도메인', (u['hosts'] as List? ?? const []).join(', ')),
                const Divider(height: 24),
                Table(
                  columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(1.4), 2: FlexColumnWidth(1.4), 3: FlexColumnWidth(1.6)},
                  children: [
                    TableRow(children: [for (final h in ['항목', '수량', '단가', '금액']) Text(h, style: mute)]),
                    for (final l in (inv['lines'] as List).cast<Json>())
                      TableRow(children: [
                        Padding(padding: const EdgeInsets.symmetric(vertical: 4), child: Text(l['label'] as String, style: const TextStyle(fontSize: 13))),
                        Text('${num0(l['quantity'])} ${l['unit']}', style: const TextStyle(fontSize: 13)),
                        Text(won(l['unit_price']), style: const TextStyle(fontSize: 13)),
                        Text(won(l['amount']), textAlign: TextAlign.right, style: const TextStyle(fontSize: 13)),
                      ]),
                  ],
                ),
                const Divider(height: 24),
                KV('공급가액', won(inv['supply'])),
                KV('부가세', won(inv['vat'])),
                KV('합계', Text(won(inv['total']), style: const TextStyle(fontSize: 15, fontWeight: NodType.strong))),
              ],
            ),
          ),
        ),
        actions: [TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기'))],
      );
    },
  );
}

class _PriceSettings extends StatefulWidget {
  const _PriceSettings({super.key, required this.api, required this.d});
  final AdminApi api;
  final Json d;

  @override
  State<_PriceSettings> createState() => _PriceSettingsState();
}

class _PriceSettingsState extends State<_PriceSettings> {
  late final Json values = Map.of(widget.d['settings'] as Json);
  late final spec = [for (final x in widget.d['settings_spec'] as List) x as Json];
  late final controllers = {
    for (final f in spec)
      if (f['type'] == 'int') f['key'] as String: TextEditingController(text: '${values[f['key']]}'),
  };
  late bool free = values['free_period'] == true;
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
    final changed = <String, Object>{};
    String? bad;
    for (final f in spec.where((f) => f['type'] == 'int')) {
      final k = f['key'] as String;
      final n = int.tryParse(controllers[k]!.text.trim().replaceAll(',', ''));
      if (n == null) {
        bad = '${f['label']}에 숫자를 적어 주세요.';
        break;
      }
      if (n != values[k]) changed[k] = n;
    }
    if (free != (values['free_period'] == true)) changed['free_period'] = free;
    final ok = await runAction(context, () async {
      if (bad != null) throw RpcError('INVALID_REQUEST', bad);
      if (changed.isEmpty) throw RpcError('INVALID_REQUEST', '바뀐 값이 없습니다.');
      await widget.api.write('admin.billing.settings.update', {'values': changed, 'reason': reason.text.trim()});
    }, done: '요금 설정을 저장했습니다. 확정한 청구서는 그대로예요');
    if (ok) reason.clear();
  }

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(color: context.nod.mute, fontSize: 12, height: 1.4);
    return guarded(
      widget.api,
      'policy_admin',
      (ok) => Section(
        title: '요금 설정',
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SwitchListTile(
              key: const Key('billing-free'),
              contentPadding: EdgeInsets.zero,
              value: free,
              onChanged: ok ? (v) => setState(() => free = v) : null,
              title: const Text('무료 기간', style: TextStyle(fontSize: 14)),
              subtitle: Text('켜 두면 사용량만 재고 청구는 0원이에요. 청구서에는 "정상 요금이면 얼마"가 같이 보여요.', style: mute),
            ),
            const SizedBox(height: 8),
            for (final f in spec.where((f) => f['type'] == 'int'))
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Row(children: [
                  SizedBox(width: 220, child: Text(f['label'] as String, style: const TextStyle(fontSize: 14))),
                  SizedBox(
                    width: 140,
                    child: TextField(
                      key: Key('billing-${f['key']}'),
                      enabled: ok,
                      controller: controllers[f['key']],
                      keyboardType: TextInputType.number,
                      textAlign: TextAlign.right,
                      decoration: const InputDecoration(isDense: true),
                    ),
                  ),
                ]),
              ),
            Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
              SizedBox(
                width: 420,
                child: TextField(
                  key: const Key('billing-reason'),
                  enabled: ok,
                  controller: reason,
                  decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
                ),
              ),
              FilledButton(key: const Key('billing-save'), onPressed: ok ? _save : null, child: const Text('저장')),
            ]),
          ],
        ),
      ),
    );
  }
}
