import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/seller_api.dart';
import '../ui/kit.dart';

/// 고객 목소리: 내가 파는 제품마다 nod. 사용자 사용기를 이름 없이 모은 집계.
/// 같은 제품에 사용기가 5명 이상 모여야 숫자가 보인다 (그 전에는 모자란 사람 수만).
class VoicePage extends StatelessWidget {
  const VoicePage({super.key, required this.api});
  final SellerApi api;

  static Map<String, String> get _rebuy => {'yes': tr('또 산다'), 'no': tr('안 산다'), 'unknown': tr('모르겠다')};
  static Map<String, String> get _cycle => {'2w': tr('2주'), '1m': tr('한 달'), '3m': tr('석 달'), 'sometimes': tr('가끔')};

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('seller.voice.list'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        final mute = TextStyle(color: context.nod.mute, fontSize: 13, height: 1.5);
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            Text(tr('nod. 사용자가 연구 참여로 쓴 사용기를 이름 없이 모았어요. 고른 이유, 아쉬운 점, 바라는 점을 제품 개선에 써 주세요. 사용기가 {0}명 이상 모인 제품만 숫자를 보여 드려요.', [d['min_people'] ?? 5]), style: mute),
            const SizedBox(height: 16),
            if (items.isEmpty) EmptyState(tr('판매 중인 제품이 없습니다.')),
            for (final v in items) ...[_card(context, v, mute), const SizedBox(height: 12)],
          ],
        );
      },
    );
  }

  Widget _card(BuildContext context, Json v, TextStyle mute) {
    if (v['available'] != true) {
      return Section(
        title: '${v['title']}',
        trailing: Pill.mute(tr('모으는 중')),
        child: Text(tr('사용기가 {0}명 더 모이면 보여 드려요.', [v['needed']]), style: mute),
      );
    }
    String pct(Object? n) => '${(((n as num?) ?? 0) * 100).round()}%';
    Widget tags(String label, List? list) => Padding(
          padding: const EdgeInsets.only(bottom: 10),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: mute),
            const SizedBox(height: 4),
            Wrap(spacing: 6, runSpacing: 6, children: [
              for (final t in (list ?? const []).take(5)) Pill.mute('${(t as Json)['tag']} ${pct(t['share'])}'),
            ]),
          ]),
        );
    final rebuy = (v['rebuy'] as Json?) ?? const {};
    final cycle = (v['cycle'] as Json?) ?? const {};
    return Section(
      title: '${v['title']}',
      trailing: Pill.ok(tr('사용기 {0}개', [v['reviews']])),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        tags(tr('고른 이유'), v['why'] as List?),
        tags(tr('아쉬운 점'), v['lacking'] as List?),
        KV(tr('다시 살까요'), [for (final e in _rebuy.entries) '${e.value} ${pct(rebuy[e.key])}'].join(' · ')),
        KV(tr('얼마나 자주'), [for (final e in _cycle.entries) if (((cycle[e.key] as num?) ?? 0) > 0) '${e.value} ${pct(cycle[e.key])}'].join(' · ')),
        const SizedBox(height: 8),
        Text(tr('바뀌었으면 하는 점'), style: mute),
        for (final w in (v['wishes'] as List?) ?? const [])
          Padding(padding: const EdgeInsets.only(top: 4), child: Text('“$w”', style: const TextStyle(fontSize: 14))),
      ]),
    );
  }
}
