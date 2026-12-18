import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';

/// 비서의 구매 확인 요청 하나에 답하는 화면
class ConfirmPage extends StatelessWidget {
  const ConfirmPage({super.key, required this.confirmation});
  final Json confirmation;

  Future<void> _answer(BuildContext context, bool approve) async {
    final r = await run(context, () => gateway.confirmationRespond(
          confirmationId: confirmation['confirmation_id'] as String,
          approve: approve,
          idempotencyKey: newIdempotencyKey(),
        ));
    if (r != null && context.mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: tr('사도 될까요?'),
      subtitle: tr('정해 둔 한도를 넘거나 처음 보는 판매처라 비서가 물어봐요.'),
      decision: true,
      primaryLabel: tr('사도 돼요'),
      onPrimary: () => _answer(context, true),
      secondaryLabel: tr('안 살래요'),
      onSecondary: () => _answer(context, false),
      child: ListView(children: [
        Text(confirmation['product_title'] as String? ?? '', style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text(won(confirmation['amount']['amount'] as int), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w600, fontFeatures: NodType.tabular)),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: context.nod.fill, borderRadius: BorderRadius.circular(4)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('비서가 쓴 메모'), style: TextStyle(color: context.nod.mute, fontSize: 13, fontWeight: FontWeight.w600)),
            const SizedBox(height: 4),
            Text(confirmation['message'] as String? ?? '', style: TextStyle(color: context.nod.ink, fontSize: 16)),
          ]),
        ),
      ]),
    );
  }
}

/// 비서가 확인 없이 살 수 있는 범위
class MandatePage extends StatelessWidget {
  const MandatePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Loaded(load: gateway.mandateGet, builder: (context, d) => _MandateForm(mandate: d['mandate'] as Json)),
    );
  }
}

class _MandateForm extends StatefulWidget {
  const _MandateForm({required this.mandate});
  final Json mandate;
  @override
  State<_MandateForm> createState() => _MandateFormState();
}

class _MandateFormState extends State<_MandateForm> {
  static Map<String, String> get _cats => {'beauty': tr('화장품'), 'health': tr('건강식품'), 'household': tr('생활용품'), 'appliance': tr('소형가전'), 'food': tr('식품')};
  late double perOrder = (widget.mandate['per_order']['amount'] as int).toDouble().clamp(0, 200000);
  late double monthly = (widget.mandate['monthly']['amount'] as int).toDouble().clamp(0, 1000000);

  Future<void> _update({int? perOrder, int? monthly, List<String>? cats, bool? newSeller}) => run(
        context,
        () => gateway.mandateUpdate(
          perOrder: perOrder,
          monthly: monthly,
          allowedCategories: cats,
          firstPurchaseFromSellerRequiresConfirmation: newSeller,
          idempotencyKey: newIdempotencyKey(),
        ),
      );

  @override
  Widget build(BuildContext context) {
    final m = widget.mandate;
    final t = Theme.of(context).textTheme;
    if (m['status'] != 'active') {
      return Padding(
        padding: const EdgeInsets.all(24),
        child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          Text(tr('비서 권한을 끊었어요'), style: t.headlineMedium),
          Expanded(child: BigMessage(icon: Icons.link_off, color: context.nod.fill, lines: [tr('비서는 이제 대신 살 수 없어요.'), tr('다시 켜면 전에 정한 한도로 다시 쓸 수 있어요.')])),
          FilledButton(
            key: const Key('mandate-reenable'),
            onPressed: () => _update(),
            child: Text(tr('다시 켜기')),
          ),
        ]),
      );
    }
    final cats = (m['allowed_categories'] as List).cast<String>();
    return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
      Text(tr('비서 결제 한도'), style: t.headlineMedium),
      const SizedBox(height: 10),
      Text(tr('이 금액까지는 묻지 않고 사요. 넘으면 물어봐요.'), style: t.bodyLarge?.copyWith(color: context.nod.mute)),
      const SizedBox(height: 28),
      Text(tr('한 번에 {0}', [won(perOrder)]), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
      Slider(
        value: perOrder,
        max: 200000,
        divisions: 40,
        onChanged: (v) => setState(() => perOrder = v),
        onChangeEnd: (v) => _update(perOrder: v.round()),
      ),
      const SizedBox(height: 12),
      Text(tr('한 달에 {0}', [won(monthly)]), style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
      Slider(
        value: monthly,
        max: 1000000,
        divisions: 100,
        onChanged: (v) => setState(() => monthly = v),
        onChangeEnd: (v) => _update(monthly: v.round()),
      ),
      Text(tr('0원이면 모든 구매를 물어봐요.'), style: TextStyle(color: context.nod.mute)),
      const SizedBox(height: 8),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: Text(tr('더 보기'), style: TextStyle(fontWeight: FontWeight.w600)),
        children: [
          Align(
            alignment: Alignment.centerLeft,
            child: Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in _cats.entries)
                FilterChip(
                  label: Text(e.value),
                  selected: cats.contains(e.key),
                  onSelected: (on) => _update(cats: on ? [...cats, e.key] : cats.where((c) => c != e.key).toList()),
                ),
            ]),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: Text(tr('처음 거래하는 판매처는 항상 묻기')),
            value: m['first_purchase_from_seller_requires_confirmation'] == true,
            onChanged: (v) => _update(newSeller: v),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.nod.red),
            onPressed: () async {
              final ok = await showDialog<bool>(
                context: context,
                builder: (context) => AlertDialog(
                  title: Text(tr('비서 권한을 끊을까요?')),
                  content: Text(tr('비서가 대신 살 수 없게 돼요. 이미 한 주문은 그대로예요. 이 화면에서 다시 켤 수 있어요.')),
                  actions: [
                    TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('취소'))),
                    TextButton(
                      key: const Key('mandate-revoke-confirm'),
                      onPressed: () => Navigator.pop(context, true),
                      child: Text(tr('끊기'), style: TextStyle(color: context.nod.red)),
                    ),
                  ],
                ),
              );
              if (ok == true && context.mounted) await run(context, gateway.mandateRevoke);
            },
            child: Text(tr('비서 권한 끊기')),
          ),
        ],
      ),
    ]);
  }
}

/// 내 정보 > 연결된 AI 비서. Claude·ChatGPT 같은 비서가 "nod.로 로그인"해서 연결한 목록과 연결 끊기
class AgentsPage extends StatelessWidget {
  const AgentsPage({super.key});

  static Map<String, String> get _cats => {'beauty': tr('화장품'), 'health': tr('건강식품'), 'household': tr('생활용품'), 'appliance': tr('소형가전'), 'food': tr('식품')};

  static String ago(int epochSeconds, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000));
    if (d.inMinutes < 1) return tr('방금');
    if (d.inHours < 1) return tr('{0}분 전', [d.inMinutes]);
    if (d.inDays < 1) return tr('{0}시간 전', [d.inHours]);
    if (d.inDays < 30) return tr('{0}일 전', [d.inDays]);
    return tr('{0}달 전', [d.inDays ~/ 30]);
  }

  static String manwon(int v) => v % 10000 == 0 ? tr('{0}만원', [v ~/ 10000]) : won(v);

  Future<void> _revoke(BuildContext context, Json a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('{0} 연결을 끊을까요?', [a['client_name']])),
        content: Text(tr('이 비서는 바로 장바구니·주문을 할 수 없게 돼요. 이미 한 주문은 그대로예요. 다시 쓰려면 비서에서 다시 연결하면 돼요.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('취소'))),
          TextButton(
            key: const Key('agent-revoke-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('연결 끊기'), style: TextStyle(color: context.nod.red)),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await run(context, () => gateway.agentsRevoke(a['grant_id'] as String));
  }

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(fontSize: 14, color: context.nod.mute);
    return Scaffold(
      appBar: AppBar(title: Text(tr('연결된 AI 비서'))),
      body: Loaded(
        load: gateway.agentsList,
        builder: (context, d) {
          final items = (d['items'] as List).cast<Json>();
          return ListView(padding: const EdgeInsets.fromLTRB(16, 8, 16, 32), children: [
            Text(tr('비서가 nod.에서 대신 장을 볼 수 있는 연결이에요. 한도는 연결할 때 정한 만큼만 써요.'), style: mute),
            const SizedBox(height: 20),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text(tr('연결된 비서가 없어요.\nClaude나 ChatGPT에서 nod.를 연결하면 여기에 보여요.'), textAlign: TextAlign.center, style: mute),
              ),
            for (final a in items) ...[
              NodCard(
                key: ValueKey('agent-${a['grant_id']}'),
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Text(a['client_name'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(a['client_host'] as String? ?? '', overflow: TextOverflow.ellipsis, style: mute)),
                  ]),
                  const SizedBox(height: 4),
                  Text(tr('연결 {0} · 마지막 사용 {1}', [ago(a['connected_at'] as int), ago(a['last_used_at'] as int)]), style: mute),
                  const SizedBox(height: 12),
                  _line(context, tr('한 번에'), manwon(a['limits']['per_order'] as int)),
                  _line(context, tr('한 달'), manwon(a['limits']['monthly'] as int)),
                  _line(context, tr('살 수 있는 것'), [for (final c in (a['limits']['categories'] as List)) _cats[c] ?? '$c'].join(', ')),
                  _line(context, tr('이번 달 사용'), tr('{0} · 주문 {1}건', [won(a['spent_this_month'] as int), a['orders']])),
                  const SizedBox(height: 8),
                  _ShareToggle(agent: a),
                  // 앱 테마의 TextButton은 가로를 꽉 채우려 해서(Size.fromHeight) 한 줄에 둘 때 최소 크기를 풀어 준다
                  Row(mainAxisAlignment: MainAxisAlignment.end, children: [
                    TextButton(
                      key: Key('agent-limits-${a['grant_id']}'),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => AgentLimitsPage(agent: a))),
                      child: Text(tr('한도 바꾸기')),
                    ),
                    TextButton(
                      key: Key('agent-revoke-${a['grant_id']}'),
                      style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                      onPressed: () => _revoke(context, a),
                      child: Text(tr('연결 끊기'), style: TextStyle(color: context.nod.red)),
                    ),
                  ]),
                ]),
              ),
              const SizedBox(height: 12),
            ],
            if (items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text(tr('비서는 nod.와 다른 회사예요. 켠 항목만 그 회사에 주고, 끄면 바로 멈춰요. 이미 준 정보는 그 회사의 개인정보처리방침에 따라 보관돼요. 앱 사용 기록·사진·내 동네·휴대폰 번호는 주지 않아요.'),
                    style: mute.copyWith(fontSize: 13)),
              ),
            if (items.isNotEmpty) Text(tr('한도는 "한도 바꾸기"에서 비서마다 바꿀 수 있어요. 한도를 넘거나 처음 보는 판매처면 비서가 앱으로 물어봐요.'), style: mute.copyWith(fontSize: 13)),
          ]);
        },
      ),
    );
  }

  Widget _line(BuildContext context, String k, String v) => Padding(
        padding: const EdgeInsets.symmetric(vertical: 3),
        child: Row(children: [
          SizedBox(width: 96, child: Text(k, style: TextStyle(fontSize: 15, color: context.nod.mute))),
          Expanded(child: Text(v, style: const TextStyle(fontSize: 15, fontFeatures: NodType.tabular))),
        ]),
      );
}


/// 비서에게 주는 정보: 켜고 끄기 (서버가 바꾼 시각을 동의·철회 기록으로 남김)
class _ShareToggle extends StatefulWidget {
  const _ShareToggle({required this.agent});
  final Json agent;
  @override
  State<_ShareToggle> createState() => _ShareToggleState();
}

class _ShareToggleState extends State<_ShareToggle> {
  late final Map<String, bool> _on = {
    for (final k in _items.keys) k: (widget.agent['share']?[k] as bool?) ?? false,
  };

  /// 서버 agent_oauth.SHARE_ITEMS와 같은 항목. 모두 기본 꺼짐(사용자가 직접 켬)
  static Map<String, (String, String)> get _items => {
    'reorder': (tr('내 집 제품과 재구매 주기 주기'), tr('제품 이름, 마지막 구매일, 떨어질 날, 자동 주문 여부 · 떨어질 때 맞춰 주문을 제안하는 데 써요')),
    'reviews': (tr('내가 쓴 사용기 주기'), tr('고른 이유, 아쉬운 점, 바뀌었으면 하는 점, 또 살지 · 내 취향에 맞게 추천하는 데만 써요')),
  };

  Future<void> _set(String k, bool v) async {
    final r = await run(context, () => gateway.agentsShare(widget.agent['grant_id'] as String, {k: v}));
    if (r != null && mounted) setState(() => _on[k] = ((r['share'] as Json)[k] as bool?) ?? v);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: context.nod.line))),
      child: Column(children: [
        for (final e in _items.entries)
          SwitchListTile(
            key: Key(e.key == 'reorder' ? 'agent-share-${widget.agent['grant_id']}' : 'agent-share-${e.key}-${widget.agent['grant_id']}'),
            contentPadding: EdgeInsets.zero,
            value: _on[e.key]!,
            onChanged: (v) => _set(e.key, v),
            title: Text(e.value.$1, style: const TextStyle(fontSize: 15)),
            subtitle: Text(e.value.$2, style: TextStyle(fontSize: 13, color: context.nod.mute)),
          ),
      ]),
    );
  }
}

/// 연결된 비서 하나의 한도 바꾸기. 고를 수 있는 값은 비서를 연결할 때 화면과 같다.
class AgentLimitsPage extends StatefulWidget {
  const AgentLimitsPage({super.key, required this.agent});
  final Json agent;
  @override
  State<AgentLimitsPage> createState() => _AgentLimitsPageState();
}

class _AgentLimitsPageState extends State<AgentLimitsPage> {
  late int perOrder = widget.agent['limits']['per_order'] as int;
  late int monthly = widget.agent['limits']['monthly'] as int;
  late final Set<String> cats = {...(widget.agent['limits']['categories'] as List).cast<String>()};
  bool _saving = false;

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    final r = await run(
      context,
      () => gateway.agentsLimits(widget.agent['grant_id'] as String, perOrder: perOrder, monthly: monthly, categories: cats.toList()),
    );
    if (!mounted) return;
    setState(() => _saving = false);
    if (r != null) {
      showNodToast(context, tr('한도를 바꿨어요. 바로 적용돼요.'));
      Navigator.of(context).pop();
    }
  }

  Widget _choices(String title, List<int> values, int current, ValueChanged<int> pick) => Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            for (final v in values)
              ChoiceChip(label: Text(AgentsPage.manwon(v)), selected: v == current, onSelected: (_) => setState(() => pick(v))),
          ]),
        ],
      );

  @override
  Widget build(BuildContext context) {
    final bad = perOrder > monthly || cats.isEmpty;
    return Scaffold(
      appBar: AppBar(title: Text(tr('{0} 한도', [widget.agent['client_name']]))),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
        Text(tr('이 금액·종류 안에서는 묻지 않고 사요. 넘으면 앱으로 물어봐요.'), style: TextStyle(color: context.nod.mute)),
        const SizedBox(height: 24),
        _choices(tr('한 번에'), agentPerOrderChoices, perOrder, (v) => perOrder = v),
        const SizedBox(height: 20),
        _choices(tr('한 달'), agentMonthlyChoices, monthly, (v) => monthly = v),
        const SizedBox(height: 20),
        Text(tr('살 수 있는 것'), style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
        const SizedBox(height: 8),
        Wrap(spacing: 8, runSpacing: 8, children: [
          for (final e in agentCategoryNames.entries)
            FilterChip(
              label: Text(e.value),
              selected: cats.contains(e.key),
              onSelected: (on) => setState(() => on ? cats.add(e.key) : cats.remove(e.key)),
            ),
        ]),
        if (bad) ...[
          const SizedBox(height: 12),
          Text(cats.isEmpty ? tr('살 수 있는 것을 하나 이상 골라 주세요.') : tr('한 번에 쓸 금액이 한 달 한도보다 클 수 없어요.'),
              style: TextStyle(color: context.nod.red)),
        ],
        const SizedBox(height: 28),
        FilledButton(
          key: const Key('agent-limits-save'),
          onPressed: bad || _saving ? null : _save,
          child: Text(_saving ? tr('저장하는 중') : tr('저장')),
        ),
      ]),
    );
  }
}
