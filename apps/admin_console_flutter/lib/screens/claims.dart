import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// Claim 심사: 판매자가 상품에 판매 조건을 걸 자격이 있는지 본다 (정책의 claim_review_categories).
class ClaimsPage extends StatelessWidget {
  const ClaimsPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.claim.list', {'status': 'pending'}),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('심사할 Claim 신청이 없습니다.');
        return ListView.separated(
          padding: const EdgeInsets.all(24),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, n) => _ClaimCard(api: api, c: items[n]),
        );
      },
    );
  }
}

class _ClaimCard extends StatelessWidget {
  const _ClaimCard({required this.api, required this.c});
  final AdminApi api;
  final Json c;

  @override
  Widget build(BuildContext context) {
    final s = c['seller'] as Json;
    final p = c['product'] as Json;
    final t = c['terms'] as Json;
    final trust = (s['trust'] as Json?) ?? {};
    final competing = [for (final o in c['competing_offers'] as List) o as Json];
    return Section(
      title: '${s['name']} → ${p['title']}',
      trailing: Pill.status(c['status'] as String),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 32,
            runSpacing: 12,
            children: [
              SizedBox(
                width: 360,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('판매자', style: TextStyle(fontWeight: FontWeight.w600)),
                    KV('ID', s['seller_id']),
                    KV('가입', when(s['joined_at'])),
                    KV('정시 출고율', trust['on_time_ship_rate']),
                    KV('반품률 / 분쟁률', '${trust['return_rate']} / ${trust['dispute_rate']}'),
                    KV('집계 주문', trust['orders_counted']),
                    KV(
                      '제출 서류',
                      Wrap(
                        spacing: 6,
                        runSpacing: 6,
                        children: [for (final doc in c['documents'] as List) Pill.mute('${doc['kind']} · ${doc['ref']}')],
                      ),
                    ),
                  ],
                ),
              ),
              SizedBox(
                width: 360,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text('신청한 판매 조건', style: TextStyle(fontWeight: FontWeight.w600)),
                    KV('상품', '${p['product_id']} · ${p['category']}'),
                    KV('GTIN', (p['gtins'] as List).join(', ')),
                    KV('가격 / 배송비', '${won(t['item'])} / ${won(t['shipping'])}'),
                    KV('총액', won(t['total'])),
                    KV('재고', '${t['stock']}개'),
                    KV('도착', '${(t['ship_days'] as List)[0]}~${(t['ship_days'] as List)[1]}일'),
                    KV('신청 시각', when(c['submitted_at'])),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('지금 걸려 있는 판매 조건', style: TextStyle(fontWeight: FontWeight.w600)),
          const SizedBox(height: 4),
          if (competing.isEmpty) Text('없음', style: TextStyle(color: context.nod.mute)),
          for (final o in competing)
            Text(
              '${o['fulfillment_type'] == 'proxy' ? '역주문(게이트웨이)' : (o['seller'] as Json)['name']} · '
              '총액 ${won((o['price'] as Json)['total'])} · ${(o['stock'] as Json)['status']}',
              style: const TextStyle(fontSize: 13),
            ),
          const SizedBox(height: 16),
          guarded(
            api,
            'reviewer',
            (ok) => Row(
              children: [
                FilledButton.icon(
                  onPressed: !ok
                      ? null
                      : () async {
                          final note = await askReason(context, title: '승인 메모', hint: '확인한 서류 등 (선택)', required: false, action: '승인');
                          if (note == null || !context.mounted) return;
                          await runAction(
                            context,
                            () => api.write('admin.claim.decide', {
                              'claim_id': c['claim_id'],
                              'approve': true,
                              if (note.isNotEmpty) 'note': note,
                            }),
                            done: '승인했습니다. 판매가 시작되고 최초 등록자에게 Claim 보너스가 적립됩니다.',
                          );
                        },
                  icon: const Icon(Icons.check),
                  label: const Text('승인 (판매 시작)'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: !ok
                      ? null
                      : () async {
                          final note = await askReason(context, title: '거절 사유', action: '거절');
                          if (note == null || !context.mounted) return;
                          await runAction(
                            context,
                            () => api.write('admin.claim.decide', {'claim_id': c['claim_id'], 'approve': false, 'note': note}),
                            done: '거절했습니다',
                          );
                        },
                  child: const Text('거절'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
