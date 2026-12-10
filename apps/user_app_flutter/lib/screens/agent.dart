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
