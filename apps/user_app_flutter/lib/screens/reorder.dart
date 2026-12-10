import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'register.dart';

const _cycles = {14: '2주', 30: '한 달', 45: '한 달 반', 60: '두 달', 90: '석 달'};
String _cycleText(int days) => _cycles[days] ?? '$days일';

class ReorderTab extends StatelessWidget {
  const ReorderTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Text('재구매 목록', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 6),
        Text('비서가 이 목록을 보고 떨어질 때쯤 챙겨요.', style: TextStyle(color: context.nod.mute)),
        const SizedBox(height: 12),
        Expanded(
          child: Loaded(
            load: gateway.reorderList,
            builder: (context, d) {
              final items = (d['items'] as List).cast<Json>();
              if (items.isEmpty) {
                return Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Text('아직 등록한 제품이 없어요.', style: TextStyle(color: context.nod.mute)),
                  const SizedBox(height: 16),
                  FilledButton(onPressed: () => startRegistration(context), child: const Text('첫 제품 등록하기')),
                ]);
              }
              return ListView.separated(
                itemCount: items.length,
                separatorBuilder: (_, _) => const Divider(height: 1),
                itemBuilder: (context, i) {
                  final it = items[i];
                  final cycle = it['cycle_days'] as int?;
                  return ListTile(
                    contentPadding: const EdgeInsets.symmetric(vertical: 6),
                    title: Text(it['title'] as String, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 17)),
                    subtitle: Text(cycle == null ? '주기 없음' : '${_cycleText(cycle)}마다 · ${it['due_at']}쯤'),
                    trailing: Row(mainAxisSize: MainAxisSize.min, children: [
                      if (it['auto_order'] == true)
                        Chip(label: Text('비서가 주문'), backgroundColor: context.nod.fill, labelStyle: TextStyle(color: context.nod.ink)),
                      const Icon(Icons.chevron_right),
                    ]),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReorderDetailPage(productId: it['product_id'] as String))),
                  );
                },
              );
            },
          ),
        ),
      ]),
    );
  }
}

class ReorderDetailPage extends StatelessWidget {
  const ReorderDetailPage({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Loaded(
        load: gateway.reorderList,
        builder: (context, d) {
          final it = (d['items'] as List).cast<Json>().firstWhere((i) => i['product_id'] == productId);
          final cycle = it['cycle_days'] as int?;
          Future<void> change({int? c, bool? auto}) => run(context, () => gateway.reorderSetAuto(
                productId: productId,
                autoOrder: auto ?? (it['auto_order'] as bool),
                cycleDays: c ?? cycle,
              ));
          return ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
            Text(it['title'] as String, style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 24),
            const Text('얼마마다 다시 사나요?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 12),
            Wrap(spacing: 8, runSpacing: 8, children: [
              for (final e in _cycles.entries)
                ChoiceChip(label: Text(e.value), selected: cycle == e.key, onSelected: (_) => change(c: e.key)),
            ]),
            const SizedBox(height: 24),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('떨어지면 비서가 주문', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
              subtitle: Text(cycle == null ? '주기를 먼저 정해 주세요' : '정해 둔 결제 한도 안에서만 사요'),
              value: it['auto_order'] == true,
              onChanged: cycle == null ? null : (v) => change(auto: v),
            ),
          ]);
        },
      ),
    );
  }
}
