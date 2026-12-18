import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';

/// 상품 걸기: 상품 → 옵션 항목 → 판매 단위(옵션마다 가격·재고·바코드) → 배송.
///
/// - 옵션 항목은 분류마다 정해져 있다(서버 options.py). 판매자는 값만 넣는다.
/// - AI 초안(사용자 사진·상품명에서 읽은 값)은 점선으로 보이고, 판매자가 확인해야 판매 단위에 들어간다.
///   확인하지 않은 값이 든 줄은 저장하지 않는다 = AI 비서에게 보내지 않는다.
/// - 판매 단위가 1개 이상이고 필수 항목을 채워야 '판매 시작'이 켜진다.
class OfferForm extends StatefulWidget {
  const OfferForm({super.key, required this.api, required this.look});
  final SellerApi api;
  final Json look;

  @override
  State<OfferForm> createState() => _OfferFormState();
}

class _Val {
  _Val(this.value, {this.confirmed = false, this.source = 'seller', this.count = 0});
  final String value;
  bool confirmed;
  final String source;
  final int count;
}

class _Axis {
  _Axis(this.name, {this.required = false, this.unit, this.kind = 'text', this.custom = false});
  final String name;
  final bool required;
  final String? unit;
  final String kind;
  final bool custom;
  final List<_Val> values = [];
}

class _Unit {
  _Unit({String price = '', String stock = '', String gtin = '', this.sell = true, this.offerId})
    : price = TextEditingController(text: price),
      stock = TextEditingController(text: stock),
      gtin = TextEditingController(text: gtin);
  final TextEditingController price, stock, gtin;
  bool sell;
  final String? offerId;
}

typedef _Combo = List<(String, _Val)>;

class _OfferFormState extends State<OfferForm> {
  late final Json product = widget.look['product'] as Json;
  late final Json opt = (widget.look['options'] as Json?) ?? const {};
  late final List<Json> mine = [for (final u in (opt['units'] as List?) ?? const []) u as Json];
  late final Json? claim = widget.look['pending_claim'] as Json?;
  final axes = <_Axis>[];
  final units = <String, _Unit>{};
  final bulkPrice = TextEditingController();
  final bulkStock = TextEditingController();
  late final TextEditingController shipping;
  late final TextEditingController early;
  late final TextEditingController late_;
  String? result;

  @override
  void initState() {
    super.initState();
    final first = mine.isEmpty ? null : mine.first;
    shipping = TextEditingController(text: '${first?['shipping'] ?? 0}');
    early = TextEditingController(text: '${(first?['ship_days'] as List?)?[0] ?? 1}');
    late_ = TextEditingController(text: '${(first?['ship_days'] as List?)?[1] ?? 2}');
    final tmpl = (opt['template'] as Json?)?['axes'] as List? ?? const [];
    for (final a in tmpl) {
      final m = a as Json;
      axes.add(_Axis(m['name'] as String, required: m['required'] == true, unit: m['unit'] as String?, kind: '${m['kind']}'));
    }
    // 이미 파는 판매 단위의 값은 확인된 값
    for (final u in mine) {
      for (final o in u['options'] as List) {
        final ax = _axisFor(o['name'] as String);
        _add(ax, o['value'] as String, confirmed: true);
      }
    }
    // AI 초안: 확인 전(점선)
    final draft = (opt['values'] as Json?) ?? const {};
    for (final e in draft.entries) {
      final ax = _axisFor(e.key);
      for (final v in e.value as List) {
        final m = v as Json;
        if (ax.values.any((x) => x.value == m['value'])) continue;
        ax.values.add(_Val(m['value'] as String, source: '${m['source']}', count: (m['count'] as num?)?.toInt() ?? 0));
      }
    }
    for (final u in mine) {
      final key = _keyOf([for (final o in u['options'] as List) ('${o['name']}', '${o['value']}')]);
      units[key] = _Unit(
        price: '${u['item_price']}',
        stock: '${u['stock_total']}',
        gtin: '${u['gtin'] ?? ''}',
        sell: u['status'] == 'active',
        offerId: u['offer_id'] as String?,
      );
    }
  }

  _Axis _axisFor(String name) {
    for (final a in axes) {
      if (a.name == name) return a;
    }
    final a = _Axis(name, custom: true);
    axes.add(a);
    return a;
  }

  void _add(_Axis a, String v, {bool confirmed = true}) {
    final t = v.trim();
    if (t.isEmpty) return;
    final have = a.values.where((x) => x.value == t);
    if (have.isNotEmpty) {
      have.first.confirmed = have.first.confirmed || confirmed;
      return;
    }
    a.values.add(_Val(t, confirmed: confirmed));
  }

  static String _keyOf(List<(String, String)> opts) => [for (final (n, v) in opts) '$n=$v'].join('|');

  /// 값이 있는 항목들의 모든 조합. 항목 순서는 분류 표 순서.
  List<_Combo> get combos {
    final used = [for (final a in axes) if (a.values.isNotEmpty) a];
    var out = <_Combo>[[]];
    for (final a in used) {
      out = [
        for (final c in out)
          for (final v in a.values) [...c, (a.name, v)],
      ];
      if (out.length > 200) return out.take(200).toList();
    }
    return used.isEmpty ? [] : out;
  }

  String _label(_Combo c) => c.isEmpty ? '단일' : c.map((e) => e.$2.value).join(' · ');
  String _key(_Combo c) => _keyOf([for (final (n, v) in c) (n, v.value)]);
  _Unit _unit(_Combo c) => units.putIfAbsent(_key(c), () => _Unit());
  bool _confirmed(_Combo c) => c.every((e) => e.$2.confirmed);

  int? _n(TextEditingController c) => int.tryParse(c.text.replaceAll(',', '').trim());

  List<_Axis> get missingRequired => [
    for (final a in axes)
      if (a.required && !a.values.any((v) => v.confirmed)) a,
  ];

  /// 저장할 판매 단위: 판매 체크 + 모든 값 확인됨
  List<_Combo> get selling => [
    for (final c in combos)
      if (_unit(c).sell && _confirmed(c)) c,
  ];

  int get unconfirmedInSelected => combos.where((c) => _unit(c).sell && !_confirmed(c)).length;

  Future<void> _addValue(_Axis a) async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${a.name} 값 추가'),
        content: TextField(
          key: const Key('opt-value-input'),
          controller: c,
          autofocus: true,
          decoration: InputDecoration(labelText: a.unit == null ? '값' : '값 (예: 3${a.unit})'),
          onSubmitted: (v) => Navigator.pop(context, v),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('추가')),
        ],
      ),
    );
    if (v != null) setState(() => _add(a, v));
  }

  Future<void> _addAxis() async {
    final c = TextEditingController();
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('항목 추가'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('분류 표에 없는 항목입니다. 판매자 3곳 이상이 쓰면 운영팀이 정식 항목으로 올립니다.'),
            const SizedBox(height: 12),
            TextField(
              controller: c,
              autofocus: true,
              maxLength: 20,
              decoration: const InputDecoration(labelText: '항목 이름 (예: 향)'),
            ),
          ],
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text.trim()), child: const Text('추가')),
        ],
      ),
    );
    if (v != null && v.isNotEmpty) setState(() => _axisFor(v));
  }

  void _fillSelected() {
    final p = bulkPrice.text.trim(), s = bulkStock.text.trim();
    setState(() {
      for (final c in combos) {
        final u = _unit(c);
        if (!u.sell) continue;
        if (p.isNotEmpty) u.price.text = p;
        if (s.isNotEmpty) u.stock.text = s;
      }
    });
  }

  Future<void> _submit() async {
    final days = [_n(early), _n(late_)];
    final ship = _n(shipping);
    if (ship == null || days.any((d) => d == null)) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('배송비와 도착일을 숫자로 넣어 주세요.')));
      return;
    }
    final out = <Json>[];
    for (final c in selling) {
      final u = _unit(c);
      final price = _n(u.price), stock = _n(u.stock);
      if (price == null || price <= 0 || stock == null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text('${_label(c)}: 판매가와 재고를 넣어 주세요.')));
        return;
      }
      out.add({
        'options': {for (final (n, v) in c) n: v.value},
        'item_price': price,
        'stock': stock,
        if (u.gtin.text.trim().isNotEmpty) 'gtin': u.gtin.text.trim(),
      });
    }
    Json? r;
    await runAction(context, () async {
      r = await widget.api.write('seller.offer.saveUnits', {
        'product_id': product['product_id'],
        'units': out,
        'shipping': ship,
        'ship_days': days,
      });
    });
    if (r != null && mounted) {
      setState(
        () => result = switch (r!['result']) {
          'live' => '판매를 시작했습니다. 판매 단위 ${out.length}개가 AI 비서에게 보입니다.',
          'updated' => '판매 단위를 바꿨습니다. 목록에서 뺀 판매 단위는 멈췄고, 이미 비서가 잡아 둔 주문의 가격은 그대로입니다.',
          _ => '심사 분류 상품이라 운영팀이 확인한 뒤 판매 단위 ${out.length}개가 함께 열립니다.',
        },
      );
    }
  }

  // ------------------------------------------------------------------ 그리기

  @override
  Widget build(BuildContext context) {
    final main = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _productSection(context),
        const SizedBox(height: 16),
        if (claim != null)
          Section(title: '판매 조건', child: Text(_claimText()))
        else ...[
          _axesSection(context),
          const SizedBox(height: 16),
          _unitsSection(context),
          const SizedBox(height: 16),
          _shipSection(context),
          const SizedBox(height: 16),
          _bottomBar(context),
          if (result != null) ...[const SizedBox(height: 10), Text(result!, key: const Key('opt-result'))],
        ],
      ],
    );
    final side = _demandPanel(context);
    return LayoutBuilder(
      builder: (context, box) => box.maxWidth >= 1080
          ? Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: main),
                const SizedBox(width: 16),
                SizedBox(width: 340, child: side),
              ],
            )
          : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [main, const SizedBox(height: 16), side]),
    );
  }

  String _claimText() {
    final c = claim!;
    final us = c['units'] as List?;
    final what = us == null
        ? '${won((c['terms'] as Json)['item'])}, 재고 ${(c['terms'] as Json)['stock']}개'
        : '판매 단위 ${us.length}개 (${[for (final u in us) u['label']].join(', ')})';
    return '심사 중인 신청이 있습니다: $what (${when(c['submitted_at'])} 신청). 운영팀 확인을 기다려 주세요.';
  }

  Widget _productSection(BuildContext context) {
    final l = widget.look;
    final d = l['demand'] as Json;
    final m = l['market'] as Json;
    final ratio = d['repurchase_intent_ratio'] as num?;
    final tmpl = opt['template'] as Json?;
    return Section(
      title: product['title'] as String,
      trailing: product['manufacturer_verified'] == true ? Pill.ok('제조사 확인') : null,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('브랜드 / 분류', '${product['brand']} · ${tmpl?['name'] ?? product['category']}'),
          if ('${l['gtin']}'.isNotEmpty) KV('대표 바코드', l['gtin']),
          for (final e in (product['attributes'] as Json).entries)
            KV(e.key, '${e.value['value']}${e.value['unit'] ?? ''}${e.value['verified'] == true ? '' : ' (확인 전)'}'),
          const SizedBox(height: 8),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: context.nod.fill),
            child: Text(
              '이 상품을 실제로 가진 사람 ${d['verified_owners']}명'
              '${ratio == null ? '' : ', 다시 살 의향 ${(ratio * 100).round()}%'}. '
              '${m['proxy_only'] == true
                  ? '아직 가입한 판매자가 없어 게이트웨이가 다른 곳에서 대신 사 주고 있어요.'
                  : m['offers'] == 0
                  ? '아직 파는 곳이 없어요.'
                  : '지금 ${m['offers']}곳이 팔고 있고 가장 싼 총액은 ${won(m['lowest_total'])}입니다.'}',
            ),
          ),
          const SizedBox(height: 6),
          Text('상품 정보는 산 사람들의 등록으로 만들어집니다. 규격·묶음은 아래 옵션에서 나눕니다.', style: TextStyle(fontSize: 12, color: context.nod.mute)),
          if (l['review_required'] == true && mine.isEmpty && claim == null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text('이 분류는 운영팀 심사 뒤 판매가 시작됩니다 (판매업 신고증 등). 판매 단위는 함께 심사합니다.', style: TextStyle(color: context.nod.red)),
            ),
        ],
      ),
    );
  }

  Widget _chip(BuildContext context, _Axis a, _Val v) {
    final p = context.nod;
    final ai = !v.confirmed;
    return InkWell(
      key: Key('chip-${a.name}-${v.value}'),
      onTap: () => setState(() => v.confirmed = true),
      child: Container(
        height: 30,
        padding: const EdgeInsets.symmetric(horizontal: 10),
        decoration: BoxDecoration(
          color: ai ? null : p.fill,
          border: ai ? null : Border.all(color: p.ink.withValues(alpha: 0.35)),
          borderRadius: BorderRadius.circular(NodRadius.sm),
        ),
        foregroundDecoration: ai ? _DashedBorder(p.mute) : null,
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (ai) ...[
              Text('AI', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: p.red)),
              const SizedBox(width: 6),
            ],
            Text(v.value, style: TextStyle(fontSize: 13, color: ai ? p.mute : p.ink)),
            if (!ai) ...[
              const SizedBox(width: 4),
              InkWell(
                key: Key('chip-x-${a.name}-${v.value}'),
                onTap: () => setState(() => a.values.remove(v)),
                child: Icon(Icons.close, size: 14, color: p.mute, semanticLabel: '${v.value} 빼기'),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _axesSection(BuildContext context) {
    final p = context.nod;
    final tmpl = opt['template'] as Json?;
    final req = [for (final a in axes) if (a.required) a.name];
    final anyAi = axes.any((a) => a.values.any((v) => !v.confirmed));
    final photos = (opt['photos_read'] as num?)?.toInt() ?? 0;
    return Section(
      title: '옵션 항목 · ${tmpl?['name'] ?? '분류'} 기준${req.isEmpty ? '' : ': ${req.join(', ')} 필수'}',
      trailing: Wrap(
        spacing: 8,
        children: [
          OutlinedButton(
            key: const Key('opt-confirm-all'),
            onPressed: anyAi
                ? () => setState(() {
                    for (final a in axes) {
                      for (final v in a.values) {
                        v.confirmed = true;
                      }
                    }
                  })
                : null,
            child: const Text('AI 초안 모두 확인'),
          ),
          OutlinedButton(key: const Key('opt-add-axis'), onPressed: _addAxis, child: const Text('항목 추가')),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (anyAi)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(border: Border.all(color: p.line)),
              child: Text(
                '점선에 AI 표시가 붙은 값은 ${photos > 0 ? '사용자 사진 $photos장과 ' : ''}상품명에서 읽은 초안입니다. 눌러서 확인하기 전에는 AI 비서에게 보내지 않습니다.',
                style: TextStyle(fontSize: 12, color: p.mute),
              ),
            ),
          const SizedBox(height: 4),
          for (final a in axes)
            Container(
              padding: const EdgeInsets.symmetric(vertical: 8),
              decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(
                    width: 110,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(a.name, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
                    ),
                  ),
                  SizedBox(
                    width: 90,
                    child: Padding(
                      padding: const EdgeInsets.only(top: 6),
                      child: Text(
                        '${a.required ? '필수' : a.custom ? '추가 항목' : '선택'}${a.unit == null ? '' : ' · ${a.unit}'}',
                        style: TextStyle(fontSize: 12, color: a.required && !a.values.any((v) => v.confirmed) ? p.red : p.mute),
                      ),
                    ),
                  ),
                  Expanded(
                    child: Wrap(
                      spacing: 6,
                      runSpacing: 6,
                      children: [
                        for (final v in a.values) _chip(context, a, v),
                        SizedBox(
                          height: 30,
                          child: OutlinedButton(
                            key: Key('opt-add-${a.name}'),
                            onPressed: () => _addValue(a),
                            style: OutlinedButton.styleFrom(padding: const EdgeInsets.symmetric(horizontal: 10), minimumSize: const Size(0, 30)),
                            child: const Text('+ 값'),
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  Widget _unitsSection(BuildContext context) {
    final p = context.nod;
    final cs = combos;
    final pausedOld = mine.where((u) => u['status'] == 'active' && !selling.any((c) => _key(c) == _keyOf([for (final o in u['options'] as List) ('${o['name']}', '${o['value']}')]))).length;
    Widget cell(double w, Widget child) => SizedBox(width: w, child: child);
    Widget head(String t, double w) => cell(w, Text(t, style: TextStyle(fontSize: 12, color: p.mute)));
    InputDecoration dense([String? hint]) => InputDecoration(isDense: true, hintText: hint, contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10));
    return Section(
      title: '판매 단위 · 조합 ${cs.length}개 중 ${selling.length}개 판매',
      trailing: Wrap(
        spacing: 8,
        crossAxisAlignment: WrapCrossAlignment.center,
        children: [
          SizedBox(width: 110, child: TextField(key: const Key('bulk-price'), controller: bulkPrice, keyboardType: TextInputType.number, decoration: dense('판매가 한 번에'))),
          SizedBox(width: 100, child: TextField(key: const Key('bulk-stock'), controller: bulkStock, keyboardType: TextInputType.number, decoration: dense('재고 한 번에'))),
          OutlinedButton(key: const Key('bulk-fill'), onPressed: _fillSelected, child: const Text('선택한 줄에 넣기')),
        ],
      ),
      child: cs.isEmpty
          ? Text('옵션 항목에 값을 넣으면 판매 단위가 생깁니다.', style: TextStyle(color: p.mute))
          : SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: ConstrainedBox(
                constraints: const BoxConstraints(minWidth: 760),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(vertical: 8),
                      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                      child: Row(
                        children: [
                          head('판매', 56),
                          head('옵션', 170),
                          head('판매가 (원)', 130),
                          const SizedBox(width: 8),
                          head('재고', 100),
                          const SizedBox(width: 8),
                          head('바코드 (선택)', 170),
                          const SizedBox(width: 12),
                          head('상태', 150),
                        ],
                      ),
                    ),
                    for (final c in cs) _unitRow(context, c, cell, dense),
                    if (cs.length >= 200)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('조합이 너무 많아 앞의 200개만 보입니다. 값을 줄여 주세요.', style: TextStyle(color: p.red, fontSize: 12)),
                      ),
                    if (pausedOld > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text('지금 파는 판매 단위 $pausedOld개가 목록에서 빠져 저장하면 멈춥니다.', style: TextStyle(color: p.red, fontSize: 12)),
                      ),
                  ],
                ),
              ),
            ),
    );
  }

  Widget _unitRow(BuildContext context, _Combo c, Widget Function(double, Widget) cell, InputDecoration Function([String?]) dense) {
    final p = context.nod;
    final u = _unit(c);
    final ok = _confirmed(c);
    final label = _label(c);
    final pending = [for (final e in c) if (!e.$2.confirmed) "'${e.$2.value}'"];
    final (status, color) = !u.sell
        ? ('안 팖', p.mute)
        : !ok
        ? ('${pending.join(', ')} 확인 필요', p.red)
        : (_n(u.price) ?? 0) <= 0 || _n(u.stock) == null
        ? ('판매가·재고 넣기', p.red)
        : ('판매 가능', p.ink);
    return Container(
      key: Key('unit-$label'),
      padding: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
      child: Row(
        children: [
          cell(56, Checkbox(value: u.sell, onChanged: (v) => setState(() => u.sell = v ?? false))),
          cell(
            170,
            Row(
              children: [
                Flexible(child: Text(label, style: TextStyle(color: u.sell ? p.ink : p.mute))),
                if (!ok) ...[const SizedBox(width: 6), Text('AI', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700, color: p.red))],
              ],
            ),
          ),
          cell(130, u.sell ? TextField(key: Key('price-$label'), controller: u.price, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: dense()) : const Text('-')),
          const SizedBox(width: 8),
          cell(100, u.sell ? TextField(key: Key('stock-$label'), controller: u.stock, keyboardType: TextInputType.number, onChanged: (_) => setState(() {}), decoration: dense()) : const Text('-')),
          const SizedBox(width: 8),
          cell(
            170,
            u.sell
                ? (u.gtin.text == '${widget.look['gtin']}' && u.gtin.text.isNotEmpty
                      ? Text('${u.gtin.text} 대표', style: const TextStyle(fontSize: 13))
                      : TextField(key: Key('gtin-$label'), controller: u.gtin, keyboardType: TextInputType.number, decoration: dense('없으면 비워 두기')))
                : const Text('-'),
          ),
          const SizedBox(width: 12),
          cell(150, Text(status, style: TextStyle(color: color, fontSize: 13))),
        ],
      ),
    );
  }

  Widget _shipSection(BuildContext context) => Section(
    title: '배송 · 모든 판매 단위 공통',
    child: Wrap(
      spacing: 12,
      runSpacing: 12,
      children: [
        for (final (c, l) in [(shipping, '배송비 (원)'), (early, '도착 빠르면 (일)'), (late_, '도착 늦으면 (일)')])
          SizedBox(
            width: 160,
            child: TextField(controller: c, keyboardType: TextInputType.number, decoration: InputDecoration(labelText: l)),
          ),
      ],
    ),
  );

  Widget _bottomBar(BuildContext context) {
    final p = context.nod;
    final miss = missingRequired;
    final n = selling.length;
    final ai = unconfirmedInSelected;
    final can = miss.isEmpty && n > 0 && !widget.api.suspended;
    Widget item(bool good, String t) => Text('${good ? '✓ ' : ''}$t', style: TextStyle(fontSize: 13, color: good ? p.ink : p.red));
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(border: Border.all(color: p.line), color: p.fill),
      child: Wrap(
        alignment: WrapAlignment.spaceBetween,
        crossAxisAlignment: WrapCrossAlignment.center,
        runSpacing: 10,
        spacing: 16,
        children: [
          Wrap(
            spacing: 18,
            runSpacing: 4,
            children: [
              item(miss.isEmpty, miss.isEmpty ? '필수 항목 채움' : '필수 항목 비어 있음: ${miss.map((a) => a.name).join(', ')}'),
              item(n > 0, '판매 단위 $n개 (1개 이상)'),
              if (ai > 0) item(false, 'AI 값 확인 필요 $ai줄 (확인 전엔 빼고 저장)'),
            ],
          ),
          FilledButton(
            key: const Key('opt-save'),
            onPressed: can ? _submit : null,
            child: Text(mine.isEmpty ? '판매 시작 · 판매 단위 $n개' : '바꾸기 · 판매 단위 $n개'),
          ),
        ],
      ),
    );
  }

  // ------------------------------------------------------------------ 오른쪽: 수요 신호, 비서가 받는 모습

  Widget _demandPanel(BuildContext context) {
    final p = context.nod;
    final d = (opt['demand'] as Json?) ?? const {};
    final values = [for (final v in (d['photo_values'] as List?) ?? const []) v as Json];
    final queries = [for (final q in (d['agent_queries'] as List?) ?? const []) q as Json];
    final top = values.isEmpty ? 1 : values.map((v) => (v['count'] as num).toInt()).reduce(math.max);
    final tip = queries.isNotEmpty
        ? "AI 비서가 '${queries.first['query']}'(으)로 가장 많이 찾았습니다. 이 규격부터 거는 걸 권합니다."
        : values.isNotEmpty
        ? '사진에서 가장 많이 읽힌 규격은 ${values.first['value']}입니다.'
        : null;
    Widget stat(String k, String v, {bool red = false}) => Expanded(
      child: Padding(
        padding: const EdgeInsets.all(10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(k, style: TextStyle(fontSize: 12, color: p.mute)),
            Text(v, style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: red ? p.red : p.ink)),
          ],
        ),
      ),
    );
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Section(
          title: '수요 신호',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                decoration: BoxDecoration(border: Border.all(color: p.line)),
                child: Row(
                  children: [
                    stat('가진 집', '${d['verified_owners'] ?? 0}'),
                    Container(width: 1, height: 56, color: p.line),
                    stat('파는 곳', '${d['sellers'] ?? 0}', red: (d['sellers'] ?? 0) == 0),
                  ],
                ),
              ),
              const SizedBox(height: 12),
              Text('사진에서 읽힌 규격', style: TextStyle(fontSize: 12, color: p.mute)),
              const SizedBox(height: 6),
              if (values.isEmpty) Text('아직 사진에서 읽힌 규격이 없습니다.', style: TextStyle(fontSize: 13, color: p.mute)),
              for (final v in values)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          Expanded(child: Text('${v['value']}', style: const TextStyle(fontSize: 13))),
                          Text('${v['count']}', style: TextStyle(fontSize: 13, color: p.mute)),
                        ],
                      ),
                      const SizedBox(height: 4),
                      LinearProgressIndicator(
                        value: (v['count'] as num) / top,
                        minHeight: 4,
                        color: identical(v, values.first) ? p.ink : p.mute,
                        backgroundColor: p.line,
                      ),
                    ],
                  ),
                ),
              const SizedBox(height: 8),
              Text('AI 비서가 찾은 말 (30일)', style: TextStyle(fontSize: 12, color: p.mute)),
              const SizedBox(height: 4),
              if (queries.isEmpty) Text('최근 30일 기록이 없습니다.', style: TextStyle(fontSize: 13, color: p.mute)),
              for (final q in queries)
                Container(
                  padding: const EdgeInsets.symmetric(vertical: 6),
                  decoration: BoxDecoration(border: Border(bottom: BorderSide(color: p.line))),
                  child: Row(
                    children: [
                      Expanded(child: Text('${q['query']}', style: const TextStyle(fontSize: 13))),
                      Text('${q['count']}회', style: const TextStyle(fontSize: 13)),
                    ],
                  ),
                ),
              if (tip != null) ...[
                const SizedBox(height: 10),
                Container(
                  padding: const EdgeInsets.all(10),
                  decoration: BoxDecoration(border: Border.all(color: p.line)),
                  child: Text(tip, style: const TextStyle(fontSize: 13, height: 1.5)),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 16),
        Section(
          title: 'AI 비서가 받는 모습',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(border: Border.all(color: p.line), color: p.fill),
                child: Text(
                  _preview(),
                  key: const Key('agent-preview'),
                  style: const TextStyle(fontFamily: 'monospace', fontSize: 12, height: 1.55),
                ),
              ),
              const SizedBox(height: 6),
              Text('확인한 값만 이 모양으로 갑니다. 비서는 단위 가격으로 비교해 고객이 고르게 합니다.', style: TextStyle(fontSize: 12, color: p.mute)),
            ],
          ),
        ),
      ],
    );
  }

  String _preview() {
    final rows = selling;
    final names = <String>[
      for (final a in axes)
        if (rows.any((c) => c.any((e) => e.$1 == a.name))) a.name,
    ];
    final b = StringBuffer('상품  ${product['title']}\n');
    if (names.isNotEmpty) b.writeln('옵션  ${names.join(' · ')}');
    b.writeln('판매 단위');
    if (rows.isEmpty) b.writeln('  (아직 없음)');
    for (final c in rows.take(8)) {
      final u = _unit(c);
      final price = _n(u.price);
      final per = price == null ? null : _unitPrice(c, price);
      b.writeln('  ${_label(c)}  ${price == null ? '-' : won(price)}  재고 ${u.stock.text.isEmpty ? '-' : u.stock.text}${per == null ? '' : '  ($per)'}');
    }
    if (rows.length > 8) b.writeln('  … ${rows.length - 8}개 더');
    return b.toString().trimRight();
  }

  /// 서버(options.unit_price)와 같은 계산: 첫 수량 항목 × 묶음 수로 나눈 값
  String? _unitPrice(_Combo c, int price) {
    double? qty;
    String? unit;
    var packs = 1.0;
    for (final (name, v) in c) {
      final m = RegExp(r'^(\d+(?:\.\d+)?)(\D*)$').firstMatch(v.value);
      if (m == null) continue;
      final n = double.parse(m.group(1)!);
      final u = m.group(2)!;
      if (name == '묶음 수') {
        packs *= n;
      } else if (qty == null && u.isNotEmpty && u != 'GB') {
        qty = n;
        unit = u;
      }
    }
    if (qty == null || qty <= 0) return null;
    final total = qty * packs;
    if (unit == 'ml' || unit == 'g') return '100$unit당 ${won((price / (total / 100)).round())}';
    return '1$unit당 ${won((price / total).round())}';
  }
}

/// AI 초안 칩의 점선 테두리
class _DashedBorder extends Decoration {
  const _DashedBorder(this.color);
  final Color color;
  @override
  BoxPainter createBoxPainter([VoidCallback? onChanged]) => _DashedPainter(color);
}

class _DashedPainter extends BoxPainter {
  _DashedPainter(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Offset offset, ImageConfiguration cfg) {
    final s = cfg.size!;
    final paint = Paint()
      ..color = color
      ..strokeWidth = 1;
    void dash(Offset a, Offset b) {
      final len = (b - a).distance;
      final dir = (b - a) / len;
      for (double d = 0; d < len; d += 6) {
        canvas.drawLine(a + dir * d, a + dir * math.min(d + 3, len), paint);
      }
    }

    final r = offset & s;
    dash(r.topLeft, r.topRight);
    dash(r.topRight, r.bottomRight);
    dash(r.bottomRight, r.bottomLeft);
    dash(r.bottomLeft, r.topLeft);
  }
}
