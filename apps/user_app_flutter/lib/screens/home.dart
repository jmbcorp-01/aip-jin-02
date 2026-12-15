import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'agent.dart';
import 'invite.dart';
import 'me.dart';
import 'notify.dart';
import 'register.dart';
import 'reorder.dart';
import 'rewards.dart';

/// 아래 탭. 다른 화면에서 탭을 바꿀 때도 씀 (홈의 "전체 14개 ›" 등)
final homeTab = ValueNotifier<int>(0);

const _tabScreens = ['home', 'reorder', 'rewards', 'me'];

class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: homeTab,
      builder: (context, tab, _) {
        track.setBase(_tabScreens[tab]);
        return Scaffold(
        body: SafeArea(child: const [HomeTab(), ReorderTab(), RewardsTab(), MeTab()][tab]),
        bottomNavigationBar: NavigationBar(
          selectedIndex: tab,
          onDestinationSelected: (i) => homeTab.value = i,
          destinations: const [
            NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '홈'),
            NavigationDestination(icon: Icon(Icons.replay_outlined), selectedIcon: Icon(Icons.replay), label: '재구매'),
            NavigationDestination(icon: Icon(Icons.savings_outlined), selectedIcon: Icon(Icons.savings), label: '리워드'),
            NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '내 정보'),
          ],
        ),
      );
      },
    );
  }
}

Future<Json> _loadHome() async {
  await applyPendingInvite(); // 초대 링크로 가입했으면 추천인 연결 (한 번)
  final r = await Future.wait([gateway.rewardLedger(), gateway.confirmationList(), gateway.registrationList(), gateway.reorderList(), gateway.inboxList()]);
  return {'unread': r[4]['unread'], 'ledger': r[0], 'confirmations': r[1]['confirmations'], 'registrations': r[2]['registrations'], 'reorder': r[3]['items']};
}

/// 오늘 기준 며칠 뒤인지 ("오늘", "3일 뒤", "2일 지남")
String dueText(String due, {DateTime? today}) {
  final t = today ?? DateTime.now();
  final d = DateTime.parse(due).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (d == 0) return '오늘';
  return d > 0 ? '$d일 뒤' : '${-d}일 지남';
}

class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return Loaded(
      load: _loadHome,
      builder: (context, d) {
        final ledger = d['ledger'] as Json;
        final confirms = (d['confirmations'] as List).cast<Json>().where((c) => c['status'] == 'pending').toList();
        final regs = (d['registrations'] as List).cast<Json>();
        final needPhoto = regs.where((r) => r['status'] == 'needs_photo').toList();
        final reviewing = regs.where((r) => r['status'] == 'pending_review').length;
        final reorder = (d['reorder'] as List).cast<Json>();
        final due = reorder.where((i) => i['due_at'] != null).toList()
          ..sort((a, b) => (a['due_at'] as String).compareTo(b['due_at'] as String));
        final todo = confirms.length + needPhoto.length + (reviewing > 0 ? 1 : 0);
        void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));

        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 8, 12, 4),
              child: Row(children: [
                const NodLogo(height: 20),
                const Spacer(),
                InboxBell(unread: d['unread'] as int),
              ]),
            ),
            Expanded(
              child: ListView(
                children: [
                  Panel(
                    padding: const EdgeInsets.fromLTRB(24, 22, 12, 18),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      Expanded(child: BigAmount(won(ledger['balance']['amount'] as int), label: '모은 리워드')),
                      TextButton(
                        key: const Key('home-rewards'),
                        onPressed: () => homeTab.value = 2,
                        style: TextButton.styleFrom(foregroundColor: context.nod.mute, minimumSize: const Size(0, 44)),
                        child: const Text('내역 ›'),
                      ),
                    ]),
                  ),
                  Panel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SectionHead(todo == 0 ? '할 일 없음' : '할 일 $todo'),
                      if (todo == 0) const _Empty('새로 할 일이 생기면 여기에 보여요.'),
                      for (final c in confirms)
                        Row2(
                          dot: context.nod.red,
                          title: '비서가 사도 되는지 물어봐요',
                          sub: '${c['product_title']} · ${won(c['amount']['amount'] as int)}',
                          onTap: () => open(ConfirmPage(confirmation: c)),
                        ),
                      for (final r in needPhoto)
                        Row2(
                          dot: context.nod.red,
                          title: '바코드 사진이 필요해요',
                          sub: (r['extracted']?['title'] as String?) ?? '등록한 제품',
                          onTap: () => open(
                            ResultPage(
                              registration: r,
                              shot: Shot(fingerprint: 'home-${r['registration_id']}'),
                            ),
                          ),
                        ),
                      if (reviewing > 0) Row2(dot: context.nod.line, title: '확인 중인 등록 $reviewing건', sub: '승인되면 처음 등록한 제품만 적립돼요', strong: false),
                    ]),
                  ),
                  Panel(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                      SectionHead('곧 떨어져요', action: reorder.isEmpty ? null : '전체 ${reorder.length}개 ›', onAction: () => homeTab.value = 1),
                      if (due.isEmpty) const _Empty('등록한 제품에 주기를 정하면 떨어질 때쯤 알려 드려요.', jelly: false),
                      for (final it in due.take(3))
                        Row2(
                          title: it['title'] as String,
                          sub: [cycleText(it['cycle_days'] as int?), if (it['auto_order'] == true) '비서가 주문'].join(' · '),
                          trailing: Text(dueText(it['due_at'] as String), style: const TextStyle(fontSize: 14, fontFeatures: NodType.tabular)),
                          onTap: () => open(ReorderDetailPage(productId: it['product_id'] as String)),
                        ),
                    ]),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: FilledButton(
                key: const Key('shoot'),
                onPressed: () => startRegistration(context),
                child: Text.rich(
                  TextSpan(
                    children: [
                      const TextSpan(text: '제품 찍기'),
                      TextSpan(
                        text: '  · 처음 등록 ${won(gateway.rewardAmount('first_registration'))}',
                        style: const TextStyle(fontWeight: FontWeight.w400),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _Empty extends StatelessWidget {
  const _Empty(this.text, {this.jelly = true});
  final String text;
  final bool jelly; // 한 화면에 젤리 도트는 하나만
  @override
  Widget build(BuildContext context) => Padding(
    padding: EdgeInsets.fromLTRB(jelly ? 12 : 20, jelly ? 4 : 8, 20, jelly ? 14 : 18),
    child: Row(children: [
      if (jelly) ...[const Jelly(JellyPose.sleep, size: 56), const SizedBox(width: 8)],
      Expanded(child: Text(text, style: TextStyle(color: context.nod.mute))),
    ]),
  );
}
