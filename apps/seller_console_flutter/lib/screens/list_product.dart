import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';
import 'offer_options.dart';

/// 상품 걸기: 바코드(GTIN) 또는 이름으로 카탈로그에서 상품을 찾고, 가격·재고·배송만 넣는다. 상품 정보는 고칠 수 없다.
/// 바코드가 없는 제품(사진만으로 등록된 제품)은 이름으로 찾는다.
class ListProductPage extends StatefulWidget {
  const ListProductPage({super.key, required this.api, this.gtin, this.productId});
  final SellerApi api;

  /// 홈의 '판매 시작'에서 넘어오면 바코드를 채우고 바로 찾는다.
  final String? gtin;

  /// 홈의 '제안받은 제품'에서 바코드 없는 제품을 고르면 상품 ID로 바로 연다.
  final String? productId;

  @override
  State<ListProductPage> createState() => _ListProductPageState();
}

class _ListProductPageState extends State<ListProductPage> {
  late final gtin = TextEditingController(text: widget.gtin ?? '');
  final name = TextEditingController();
  Json? found;
  List<Json>? results; // 이름 검색 결과

  @override
  void initState() {
    super.initState();
    if (widget.gtin != null) WidgetsBinding.instance.addPostFrameCallback((_) => _lookup());
    if (widget.productId != null) WidgetsBinding.instance.addPostFrameCallback((_) => _open(widget.productId!));
  }

  Future<void> _run(Future<void> Function() fn) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await fn();
    } on RpcError catch (e) {
      setState(() => error = e.message);
    } finally {
      setState(() => busy = false);
    }
  }

  Future<void> _search() => _run(() async {
    found = null;
    final r = await widget.api.read('seller.catalog.search', {'query': name.text.trim()});
    setState(() => results = [for (final i in r['items'] as List) i as Json]);
  });

  /// 이름 검색에서 고른 상품 (바코드가 없어도 된다)
  Future<void> _open(String productId) => _run(() async {
    final r = await widget.api.read('seller.catalog.lookup', {'product_id': productId});
    setState(() => found = r);
  });

  String? error;
  bool busy = false;

  Future<void> _lookup() async {
    setState(() {
      busy = true;
      error = null;
      found = null;
    });
    try {
      final r = await widget.api.read('seller.catalog.lookup', {'gtin': gtin.text.trim()});
      setState(() => found = r);
    } on RpcError catch (e) {
      setState(() => error = e.message);
    } finally {
      setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Section(
          title: '바코드로 상품 찾기',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: gtin,
                      keyboardType: TextInputType.number,
                      decoration: const InputDecoration(labelText: '바코드 번호 (GTIN 8·12·13·14자리)', hintText: '8801111222233'),
                      onSubmitted: (_) => _lookup(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: busy ? null : _lookup, child: const Text('찾기')),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                '데모 카탈로그: 8801111222233 비타민D(건강식품, 심사), 8802222333344 가습기, 8801234567893 수분 크림',
                style: TextStyle(fontSize: 12, color: context.nod.mute),
              ),
              if (error != null) ...[const SizedBox(height: 8), Text(error!, style: TextStyle(color: context.nod.red))],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Section(
          title: '이름으로 찾기',
          trailing: Text('바코드가 없는 제품도 여기서 찾습니다', style: TextStyle(fontSize: 12, color: context.nod.mute)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('name-query'),
                      controller: name,
                      decoration: const InputDecoration(labelText: '상품명 또는 브랜드 (2자 이상)', hintText: '핫케이크 시럽'),
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(key: const Key('name-search'), onPressed: busy ? null : _search, child: const Text('검색')),
                ],
              ),
              if (results != null && results!.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text('맞는 상품이 없습니다.', style: TextStyle(color: context.nod.mute)),
                ),
              for (final r in results ?? const <Json>[])
                InkWell(
                  key: Key('result-${r['product_id']}'),
                  onTap: () => _open(r['product_id'] as String),
                  child: Container(
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(border: Border(bottom: BorderSide(color: context.nod.line))),
                    child: Row(
                      children: [
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text('${r['title']}'),
                              Text(
                                '${r['brand']} · ${'${r['gtin']}'.isEmpty ? '바코드 없음' : r['gtin']} · 가진 가구 ${r['verified_owners']}',
                                style: TextStyle(color: context.nod.mute, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        if (r['my_offer'] == true) Pill.ok('판매 중'),
                        const SizedBox(width: 8),
                        Icon(Icons.chevron_right, color: context.nod.mute),
                      ],
                    ),
                  ),
                ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        if (found != null && found!['found'] == true) OfferForm(key: ValueKey((found!['product'] as Json)['product_id']), api: widget.api, look: found!),
        if (found != null && found!['found'] == false) RequestForm(key: ValueKey('req${found!['gtin']}'), api: widget.api, look: found!),
      ],
    );
  }
}

class RequestForm extends StatefulWidget {
  const RequestForm({super.key, required this.api, required this.look});
  final SellerApi api;
  final Json look;

  @override
  State<RequestForm> createState() => _RequestFormState();
}

class _RequestFormState extends State<RequestForm> {
  final title = TextEditingController();
  final brand = TextEditingController();
  bool sent = false;

  @override
  Widget build(BuildContext context) {
    final pending = widget.look['product_request_pending'] == true || sent;
    return Section(
      title: '카탈로그에 없는 상품 (${widget.look['gtin']})',
      child: pending
          ? const Text('등록 요청을 받았습니다. 운영팀 검수가 끝나면 이 바코드로 다시 찾아 판매 조건을 거세요.')
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Text(
                  '아직 이 상품을 등록한 사람이 없습니다. 등록을 요청하면 운영팀이 확인한 뒤 카탈로그에 올립니다. '
                  '판매자 요청은 리워드와 보유자 수에 들어가지 않습니다.',
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: title,
                  decoration: const InputDecoration(labelText: '상품명 (용량 포함)'),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: brand,
                  decoration: const InputDecoration(labelText: '브랜드'),
                ),
                const SizedBox(height: 12),
                FilledButton(
                  onPressed: widget.api.suspended
                      ? null
                      : () async {
                          final ok = await runAction(
                            context,
                            () => widget.api.write('seller.product.request', {
                              'gtin': widget.look['gtin'],
                              'title': title.text.trim(),
                              if (brand.text.trim().isNotEmpty) 'brand': brand.text.trim(),
                            }),
                          );
                          if (ok) setState(() => sent = true);
                        },
                  child: const Text('등록 요청'),
                ),
              ],
            ),
    );
  }
}
