import 'package:flutter/material.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';

/// 내 판매 조건: 재고 수정, 일시 중지·재개, 심사 중·반려된 신청.
class OffersPage extends StatelessWidget {
  const OffersPage({super.key, required this.api});
  final SellerApi api;

  Future<void> _stock(BuildContext context, Json o) async {
    final c = TextEditingController(text: '${o['stock_total']}');
    final v = await showDialog<int>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('재고 수정'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('지금 AI 비서들이 잡아 둔 수량 ${o['reserved']}개보다 적게 할 수 없습니다.'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: const InputDecoration(labelText: '전체 재고 (개)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text.trim())), child: const Text('저장')),
        ],
      ),
    );
    if (v == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('seller.offer.setStock', {'offer_id': (o['offer'] as Json)['offer_id'], 'stock': v}),
      done: '재고를 바꿨습니다',
    );
  }

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('seller.offer.list'),
      builder: (context, d) {
        final offers = [for (final o in d['offers'] as List) o as Json];
        final claims = [for (final c in d['claims'] as List) c as Json];
        if (offers.isEmpty && claims.isEmpty) return const EmptyState('아직 건 판매 조건이 없습니다. "상품 걸기"에서 바코드로 찾아 시작하세요.');
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final o in offers) ...[_offerCard(context, o), const SizedBox(height: 12)],
            if (claims.isNotEmpty) ...[
              const SizedBox(height: 8),
              const Text('심사 신청', style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              for (final c in claims)
                Card(
                  child: ListTile(
                    title: Text('${c['product_title']}'),
                    subtitle: Text(
                      (c['units'] is List
                          ? '판매 단위 ${(c['units'] as List).length}개 (${[for (final u in c['units'] as List) u['label']].join(', ')})'
                          : '${won((c['terms'] as Json)['item'])} · 재고 ${(c['terms'] as Json)['stock']}개')
                      + ' · ${when(c['submitted_at'])}'
                      '${c['note'] == null ? '' : '\n운영팀: ${c['note']}'}',
                    ),
                    trailing: Pill.status(c['status'] as String),
                  ),
                ),
            ],
          ],
        );
      },
    );
  }

  Widget _offerCard(BuildContext context, Json o) {
    final offer = o['offer'] as Json;
    final price = offer['price'] as Json;
    final stock = offer['stock'] as Json;
    final status = offer['status'] as String;
    return Section(
      title: o['variant_label'] == null ? '${o['product_title']}' : '${o['product_title']} · ${o['variant_label']}',
      trailing: Pill.status(status),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('바코드', o['gtin']),
          KV('가격 / 배송비', '${won(price['item'])} / ${won(price['shipping'])} (총액 ${won(price['total'])})'),
          KV('재고', '전체 ${o['stock_total']} · 비서가 잡아 둠 ${o['reserved']} · 살 수 있음 ${stock['available_quantity'] ?? '-'} · 팔림 ${o['sold']}'),
          KV('도착', '${(o['ship_days'] as List)[0]}~${(o['ship_days'] as List)[1]}일'),
          if (offer['sponsored'] == true) KV('광고', '켜짐 (검색 결과와 분리되어 광고로 표시됨)'),
          if (status == 'suspended') const KV('운영팀', '판매가 중지되었습니다. 운영팀에 문의하세요.'),
          const SizedBox(height: 10),
          if (status != 'suspended')
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(onPressed: api.suspended ? null : () => _stock(context, o), child: const Text('재고 수정')),
                OutlinedButton(
                  onPressed: api.suspended
                      ? null
                      : () => runAction(
                          context,
                          () => api.write('seller.offer.setStatus', {
                            'offer_id': offer['offer_id'],
                            'status': status == 'active' ? 'paused' : 'active',
                          }),
                          done: status == 'active' ? '판매를 잠시 멈췄습니다' : '판매를 다시 시작했습니다',
                        ),
                  child: Text(status == 'active' ? '잠시 멈춤' : '다시 판매'),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
