import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';

/// 반품: 수락하면 바로 환불(PG 에스크로 환불 지시), 거절하면 사유와 함께 운영팀이 중재한다.
class ReturnsPage extends StatelessWidget {
  const ReturnsPage({super.key, required this.api});
  final SellerApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('seller.order.list', {'status': 'disputed'}),
      builder: (context, d) {
        final orders = [for (final o in d['orders'] as List) o as Json];
        if (orders.isEmpty) return EmptyState(tr('반품 요청이 없습니다.'));
        return ListView.separated(
          padding: const EdgeInsets.all(20),
          itemCount: orders.length,
          separatorBuilder: (_, _) => const SizedBox(height: 12),
          itemBuilder: (context, n) {
            final o = orders[n];
            final order = o['order'] as Json;
            final resp = o['seller_response'] as Json?;
            return Section(
              title: '${o['product_title']} × ${o['quantity']}',
              trailing: Pill.status('disputed'),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KV(tr('요청 사유'), o['return_reason']),
                  KV(tr('결제 총액'), won(order['total'])),
                  KV(tr('주문'), '${order['order_id']} · ${when(order['created_at'])}'),
                  const SizedBox(height: 10),
                  if (resp != null)
                    Text(tr('반품을 거절했습니다 ({0}). 운영팀이 중재 중입니다.', [resp['note']]), style: TextStyle(color: context.nod.mute))
                  else
                    Wrap(
                      spacing: 8,
                      children: [
                        FilledButton(
                          onPressed: api.suspended
                              ? null
                              : () => runAction(
                                  context,
                                  () => api.write('seller.return.respond', {'order_id': order['order_id'], 'accept': true}),
                                  done: tr('반품을 받았습니다. 환불이 진행됩니다.'),
                                ),
                          child: Text(tr('반품 받기 (환불)')),
                        ),
                        OutlinedButton(
                          onPressed: api.suspended
                              ? null
                              : () async {
                                  final why = await askReason(context, title: tr('반품 거절 사유'), hint: tr('운영팀이 중재할 때 봅니다'), action: tr('거절'));
                                  if (why == null || !context.mounted) return;
                                  await runAction(
                                    context,
                                    () => api.write('seller.return.respond', {'order_id': order['order_id'], 'accept': false, 'note': why}),
                                    done: tr('거절했습니다. 운영팀이 중재합니다.'),
                                  );
                                },
                          child: Text(tr('거절')),
                        ),
                      ],
                    ),
                ],
              ),
            );
          },
        );
      },
    );
  }
}
