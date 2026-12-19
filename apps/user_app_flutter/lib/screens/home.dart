import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../push.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'agent.dart';
import 'celebrate.dart';
import 'invite.dart';
import 'me.dart';
import 'mission.dart';
import 'my_regs.dart';
import 'notify.dart';
import 'register.dart';
import 'reorder.dart';
import 'rewards.dart';
import 'space.dart';
import 'support.dart' show legalUrl;

/// 아래 탭. 다른 화면에서 탭을 바꿀 때도 씀 (홈의 "전체 14개 ›" 등)
final homeTab = ValueNotifier<int>(0);

const _tabScreens = ['home', 'reorder', 'rewards', 'me'];

/// 하단 메뉴 가운데 콕의 상태: 홈의 할 일 개수 (0이면 눈 감고 쉼)
final kokTodo = ValueNotifier<int>(0);

/// 말풍선을 눌러 넘긴 할 일 개수. 개수가 바뀌면 콕이 다시 말한다.
final kokBubbleSeen = ValueNotifier<int>(0);

class HomeShell extends StatelessWidget {
  const HomeShell({super.key});

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<int>(
      valueListenable: homeTab,
      builder: (context, tab, _) {
        track.setBase(_tabScreens[tab]);
        return Scaffold(
          extendBody: true,
          body: Stack(children: [
            SafeArea(bottom: false, child: const [HomeTab(), ReorderTab(), RewardsTab(), MeTab()][tab]),
            const ApprovalCelebrate(),
            const KokCelebrate(),
            const LegalRevisionNotice(),
          ]),
          bottomNavigationBar: NodTabBar(
            selected: tab,
            onSelect: (i) => homeTab.value = i,
            onKok: () {
              NodHaptics.tap();
              startRegistration(context);
            },
          ),
        );
      },
    );
  }
}

/// 약관·개인정보처리방침이 개정되면(관제에서 '알림'을 켜고 올린 버전) 앱을 열 때 한 번 팝업으로 알린다.
/// 확인을 누르면 서버에 남겨 다시 띄우지 않는다. 개정 뒤 가입한 사람에게는 서버가 보내지 않는다.
class LegalRevisionNotice extends StatefulWidget {
  const LegalRevisionNotice({super.key});

  /// 이번 실행에서 이미 확인했는지
  static bool checked = false;

  @override
  State<LegalRevisionNotice> createState() => _LegalRevisionNoticeState();
}

class _LegalRevisionNoticeState extends State<LegalRevisionNotice> {
  @override
  void initState() {
    super.initState();
    if (!LegalRevisionNotice.checked) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    LegalRevisionNotice.checked = true;
    final List<Json> items;
    try {
      items = ((await gateway.legalPending())['items'] as List).cast<Json>();
    } catch (_) {
      return; // 알림은 덤: 못 불러오면 다음에
    }
    for (final it in items) {
      if (!mounted) return;
      await showDialog<void>(
        context: context,
        barrierDismissible: false,
        builder: (ctx) {
          final eff = DateTime.parse(it['effective_at'] as String).toLocal();
          final nod = ctx.nod;
          return AlertDialog(
            key: Key('legal-${it['doc']}'),
            title: Text(tr('{0}이 바뀌어요', [tr(it['title'] as String)])),
            content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(tr('{0}월 {1}일부터 시행돼요', [eff.month, eff.day]), style: TextStyle(color: nod.mute, fontSize: 14)),
              const SizedBox(height: 12),
              Text(it['summary'] as String, style: const TextStyle(height: 1.5)),
            ]),
            actions: [
              TextButton(onPressed: () => launchUrl(Uri.parse(legalUrl(it['doc'] as String))), child: Text(tr('전문 보기'))),
              FilledButton(
                key: const Key('legal-ok'),
                onPressed: () {
                  gateway.legalAck(it['doc'] as String, (it['version'] as num).toInt()).catchError((_) => <String, dynamic>{});
                  Navigator.of(ctx).pop();
                },
                child: Text(tr('확인했어요')),
              ),
            ],
          );
        },
      );
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

/// 받을 수 있는 리워드가 있으면 앱을 열 때 콕이 위에서 내려와 알려 주고 3초 춤춘다.
/// 조건: 계좌로 받기가 열려 있고(payout.bank_withdraw), 쓸 수 있는 리워드가 최소 금액 이상. 앱을 켤 때 한 번.
class KokCelebrate extends StatefulWidget {
  const KokCelebrate({super.key});

  /// 이번 실행에서 이미 보여 줬는지 (탭을 바꿔도 다시 나오지 않게)
  static bool shown = false;

  @override
  State<KokCelebrate> createState() => _KokCelebrateState();
}

class _KokCelebrateState extends State<KokCelebrate> with SingleTickerProviderStateMixin {
  late final AnimationController _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 3600));
  int? _amount;

  @override
  void initState() {
    super.initState();
    if (!KokCelebrate.shown) _check();
  }

  Future<void> _check() async {
    try {
      await ApprovalCelebrate.idle(); // 승인 축하가 먼저, 끝난 뒤에
      final l = await gateway.rewardLedger();
      final payout = ((l['program'] as Map?)?['payout'] as Map?) ?? gateway.reward('payout');
      final balance = ((l['balance'] as Map?)?['amount'] as num? ?? 0).toInt();
      final min = (payout['min_withdraw'] as num? ?? 0).toInt();
      if (payout['bank_withdraw'] != true || balance <= 0 || balance < min || !mounted || KokCelebrate.shown) return;
      KokCelebrate.shown = true;
      setState(() => _amount = balance);
      await _c.forward();
      if (mounted) setState(() => _amount = null);
    } catch (_) {
      // 축하는 덤: 못 불러와도 조용히 넘어간다
    }
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final amount = _amount;
    if (amount == null) return const SizedBox.shrink();
    final nod = context.nod;
    final on = Theme.of(context).colorScheme.surface;
    return Positioned(
      left: 16,
      right: 16,
      top: MediaQuery.paddingOf(context).top + 8,
      child: AnimatedBuilder(
        animation: _c,
        builder: (context, child) {
          final t = _c.value * 3.6; // 초
          // 0.3초 내려오고, 3초 춤추고, 0.3초 올라간다
          final slide = t < 0.3 ? t / 0.3 : (t > 3.3 ? (3.6 - t) / 0.3 : 1.0);
          final dance = t >= 0.3 && t <= 3.3;
          final beat = dance ? math.sin((t - 0.3) * math.pi * 4) : 0.0; // 초당 두 번
          return Opacity(
            opacity: slide.clamp(0.0, 1.0),
            child: Transform.translate(
              offset: Offset(0, -80 * (1 - slide)),
              child: Material(
                key: const Key('kok-celebrate'),
                color: on,
                borderRadius: BorderRadius.circular(20),
                elevation: 10,
                shadowColor: Colors.black54,
                child: InkWell(
                  borderRadius: BorderRadius.circular(20),
                  onTap: () {
                    _c.stop();
                    setState(() => _amount = null);
                    homeTab.value = 2;
                  },
                  child: Padding(
                    padding: const EdgeInsets.fromLTRB(8, 8, 16, 8),
                    child: Row(children: [
                      Transform.translate(
                        offset: Offset(0, -6 * beat.abs()),
                        child: Transform.rotate(angle: 0.18 * beat, child: const Jelly(JellyPose.reward, size: 64)),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                          Text.rich(
                            TextSpan(children: [
                              TextSpan(text: tr('축하해요! ')),
                              TextSpan(text: won(amount), style: TextStyle(color: nod.red)),
                              TextSpan(text: tr(' 받을 수 있어요')),
                            ]),
                            style: TextStyle(color: nod.ink, fontSize: 16, fontWeight: NodType.strong),
                          ),
                          const SizedBox(height: 2),
                          Text(tr('눌러서 리워드 받으러 가기'), style: TextStyle(color: nod.mute, fontSize: 13)),
                        ]),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 하단 메뉴: 홈 · 재구매 · [가운데 3D 콕 = 찍기] · 리워드 · 내 정보.
/// 선택은 굵은 글자 + 빨간 점(로고의 마침표). 콕은 메뉴 위로 조금 올라와 있다.
class NodTabBar extends StatelessWidget {
  const NodTabBar({super.key, required this.selected, required this.onSelect, required this.onKok});
  final int selected;
  final ValueChanged<int> onSelect;
  final VoidCallback onKok;

  static List<(String, NodGlyph)> get _items => [(tr('홈'), NodGlyph.home), (tr('재구매'), NodGlyph.reorder), (tr('리워드'), NodGlyph.coins), (tr('내 정보'), NodGlyph.person)];

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final bottom = MediaQuery.paddingOf(context).bottom;
    Widget item(int i) {
      final (label, glyph) = _items[i];
      final on = i == selected;
      final color = on ? nod.ink : nod.mute;
      return Expanded(
        child: Semantics(
          selected: on,
          button: true,
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (i != selected) NodHaptics.select();
              onSelect(i);
            },
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              NodIcon(glyph, color: color),
              const SizedBox(height: 3),
              // 긴 언어(몽골어 등)도 한 줄: 칸보다 길면 글자를 조금 줄인다
              FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(label, maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11, height: 1.25, color: color, fontWeight: on ? NodType.strong : FontWeight.w400)),
              ),
              const SizedBox(height: 3),
              Container(width: 4, height: 4, decoration: BoxDecoration(shape: BoxShape.circle, color: on ? nod.red : Colors.transparent)),
            ]),
          ),
        ),
      );
    }

    // 할 일이 있으면 콕이 메뉴 위 검정 말풍선으로 말한다. 누르면 홈의 할 일로 가고 접힌다.
    return ListenableBuilder(
      listenable: Listenable.merge([kokTodo, kokBubbleSeen]),
      builder: (context, _) {
        final todo = kokTodo.value;
        final talk = todo > 0 && todo != kokBubbleSeen.value;
        final b = talk ? 40.0 : 0.0;
        return _bar(context, item, bottom, b, talk ? tr('할 일 {0}개, 같이 볼까요?', [todo]) : null);
      },
    );
  }

  Widget _bar(BuildContext context, Widget Function(int) item, double bottom, double b, String? bubble) {
    final nod = context.nod;
    final cs = Theme.of(context).colorScheme;
    // 콕이 메뉴 위로 올라오는 만큼(28) 위쪽을 비워 둔다. 그 자리도 눌러진다.
    // 휴대폰 글자를 아주 크게 해도 메뉴 글자는 1.5배까지만 (메뉴 높이는 그대로, 화면 내용은 끝까지 커진다)
    return MediaQuery.withClampedTextScaling(
      maxScaleFactor: 1.5,
      child: SizedBox(
      height: b + 28 + 64 + bottom,
      child: Stack(clipBehavior: Clip.none, children: [
        if (bubble != null)
          Positioned(
            left: 0,
            right: 0,
            top: 0,
            child: Center(
              child: GestureDetector(
                key: const Key('kok-bubble'),
                onTap: () {
                  kokBubbleSeen.value = kokTodo.value;
                  onSelect(0);
                },
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                    decoration: BoxDecoration(color: nod.ink, borderRadius: BorderRadius.circular(NodRadius.pill)),
                    child: Text(bubble, style: TextStyle(color: cs.surface, fontSize: 13, height: 1.3, fontWeight: FontWeight.w500)),
                  ),
                  CustomPaint(size: const Size(10, 5), painter: _Tail(nod.ink)),
                ]),
              ),
            ),
          ),
        Positioned(
          left: 0,
          right: 0,
          bottom: 0,
          height: 64 + bottom,
          child: Container(decoration: BoxDecoration(color: cs.surface, border: Border(top: BorderSide(color: nod.line)))),
        ),
        Positioned.fill(
          top: b + 28,
          bottom: bottom,
          child: Row(children: [
            item(0),
            item(1),
            const Expanded(child: SizedBox()),
            item(2),
            item(3),
          ]),
        ),
        // 가운데 콕 (실시간 3D). 누르면 출렁이고 카메라가 열린다.
        Positioned(
          left: 0,
          right: 0,
          top: b,
          bottom: bottom,
          child: Center(
            child: Semantics(
              button: true,
              label: tr('콕 찍기, 제품 찍기'),
              onTap: onKok,
              child: SizedBox(
                width: 80,
                child: Column(children: [
                  TabKok(onTap: onKok),
                  // 남은 높이 안에서: 글자를 크게 해도 넘치지 않고, 넘칠 만큼이면 조금 줄인다
                  Expanded(
                    child: GestureDetector(
                      onTap: onKok,
                      child: Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Align(
                          alignment: Alignment.bottomCenter,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: Text(tr('콕 찍기'), maxLines: 1, softWrap: false, style: TextStyle(fontSize: 11, height: 1.25, fontWeight: NodType.strong, color: nod.ink)),
                          ),
                        ),
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),
      ]),
    ),
    );
  }
}

/// 하단 메뉴 가운데 콕. 앱에 들어오면 반갑게 신나서 끄덕이고(3초), 그다음엔 눈 뜨고 기다린다.
/// 메뉴의 콕은 자지 않는다(사용자 결정 2026-12-17: 들어왔을 때 반겨야 기분이 좋다).
class TabKok extends StatefulWidget {
  const TabKok({super.key, required this.onTap});
  final VoidCallback onTap;

  /// 앱을 켜고 한 번만 반긴다(탭을 오가도 다시 하지 않음). 테스트에서 되돌림.
  static bool greeted = false;

  @override
  State<TabKok> createState() => _TabKokState();
}

class _TabKokState extends State<TabKok> {
  bool _greeting = false;
  Timer? _timer;

  @override
  void initState() {
    super.initState();
    if (!TabKok.greeted && Jelly.motion) {
      TabKok.greeted = true;
      _greeting = true;
      _timer = Timer(const Duration(seconds: 3), () {
        if (mounted) setState(() => _greeting = false);
      });
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Jelly(
        _greeting ? JellyPose.nod : JellyPose.hello,
        key: const Key('shoot'),
        size: 66,
        onTap: widget.onTap,
      );
}

class _Tail extends CustomPainter {
  _Tail(this.color);
  final Color color;
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(0, 0)
      ..lineTo(size.width, 0)
      ..lineTo(size.width / 2, size.height)
      ..close();
    canvas.drawPath(path, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_Tail old) => old.color != color;
}

Future<Json> _loadHome() async {
  await applyPendingInvite(); // 초대 링크로 가입했으면 추천인 연결 (한 번)
  unawaited(Push.start()); // 로그인한 뒤 한 번: 알림 허용 묻고 푸시 토큰 등록 (실패해도 홈은 그대로)
  final r = await Future.wait([gateway.rewardLedger(), gateway.confirmationList(), gateway.registrationList(), gateway.reorderList(), gateway.inboxList()]);
  return {'unread': r[4]['unread'], 'ledger': r[0], 'confirmations': r[1]['confirmations'], 'registrations': r[2]['registrations'], 'reorder': r[3]['items']};
}

/// 오늘 기준 며칠 뒤인지 ("오늘", "3일 뒤", "2일 지남")
String dueText(String due, {DateTime? today}) {
  final t = today ?? DateTime.now();
  final d = DateTime.parse(due).difference(DateTime(t.year, t.month, t.day)).inDays;
  if (d == 0) return tr('오늘');
  return d > 0 ? tr('{0}일 뒤', [d]) : tr('{0}일 지남', [-d]);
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
        final todo = confirms.length + needPhoto.length;
        final missionTodo = (ledger['mission'] as Map?)?['enabled'] == true && (ledger['mission'] as Map)['level'] == 2 && (((ledger['mission'] as Map)['to_write_count'] as num?) ?? 0) > 0 ? 1 : 0;
        WidgetsBinding.instance.addPostFrameCallback((_) => kokTodo.value = todo);
        void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
        final nod = context.nod;
        final mute = onDarkMute(context);

        // 첫 10개 진행
        final prog = (ledger['progress'] as Json?) ?? const {};
        final mission = (ledger['mission'] as Json?) ?? const {};
        // 승인됐지만 확인 기간(정책 pending_days) 중인 리워드: 홈 큰 숫자(확정 금액)에는 아직 안 들어간다
        final pendingAmount = ((ledger['pending'] as Json?)?['amount'] as num? ?? 0).toInt();
        final pendingDates = [
          for (final e in (ledger['entries'] as List? ?? const []).cast<Json>())
            if (e['status'] == 'pending' && e['available_at'] is String) DateTime.tryParse(e['available_at'] as String)?.toLocal(),
        ].whereType<DateTime>().toList()..sort();
        final nextPay = pendingDates.isEmpty ? null : pendingDates.first;
        final st = ((ledger['program'] as Json?)?['starter_bonus'] as Map?) ?? gateway.reward('starter_bonus');
        final count = (st['count'] as num).toInt();
        final done = ((prog['approved'] as num?) ?? 0).toInt().clamp(0, count);

        // 할 일 한 줄: 높이 64, 오른쪽 작은 버튼 (찍기·확인 = 검정, 보기 = 회색)
        Widget task({Key? key, required Widget icon, required String title, required String sub, required String action, required VoidCallback onTap, bool primary = false}) =>
            Pressable(
              key: key,
              onTap: onTap,
              scale: 0.98,
              child: Container(
                constraints: const BoxConstraints(minHeight: 64),
                padding: const EdgeInsets.fromLTRB(20, 10, 20, 10),
                color: Colors.transparent,
                child: Builder(builder: (context) {
                  final big = bigText(context);
                  final button = Container(
                    constraints: const BoxConstraints(minHeight: 34),
                    padding: EdgeInsets.symmetric(horizontal: 14, vertical: big ? 8 : 0),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(color: primary ? nod.ink : nod.fill, borderRadius: BorderRadius.circular(NodRadius.smallButton)),
                    child: Text(action,
                        style: TextStyle(fontSize: 14, fontWeight: NodType.strong, color: primary ? Theme.of(context).colorScheme.surface : nod.ink)),
                  );
                  final texts = Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // 외국어는 길어서 두 줄까지 (글자를 크게 하면 줄 수 제한 없이)
                    Text(title, maxLines: big ? null : 2, overflow: big ? null : TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: NodType.strong, height: 1.3)),
                    const SizedBox(height: 2),
                    Text(sub, maxLines: big ? null : 1, overflow: big ? null : TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: nod.mute)),
                  ]);
                  // 글자를 크게 하면 버튼을 글 아래로 내린다 (옆에 두면 글이 한두 글자씩 세로로 깨진다)
                  if (big) {
                    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(crossAxisAlignment: CrossAxisAlignment.start, children: [IconTile(icon), const SizedBox(width: 14), Expanded(child: texts)]),
                      const SizedBox(height: 8),
                      Align(alignment: Alignment.centerRight, child: button),
                    ]);
                  }
                  return Row(children: [IconTile(icon), const SizedBox(width: 14), Expanded(child: texts), const SizedBox(width: 12), button]);
                }),
              ),
            );

        final tasks = <Widget>[
          if (regs.isEmpty) // 처음 들어온 사람: 할 일 = 첫 제품 찍기
            task(
              key: const Key('home-first-scan'),
              icon: const Icon(Icons.photo_camera_outlined),
              title: tr('첫 제품을 찍어 볼까요?'),
              sub: tr('{0}개 찍으면 {1}', [count, won(st['amount'] as num)]),
              action: tr('찍기'),
              primary: true,
              onTap: () => startRegistration(context),
            )
          else if (done < count)
            task(
              key: const Key('home-more-scan'),
              icon: const Icon(Icons.photo_camera_outlined),
              title: tr('제품 {0}개 더 찍기', [count - done]),
              sub: tr('다 찍으면 {0}', [won(st['amount'] as num)]),
              action: tr('찍기'),
              primary: true,
              onTap: () => startRegistration(context),
            ),
          if (mission['enabled'] == true && mission['level'] == 2 && ((mission['to_write_count'] as num?) ?? 0) > 0)
            task(
              key: const Key('home-review'),
              icon: const Icon(Icons.edit_note),
              title: tr('사용기 쓰고 등록 칸 +{0}', [mission['slots_per_review']]),
              sub: tr('1개마다 {0} · {1}/{2}', [won(((mission['review_amount'] as Map?)?['amount'] as num?) ?? 0), mission['reviews_done'], mission['reviews_needed']]),
              action: tr('쓰기'),
              primary: (mission['remaining'] as num? ?? 0) <= 0,
              onTap: () => openReviews(context),
            ),
          for (final c in confirms)
            task(
              icon: const Icon(Icons.shopping_cart_outlined),
              title: tr('비서가 사도 되냐고 물어요'),
              sub: '${c['product_title']} · ${won(c['amount']['amount'] as int)}',
              action: tr('확인'),
              primary: true,
              onTap: () => open(ConfirmPage(confirmation: c)),
            ),
          for (final r in needPhoto)
            task(
              icon: const Icon(Icons.refresh),
              title: tr('{0} 다시 찍기', [(r['extracted']?['title'] as String?) ?? tr('제품')]),
              sub: ((r['requested_photos'] as List?) ?? const []).contains('front') ? tr('앞면 이름이 잘 안 보였어요') : tr('바코드가 잘 안 보였어요'),
              action: tr('보기'),
              onTap: () => open(ResultPage(registration: r, shot: Shot(fingerprint: 'home-${r['registration_id']}'))),
            ),
          if (reviewing > 0)
            task(
              key: const Key('home-reviewing'),
              icon: const Icon(Icons.hourglass_empty),
              title: tr('확인 중인 등록 {0}건', [reviewing]),
              sub: tr('확인되면 처음 등록한 제품만 쌓여요'),
              action: tr('보기'),
              onTap: () => MyRegsPage.open(context, filter: 'reviewing'),
            ),
        ];

        return ListView(
          padding: const EdgeInsets.only(bottom: 140),
          children: [
            TabHeader(leading: const NodLogo(height: 20), actions: [InboxBell(unread: d['unread'] as int)]),
            // 중심 블록: 모은 리워드 (카드 전체가 버튼)
            NodCard(
              key: const Key('home-rewards'),
              dark: true,
              onTap: () => homeTab.value = 2,
              padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
              margin: const EdgeInsets.fromLTRB(20, 4, 20, 0),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Row(children: [
                  Expanded(child: Text(tr('모은 리워드'), style: TextStyle(fontSize: 15, color: mute))),
                  Text(tr('내역 ›'), style: TextStyle(fontSize: 14, color: mute)),
                ]),
                const SizedBox(height: 6),
                FittedBox(
                  alignment: Alignment.centerLeft,
                  fit: BoxFit.scaleDown,
                  child: BigWon(ledger['balance']['amount'] as int),
                ),
                if (pendingAmount > 0) ...[
                  const SizedBox(height: 4),
                  Text(
                    kw(tr('들어올 리워드 {0}{1}', [won(pendingAmount), nextPay == null ? '' : tr(' · {0}월 {1}일부터', [nextPay.month, nextPay.day])])),
                    key: const Key('home-pending'),
                    semanticsLabel: tr('들어올 리워드 {0}', [won(pendingAmount)]),
                    style: TextStyle(fontSize: 14, color: mute, fontFeatures: NodType.tabular),
                  ),
                ],
                if (done < count) ...[
                  const SizedBox(height: 18),
                  _StarterBar(done: done, total: count),
                  const SizedBox(height: 10),
                  // 한 줄에 안 들어가면(긴 언어·큰 글자) 두 줄로: 억지로 넣으면 글자가 세로로 깨진다
                  Wrap(alignment: WrapAlignment.spaceBetween, spacing: 12, runSpacing: 2, children: [
                    Text(tr('첫 {0}개 {1}/{2}', [count, done, count]), style: TextStyle(fontSize: 13, color: mute, fontFeatures: NodType.tabular)),
                    Text(tr('{0}개 더 찍으면 +{1}', [count - done, won(st['amount'] as num)]), style: const TextStyle(fontSize: 13, fontWeight: NodType.strong)),
                  ]),
                ],
              ]),
            ),
            if (mission['enabled'] == true && (mission['level'] as num? ?? 1) >= 2) MissionCard(mission: mission),
            SectionTitle(tasks.isEmpty ? tr('할 일 없음') : tr('할 일'), count: regs.isEmpty ? 1 : todo + missionTodo),
            if (tasks.isEmpty)
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 0, 20, 4),
                child: Text(tr('새로 할 일이 생기면 콕이 알려 드려요.'), style: TextStyle(fontSize: 15, color: nod.mute)),
              )
            else
              NodCard(padding: const EdgeInsets.symmetric(vertical: 8), child: Column(children: tasks)),
            SectionTitle(tr('곧 떨어져요'), action: reorder.isEmpty ? null : tr('전체 {0} ›', [reorder.length]), onAction: () => homeTab.value = 1),
            if (due.isEmpty)
              NodCard(
                key: const Key('home-due-empty'),
                child: Builder(builder: (context) {
                  final big = bigText(context);
                  final button = Pressable(
                    key: const Key('home-set-cycle'),
                    onTap: () => homeTab.value = 1,
                    child: Container(
                      constraints: const BoxConstraints(minHeight: 34),
                      padding: EdgeInsets.symmetric(horizontal: 14, vertical: big ? 8 : 0),
                      alignment: Alignment.center,
                      decoration: BoxDecoration(color: nod.fill, borderRadius: BorderRadius.circular(NodRadius.smallButton)),
                      child: Text(tr('주기 정하기'), style: TextStyle(fontSize: 14, fontWeight: NodType.strong)),
                    ),
                  );
                  final text = Text(kw(tr('제품에 주기를 정하면 떨어지기 전에 알려 드려요')), style: TextStyle(fontSize: 15, color: nod.mute, height: 1.4));
                  const kok = SizedBox(width: 52, height: 52, child: FittedBox(child: Jelly(JellyPose.sleep, size: 52)));
                  // 글자를 크게 하면 버튼을 글 아래로
                  if (big) {
                    return Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      kok,
                      const SizedBox(width: 14),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [text, const SizedBox(height: 8), button])),
                    ]);
                  }
                  return Row(children: [
                    kok,
                    const SizedBox(width: 14),
                    Expanded(child: text),
                    const SizedBox(width: 12),
                    ConstrainedBox(constraints: const BoxConstraints(maxWidth: 140), child: FittedBox(fit: BoxFit.scaleDown, child: button)),
                  ]);
                }),
              )
            else
              NodCard(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Column(children: [
                  for (final it in due.take(4))
                    Pressable(
                      onTap: () => open(ReorderDetailPage(productId: it['product_id'] as String)),
                      scale: 0.98,
                      child: Container(
                        color: Colors.transparent,
                        padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                        child: _DueRow(item: it),
                      ),
                    ),
                  // 다 보기: 3D 우리 집 (방마다 급한 제품)
                  Pressable(
                    key: const Key('home-space'),
                    onTap: () => SpacePage.open(context),
                    scale: 0.98,
                    child: Container(
                      color: Colors.transparent,
                      padding: const EdgeInsets.fromLTRB(20, 12, 20, 12),
                      child: Row(children: [
                        Icon(Icons.home_outlined, size: 22, color: nod.ink),
                        const SizedBox(width: 12),
                        Expanded(child: Text(tr('우리 집에서 모두 보기'), style: const TextStyle(fontSize: 15, fontWeight: NodType.strong))),
                        Icon(Icons.chevron_right, size: 20, color: nod.mute),
                      ]),
                    ),
                  ),
                ]),
              ),
          ],
        );
      },
    );
  }
}


/// 남은 날 (오늘 기준). 지난 것은 음수.
int daysLeft(String due, {DateTime? today}) {
  final t = today ?? DateTime.now();
  return DateTime.parse(due).difference(DateTime(t.year, t.month, t.day)).inDays;
}

/// 남은 양 (0~1): 주기 중 남은 날의 비율
double leftRatio(Json it) {
  final c = it['cycle_days'] as int?;
  final due = it['due_at'] as String?;
  if (c == null || due == null || c <= 0) return 1;
  return (daysLeft(due) / c).clamp(0.0, 1.0);
}

class _DueRow extends StatelessWidget {
  const _DueRow({required this.item});
  final Json item;
  @override
  Widget build(BuildContext context) {
    final d = daysLeft(item['due_at'] as String);
    final soon = d <= 7;
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Row(children: [
        Expanded(child: Text(item['title'] as String, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 16, fontWeight: NodType.medium))),
        if (item['auto_order'] == true) ...[
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: context.nod.ink, borderRadius: BorderRadius.circular(NodRadius.chip)),
            child: Text(tr('비서'), style: TextStyle(fontSize: 11, fontWeight: NodType.strong, color: Theme.of(context).colorScheme.surface)),
          ),
          const SizedBox(width: 8),
        ],
        Text(dueText(item['due_at'] as String),
            style: TextStyle(fontSize: 15, fontWeight: NodType.strong, color: soon ? context.nod.red : context.nod.mute, fontFeatures: NodType.tabular)),
      ]),
      const SizedBox(height: 8),
      RemainBar(leftRatio(item), strong: soon),
    ]);
  }
}

/// 검정 카드 위 10칸 진행. 다 찬 칸은 흰색, 마지막 칸은 빨강(받는 날).
class _StarterBar extends StatelessWidget {
  const _StarterBar({required this.done, required this.total});
  final int done;
  final int total;
  @override
  Widget build(BuildContext context) {
    final cs = Theme.of(context).colorScheme;
    return Row(children: [
      for (var i = 0; i < total; i++) ...[
        if (i > 0) const SizedBox(width: 3),
        Expanded(
          child: Container(
            height: 5,
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(3),
              // 다 채우면 마지막 칸만 빨강 (전에는 빈칸. 0/10인데 빨간 칸이 차 보이던 문제)
              color: i < done ? (done >= total && i == total - 1 ? context.nod.red : cs.surface) : cs.surface.withValues(alpha: 0.22),
            ),
          ),
        ),
      ],
    ]);
  }
}

