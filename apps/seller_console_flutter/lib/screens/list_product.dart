import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';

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
          title: tr('바코드로 상품 찾기'),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: gtin,
                      keyboardType: TextInputType.number,
                      decoration: InputDecoration(labelText: tr('바코드 번호 (GTIN 8·12·13·14자리)'), hintText: '8801111222233'),
                      onSubmitted: (_) => _lookup(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(onPressed: busy ? null : _lookup, child: Text(tr('찾기'))),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                tr('데모 카탈로그: 8801111222233 비타민D(건강식품, 심사), 8802222333344 가습기, 8801234567893 수분 크림'),
                style: TextStyle(fontSize: 12, color: context.nod.mute),
              ),
              if (error != null) ...[const SizedBox(height: 8), Text(error!, style: TextStyle(color: context.nod.red))],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Section(
          title: tr('이름으로 찾기'),
          trailing: Text(tr('바코드가 없는 제품도 여기서 찾습니다'), style: TextStyle(fontSize: 12, color: context.nod.mute)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      key: const Key('name-query'),
                      controller: name,
                      decoration: InputDecoration(labelText: tr('상품명 또는 브랜드 (2자 이상)'), hintText: tr('핫케이크 시럽')),
                      onSubmitted: (_) => _search(),
                    ),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(key: const Key('name-search'), onPressed: busy ? null : _search, child: Text(tr('검색'))),
                ],
              ),
              if (results != null && results!.isEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 10),
                  child: Text(tr('맞는 상품이 없습니다.'), style: TextStyle(color: context.nod.mute)),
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
                                tr('{0} · {1} · 가진 가구 {2}', [r['brand'], '${r['gtin']}'.isEmpty ? tr('바코드 없음') : r['gtin'], r['verified_owners']]),
                                style: TextStyle(color: context.nod.mute, fontSize: 12),
                              ),
                            ],
                          ),
                        ),
                        if (r['my_offer'] == true) Pill.ok(tr('판매 중')),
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

class OfferForm extends StatefulWidget {
  const OfferForm({super.key, required this.api, required this.look});
  final SellerApi api;
  final Json look;

  @override
  State<OfferForm> createState() => _OfferFormState();
}

class _OfferFormState extends State<OfferForm> {
  late final Json? mine = widget.look['my_offer'] as Json?;
  late final Json? price = (mine?['offer'] as Json?)?['price'] as Json?;
  late final item = TextEditingController(text: '${(price?['item'] as Json?)?['amount'] ?? ''}');
  late final shipping = TextEditingController(text: '${(price?['shipping'] as Json?)?['amount'] ?? 0}');
  late final stock = TextEditingController(text: '${mine?['stock_total'] ?? ''}');
  late final early = TextEditingController(text: '${(mine?['ship_days'] as List?)?[0] ?? 1}');
  late final late_ = TextEditingController(text: '${(mine?['ship_days'] as List?)?[1] ?? 2}');
  String? result;

  /// 나라별 통화 (관제에서 '판매 가격'을 켠 나라). 꺼져 있으면 null → 미리 보기를 안 보인다.
  Json? fx;

  @override
  void initState() {
    super.initState();
    item.addListener(() => setState(() {}));
    widget.api.read('seller.fx.view').then((v) {
      if (mounted && v['enabled'] == true && (v['countries'] as Map?)?.isNotEmpty == true) setState(() => fx = v);
    }, onError: (_) {});
  }

  int? _n(TextEditingController c) => int.tryParse(c.text.replaceAll(',', '').trim());

  static Map<String, String> get _countryNames => {
        'US': tr('미국'), 'CN': tr('중국'), 'VN': tr('베트남'), 'TH': tr('태국'), 'MN': tr('몽골'), 'NP': tr('네팔'),
        'ID': tr('인도네시아'), 'PH': tr('필리핀'), 'JP': tr('일본'), 'RU': tr('러시아'),
      };

  /// 해외 구매자에게 보이는 값: 판매가(원) × 오늘 환율 × (1 + 여유). 정산은 늘 원화.
  Widget _fxPreview(BuildContext context) {
    final f = fx!;
    final krw = _n(item) ?? 0;
    final pct = ((f['margin'] as Map?)?['sale_pct'] as num?) ?? 2;
    final mute = TextStyle(fontSize: 12, color: context.nod.mute);
    String local(Map c) {
      num v = krw * (c['per_krw'] as num) * (1 + pct / 100);
      final round = c['round'] as num?;
      if (round != null) v = (v / round).round() * round;
      final s = formatMoney(v, c['currency'] as String, digits: (c['digits'] as num?)?.toInt() ?? 0);
      return round != null ? '≈ $s' : s;
    }
    return Container(
      key: const Key('fx-preview'),
      width: 420,
      margin: const EdgeInsets.only(top: 12),
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
      decoration: BoxDecoration(color: context.nod.fill),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          Expanded(child: Text(tr('해외 구매자에게 보이는 값'), style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700))),
          Text(tr('오늘 환율 + 여유 {0}%', [pct]), style: mute),
        ]),
        const SizedBox(height: 6),
        for (final e in (f['countries'] as Map).entries)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(children: [
              Expanded(child: Text(_countryNames[e.key] ?? '${e.key}', style: const TextStyle(fontSize: 13))),
              Text(local(e.value as Map), style: const TextStyle(fontSize: 13, fontFeatures: [FontFeature.tabularFigures()])),
            ]),
          ),
        const SizedBox(height: 4),
        Text(tr('정산은 어느 나라에서 팔려도 원화로 받아요. 주문 금액은 구매자가 결제하는 순간의 환율로 고정돼요.'), style: mute),
      ]),
    );
  }

  Future<void> _submit() async {
    final values = [_n(item), _n(shipping), _n(stock), _n(early), _n(late_)];
    if (values.any((v) => v == null)) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('숫자를 모두 넣어 주세요.'))));
      return;
    }
    Json? r;
    await runAction(context, () async {
      r = await widget.api.write('seller.offer.upsert', {
        'product_id': (widget.look['product'] as Json)['product_id'],
        'item_price': values[0],
        'shipping': values[1],
        'stock': values[2],
        'ship_days': [values[3], values[4]],
      });
    });
    if (r != null) {
      setState(
        () => result = switch (r!['result']) {
          'live' => tr('판매를 시작했습니다. 이제 AI 비서들이 이 조건으로 살 수 있어요.'),
          'updated' => tr('판매 조건을 바꿨습니다. 이미 비서가 잡아 둔 주문의 가격은 그대로입니다.'),
          _ => tr('심사 카테고리 상품이라 운영팀이 확인한 뒤 판매가 시작됩니다.'),
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l = widget.look;
    final p = l['product'] as Json;
    final d = l['demand'] as Json;
    final m = l['market'] as Json;
    final claim = l['pending_claim'] as Json?;
    final ratio = d['repurchase_intent_ratio'] as num?;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Section(
          title: p['title'] as String,
          trailing: p['manufacturer_verified'] == true ? Pill.ok(tr('제조사 확인')) : null,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KV(tr('브랜드 / 분류'), '${p['brand']} · ${p['category']}'),
              for (final e in (p['attributes'] as Json).entries)
                KV(e.key, '${e.value['value']}${e.value['unit'] ?? ''}${e.value['verified'] == true ? '' : tr(' (확인 전)')}'),
              const SizedBox(height: 8),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: context.nod.fill),
                child: Text(
                  tr('이 상품을 실제로 가진 사람 {0}명{1}. {2}', [d['verified_owners'], ratio == null ? '' : tr(', 다시 살 의향 {0}%', [(ratio * 100).round()]), m['proxy_only'] == true
                      ? tr('아직 가입한 판매자가 없어 게이트웨이가 다른 곳에서 대신 사 주고 있어요.')
                      : m['offers'] == 0
                      ? tr('아직 파는 곳이 없어요.')
                      : tr('지금 {0}곳이 팔고 있고 가장 싼 총액은 {1}입니다.', [m['offers'], won(m['lowest_total'])])]),
                ),
              ),
              const SizedBox(height: 6),
              Text(tr('상품 정보는 산 사람들의 등록으로 만들어집니다. 틀린 값은 운영팀에 알려 주세요.'), style: TextStyle(fontSize: 12, color: context.nod.mute)),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Section(
          title: mine == null ? tr('판매 조건 걸기') : tr('내 판매 조건 바꾸기'),
          trailing: mine == null ? null : Pill.status((mine!['offer'] as Json)['status'] as String),
          child: claim != null
              ? Text(
                  tr('심사 중인 신청이 있습니다: {0}, 재고 {1}개 ({2} 신청). 운영팀 확인을 기다려 주세요.', [won((claim['terms'] as Json)['item']), (claim['terms'] as Json)['stock'], when(claim['submitted_at'])]),
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (l['review_required'] == true && mine == null)
                      Padding(
                        padding: EdgeInsets.only(bottom: 10),
                        child: Text(tr('이 카테고리는 운영팀 심사 뒤 판매가 시작됩니다 (판매업 신고증 등).'), style: TextStyle(color: context.nod.red)),
                      ),
                    Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        _num(item, tr('판매가 (원)')),
                        _num(shipping, tr('배송비 (원)')),
                        _num(stock, tr('재고 (개)')),
                        _num(early, tr('도착 빠르면 (일)')),
                        _num(late_, tr('도착 늦으면 (일)')),
                      ],
                    ),
                    if (fx != null) _fxPreview(context),
                    const SizedBox(height: 16),
                    FilledButton(onPressed: widget.api.suspended ? null : _submit, child: Text(mine == null ? tr('이 조건으로 판매하기') : tr('바꾸기'))),
                    if (result != null) ...[const SizedBox(height: 10), Text(result!, style: TextStyle(color: context.nod.ink))],
                  ],
                ),
        ),
      ],
    );
  }

  Widget _num(TextEditingController c, String label) => SizedBox(
    width: 160,
    child: TextField(
      controller: c,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
    ),
  );
}

/// 카탈로그에 없는 상품: 등록을 요청하면 운영팀 검수 후 카탈로그에 올라간다.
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
      title: tr('카탈로그에 없는 상품 ({0})', [widget.look['gtin']]),
      child: pending
          ? Text(tr('등록 요청을 받았습니다. 운영팀 검수가 끝나면 이 바코드로 다시 찾아 판매 조건을 거세요.'))
          : Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  tr('아직 이 상품을 등록한 사람이 없습니다. 등록을 요청하면 운영팀이 확인한 뒤 카탈로그에 올립니다. 판매자 요청은 리워드와 보유자 수에 들어가지 않습니다.'),
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: title,
                  decoration: InputDecoration(labelText: tr('상품명 (용량 포함)')),
                ),
                const SizedBox(height: 8),
                TextField(
                  controller: brand,
                  decoration: InputDecoration(labelText: tr('브랜드')),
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
                  child: Text(tr('등록 요청')),
                ),
              ],
            ),
    );
  }
}
