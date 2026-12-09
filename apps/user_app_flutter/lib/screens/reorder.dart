import 'package:flutter/material.dart';

import '../api/aip_api.dart';
import '../api/mock_gateway.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'register.dart';

const _cycles = {0: '정하지 않음', 14: '2주', 30: '한 달', 60: '두 달', 90: '석 달'};

class ReorderTab extends StatelessWidget {
  const ReorderTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gateway,
      builder: (context, _) {
        final items = (gateway.reorderList()['items'] as List).cast<Json>();
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text('재구매 목록', style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 6),
            const Text('비서가 이 목록을 보고 떨어질 때쯤 챙겨요.', style: TextStyle(color: Palette.mute)),
            const SizedBox(height: 12),
            Expanded(
              child: items.isEmpty
                  ? Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      const Text('아직 등록한 제품이 없어요.', style: TextStyle(color: Palette.mute)),
                      const SizedBox(height: 16),
                      FilledButton(onPressed: () => startRegistration(context), child: const Text('첫 제품 등록하기')),
                    ])
                  : ListView.separated(
                      itemCount: items.length,
                      separatorBuilder: (_, __) => const Divider(height: 1),
                      itemBuilder: (context, i) {
                        final it = items[i];
                        final cycle = it['cycle_days'] as int?;
                        return ListTile(
                          contentPadding: const EdgeInsets.symmetric(vertical: 6),
                          title: Text(it['title'] as String, style: const TextStyle(fontWeight: FontWeight.w700, fontSize: 17)),
                          subtitle: Text(cycle == null ? '주기 없음' : '${_cycles[cycle] ?? '$cycle일'}마다 · ${it['due_at']}쯤'),
                          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                            if (it['auto_order'] == true)
                              const Chip(label: Text('비서가 주문'), backgroundColor: Palette.sunPale, labelStyle: TextStyle(color: Palette.ink)),
                            const Icon(Icons.chevron_right),
                          ]),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReorderDetailPage(productId: it['product_id'] as String))),
                        );
                      },
                    ),
            ),
          ]),
        );
      },
    );
  }
}

class ReorderDetailPage extends StatelessWidget {
  const ReorderDetailPage({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gateway,
      builder: (context, _) {
        final it = (gateway.reorderList()['items'] as List).cast<Json>().firstWhere((i) => i['product_id'] == productId);
        final cycle = (it['cycle_days'] as int?) ?? 0;
        final cat = gateway.categoryOfProduct(productId);
        void change({int? c, bool? auto}) {
          final nc = c ?? cycle;
          gateway.reorderSetAuto(productId: productId, autoOrder: auto ?? (it['auto_order'] as bool), cycleDays: nc == 0 ? null : nc);
        }

        return StepPage(
          title: it['title'] as String,
          subtitle: cat == null ? null : MockGateway.categoryLabel[cat],
          child: ListView(children: [
            const Text('얼마마다 다시 사나요?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in _cycles.entries)
                ChoiceChip(label: Text(e.value), selected: cycle == e.key, onSelected: (_) => change(c: e.key)),
            ]),
            const SizedBox(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('떨어지면 비서가 주문', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
              subtitle: Text(cycle == 0 ? '주기를 먼저 정해 주세요' : '정해 둔 결제 한도 안에서만 사요'),
              value: it['auto_order'] == true,
              onChanged: cycle == 0 ? null : (v) => change(auto: v),
            ),
          ]),
        );
      },
    );
  }
}
