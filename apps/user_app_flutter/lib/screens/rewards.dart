import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';

const _type = {'first_registration': '처음 등록', 'claim_bonus': '판매자 연결', 'first_order_bonus': '첫 거래', 'adjustment': '조정'};

/// "2026-12-10..." → "12.10"
String _md(String iso) => iso.substring(5, 10).replaceAll('-', '.');

class RewardsTab extends StatefulWidget {
  const RewardsTab({super.key});
  @override
  State<RewardsTab> createState() => _RewardsTabState();
}

class _RewardsTabState extends State<RewardsTab> {
  int _filter = 0; // 0 전체, 1 지급 대기, 2 지급 완료

  static Future<Json> _load() async {
    track.event('reward_view');
    final r = await Future.wait([gateway.rewardLedger(), gateway.registrationList()]);
    final titles = <String, String>{
      for (final reg in (r[1]['registrations'] as List).cast<Json>())
        if (reg['product_id'] != null) reg['product_id'] as String: (reg['extracted']?['title'] as String?) ?? '상품',
    };
    return {'ledger': r[0], 'titles': titles};
  }

  @override
  Widget build(BuildContext context) {
    return Loaded(
      load: _load,
      builder: (context, d) {
        final l = d['ledger'] as Json;
        final titles = d['titles'] as Map<String, String>;
        final entries = (l['entries'] as List).cast<Json>().where((e) {
          if (_filter == 1) return e['status'] == 'pending';
          if (_filter == 2) return e['status'] == 'granted';
          return true;
        }).toList()..sort((a, b) => (b['created_at'] as String).compareTo(a['created_at'] as String));
        final months = <String, List<Json>>{};
        for (final e in entries) {
          months.putIfAbsent((e['created_at'] as String).substring(0, 7), () => []).add(e);
        }
        final steps = [
          'first_registration',
          'claim_bonus',
          'first_order_bonus',
        ].map((t) => '${_type[t]} ${won(gateway.rewardAmount(t))}').join(' → ');
        final big = TextStyle(fontSize: 26, fontWeight: NodType.strong, fontFeatures: NodType.tabular, color: context.nod.ink);
        Widget cell(String label, int amount, {bool mute = false}) => Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(label, style: TextStyle(fontSize: 12, color: context.nod.mute)),
              const SizedBox(height: 4),
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(won(amount), style: mute ? big.copyWith(color: context.nod.mute) : big),
              ),
            ],
          ),
        );

        return ListView(
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text('리워드', style: Theme.of(context).textTheme.headlineSmall),
                  const SizedBox(height: 14),
                  Container(
                    decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(NodRadius.panel)),
                    child: IntrinsicHeight(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Expanded(child: cell('받은 리워드', l['balance']['amount'] as int)),
                          VerticalDivider(width: 1, color: context.nod.line),
                          Expanded(child: cell('지급 대기', l['pending']['amount'] as int, mute: true)),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Text('$steps, 세 번 나눠 들어와요.', style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5)),
                  const SizedBox(height: 14),
                  Segments(labels: const ['전체', '지급 대기', '지급 완료'], selected: _filter, onSelect: (i) => setState(() => _filter = i)),
                ],
              ),
            ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.all(24),
                child: Column(children: [
                  if (_filter == 0) const Jelly(JellyPose.sleep, size: 120),
                  Text(
                    _filter == 0 ? '처음 등록하는 제품마다 적립돼요.' : '해당하는 내역이 없어요.',
                    textAlign: TextAlign.center,
                    style: TextStyle(color: context.nod.mute),
                  ),
                ]),
              ),
            for (final m in months.entries) ...[
              SectionHead(
                '${int.parse(m.key.substring(5))}월',
                trailing:
                    '+${won(m.value.where((e) => e['status'] != 'revoked').fold<int>(0, (s, e) => s + (e['amount']['amount'] as int)))}',
              ),
              for (final e in m.value)
                Row2(
                  leading: SizedBox(
                    width: 40,
                    child: Text(
                      _md(e['created_at'] as String),
                      style: TextStyle(fontSize: 13, color: context.nod.mute, fontFeatures: NodType.tabular),
                    ),
                  ),
                  title: titles[e['product_id']] ?? '상품',
                  sub:
                      '${_type[e['type']] ?? e['type']} · ${switch (e['status']) {
                        'pending' => '${_md(e['available_at'] as String)} 지급',
                        'granted' => '지급 완료',
                        _ => '취소됨',
                      }}',
                  trailing: Text(
                    won(e['amount']['amount'] as int),
                    style: TextStyle(
                      fontWeight: NodType.strong,
                      fontFeatures: NodType.tabular,
                      decoration: e['status'] == 'revoked' ? TextDecoration.lineThrough : null,
                      color: e['status'] == 'revoked' ? context.nod.mute : context.nod.ink,
                    ),
                  ),
                ),
            ],
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }
}
