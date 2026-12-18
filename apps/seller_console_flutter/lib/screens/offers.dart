import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart' show tr;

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
        title: Text(tr('재고 수정')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(tr('지금 AI 비서들이 잡아 둔 수량 {0}개보다 적게 할 수 없습니다.', [o['reserved']])),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('전체 재고 (개)')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('취소'))),
          FilledButton(onPressed: () => Navigator.pop(context, int.tryParse(c.text.trim())), child: Text(tr('저장'))),
        ],
      ),
    );
    if (v == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('seller.offer.setStock', {'offer_id': (o['offer'] as Json)['offer_id'], 'stock': v}),
      done: tr('재고를 바꿨습니다'),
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
        if (offers.isEmpty && claims.isEmpty) return EmptyState(tr('아직 건 판매 조건이 없습니다. "상품 걸기"에서 바코드로 찾아 시작하세요.'));
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            for (final o in offers) ...[_offerCard(context, o), const SizedBox(height: 12)],
            if (claims.isNotEmpty) ...[
              const SizedBox(height: 8),
              Text(tr('심사 신청'), style: TextStyle(fontWeight: FontWeight.w600)),
              const SizedBox(height: 8),
              for (final c in claims)
                Card(
                  child: ListTile(
                    title: Text('${c['product_title']}'),
                    subtitle: Text(
                      tr('{0} · 재고 {1}개 · {2}{3}', [won((c['terms'] as Json)['item']), (c['terms'] as Json)['stock'], when(c['submitted_at']), c['note'] == null ? '' : tr('\n운영팀: {0}', [c['note']])]),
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
      title: '${o['product_title']}',
      trailing: Pill.status(status),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV(tr('바코드'), o['gtin']),
          KV(tr('가격 / 배송비'), tr('{0} / {1} (총액 {2})', [won(price['item']), won(price['shipping']), won(price['total'])])),
          KV(tr('재고'), tr('전체 {0} · 비서가 잡아 둠 {1} · 살 수 있음 {2} · 팔림 {3}', [o['stock_total'], o['reserved'], stock['available_quantity'] ?? '-', o['sold']])),
          KV(tr('도착'), tr('{0}~{1}일', [(o['ship_days'] as List)[0], (o['ship_days'] as List)[1]])),
          if (offer['sponsored'] == true) KV(tr('광고'), tr('켜짐 (검색 결과와 분리되어 광고로 표시됨)')),
          if (status == 'suspended') KV(tr('운영팀'), tr('판매가 중지되었습니다. 운영팀에 문의하세요.')),
          const SizedBox(height: 10),
          if (status != 'suspended')
            Wrap(
              spacing: 8,
              children: [
                OutlinedButton(onPressed: api.suspended ? null : () => _stock(context, o), child: Text(tr('재고 수정'))),
                OutlinedButton(
                  onPressed: api.suspended
                      ? null
                      : () => runAction(
                          context,
                          () => api.write('seller.offer.setStatus', {
                            'offer_id': offer['offer_id'],
                            'status': status == 'active' ? 'paused' : 'active',
                          }),
                          done: status == 'active' ? tr('판매를 잠시 멈췄습니다') : tr('판매를 다시 시작했습니다'),
                        ),
                  child: Text(status == 'active' ? tr('잠시 멈춤') : tr('다시 판매')),
                ),
              ],
            ),
        ],
      ),
    );
  }
}
