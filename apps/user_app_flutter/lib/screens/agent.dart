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
      title: '사도 될까요?',
      subtitle: '정해 둔 한도를 넘거나 처음 보는 판매처라 비서가 물어봐요.',
      decision: true,
      primaryLabel: '사도 돼요',
      onPrimary: () => _answer(context, true),
      secondaryLabel: '안 살래요',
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
            Text('비서가 쓴 메모', style: TextStyle(color: context.nod.mute, fontSize: 13, fontWeight: FontWeight.w600)),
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
  static const _cats = {'beauty': '화장품', 'health': '건강식품', 'household': '생활용품', 'appliance': '소형가전', 'food': '식품'};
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
          Text('비서 권한을 끊었어요', style: t.headlineMedium),
          Expanded(child: BigMessage(icon: Icons.link_off, color: context.nod.fill, lines: ['비서는 이제 대신 살 수 없어요.', '다시 쓰려면 비서 앱에서 다시 연결해 주세요.'])),
        ]),
      );
    }
    final cats = (m['allowed_categories'] as List).cast<String>();
    return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
      Text('비서 결제 한도', style: t.headlineMedium),
      const SizedBox(height: 10),
      Text('이 금액까지는 묻지 않고 사요. 넘으면 물어봐요.', style: t.bodyLarge?.copyWith(color: context.nod.mute)),
      const SizedBox(height: 28),
      Text('한 번에 ${won(perOrder)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
      Slider(
        value: perOrder,
        max: 200000,
        divisions: 40,
        onChanged: (v) => setState(() => perOrder = v),
        onChangeEnd: (v) => _update(perOrder: v.round()),
      ),
      const SizedBox(height: 12),
      Text('한 달에 ${won(monthly)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600)),
      Slider(
        value: monthly,
        max: 1000000,
        divisions: 100,
        onChanged: (v) => setState(() => monthly = v),
        onChangeEnd: (v) => _update(monthly: v.round()),
      ),
      Text('0원이면 모든 구매를 물어봐요.', style: TextStyle(color: context.nod.mute)),
      const SizedBox(height: 8),
      ExpansionTile(
        tilePadding: EdgeInsets.zero,
        title: const Text('더 보기', style: TextStyle(fontWeight: FontWeight.w600)),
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
            title: const Text('처음 거래하는 판매처는 항상 묻기'),
            value: m['first_purchase_from_seller_requires_confirmation'] == true,
            onChanged: (v) => _update(newSeller: v),
          ),
          TextButton(
            style: TextButton.styleFrom(foregroundColor: context.nod.red),
            onPressed: () => run(context, gateway.mandateRevoke),
            child: const Text('비서 권한 끊기'),
          ),
        ],
      ),
    ]);
  }
}

/// 내 정보 > 연결된 AI 비서. Claude·ChatGPT 같은 비서가 "nod.로 로그인"해서 연결한 목록과 연결 끊기
class AgentsPage extends StatelessWidget {
  const AgentsPage({super.key});

  static const _cats = {'beauty': '화장품', 'health': '건강식품', 'household': '생활용품', 'appliance': '소형가전', 'food': '식품'};

  static String ago(int epochSeconds, {DateTime? now}) {
    final d = (now ?? DateTime.now()).difference(DateTime.fromMillisecondsSinceEpoch(epochSeconds * 1000));
    if (d.inMinutes < 1) return '방금';
    if (d.inHours < 1) return '${d.inMinutes}분 전';
    if (d.inDays < 1) return '${d.inHours}시간 전';
    if (d.inDays < 30) return '${d.inDays}일 전';
    return '${d.inDays ~/ 30}달 전';
  }

  static String manwon(int v) => v % 10000 == 0 ? '${v ~/ 10000}만원' : won(v);

  Future<void> _revoke(BuildContext context, Json a) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${a['client_name']} 연결을 끊을까요?'),
        content: const Text('이 비서는 바로 장바구니·주문을 할 수 없게 돼요. 이미 한 주문은 그대로예요. 다시 쓰려면 비서에서 다시 연결하면 돼요.'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: const Text('취소')),
          TextButton(
            key: const Key('agent-revoke-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text('연결 끊기', style: TextStyle(color: context.nod.red)),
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
      appBar: AppBar(title: const Text('연결된 AI 비서')),
      body: Loaded(
        load: gateway.agentsList,
        builder: (context, d) {
          final items = (d['items'] as List).cast<Json>();
          return ListView(padding: const EdgeInsets.fromLTRB(20, 8, 20, 32), children: [
            Text('비서가 nod.에서 대신 장을 볼 수 있는 연결이에요. 한도는 연결할 때 정한 만큼만 써요.', style: mute),
            const SizedBox(height: 20),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 32),
                child: Text('연결된 비서가 없어요.\nClaude나 ChatGPT에서 nod.를 연결하면 여기에 보여요.', textAlign: TextAlign.center, style: mute),
              ),
            for (final a in items) ...[
              Container(
                key: ValueKey('agent-${a['grant_id']}'),
                padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
                decoration: BoxDecoration(border: Border.all(color: context.nod.line), borderRadius: BorderRadius.circular(4)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                    Text(a['client_name'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(a['client_host'] as String? ?? '', overflow: TextOverflow.ellipsis, style: mute)),
                  ]),
                  const SizedBox(height: 4),
                  Text('연결 ${ago(a['connected_at'] as int)} · 마지막 사용 ${ago(a['last_used_at'] as int)}', style: mute),
                  const SizedBox(height: 12),
                  _line(context, '한 번에', manwon(a['limits']['per_order'] as int)),
                  _line(context, '한 달', manwon(a['limits']['monthly'] as int)),
                  _line(context, '살 수 있는 것', [for (final c in (a['limits']['categories'] as List)) _cats[c] ?? '$c'].join(', ')),
                  _line(context, '이번 달 사용', '${won(a['spent_this_month'] as int)} · 주문 ${a['orders']}건'),
                  const SizedBox(height: 8),
                  _ShareToggle(agent: a),
                  Align(
                    alignment: Alignment.centerRight,
                    child: TextButton(
                      key: Key('agent-revoke-${a['grant_id']}'),
                      onPressed: () => _revoke(context, a),
                      child: Text('연결 끊기', style: TextStyle(color: context.nod.red)),
                    ),
                  ),
                ]),
              ),
              const SizedBox(height: 12),
            ],
            if (items.isNotEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: Text('비서는 nod.와 다른 회사예요. 켠 항목만 그 회사에 주고, 끄면 바로 멈춰요. '
                    '이미 준 정보는 그 회사의 개인정보처리방침에 따라 보관돼요. 앱 사용 기록·사진·내 동네·휴대폰 번호는 주지 않아요.',
                    style: mute.copyWith(fontSize: 13)),
              ),
            if (items.isNotEmpty) Text('한도를 바꾸려면 연결을 끊고 비서에서 다시 연결하세요.', style: mute.copyWith(fontSize: 13)),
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
  late bool _on = (widget.agent['share']?['reorder'] as bool?) ?? false;

  Future<void> _set(bool v) async {
    final r = await run(context, () => gateway.agentsShare(widget.agent['grant_id'] as String, {'reorder': v}));
    if (r != null && mounted) setState(() => _on = (r['share'] as Json)['reorder'] as bool);
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.only(top: 8),
      decoration: BoxDecoration(border: Border(top: BorderSide(color: context.nod.line))),
      child: SwitchListTile(
        key: Key('agent-share-${widget.agent['grant_id']}'),
        contentPadding: EdgeInsets.zero,
        value: _on,
        onChanged: _set,
        title: const Text('내 집 제품과 재구매 주기 주기', style: TextStyle(fontSize: 15)),
        subtitle: Text('제품 이름, 마지막 구매일, 떨어질 날, 자동 주문 여부 · 떨어질 때 맞춰 주문을 제안하는 데 써요',
            style: TextStyle(fontSize: 13, color: context.nod.mute)),
      ),
    );
  }
}
