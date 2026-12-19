import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'invite.dart';
import 'mission.dart';
import 'my_regs.dart';
import 'notify.dart';
import 'support.dart';

Map<String, String> get _type => {
  'first_registration': tr('아무도 안 올린 제품'),
  'starter_bonus': tr('첫 10개 등록'),
  'extra_registration': tr('추가 등록'), // 구간(몇 번째)은 관제 설정이라 바뀔 수 있어 내역에는 적지 않는다
  'referral_bonus': tr('가족·친구 초대'),
  'sale_share': tr('내가 올린 제품 판매'),
  'research_thanks': tr('연구 감사 리워드'),
  'claim_bonus': tr('판매자 연결'),
  'first_order_bonus': tr('첫 거래'),
  'adjustment': tr('조정'),
};

/// "2026-12-10..." → "12.10"
String _md(String iso) => iso.substring(5, 10).replaceAll('-', '.');

/// 한 등록에 함께 붙는 리워드 (아무도 안 올린 제품 + 추가 등록)
const _perRegistration = {'first_registration', 'extra_registration'};

/// 내역 한 줄: 같은 등록·같은 상태의 [_perRegistration] 리워드는 한 줄로 합친다.
/// 합친 줄은 amount 합계와 parts(원래 항목들, 큰 금액 먼저)를 가진다.
List<Json> mergeRewardRows(List<Json> entries) {
  final out = <Json>[];
  final byKey = <String, Json>{};
  for (final e in entries) {
    final reg = e['registration_id'] as String?;
    if (!_perRegistration.contains(e['type']) || reg == null) {
      out.add(e);
      continue;
    }
    final key = '$reg|${e['status']}';
    final row = byKey[key];
    if (row == null) {
      final r = {...e, 'parts': <Json>[e]};
      byKey[key] = r;
      out.add(r);
      continue;
    }
    final parts = (row['parts'] as List<Json>)..add(e);
    parts.sort((a, b) => (b['amount']['amount'] as int).compareTo(a['amount']['amount'] as int));
    row['amount'] = {...(row['amount'] as Map), 'amount': parts.fold<int>(0, (s, p) => s + (p['amount']['amount'] as int))};
    if ((e['created_at'] as String).compareTo(row['created_at'] as String) < 0) row['created_at'] = e['created_at'];
    if (e['available_at'] is String && (row['available_at'] is! String || (e['available_at'] as String).compareTo(row['available_at'] as String) > 0)) {
      row['available_at'] = e['available_at'];
    }
  }
  return out;
}

/// 나라별 통화 (관제 설정에서 켬, 서버 aip_demo/fx.py): 이 사람이 사는 나라의 리워드 통화.
/// 꺼져 있거나 한국이면 null (원화만 보인다).
Map? get rewardFx {
  final fx = gateway.policy['fx'];
  if (fx is! Map || fx['enabled'] != true) return null;
  final c = (fx['countries'] as Map?)?[gateway.me?['country'] ?? 'KR'];
  if (c is! Map || c['reward'] != true || c['currency'] == 'KRW') return null;
  return c;
}

/// 리워드 원화 금액을 그 나라 통화로 (≈, 환율 여유 포함). 나라별 통화가 꺼져 있으면 null.
String? rewardLocal(num krw) {
  final c = rewardFx;
  if (c == null) return null;
  final pct = ((gateway.policy['fx'] as Map)['margin'] as Map?)?['reward_pct'] as num? ?? -1;
  num v = krw * (c['per_krw'] as num) * (1 + pct / 100);
  final round = c['round'] as num?;
  if (round != null) v = (v / round).round() * round;
  return '≈ ${formatMoney(v, c['currency'] as String, digits: (c['digits'] as num?)?.toInt() ?? 0)}';
}

/// 리워드 금액 표시: 나라별 통화가 켜져 있으면 "≈ 그 나라 돈", 아니면 원화.
String rewardWon(num krw) => rewardLocal(krw) ?? won(krw);

/// 합친 줄에 쓰는 짧은 이름 (한 줄에 들어가게)
Map<String, String> get _short => {'first_registration': tr('처음 올린 제품'), 'extra_registration': tr('추가 등록')};

/// 줄의 종류 설명: 합친 줄이면 "처음 올린 제품 500원 + 추가 등록 50원"
String rewardKindLabel(Json e) {
  final parts = (e['parts'] as List?)?.cast<Json>();
  if (parts == null || parts.length < 2) return _type[e['type']] ?? '${e['type']}';
  // 금액이 "50 / 원"처럼 갈라지지 않게 숫자와 '원' 사이를 붙여 둔다(단어 결합자 U+2060)
  return parts
      .map((p) => '${_short[p['type']] ?? _type[p['type']] ?? p['type']} ${won(p['amount']['amount'] as int).replaceFirst('원', '\u2060원')}')
      .join(' + ');
}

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
        if (reg['product_id'] != null) reg['product_id'] as String: (reg['extracted']?['title'] as String?) ?? tr('상품'),
    };
    final regs = (r[1]['registrations'] as List).cast<Json>();
    int n(bool Function(String) f) => regs.where((x) => f(x['status'] as String)).length;
    return {
      'ledger': r[0], 'titles': titles, 'unread': r[2]['unread'],
      'regs': {
        'count': regs.length,
        'reviewing': n((s) => s == 'processing' || s == 'pending_review'),
        'needs_photo': n((s) => s == 'needs_photo'),
      },
    };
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
        for (final e in mergeRewardRows(entries)) {
          months.putIfAbsent((e['created_at'] as String).substring(0, 7), () => []).add(e);
        }
        final prog = (l['progress'] as Json?) ?? const {};
        final mission = (l['mission'] as Json?) ?? const {};
        final missionOn = mission['enabled'] == true;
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
        final mute = TextStyle(fontSize: 14, color: nod.mute);
        final referral = rewardWon(((pg['referral_bonus'] as Map?)?['amount'] as num?) ?? 2000);
        final first = rewardWon((pg['first_registration'] as num?) ?? gateway.rewardAmount('first_registration'));
        final pct = (bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : (bps % 10 == 0 ? 1 : 2));
        final pendingAmount = ((l['pending'] as Json?)?['amount'] as num? ?? 0).toInt();
        final pendingDates = [
          for (final e in (l['entries'] as List? ?? const []).cast<Json>())
            if (e['status'] == 'pending' && e['available_at'] is String) DateTime.tryParse(e['available_at'] as String)?.toLocal(),
        ].whereType<DateTime>().toList()..sort();
        final nextPay = pendingDates.isEmpty ? null : pendingDates.first;
        Widget amount(String text, {bool strong = true}) => Text(text,
            textAlign: TextAlign.end,
            style: TextStyle(fontSize: 16, fontWeight: strong ? NodType.bold : NodType.medium, fontFeatures: NodType.tabular, color: strong ? nod.ink : nod.mute));

        return ListView(
          key: const Key('rewards-list'),
          padding: const EdgeInsets.only(bottom: 140),
          children: [
            TabHeader(title: tr('리워드'), actions: [InboxBell(unread: (d['unread'] as int?) ?? 0)]),
            // 내 등록: 찍어 올린 제품이 어디까지 왔는지
            if (((d['regs'] as Json?)?['count'] as int? ?? 0) > 0)
              Builder(builder: (context) {
                final rg = d['regs'] as Json;
                final fix = rg['needs_photo'] as int;
                final wait = rg['reviewing'] as int;
                return Pressable(
                  key: const Key('reward-myregs'),
                  onTap: () => MyRegsPage.open(context, filter: fix > 0 ? 'needs_photo' : (wait > 0 ? 'reviewing' : null)),
                  scale: 0.98,
                  child: Container(
                    color: Colors.transparent,
                    padding: const EdgeInsets.fromLTRB(24, 2, 20, 12),
                    child: Row(children: [
                      Expanded(
                        child: Text.rich(TextSpan(children: [
                          TextSpan(text: tr('내 등록'), style: const TextStyle(fontWeight: NodType.strong)),
                          if (wait > 0) TextSpan(text: tr(' · 확인 중 {0}건', [wait]), style: TextStyle(color: nod.mute)),
                          if (fix > 0) TextSpan(text: tr(' · 다시 찍기 {0}건', [fix]), style: TextStyle(color: nod.red)),
                        ]), style: const TextStyle(fontSize: 15)),
                      ),
                      Icon(Icons.chevron_right, size: 20, color: nod.mute),
                    ]),
                  ),
                );
              }),
            // 중심 블록: 쓸 수 있는 금액
            NodCard(
              margin: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              padding: const EdgeInsets.fromLTRB(22, 22, 22, 22),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(tr('쓸 수 있는 리워드'), style: TextStyle(fontSize: 15, color: nod.mute)),
                const SizedBox(height: 6),
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  // 나라별 통화: 그 나라 돈을 크게(≈, 환율이 바뀌면 조금 달라짐), 원화는 아래 작게
                  child: rewardFx != null
                      ? Text(rewardLocal(l['balance']['amount'] as int)!, key: const Key('reward-balance-local'),
                          style: const TextStyle(fontSize: 36, fontWeight: NodType.bold, letterSpacing: -1.2, height: 1.2, fontFeatures: NodType.tabular))
                      : BigWon(l['balance']['amount'] as int, key: const Key('reward-balance')),
                ),
                if (rewardFx != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 2),
                    child: Text(tr('= {0} · 오늘 환율, 받을 때 그날 환율로 정해져요', [won(l['balance']['amount'] as int)]),
                        key: const Key('reward-balance-krw'), style: TextStyle(fontSize: 13, color: nod.mute)),
                  ),
                const SizedBox(height: 16),
                Container(
                  key: const Key('reward-pending'),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(color: nod.fill, borderRadius: BorderRadius.circular(NodRadius.field)),
                  // 외국어는 이름과 금액이 한 줄에 안 들어가면 금액을 다음 줄로 (좁은 칸에 글자가 쪼개지지 않게)
                  child: Wrap(alignment: WrapAlignment.spaceBetween, crossAxisAlignment: WrapCrossAlignment.center, spacing: 12, runSpacing: 2, children: [
                    Text(tr('들어올 리워드'), style: TextStyle(fontSize: 15, color: nod.mute)),
                    Text(
                      '${rewardWon(pendingAmount)}${nextPay == null ? '' : tr(' · {0}월 {1}일부터', [nextPay.month, nextPay.day])}',
                      style: const TextStyle(fontSize: 15, fontWeight: NodType.strong, fontFeatures: NodType.tabular),
                    ),
                  ]),
                ),
                const SizedBox(height: 12),
                if (payout['bank_withdraw'] == true)
                  FilledButton(
                    key: const Key('reward-withdraw'),
                    onPressed: null, // 본인 확인·계좌 확인 화면은 출금 기능에서
                    child: Text(tr('내 계좌로 받기')),
                  )
                else
                  FilledButton(onPressed: null, child: Text(tr('계좌로 받기 · 곧 열려요'))),
              ]),
            ),
            // 첫 10개 등록 (검정 카드, 마지막 점 빨강)
            NodCard(
              key: const Key('starter-card'),
              dark: true,
              margin: const EdgeInsets.fromLTRB(20, 12, 20, 0),
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
                  Expanded(child: Text(tr('첫 {0}개 등록', [count]), style: const TextStyle(fontSize: 17, fontWeight: NodType.bold))),
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '${done.clamp(0, count)}', style: const TextStyle(fontSize: 24, fontWeight: NodType.bold)),
                    TextSpan(text: ' / $count', style: TextStyle(fontSize: 15, color: onDarkMute(context))),
                  ]), style: const TextStyle(fontFeatures: NodType.tabular)),
                ]),
                const SizedBox(height: 16),
                _Dots(done: done, total: count),
                const SizedBox(height: 16),
                if (done < count)
                  Text.rich(TextSpan(children: [
                    TextSpan(text: '${tr('{0}개 더 확인되면 ', [count - done]).trimRight()} ', style: TextStyle(color: onDarkMute(context))),
                    TextSpan(text: '+${rewardWon(st['amount'] as num)}', style: const TextStyle(fontWeight: NodType.bold)),
                  ]), style: const TextStyle(fontSize: 15))
                else
                  Text(tr('{0}을 받았어요. {1}번째까지는 개당 {2}', [rewardWon(st['amount'] as num), ex['to'], rewardWon(ex['amount'] as num)]), style: const TextStyle(fontSize: 15)),
                const SizedBox(height: 4),
                Text(tr('확인이 끝난 등록만 세요.{0}', [reviewing > 0 ? tr(' 확인 중 {0}개', [reviewing]) : '']), style: TextStyle(fontSize: 13, color: onDarkMute(context))),
              ]),
            ),
            if (missionOn && ((mission['level'] as num?) ?? 1) >= 2) MissionCard(mission: mission),
            SectionTitle(tr('이렇게 쌓여요'), action: tr('이용 안내'), actionKey: const Key('reward-guide'),
                onAction: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const TrackScreen('reward_guide', child: RewardGuidePage())))),
            ListGroup(children: [
              GroupRow(title: tr('아무도 안 올린 제품'), sub: tr('그 제품을 처음 올린 사람만'), trailing: amount('+$first')),
              GroupRow(
                key: const Key('reward-invite'),
                title: tr('가족·친구 초대'),
                sub: tr('둘 다 받아요'),
                trailing: amount('+$referral'),
                onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage())),
              ),
              GroupRow(title: tr('{0}~{1}번째 등록', [ex['from'], ex['to']]), sub: missionOn ? tr('{0}개 넘으면 사용기로 칸을 열어요', [ex['to']]) : tr('{0}개 넘으면 등록만 돼요', [ex['to']]), trailing: amount(tr('개당 {0}', [rewardWon(ex['amount'] as num)]))),
              if (missionOn)
                GroupRow(
                  key: const Key('reward-research'),
                  title: tr('연구 감사 리워드'),
                  sub: tr('처음 {0}개 제품 사용기마다 · 등록 칸도 늘어요', [mission['base_slots']]),
                  trailing: amount(tr('개당 {0}', [rewardWon(((mission['review_amount'] as Map?)?['amount'] as num?) ?? 0)])),
                  onTap: mission['level'] != null && (mission['level'] as num) >= 2 ? () => openReviews(context) : null,
                ),
              GroupRow(
                title: tr('내가 올린 제품이 팔리면'),
                sub: saleShareConfirmed ? tr('nod.에서 팔릴 때마다 계속') : tr('비율은 곧 알려 드려요'),
                trailing: amount(saleShareConfirmed ? '$pct%' : tr('판매의 일부'), strong: saleShareConfirmed),
              ),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
              child: Text(
                payout['bank_withdraw'] == true
                    ? tr('본인 확인 후 내 계좌로 받을 수 있어요 ({0}부터).', [won((payout['min_withdraw'] as num?) ?? 5000)])
                    : tr('모은 리워드를 받는 방법은 곧 열려요. 쌓인 리워드는 그대로 남아요.'),
                style: mute.copyWith(height: 1.5),
              ),
            ),
            SectionTitle(tr('내역')),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
              child: Segments(labels: [tr('전체'), tr('지급 대기'), tr('지급 완료')], selected: _filter, onSelect: (i) => setState(() => _filter = i)),
            ),
            if (entries.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 0, 16),
                child: Row(children: [
                  Expanded(
                    child: Text(
                      _filter == 0 ? tr('처음 등록하는 제품마다 적립돼요.') : tr('해당하는 내역이 없어요.'),
                      style: TextStyle(color: nod.mute),
                    ),
                  ),
                  if (_filter == 0) const SizedBox(width: 90, child: KokPeek(size: 110)),
                ]),
              ),
            for (final m in months.entries) ...[
              SectionHead(
                tr('{0}월', [int.parse(m.key.substring(5))]),
                trailing:
                    '+${rewardWon(m.value.where((e) => e['status'] != 'revoked').fold<int>(0, (s, e) => s + (e['amount']['amount'] as int)))}',
              ),
              ListGroup(children: [
                for (final e in m.value)
                  GroupRow(
                    title: const {'starter_bonus', 'referral_bonus'}.contains(e['type'])
                        ? _type[e['type']]!
                        : titles[e['product_id']] ?? _type[e['type']] ?? tr('상품'),
                    sub: '${_md(e['created_at'] as String)} · ${rewardKindLabel(e)} · ${switch (e['status']) {
                      'pending' => tr('{0} 지급', [_md(e['available_at'] as String)]),
                      'granted' => tr('지급 완료'),
                      _ => tr('취소됨'),
                    }}',
                    trailing: Text(
                      rewardWon(e['amount']['amount'] as int),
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
    final dark = Theme.of(context).colorScheme.onSurface;
    // 색만으로 구분하지 않는다: 채운 칸엔 체크, 빈 칸은 점선 느낌의 테두리, 마지막 칸엔 "+" 표시
    return Semantics(
      label: tr('첫 {0}개 중 {1}개 등록', [total, done.clamp(0, total)]),
      excludeSemantics: true,
      child: Row(children: [
        for (var i = 0; i < total; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          Expanded(
            child: AspectRatio(
              aspectRatio: 1,
              child: Container(
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  // 마지막(목표) 칸: 아직이면 빨간 테두리만, 다 채우면 빨강
                  color: i < done ? (i == total - 1 ? context.nod.red : surface) : null,
                  border: i >= done ? Border.all(color: i == total - 1 ? context.nod.red : surface.withValues(alpha: 0.45), width: 1.5) : null,
                ),
                child: LayoutBuilder(builder: (context, c) {
                  final size = c.maxWidth * 0.62;
                  if (i < done) return Icon(Icons.check_rounded, size: size, color: i == total - 1 ? Colors.white : dark);
                  if (i == total - 1) return Icon(Icons.add_rounded, size: size, color: context.nod.red);
                  return const SizedBox.shrink();
                }),
              ),
            ),
          ),
        ],
      ]),
    );
  }
}
