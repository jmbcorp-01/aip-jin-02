import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 역주문(대행 구매): 가입하지 않은 판매처 상품을 고객이 사면 운영자가 그 판매처에서 직접 사고 기록한다.
/// 판매처 가격 확인과 주문은 사람이 한다 (자동 수집·자동 주문 없음, spec/v0.2/proxy.md).
class ProxyPage extends StatefulWidget {
  const ProxyPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<ProxyPage> createState() => _ProxyPageState();
}

enum _View { toBuy, toShip, stores }

class _ProxyPageState extends State<ProxyPage> {
  _View view = _View.toBuy;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Align(
            alignment: Alignment.centerLeft,
            child: SegmentedButton<_View>(
              segments: const [
                ButtonSegment(value: _View.toBuy, label: Text('구매할 주문')),
                ButtonSegment(value: _View.toShip, label: Text('송장 입력')),
                ButtonSegment(value: _View.stores, label: Text('판매처 · 가입 권유')),
              ],
              selected: {view},
              onSelectionChanged: (s) => setState(() => view = s.first),
            ),
          ),
        ),
        Expanded(
          child: switch (view) {
            _View.toBuy => _Queue(key: const ValueKey('buy'), api: api, status: 'proxy_queued'),
            _View.toShip => _Queue(key: const ValueKey('ship'), api: api, status: 'proxy_purchased'),
            _View.stores => _Stores(api: api),
          },
        ),
      ],
    );
  }
}

class _Queue extends StatelessWidget {
  const _Queue({super.key, required this.api, required this.status});
  final AdminApi api;
  final String status;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.proxy.queue', status == 'proxy_queued' ? const {} : {'status': status}),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) {
          return EmptyState(status == 'proxy_queued' ? '대신 살 주문이 없습니다.' : '송장을 기다리는 주문이 없습니다.');
        }
        return ListView.separated(
          padding: const EdgeInsets.all(24),
          itemCount: items.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, n) => n == 0
              ? Text(
                  status == 'proxy_queued'
                      ? '결제 후 ${d['sla_hours']}시간 안에 판매처에서 직접 주문하세요. 맡은 사람만 구매·취소할 수 있습니다.'
                      : '판매처에서 받은 송장 번호를 넣으면 고객 주문이 배송 중이 됩니다.',
                  style: TextStyle(color: context.nod.mute),
                )
              : _OrderCard(api: api, d: items[n - 1]),
        );
      },
    );
  }
}

class _OrderCard extends StatelessWidget {
  const _OrderCard({required this.api, required this.d});
  final AdminApi api;
  final Json d;

  Json get order => d['order'] as Json;
  String get orderId => order['order_id'] as String;

  Future<void> _assign(BuildContext context) =>
      runAction(context, () => api.write('admin.proxy.assign', {'order_id': orderId}), done: '이 주문을 맡았습니다');

  Future<void> _purchase(BuildContext context) async {
    final r = await showDialog<Json>(
      context: context,
      builder: (_) => _PurchaseDialog(d: d),
    );
    if (r == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.proxy.purchase', {'order_id': orderId, ...r}), done: '구매 기록을 남겼습니다');
  }

  Future<void> _cancel(BuildContext context) async {
    final r = await showDialog<Json>(context: context, builder: (_) => const _CancelDialog());
    if (r == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.proxy.cancel', {'order_id': orderId, ...r}), done: '취소하고 환불을 지시했습니다');
  }

  Future<void> _ship(BuildContext context) async {
    final r = await formDialog(
      context,
      title: '송장 입력',
      action: '배송 시작',
      fields: const [
        FormFieldSpec('carrier', '택배사', initial: 'CJ대한통운'),
        FormFieldSpec('tracking_number', '송장 번호 (숫자 8~20자리)', digits: true),
      ],
    );
    if (r == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.proxy.ship', {'order_id': orderId, ...r}), done: '고객 주문이 배송 중이 됐습니다');
  }

  Future<void> _newSource(BuildContext context) async {
    final r = await formDialog(
      context,
      title: '다른 판매처 가격 적기',
      action: '저장',
      fields: const [
        FormFieldSpec('name', '판매처 이름'),
        FormFieldSpec('url', '판매처 주소', required: false),
        FormFieldSpec('item_price', '상품 가격 (원)', digits: true),
        FormFieldSpec('shipping', '배송비 (원)', digits: true, initial: '0'),
      ],
    );
    if (r == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.proxy.source.upsert', {
        'product_id': order['product_id'],
        'item_price': int.parse(r['item_price'] as String),
        'shipping': int.parse(r['shipping'] as String),
        'store': {'name': r['name'], 'url': r['url'], 'contact': ''},
      }),
      done: '판매처 가격을 저장했습니다',
    );
  }

  @override
  Widget build(BuildContext context) {
    final me = api.operator?['operator_id'];
    final owner = d['assigned_to'] as String?;
    final mine = owner != null && owner == me;
    final queued = order['status'] == 'proxy_queued';
    final p = d['purchase'] as Json?;
    return Section(
      title: '${d['product_title']} × ${d['quantity']} · $orderId',
      trailing: Wrap(spacing: 6, children: [if (d['overdue'] == true) Pill.warn('마감 지남'), Pill.status(order['status'] as String)]),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('고객 결제액', won(order['total'])),
          KV('부담 한도', '${won(d['cost_cap'])}까지 비싸게 사도 됨 (판매자 확보 비용)'),
          KV('결제', when(d['paid_at'])),
          if (queued) KV('구매 마감', when(d['purchase_due'])),
          KV('담당', owner == null ? '아직 없음' : (mine ? '나' : owner)),
          if (p != null) ...[
            KV('구매처', '${p['store_name']} · 주문 ${p['external_order_ref']}'),
            KV('구매 금액', '${won(p['actual_cost'])} (확보 비용 ${won(p['acquisition_cost'])})'),
            KV('영수증', p['receipt_ref']),
          ],
          if (queued) ...[
            const SizedBox(height: 10),
            const Text('구매 후보 (예상 구매비가 싼 순)', style: TextStyle(fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            if ((d['candidates'] as List).isEmpty) const Text('확인된 판매처 가격이 없습니다. 판매처를 찾아 가격을 적어 주세요.'),
            for (final c in d['candidates'] as List) _CandidateRow(c: c as Json),
          ],
          const SizedBox(height: 14),
          guarded(
            api,
            'proxy_ops',
            (ok) => Wrap(
              spacing: 8,
              runSpacing: 8,
              children: queued
                  ? [
                      if (!mine) FilledButton(onPressed: ok && owner == null ? () => _assign(context) : null, child: const Text('맡기')),
                      if (mine) FilledButton(onPressed: () => _purchase(context), child: const Text('구매 기록')),
                      if (mine) OutlinedButton(onPressed: () => _cancel(context), child: const Text('살 수 없음, 취소')),
                      OutlinedButton(onPressed: ok ? () => _newSource(context) : null, child: const Text('다른 판매처 가격 적기')),
                    ]
                  : [FilledButton(onPressed: ok && mine ? () => _ship(context) : null, child: const Text('송장 입력'))],
            ),
          ),
        ],
      ),
    );
  }
}

class _CandidateRow extends StatelessWidget {
  const _CandidateRow({required this.c});
  final Json c;

  @override
  Widget build(BuildContext context) {
    final gap = c['expected_gap'] as int;
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 3),
      child: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          Text(c['store_name'] as String, style: const TextStyle(fontWeight: FontWeight.w600)),
          Text('${won(c['item'])} + 배송 ${won(c['shipping'])} = ${won(c['expected_cost'])}'),
          if (c['within_cap'] != true)
            Pill.warn('한도 초과 ${won(gap)}')
          else if (gap > 0)
            Pill('확보 비용 ${won(gap)}')
          else
            Pill.ok(gap == 0 ? '차액 없음' : '${won(-gap)} 남음'),
          if (c['stale'] == true) Pill.mute('가격 확인 ${when(c['checked_at'])}, 다시 확인'),
        ],
      ),
    );
  }
}

class _PurchaseDialog extends StatefulWidget {
  const _PurchaseDialog({required this.d});
  final Json d;

  @override
  State<_PurchaseDialog> createState() => _PurchaseDialogState();
}

class _PurchaseDialogState extends State<_PurchaseDialog> {
  late final candidates = [for (final c in widget.d['candidates'] as List) c as Json];
  late String? source = candidates.isEmpty ? null : candidates.first['source_id'] as String;
  late final cost = TextEditingController(text: candidates.isEmpty ? '' : '${candidates.first['expected_cost']['amount']}');
  final ref = TextEditingController();
  final receipt = TextEditingController();

  bool get ready => source != null && int.tryParse(cost.text) != null && ref.text.trim().isNotEmpty && receipt.text.trim().isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final total = (widget.d['order'] as Json)['total']['amount'] as int;
    final gap = (int.tryParse(cost.text) ?? total) - total;
    return AlertDialog(
      title: const Text('판매처에서 산 결과'),
      content: SizedBox(
        width: 460,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: source,
              decoration: const InputDecoration(labelText: '구매한 판매처'),
              items: [
                for (final c in candidates)
                  DropdownMenuItem(value: c['source_id'] as String, child: Text('${c['store_name']} · ${won(c['expected_cost'])}')),
              ],
              onChanged: (v) => setState(() {
                source = v;
                final c = candidates.firstWhere((c) => c['source_id'] == v);
                cost.text = '${c['expected_cost']['amount']}';
              }),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: cost,
              keyboardType: TextInputType.number,
              inputFormatters: [FilteringTextInputFormatter.digitsOnly],
              decoration: InputDecoration(
                labelText: '실제로 낸 금액 (배송비 포함, 원)',
                helperText: gap > 0 ? '고객 결제액보다 ${won(gap)} 비쌈 → 판매자 확보 비용' : '고객 결제액 이하',
              ),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: ref,
              decoration: const InputDecoration(labelText: '판매처 주문 번호'),
              onChanged: (_) => setState(() {}),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: receipt,
              decoration: const InputDecoration(labelText: '영수증 (파일 ID 또는 위치)', helperText: '정산·세무 증빙입니다'),
              onChanged: (_) => setState(() {}),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
        FilledButton(
          onPressed: ready
              ? () => Navigator.pop(context, {
                  'source_id': source,
                  'actual_cost': int.parse(cost.text),
                  'external_order_ref': ref.text.trim(),
                  'receipt_ref': receipt.text.trim(),
                })
              : null,
          child: const Text('기록'),
        ),
      ],
    );
  }
}

const cancelReasons = {'out_of_stock': '판매처 품절', 'price_over_cap': '가격이 부담 한도를 넘음', 'store_unreachable': '판매처 주문 불가', 'other': '기타'};

class _CancelDialog extends StatefulWidget {
  const _CancelDialog();
  @override
  State<_CancelDialog> createState() => _CancelDialogState();
}

class _CancelDialogState extends State<_CancelDialog> {
  String code = 'out_of_stock';
  final note = TextEditingController();

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('대행 구매 취소 (고객 환불)'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: code,
            decoration: const InputDecoration(labelText: '이유'),
            items: [for (final e in cancelReasons.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => code = v!),
          ),
          TextField(
            controller: note,
            decoration: const InputDecoration(labelText: '메모 (감사 로그에 남습니다)'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
      FilledButton(
        onPressed: () => Navigator.pop(context, {'reason_code': code, if (note.text.trim().isNotEmpty) 'note': note.text.trim()}),
        child: const Text('취소하고 환불'),
      ),
    ],
  );
}

const leadLabels = {'new': '새 판매처', 'contacted': '연락함', 'onboarding': '입점 진행', 'joined': '가입 완료', 'declined': '거절'};

class _Stores extends StatelessWidget {
  const _Stores({required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.proxy.stores'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('아직 기록한 판매처가 없습니다.');
        return ListView.separated(
          padding: const EdgeInsets.all(24),
          itemCount: items.length + 1,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, n) => n == 0
              ? Text('대신 판 금액이 큰 판매처부터 가입을 권하세요. "우리 사용자 N명이 갖고 있고, M건을 대신 샀다"가 영업 자료입니다.', style: TextStyle(color: context.nod.mute))
              : _StoreCard(api: api, s: items[n - 1]),
        );
      },
    );
  }
}

class _StoreCard extends StatelessWidget {
  const _StoreCard({required this.api, required this.s});
  final AdminApi api;
  final Json s;

  Future<void> _lead(BuildContext context) async {
    final r = await showDialog<Json>(
      context: context,
      builder: (_) => _LeadDialog(s: s),
    );
    if (r == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.proxy.store.update', {'store_id': s['store_id'], ...r}), done: '진행 상황을 저장했습니다');
  }

  Future<void> _recheck(BuildContext context, Json src) async {
    final r = await formDialog(
      context,
      title: '${src['product_title']} 가격 다시 확인',
      action: '저장',
      fields: [
        FormFieldSpec('item_price', '상품 가격 (원)', digits: true, initial: '${src['item']['amount']}'),
        FormFieldSpec('shipping', '배송비 (원)', digits: true, initial: '${src['shipping']['amount']}'),
      ],
      toggle: ('판매 중 (품절이면 끄기)', src['available'] == true),
    );
    if (r == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.proxy.source.upsert', {
        'product_id': src['product_id'],
        'store_id': s['store_id'],
        'item_price': int.parse(r['item_price'] as String),
        'shipping': int.parse(r['shipping'] as String),
        'available': r['toggle'],
      }),
      done: '가격을 저장했습니다',
    );
  }

  @override
  Widget build(BuildContext context) {
    final st = s['stats'] as Json;
    final lead = s['lead_status'] as String;
    return Section(
      title: s['name'] as String,
      trailing: lead == 'joined'
          ? Pill.ok(leadLabels[lead]!)
          : (lead == 'declined' ? Pill.warn(leadLabels[lead]!) : Pill(leadLabels[lead]!)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('대신 판 실적', '${st['proxy_orders']}건 · ${won(st['gmv'])}'),
          KV('판매자 확보 비용', won(st['acquisition_cost'])),
          KV('실수요', '상품 ${st['products']}개 · 보유자 ${st['verified_owners']}명'),
          KV('주소', s['url']),
          KV('연락처', (s['contact'] as String).isEmpty ? '-' : s['contact']),
          if (s['seller_id'] != null) KV('가입 판매자', s['seller_id']),
          if (s['note'] != null) KV('메모', s['note']),
          const SizedBox(height: 8),
          const Text('확인한 가격', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final src in s['sources'] as List)
            Row(
              children: [
                Expanded(
                  child: Text(
                    '${src['product_title']}  ${won(src['item'])} + 배송 ${won(src['shipping'])}'
                    '${src['available'] == true ? '' : ' · 품절'} · ${when(src['checked_at'])} 확인${src['stale'] == true ? ' (오래됨)' : ''}',
                    style: const TextStyle(fontSize: 13),
                  ),
                ),
                guarded(
                  api,
                  'proxy_ops',
                  (ok) => TextButton(onPressed: ok ? () => _recheck(context, src as Json) : null, child: const Text('다시 확인')),
                ),
              ],
            ),
          const SizedBox(height: 8),
          guarded(api, 'proxy_ops', (ok) => OutlinedButton(onPressed: ok ? () => _lead(context) : null, child: const Text('가입 권유 진행'))),
        ],
      ),
    );
  }
}

class _LeadDialog extends StatefulWidget {
  const _LeadDialog({required this.s});
  final Json s;
  @override
  State<_LeadDialog> createState() => _LeadDialogState();
}

class _LeadDialogState extends State<_LeadDialog> {
  late String status = widget.s['lead_status'] as String;
  late final seller = TextEditingController(text: widget.s['seller_id'] as String? ?? '');
  late final note = TextEditingController(text: widget.s['note'] as String? ?? '');

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: Text('${widget.s['name']} 가입 권유'),
    content: SizedBox(
      width: 420,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          DropdownButtonFormField<String>(
            isExpanded: true,
            initialValue: status,
            decoration: const InputDecoration(labelText: '단계'),
            items: [for (final e in leadLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
            onChanged: (v) => setState(() => status = v!),
          ),
          if (status == 'joined')
            TextField(
              controller: seller,
              decoration: const InputDecoration(labelText: '가입한 판매자 ID (slr_...)'),
              onChanged: (_) => setState(() {}),
            ),
          TextField(
            controller: note,
            maxLines: 2,
            decoration: const InputDecoration(labelText: '메모'),
          ),
        ],
      ),
    ),
    actions: [
      TextButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
      FilledButton(
        onPressed: status == 'joined' && seller.text.trim().isEmpty
            ? null
            : () => Navigator.pop(context, {
                'lead_status': status,
                if (status == 'joined') 'seller_id': seller.text.trim(),
                if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
              }),
        child: const Text('저장'),
      ),
    ],
  );
}
