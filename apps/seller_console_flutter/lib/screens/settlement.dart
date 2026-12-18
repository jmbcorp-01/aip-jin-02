import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart' show tr;

import '../api/seller_api.dart';
import '../ui/kit.dart';

Map<String, String> get feeLabels => {'platform_fee': tr('플랫폼 수수료'), 'payment_fee': tr('결제 수수료'), 'reward_fund': tr('리워드 적립')};

/// 정산: 구매 확정된 주문은 홀드 때의 정책 버전으로 수수료를 빼고 정산된다.
class SettlementPage extends StatelessWidget {
  const SettlementPage({super.key, required this.api});
  final SellerApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('seller.settlement.list'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Section(
              title: tr('정산 받은 금액'),
              child: Text(won(d['total_payout']), style: const TextStyle(fontSize: 30, fontWeight: FontWeight.w600)),
            ),
            const SizedBox(height: 12),
            if (items.isEmpty) EmptyState(tr('아직 정산된 주문이 없습니다.')),
            for (final i in items) ...[
              Section(
                title: '${i['product_title']}',
                trailing: Text(won(i['payout']), style: const TextStyle(fontWeight: FontWeight.w600)),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    KV(tr('주문'), tr('{0} · 정산 {1}', [i['order_id'], when(i['settled_at'])])),
                    KV(tr('결제 총액'), won(i['gross'])),
                    for (final f in (i['fees'] as Json).entries) KV(feeLabels[f.key] ?? f.key, '- ${won(f.value)}'),
                    KV(tr('정책 버전'), i['fee_policy_version']),
                  ],
                ),
              ),
              const SizedBox(height: 12),
            ],
          ],
        );
      },
    );
  }
}
