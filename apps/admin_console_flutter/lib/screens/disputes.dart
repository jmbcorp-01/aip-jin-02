import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 분쟁: 반품·분쟁 신청된 주문을 환불하거나(에스크로 환불 지시) 거절하고 정산한다.
class DisputesPage extends StatelessWidget {
  const DisputesPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.dispute.list'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('진행 중인 분쟁이 없습니다.');
        return ListView.separated(
          padding: const EdgeInsets.all(24),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, n) => _DisputeCard(api: api, d: items[n]),
        );
      },
    );
  }
}

class _DisputeCard extends StatelessWidget {
  const _DisputeCard({required this.api, required this.d});
  final AdminApi api;
  final Json d;

  Future<void> _resolve(BuildContext context, String decision) async {
    final label = decision == 'refund' ? '환불' : '반품 거절 후 정산';
    final why = await askReason(context, title: '$label 사유', action: label);
    if (why == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.dispute.resolve', {'order_id': (d['order'] as Json)['order_id'], 'decision': decision, 'note': why}),
      done: decision == 'refund' ? 'PG 에스크로에 환불을 지시했습니다' : '정산을 진행했습니다',
    );
  }

  @override
  Widget build(BuildContext context) {
    final o = d['order'] as Json;
    return Section(
      title: '${d['product_title']} · ${o['order_id']}',
      trailing: Pill.status(o['status'] as String),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('신청 사유', d['dispute_reason']),
          if (d['seller_response'] != null)
            KV(
              '판매자 응답',
              '${d['seller_response']['accept'] == true ? '수락' : '거절'} · ${d['seller_response']['note']} (${when(d['seller_response']['at'])})',
            ),
          KV('결제 총액', won(o['total'])),
          KV('판매 주체', o['merchant_of_record'] == 'gateway' ? '게이트웨이 (역주문)' : '${(d['seller'] as Json?)?['name'] ?? '판매자'}'),
          KV('에이전트', d['agent_id']),
          KV('송장', o['tracking'] == null ? '-' : '${o['tracking']['carrier']} ${o['tracking']['tracking_number']}'),
          KV('정책 버전', o['fee_policy_version']),
          const SizedBox(height: 8),
          const Text('이력', style: TextStyle(fontWeight: FontWeight.w700)),
          for (final e in o['events'] as List)
            Text('${when(e['at'])}  ${e['status']}${e['note'] == null ? '' : '  ${e['note']}'}', style: const TextStyle(fontSize: 13)),
          const SizedBox(height: 16),
          guarded(
            api,
            'reviewer',
            (ok) => Row(
              children: [
                FilledButton(onPressed: ok ? () => _resolve(context, 'refund') : null, child: const Text('환불')),
                const SizedBox(width: 8),
                OutlinedButton(onPressed: ok ? () => _resolve(context, 'reject') : null, child: const Text('반품 거절, 정산')),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
