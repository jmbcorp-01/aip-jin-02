import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../api/mock_gateway.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'accessibility.dart';
import 'agent.dart';
import 'intro.dart';
import 'invite.dart';
import 'notify.dart';
import 'language.dart';
import 'region.dart';
import 'support.dart';

class MeTab extends StatelessWidget {
  const MeTab({super.key});

  static Future<Json> _load() async {
    final r = await Future.wait([gateway.mandateGet(), gateway.agentsList(), gateway.inboxList()]);
    return {'mandate': r[0]['mandate'], 'agents': r[1]['items'], 'unread': r[2]['unread']};
  }

  @override
  Widget build(BuildContext context) {
    void open(String name, Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackScreen(name, child: page)));
    return Loaded(
      load: _load,
      builder: (context, d) {
        final nod = context.nod;
        final m = d['mandate'] as Json?;
        final agents = (d['agents'] as List).cast<Json>();
        final per = m == null || m['revoked_at'] != null ? null : (m['per_order']?['amount'] as int?);
        final monthly = m == null ? null : (m['monthly']?['amount'] as int?);
        Widget stat({Key? key, required String label, required String value, required String sub, required VoidCallback onTap}) => Expanded(
              child: NodCard(
                key: key,
                margin: EdgeInsets.zero,
                onTap: onTap,
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(label, style: TextStyle(fontSize: 13, color: nod.mute)),
                  const SizedBox(height: 6),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Text(value, style: const TextStyle(fontSize: 26, fontWeight: NodType.strong, letterSpacing: -0.5, fontFeatures: NodType.tabular)),
                  ),
                  const SizedBox(height: 4),
                  Text('$sub ›', maxLines: 1, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 13, color: nod.mute)),
                ]),
              ),
            );
        return ListView(
          padding: const EdgeInsets.only(bottom: 140),
          children: [
            TabHeader(title: tr('내 정보'), actions: [InboxBell(unread: (d['unread'] as int?) ?? 0)]),
            const AccountCard(),
            ListGroup(children: [
              GroupRow(
                key: const Key('me-invite'),
                icon: const Icon(Icons.group_outlined),
                title: tr('가족·친구 초대'),
                sub: tr('둘 다 {0} · 추천인 번호', [won(gateway.reward('referral_bonus')['amount'] as num)]),
                onTap: () => open('invite', const InvitePage()),
              ),
              GroupRow(
                key: const Key('me-notify'),
                icon: const NodIcon(NodGlyph.bell, size: 20),
                title: tr('알림'),
                sub: tr('하루 한 번 모아서'),
                onTap: () => open('notify', const NotifySettingsPage()),
              ),
              GroupRow(
                key: const Key('me-region'),
                icon: const Icon(Icons.place_outlined),
                title: tr('내 동네'),
                sub: tr('선택 · 시·구까지만'),
                onTap: () => open('region', const RegionPage()),
              ),
              GroupRow(
                key: const Key('me-language'),
                icon: const Icon(Icons.language),
                title: tr('언어'),
                sub: NodI18n.instance.chosen == null ? tr('휴대폰 언어 따르기') : NodI18n.instance.lang.native,
                onTap: () => open('language', const LanguagePage()),
              ),
              GroupRow(
                key: const Key('me-a11y'),
                icon: const Icon(Icons.accessibility_new),
                title: tr('접근성'),
                sub: tr('찍기 도움 · 음성 안내 · 결과 오래 보기'),
                onTap: () => open('other', const AccessibilityPage()),
              ),
              GroupRow(
                key: const Key('me-intro'),
                icon: const Icon(Icons.play_circle_outline),
                title: tr('콕 소개 다시 보기'),
                sub: tr('23초 · 소리가 나와요'),
                onTap: () => open('intro_replay', const IntroPage(replay: true)),
              ),
            ]),
            SectionTitle(tr('AI 비서')),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  stat(
                    key: const Key('me-mandate'),
                    label: tr('결제 한도 · 1회'),
                    value: per == null || per == 0 ? tr('없음') : AgentsPage.manwon(per),
                    sub: monthly == null || monthly == 0 ? tr('정하기') : tr('한 달 {0}까지', [AgentsPage.manwon(monthly)]),
                    onTap: () => open('agent', const MandatePage()),
                  ),
                  const SizedBox(width: 8),
                  stat(
                    key: const Key('me-agents'),
                    label: tr('연결된 비서'),
                    value: '${agents.length}',
                    sub: agents.isEmpty ? tr('연결 방법') : agents.map((a) => a['client_name']).join(', '),
                    onTap: () => open('agents', const AgentsPage()),
                  ),
                ]),
              ),
            ),
            const SupportMenu(),
            SectionTitle(tr('계정'), small: true),
            ListGroup(children: [
              if (!gateway.loginRequired) // 실서비스(로그인 켜짐)에서는 서버가 데모 조작을 막으므로 메뉴도 숨긴다
              GroupRow(
                icon: const Icon(Icons.science_outlined),
                title: tr('데모 도구'),
                sub: gateway.modeLabel,
                onTap: () => open('other', const DemoPage()),
              ),
              GroupRow(key: const Key('logout'), icon: const Icon(Icons.logout), title: tr('로그아웃'), onTap: () => _logout(context)),
              if (gateway.me != null) GroupRow(key: const Key('withdraw'), title: tr('탈퇴하기'), muted: true, onTap: () => _withdraw(context)),
            ]),
          ],
        );
      },
    );
  }

  Future<void> _logout(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('로그아웃할까요?')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('취소'))),
          TextButton(key: const Key('logout-confirm'), onPressed: () => Navigator.pop(context, true), child: Text(tr('로그아웃'))),
        ],
      ),
    );
    if (ok == true && context.mounted) await run(context, gateway.logout);
  }

  Future<void> _withdraw(BuildContext context) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('탈퇴할까요?')),
        content: Text(
          tr('적립 대기 중이거나 남은 리워드는 사라져요. 재구매 목록과 비서 결제 한도도 지워져요. 부정 재가입을 막으려고 휴대폰 번호를 알아볼 수 없게 바꾼 값만 6개월 보관해요.'),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false), child: Text(tr('취소'))),
          TextButton(
            key: const Key('withdraw-confirm'),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('탈퇴'), style: TextStyle(color: context.nod.red)),
          ),
        ],
      ),
    );
    if (ok == true && context.mounted) await run(context, gateway.withdraw);
  }
}

/// 운영자·판매자·에이전트 동작을 흉내 내는 화면
class DemoPage extends StatelessWidget {
  const DemoPage({super.key});

  static List<(String, String)> get _fields => [
    ('reward.starter_bonus', tr('첫 10개 등록 보너스 (원)')),
    ('reward.first_registration', tr('아무도 안 올린 제품 (원)')),
    ('reward.extra_registration', tr('11~20번째 개당 (원)')),
    ('reward.referral_bonus', tr('초대 보상, 두 사람 각각 (원)')),
    ('reward.first_order_bonus', tr('첫 거래 보너스 (원)')),
    ('reward.daily_registration_limit', tr('하루 등록 한도 (개)')),
    ('reward.pending_days', tr('지급 대기 (일)')),
    ('category_auto_approve_confidence', tr('자동 승인 신뢰도 (0~1)')),
  ];

  @override
  Widget build(BuildContext context) {
    Future<void> act(Future<String> Function() fn) async {
      final msg = await run(context, fn);
      if (msg != null && context.mounted) {
        showNodToast(context, msg);
      }
    }

    Widget btn(String label, Future<String> Function() fn) =>
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: () => act(fn), child: Text(label));

    final mock = gateway is MockGateway ? gateway as MockGateway : null;
    return Scaffold(
      appBar: AppBar(title: Text(tr('데모 도구'))),
      body: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => ListView(padding: const EdgeInsets.all(24), children: [
          Text(gateway.modeLabel, style: TextStyle(color: context.nod.mute)),
          const SizedBox(height: 16),
          Text(tr('다른 사람 동작'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            btn(tr('운영 검수 승인'), gateway.demoReview),
            btn(tr('판매자 연결'), gateway.demoSellerClaim),
            btn(tr('첫 거래'), gateway.demoFirstOrder),
            btn(tr('비서가 확인 요청'), gateway.demoAgentAsks),
            btn(tr('지급 대기 기간 지나기'), () => gateway.demoAdvanceDays(gateway.pendingDays)),
            btn(tr('오늘 재구매 알림 보내기'), gateway.demoRunNotifications),
            btn(tr('엄마가 초대로 가입'), gateway.demoInviteFamily),
          ]),
          if (mock != null) ...[
            const SizedBox(height: 24),
            Text(tr('정책 설정값'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            for (final (path, label) in _fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  key: ValueKey('$path-${mock.policyNumber(path)}'),
                  initialValue: '${mock.policyNumber(path)}',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: label),
                  onFieldSubmitted: (v) {
                    final n = num.tryParse(v);
                    if (n != null && n >= 0) mock.setPolicyNumber(path, n);
                  },
                ),
              ),
            TextButton(onPressed: mock.reset, child: Text(tr('처음부터 다시'))),
          ],
          const SizedBox(height: 16),
          Text(tr('사용 기록 (서버로 보내는 것)'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          Text(tr('가명 키만 붙고 이름·번호·위치·사진은 없어요'), style: TextStyle(color: context.nod.mute)),
          for (final c in track.recent.take(15)) Text(c, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          const SizedBox(height: 16),
          Text(tr('API 호출 기록 (쓰기)'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          for (final c in gateway.callLog.take(20)) Text(c, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
        ]),
      ),
    );
  }
}
