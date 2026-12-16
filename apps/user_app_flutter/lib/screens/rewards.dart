import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'invite.dart';
import 'notify.dart';
import 'support.dart';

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
    final r = await Future.wait([gateway.rewardLedger(), gateway.registrationList(), gateway.inboxList()]);
    final titles = <String, String>{
      for (final reg in (r[1]['registrations'] as List).cast<Json>())
        if (reg['product_id'] != null) reg['product_id'] as String: (reg['extracted']?['title'] as String?) ?? '상품',
    };
    return {'ledger': r[0], 'titles': titles, 'unread': r[2]['unread']};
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
        final saleShareConfirmed = pg['sale_share_confirmed'] == true; // 비율이 정해지기 전엔 숫자를 숨김
        final nod = context.nod;
        final mute = TextStyle(fontSize: 13, color: nod.mute);
        final referral = won(((pg['referral_bonus'] as Map?)?['amount'] as num?) ?? 2000);
        final first = won((pg['first_registration'] as num?) ?? gateway.rewardAmount('first_registration'));
        final pct = (bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : (bps % 10 == 0 ? 1 : 2));
        Widget tile(String value, String title, String sub, {VoidCallback? onTap, Key? key}) => NodCard(
              key: key,
              margin: EdgeInsets.zero,
              onTap: onTap,
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                FittedBox(
                  fit: BoxFit.scaleDown,
                  alignment: Alignment.centerLeft,
                  child: Text(value, style: const TextStyle(fontSize: 22, fontWeight: NodType.strong, letterSpacing: -0.4, fontFeatures: NodType.tabular)),
                ),
                const SizedBox(height: 10),
                Text(title, style: const TextStyle(fontSize: 14, fontWeight: NodType.medium)),
                const SizedBox(height: 3),
                Text(sub + (onTap != null ? ' ›' : ''), style: TextStyle(fontSize: 12, color: nod.mute, height: 1.4)),
              ]),
            );
        Widget chip(String text, {bool outline = false}) => Container(
              height: 30,
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(
                color: outline ? null : nod.fill,
                border: outline ? Border.all(color: nod.line) : null,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(text, style: TextStyle(fontSize: 13, color: outline ? nod.mute : nod.ink, fontFeatures: NodType.tabular)),
              ]),
            );

        return ListView(
          key: const Key('rewards-list'),
          padding: const EdgeInsets.only(bottom: 140),
          children: [
            TabHeader(title: '리워드', actions: [InboxBell(unread: (d['unread'] as int?) ?? 0)]),
            // 중심 블록: 모은 금액
            NodCard(
              radius: NodRadius.panel,
              margin: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('모은 리워드', style: TextStyle(fontSize: 14, color: nod.mute)),
                const SizedBox(height: 2),
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: Text.rich(
                    TextSpan(children: [
                      TextSpan(text: won(l['balance']['amount'] as int)),
                      TextSpan(text: '.', style: TextStyle(color: nod.red)),
                    ]),
                    key: const Key('reward-balance'),
                    style: const TextStyle(fontSize: 44, fontWeight: NodType.strong, letterSpacing: -1, fontFeatures: NodType.tabular),
                  ),
                ),
                const SizedBox(height: 14),
                Wrap(spacing: 8, runSpacing: 8, children: [
                  chip('확인 중 ${won(l['pending']['amount'] as int)}'),
                  if (payout['bank_withdraw'] == true)
                    OutlinedButton(
                      key: const Key('reward-withdraw'),
                      style: OutlinedButton.styleFrom(minimumSize: const Size(0, 36)),
                      onPressed: null, // 본인 확인·계좌 확인 화면은 출금 기능에서
                      child: const Text('내 계좌로 받기'),
                    )
                  else
                    chip('계좌로 받기 · 곧 열려요', outline: true),
                ]),
              ]),
            ),
            // 첫 10개 등록 (검정 카드, 마지막 칸 빨강)
            NodCard(
              key: const Key('starter-card'),
              dark: true,
              radius: NodRadius.panel,
              margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              padding: const EdgeInsets.fromLTRB(22, 18, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Expanded(child: Text('첫 $count개 등록', style: const TextStyle(fontSize: 16, fontWeight: NodType.strong))),
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '${done.clamp(0, count)}', style: const TextStyle(fontSize: 26, fontWeight: NodType.strong)),
                    TextSpan(text: ' / $count', style: TextStyle(fontSize: 15, color: onDarkMute(context))),
                  ]), style: const TextStyle(fontFeatures: NodType.tabular)),
                ]),
                const SizedBox(height: 14),
                _Dots(done: done, total: count),
                const SizedBox(height: 14),
                if (done < count)
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '${count - done}개 더 확인되면 ', style: TextStyle(color: onDarkMute(context))),
                    TextSpan(text: '+${won(st['amount'] as num)}', style: const TextStyle(fontWeight: NodType.strong)),
                  ]), style: const TextStyle(fontSize: 14))
                else
                  Text('${won(st['amount'] as num)}을 받았어요. ${ex['to']}번째까지는 개당 ${won(ex['amount'] as num)}', style: const TextStyle(fontSize: 14)),
                const SizedBox(height: 4),
                Text('확인이 끝난 등록만 세요.${reviewing > 0 ? ' 확인 중 $reviewing개' : ''}', style: TextStyle(fontSize: 12, color: onDarkMute(context))),
              ]),
            ),
            SectionTitle('이렇게 쌓여요', action: '이용 안내', actionKey: const Key('reward-guide'),
                onAction: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const TrackScreen('reward_guide', child: RewardGuidePage())))),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(children: [
                IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: tile('+$first', '아무도 안 올린 제품', '그 바코드를 처음 올린 사람만')),
                    const SizedBox(width: 8),
                    Expanded(
                      child: tile(referral, '가족·친구 초대', '둘 다 받아요',
                          key: const Key('reward-invite'),
                          onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage()))),
                    ),
                  ]),
                ),
                const SizedBox(height: 8),
                IntrinsicHeight(
                  child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                    Expanded(child: tile('개당 ${won(ex['amount'] as num)}', '${ex['from']}~${ex['to']}번째 등록', '${ex['to']}개 넘으면 등록만 돼요')),
                    const SizedBox(width: 8),
                    Expanded(child: tile(saleShareConfirmed ? '$pct%' : '판매 금액의 일부', '내가 올린 제품이 팔리면', saleShareConfirmed ? 'nod.에서 팔릴 때마다 계속' : '비율은 곧 알려 드려요')),
                  ]),
                ),
              ]),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 0),
              child: Text(
                payout['bank_withdraw'] == true
                    ? '본인 확인 후 내 계좌로 받을 수 있어요 (${won((payout['min_withdraw'] as num?) ?? 5000)}부터).'
                    : '모은 리워드를 받는 방법은 곧 열려요. 쌓인 리워드는 그대로 남아요.',
                style: mute.copyWith(height: 1.5),
              ),
            ),
            const SectionTitle('내역'),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
              child: Segments(labels: const ['전체', '지급 대기', '지급 완료'], selected: _filter, onSelect: (i) => setState(() => _filter = i)),
            ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 16, 0, 16),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      _filter == 0 ? '처음 등록하는 제품마다 적립돼요.' : '해당하는 내역이 없어요.',
                      style: TextStyle(color: nod.mute),
                    ),
                  ),
                  if (_filter == 0) const SizedBox(width: 90, child: KokPeek(size: 110)),
                ]),
              ),
            for (final m in months.entries) ...[
              SectionHead(
                '${int.parse(m.key.substring(5))}월',
                trailing:
                    '+${won(m.value.where((e) => e['status'] != 'revoked').fold<int>(0, (s, e) => s + (e['amount']['amount'] as int)))}',
              ),
              ListGroup(children: [
                for (final e in m.value)
                  GroupRow(
                    title: const {'starter_bonus', 'referral_bonus'}.contains(e['type'])
                        ? _type[e['type']]!
                        : titles[e['product_id']] ?? _type[e['type']] ?? '상품',
                    sub: '${_md(e['created_at'] as String)} · ${_type[e['type']] ?? e['type']} · ${switch (e['status']) {
                      'pending' => '${_md(e['available_at'] as String)} 지급',
                      'granted' => '지급 완료',
                      _ => '취소됨',
                    }}',
                    trailing: Text(
                      won(e['amount']['amount'] as int),
                      style: TextStyle(
                        fontSize: 15,
                        fontWeight: NodType.strong,
                        fontFeatures: NodType.tabular,
                        decoration: e['status'] == 'revoked' ? TextDecoration.lineThrough : null,
                        color: e['status'] == 'revoked' ? nod.mute : nod.ink,
                      ),
                    ),
                  ),
              ]),
            ],
            const SizedBox(height: 24),
          ],
        );
      },
    );
  }
}

/// 첫 10개 진행 점: 찬 점은 흰색, 빈 점은 테두리, 마지막 점은 빨강(받는 날)
class _Dots extends StatelessWidget {
  const _Dots({required this.done, required this.total});
  final int done;
  final int total;
  @override
  Widget build(BuildContext context) {
    final surface = Theme.of(context).colorScheme.surface;
    return Row(children: [
      for (var i = 0; i < total; i++) ...[
        if (i > 0) const SizedBox(width: 6),
        Expanded(
          child: AspectRatio(
            aspectRatio: 1,
            child: Container(
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                // 마지막(목표) 칸: 아직이면 빨간 테두리만, 다 채우면 빨강
                color: i < done ? (i == total - 1 ? context.nod.red : surface) : null,
                border: i < done
                    ? null
                    : Border.all(color: i == total - 1 ? context.nod.red : surface.withValues(alpha: 0.35), width: 1.5),
              ),
            ),
          ),
        ),
      ],
    ]);
  }
}
