import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/seller_api.dart';
import '../nav.dart';
import '../ui/kit.dart';
import 'bulk.dart' show fmt;

/// 판매자 홈: 오늘 할 일이 먼저, 그다음 판매 현황과 정산, 마지막으로 수요가 있는데 아직 안 건 상품.
class HomePage extends StatelessWidget {
  const HomePage({super.key, required this.api, required this.go});
  final SellerApi api;
  final GoTo go;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('seller.home'),
      builder: (context, h) {
        final p = context.nod;
        final todo = h['todo'] as Json;
        final offers = h['offers'] as Json;
        final st = h['settlement'] as Json;
        final low = [for (final o in h['low_stock'] as List) o as Json];
        final demand = [for (final d in h['demand'] as List) d as Json];
        final wide = MediaQuery.sizeOf(context).width >= 800;
        final num = TextStyle(fontSize: 26, fontWeight: FontWeight.w600, color: p.ink, height: 1.1);

        Widget stat(String label, Object value, {String? sub}) => Padding(
          padding: const EdgeInsets.only(right: 32, bottom: 8),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(color: p.mute, fontSize: 13)),
              const SizedBox(height: 4),
              Text('$value', style: num),
              if (sub != null) Text(sub, style: TextStyle(color: p.mute, fontSize: 12)),
            ],
          ),
        );

        final todos = <Widget>[
          _TodoRow(
            label: tr('출고할 주문'),
            hint: todo['ship_due_today'] as int > 0 ? tr('오늘 마감 {0}건', [todo['ship_due_today']]) : tr('마감 전에 송장을 넣어 주세요'),
            count: todo['to_ship'] as int,
            urgent: todo['ship_due_today'] as int > 0,
            onTap: () => go(Area.orders),
          ),
          _TodoRow(
            label: tr('반품 요청'),
            hint: tr('2일 안에 답변 · 답이 없으면 운영팀이 중재'),
            count: todo['returns_waiting'] as int,
            urgent: todo['returns_waiting'] as int > 0,
            onTap: () => go(Area.returns),
          ),
          _TodoRow(
            label: tr('재고 부족'),
            hint: low.isEmpty
                ? tr('3개 이하로 남은 상품 없음')
                : tr('{0} {1}개 남음{2}', [low.first['product_title'], (low.first['stock_total'] as int) - (low.first['reserved'] as int), low.length > 1 ? tr(' 외 {0}개', [low.length - 1]) : '']),
            count: todo['low_stock'] as int,
            urgent: false,
            onTap: () => go(Area.offers),
          ),
        ];

        return ListView(
          padding: EdgeInsets.all(wide ? 24 : 16),
          children: [
            if (((api.seller?['invited_gtins'] as List?)?.isNotEmpty ?? false) ||
                ((api.seller?['invited_product_ids'] as List?)?.isNotEmpty ?? false)) ...[
              _Invited(api: api, go: go),
              const SizedBox(height: 16),
            ],
            Section(
              title: tr('오늘 할 일'),
              child: Column(children: todos),
            ),
            const SizedBox(height: 16),
            Section(
              title: tr('판매 현황'),
              child: Wrap(
                children: [
                  stat(tr('판매 중'), offers['active']),
                  stat(tr('일시 중지'), offers['paused']),
                  stat(tr('심사 중'), offers['pending_review']),
                  stat(tr('이번 주 주문'), h['orders_week']),
                  stat(tr('정산 완료'), won(st['payout']), sub: tr('{0}건 · 수수료 {1}', [st['orders'], won(st['fees'])])),
                ],
              ),
            ),
            const SizedBox(height: 16),
            Section(
              title: tr('수요가 있는 상품'),
              trailing: Text(tr('실제로 가진 사용자가 많은데 아직 안 건 상품'), style: TextStyle(color: p.mute, fontSize: 12)),
              child: Column(
                children: [
                  for (final d in demand)
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 10),
                      decoration: BoxDecoration(
                        border: Border(bottom: BorderSide(color: p.line)),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(d['title'] as String, style: const TextStyle(fontSize: 14)),
                                Text(
                                  tr('{0} · 판매자 {1}곳', ['${d['gtin']}'.isEmpty ? tr('바코드 없음') : d['gtin'], d['sellers']]),
                                  style: TextStyle(color: p.mute, fontSize: 12),
                                ),
                              ],
                            ),
                          ),
                          Text(tr('보유 {0}명', [fmt(d['verified_owners'] as int)]), style: const TextStyle(fontSize: 13)),
                          const SizedBox(width: 16),
                          OutlinedButton(
                            // 바코드 없는 제품(사진만으로 등록)은 상품 ID로 연다
                            onPressed: () => '${d['gtin']}'.isEmpty
                                ? go(Area.list, productId: d['product_id'] as String?)
                                : go(Area.list, gtin: d['gtin'] as String),
                            child: Text(tr('판매 시작')),
                          ),
                        ],
                      ),
                    ),
                ],
              ),
            ),
            if (wide) ...[
              const SizedBox(height: 16),
              Row(
                children: [
                  Text(tr('상품이 많으면 엑셀로 한꺼번에 거세요.'), style: TextStyle(color: p.mute, fontSize: 13)),
                  const SizedBox(width: 8),
                  TextButton(onPressed: () => go(Area.bulk), child: Text(tr('대량 등록'))),
                ],
              ),
            ],
          ],
        );
      },
    );
  }
}

class _TodoRow extends StatelessWidget {
  const _TodoRow({required this.label, required this.hint, required this.count, required this.urgent, required this.onTap});
  final String label;
  final String hint;
  final int count;
  final bool urgent;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 12),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: p.line)),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(label, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                  const SizedBox(height: 2),
                  Text(hint, style: TextStyle(color: urgent ? p.red : p.mute, fontSize: 12)),
                ],
              ),
            ),
            Text(
              '$count',
              style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: count == 0 ? p.faint : (urgent ? p.red : p.ink)),
            ),
            const SizedBox(width: 8),
            Icon(Icons.chevron_right, color: p.mute, size: 20),
          ],
        ),
      ),
    );
  }
}

/// 제안 링크로 가입한 판매자: 제안받은 제품에 가격·재고를 넣는 곳 (가입 4단계).
class _Invited extends StatelessWidget {
  const _Invited({required this.api, required this.go});
  final SellerApi api;
  final GoTo go;

  /// 바코드 제품은 번호로, 바코드 없는 제품(사진만으로 등록)은 상품 ID로 찾는다.
  List<Json> get _targets => [
    for (final g in (api.seller!['invited_gtins'] as List? ?? const [])) <String, dynamic>{'gtin': '$g'},
    for (final id in (api.seller!['invited_product_ids'] as List? ?? const [])) <String, dynamic>{'gtin': '', 'product_id': '$id'},
  ].take(20).toList();

  Future<List<Json>> _load() async {
    return Future.wait([
      for (final t in _targets)
        api
            .read('seller.catalog.lookup', t['product_id'] != null ? {'product_id': t['product_id']} : {'gtin': t['gtin']})
            .then<Json>((r) => {...t, ...r})
            .catchError((_) => t),
    ]);
  }

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return Section(
      key: const Key('home-invited'),
      title: tr('제안받은 제품'),
      trailing: Text(tr('{0} · 가격과 재고를 넣어 주세요', [api.seller?['invite_company'] ?? '']), style: TextStyle(color: p.mute, fontSize: 12)),
      child: FutureBuilder<List<Json>>(
        future: _load(),
        builder: (context, snap) {
          final rows = snap.data ?? _targets;
          return Column(
            children: [
              for (final r in rows)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                  child: Row(
                    children: [
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('${(r['product'] as Json?)?['title'] ?? tr('바코드 {0}', [r['gtin']])}', style: const TextStyle(fontSize: 14)),
                            Text('${r['gtin']}'.isEmpty ? tr('바코드 없는 제품') : '${r['gtin']}', style: TextStyle(color: p.mute, fontSize: 12)),
                          ],
                        ),
                      ),
                      OutlinedButton(
                        onPressed: () => '${r['gtin']}'.isEmpty
                            ? go(Area.list, productId: r['product_id'] as String?)
                            : go(Area.list, gtin: '${r['gtin']}'),
                        child: Text(tr('가격 넣기')),
                      ),
                    ],
                  ),
                ),
            ],
          );
        },
      ),
    );
  }
}
