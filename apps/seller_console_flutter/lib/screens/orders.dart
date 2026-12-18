import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart' show tr;

import '../api/seller_api.dart';
import '../ui/kit.dart';

/// 주문·출고: 결제가 끝난 주문에 송장을 넣으면 배송 중이 된다. 배송지 원문은 출고 시스템이 참조로 받아 간다.
class OrdersPage extends StatefulWidget {
  const OrdersPage({super.key, required this.api});
  final SellerApi api;

  @override
  State<OrdersPage> createState() => _OrdersPageState();
}

final statusLabels = {
  'paid': tr('출고 대기'),
  'shipped': tr('배송 중'),
  'delivered': tr('배송 완료'),
  'confirmed': tr('구매 확정'),
  'settled': tr('정산 완료'),
  'disputed': tr('반품 요청'),
  'refunded': tr('환불'),
  'cancelled': tr('취소'),
};

class _OrdersPageState extends State<OrdersPage> {
  String? filter = 'paid';

  Future<void> _ship(Json o) async {
    final carrier = TextEditingController(text: tr('예시택배'));
    final number = TextEditingController();
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('송장 등록')),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextField(
              controller: carrier,
              decoration: InputDecoration(labelText: tr('택배사')),
            ),
            const SizedBox(height: 8),
            TextField(
              controller: number,
              autofocus: true,
              keyboardType: TextInputType.number,
              decoration: InputDecoration(labelText: tr('송장 번호')),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('취소'))),
          FilledButton(onPressed: () => Navigator.pop(context, true), child: Text(tr('등록'))),
        ],
      ),
    );
    if (ok != true || !mounted) return;
    await runAction(
      context,
      () => widget.api.write('seller.order.ship', {
        'order_id': (o['order'] as Json)['order_id'],
        'carrier': carrier.text.trim(),
        'tracking_number': number.text.trim(),
      }),
      done: tr('송장을 등록했습니다. 구매자 앱에 배송 알림이 갑니다.'),
    );
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
          child: Wrap(
            spacing: 8,
            children: [
              for (final f in [('paid', tr('출고 대기')), ('shipped', tr('배송 중')), (null, tr('전체'))])
                ChoiceChip(label: Text(f.$2), selected: filter == f.$1, onSelected: (_) => setState(() => filter = f.$1)),
            ],
          ),
        ),
        Expanded(
          child: Loaded(
            key: ValueKey(filter),
            api: api,
            load: () => api.read('seller.order.list', {'status': ?filter}),
            builder: (context, d) {
              final orders = [for (final o in d['orders'] as List) o as Json];
              if (orders.isEmpty) return EmptyState(tr('해당하는 주문이 없습니다.'));
              return ListView.separated(
                padding: const EdgeInsets.all(20),
                itemCount: orders.length,
                separatorBuilder: (_, _) => const SizedBox(height: 12),
                itemBuilder: (context, n) {
                  final o = orders[n];
                  final order = o['order'] as Json;
                  final st = order['status'] as String;
                  return Section(
                    title: '${o['product_title']} × ${o['quantity']}',
                    trailing: Pill.status(statusLabels[st] ?? st),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        KV(tr('주문'), '${order['order_id']} · ${when(order['created_at'])}'),
                        KV(tr('결제 총액'), won(order['total'])),
                        KV(tr('배송지'), tr('{0} (출고 시스템에서 조회)', [o['ship_to_ref']])),
                        if (o['ship_by'] != null) KV(tr('출고 기한'), o['ship_by']),
                        if (order['tracking'] != null) KV(tr('송장'), '${order['tracking']['carrier']} ${order['tracking']['tracking_number']}'),
                        if (st == 'paid') ...[
                          const SizedBox(height: 10),
                          FilledButton.icon(
                            onPressed: api.suspended ? null : () => _ship(o),
                            icon: const Icon(Icons.local_shipping_outlined),
                            label: Text(tr('송장 등록')),
                          ),
                        ],
                      ],
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }
}
