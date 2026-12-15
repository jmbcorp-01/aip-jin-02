import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'invite.dart';

const _type = {
  'first_registration': '아무도 안 올린 제품',
  'starter_bonus': '첫 10개 등록',
  'extra_registration': '11~20번째 등록',
  'referral_bonus': '가족·친구 초대',
  'sale_share': '내가 올린 제품 판매',
  'claim_bonus': '판매자 연결',
  'first_order_bonus': '첫 거래',
  'adjustment': '조정',
};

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
        final prog = (l['progress'] as Json?) ?? const {};
        final pg = (l['program'] as Json?) ?? const {};
        final st = (pg['starter_bonus'] as Map?) ?? gateway.reward('starter_bonus');
        final ex = (pg['extra_registration'] as Map?) ?? gateway.reward('extra_registration');
        final payout = (pg['payout'] as Map?) ?? gateway.reward('payout');
        final count = (st['count'] as num).toInt();
        final done = ((prog['approved'] as num?) ?? 0).toInt();
        final reviewing = ((prog['pending_review'] as num?) ?? 0).toInt();
        final bps = ((pg['sale_share_bps'] as num?) ?? 50).toInt();
        final mute = TextStyle(fontSize: 12, color: context.nod.mute);
        Widget rule(String title, String sub, String value, {VoidCallback? onTap, Key? key}) => InkWell(
          key: key,
          onTap: onTap,
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 11),
            decoration: BoxDecoration(border: Border(top: BorderSide(color: context.nod.fill))),
            child: Row(children: [
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(title, style: const TextStyle(fontSize: 15)),
                  const SizedBox(height: 2),
                  Text(sub + (onTap != null ? ' ›' : ''), style: mute),
                ]),
              ),
              Text(value, style: const TextStyle(fontSize: 15, fontFeatures: NodType.tabular)),
            ]),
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
                  Text('모은 리워드', style: mute),
                  const SizedBox(height: 4),
                  Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    Expanded(
                      child: FittedBox(
                        alignment: Alignment.centerLeft,
                        fit: BoxFit.scaleDown,
                        child: Text(won(l['balance']['amount'] as int),
                            key: const Key('reward-balance'),
                            style: const TextStyle(fontSize: 32, fontWeight: NodType.strong, fontFeatures: NodType.tabular)),
                      ),
                    ),
                    if (payout['bank_withdraw'] == true)
                      OutlinedButton(
                        key: const Key('reward-withdraw'),
                        style: OutlinedButton.styleFrom(minimumSize: const Size(0, 40)),
                        onPressed: null, // 본인 확인·계좌 확인 화면은 출금 기능에서
                        child: const Text('내 계좌로 받기'),
                      ),
                  ]),
                  Text('확인 중 ${won(l['pending']['amount'] as int)}', style: mute),
                  const SizedBox(height: 18),
                  Container(
                    key: const Key('starter-card'),
                    padding: const EdgeInsets.all(16),
                    decoration: BoxDecoration(border: Border.all(color: context.nod.line), borderRadius: BorderRadius.circular(NodRadius.panel)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      Row(children: [
                        Expanded(child: Text('첫 $count개 등록', style: const TextStyle(fontSize: 16, fontWeight: NodType.strong))),
                        Text('${done.clamp(0, count)} / $count', style: const TextStyle(fontSize: 15, fontFeatures: NodType.tabular)),
                      ]),
                      const SizedBox(height: 10),
                      StepBar(done: done, total: count),
                      const SizedBox(height: 12),
                      if (done < count)
                        Text.rich(TextSpan(children: [
                          TextSpan(text: '${count - done}개 더 확인되면 '),
                          TextSpan(text: won(st['amount'] as num), style: TextStyle(color: context.nod.red, fontWeight: NodType.strong)),
                        ]))
                      else
                        Text('${won(st['amount'] as num)}을 받았어요. ${ex['to']}번째까지는 개당 ${won(ex['amount'] as num)}'),
                      const SizedBox(height: 4),
                      Text('확인이 끝난 등록만 세요.${reviewing > 0 ? ' 확인 중 $reviewing개' : ''}', style: mute),
                    ]),
                  ),
                  const SizedBox(height: 20),
                  Text('이렇게 쌓여요', style: mute),
                  const SizedBox(height: 4),
                  rule('첫 $count개 등록', '$count번째 등록이 확인되면 한 번', won(st['amount'] as num)),
                  rule('아무도 안 올린 제품', '그 바코드를 처음 올린 사람만', '+${won((pg['first_registration'] as num?) ?? gateway.rewardAmount('first_registration'))}'),
                  rule('${ex['from']}~${ex['to']}번째 등록', '${ex['to']}개 넘으면 등록만 돼요', '개당 ${won(ex['amount'] as num)}'),
                  rule('가족·친구 초대', '초대받은 분이 첫 $count개를 마치면', '둘 다 ${won(((pg['referral_bonus'] as Map?)?['amount'] as num?) ?? 2000)}',
                      key: const Key('reward-invite'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage()))),
                  rule('내가 올린 제품이 팔리면', 'nod.에서 팔릴 때마다 계속', '판매액의 ${(bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : (bps % 10 == 0 ? 1 : 2))}%'),
                  const SizedBox(height: 10),
                  Text(
                    payout['bank_withdraw'] == true
                        ? '본인 확인 후 내 계좌로 받을 수 있어요 (${won((payout['min_withdraw'] as num?) ?? 5000)}부터).'
                        : '모은 리워드를 받는 방법은 곧 열려요. 쌓인 리워드는 그대로 남아요.',
                    style: mute.copyWith(height: 1.5),
                  ),
                  const SizedBox(height: 18),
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
                  title: const {'starter_bonus', 'referral_bonus'}.contains(e['type'])
                      ? _type[e['type']]!
                      : titles[e['product_id']] ?? _type[e['type']] ?? '상품',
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
