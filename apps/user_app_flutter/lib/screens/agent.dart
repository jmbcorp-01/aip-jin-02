import 'package:flutter/material.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';

/// 비서의 구매 확인 요청 하나에 답하는 화면
class ConfirmPage extends StatelessWidget {
  const ConfirmPage({super.key, required this.confirmation});
  final Json confirmation;

  void _answer(BuildContext context, bool approve) {
    gateway.confirmationRespond(confirmationId: confirmation['confirmation_id'] as String, approve: approve, idempotencyKey: newIdempotencyKey());
    Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    final perOrder = gateway.mandateGet()['mandate']['per_order']['amount'] as int;
    return StepPage(
      title: '사도 될까요?',
      subtitle: '한 번에 ${won(perOrder)}을 넘어서 비서가 물어봐요.',
      child: ListView(children: [
        Text(confirmation['product_title'] as String, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700)),
        const SizedBox(height: 4),
        Text(won(confirmation['amount']['amount'] as int), style: const TextStyle(fontSize: 34, fontWeight: FontWeight.w900)),
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(color: Palette.sunPale, borderRadius: BorderRadius.circular(16)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Text('비서가 쓴 메모', style: TextStyle(color: Palette.mute, fontSize: 13, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            Text(confirmation['message'] as String? ?? '', style: const TextStyle(color: Palette.ink, fontSize: 16)),
          ]),
        ),
      ]),
      primaryLabel: '사도 돼요',
      onPrimary: () => _answer(context, true),
      secondaryLabel: '안 살래요',
      onSecondary: () => _answer(context, false),
    );
  }
}

/// 비서가 확인 없이 살 수 있는 범위
class MandatePage extends StatefulWidget {
  const MandatePage({super.key});
  @override
  State<MandatePage> createState() => _MandatePageState();
}

class _MandatePageState extends State<MandatePage> {
  static const _cats = {'beauty': '화장품', 'health': '건강식품', 'household': '생활용품', 'appliance': '소형가전', 'food': '식품'};
  late Json m = gateway.mandateGet()['mandate'] as Json;
  late double perOrder = (m['per_order']['amount'] as int).toDouble();
  late double monthly = (m['monthly']['amount'] as int).toDouble();

  void _update({int? perOrder, int? monthly, List<String>? cats, bool? newSeller}) {
    try {
      final r = gateway.mandateUpdate(
        perOrder: perOrder,
        monthly: monthly,
        allowedCategories: cats,
        firstPurchaseFromSellerRequiresConfirmation: newSeller,
        idempotencyKey: newIdempotencyKey(),
      );
      setState(() => m = r['mandate'] as Json);
    } on RpcError catch (e) {
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (m['status'] != 'active') {
      return StepPage(
        title: '비서 권한을 끊었어요',
        child: const BigMessage(icon: Icons.link_off, color: Palette.sunPale, lines: ['비서는 이제 대신 살 수 없어요.', '다시 쓰려면 비서 앱에서 다시 연결해 주세요.']),
        primaryLabel: '확인',
        onPrimary: () => Navigator.of(context).pop(),
      );
    }
    final cats = (m['allowed_categories'] as List).cast<String>();
    return StepPage(
      title: '비서 결제 한도',
      subtitle: '이 금액까지는 묻지 않고 사요. 넘으면 물어봐요.',
      child: ListView(children: [
        Text('한 번에 ${won(perOrder)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        Slider(
          value: perOrder,
          max: 200000,
          divisions: 40,
          onChanged: (v) => setState(() => perOrder = v),
          onChangeEnd: (v) => _update(perOrder: v.round()),
        ),
        const SizedBox(height: 12),
        Text('한 달에 ${won(monthly)}', style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w800)),
        Slider(
          value: monthly,
          max: 1000000,
          divisions: 100,
          onChanged: (v) => setState(() => monthly = v),
          onChangeEnd: (v) => _update(monthly: v.round()),
        ),
        const Text('0원이면 모든 구매를 물어봐요.', style: TextStyle(color: Palette.mute)),
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('더 보기', style: TextStyle(fontWeight: FontWeight.w700)),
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
              style: TextButton.styleFrom(foregroundColor: Palette.coral),
              onPressed: () => setState(() => m = gateway.mandateRevoke()['mandate'] as Json),
              child: const Text('비서 권한 끊기'),
            ),
          ],
        ),
      ]),
    );
  }
}
