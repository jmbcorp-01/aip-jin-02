import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../push.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'home.dart';
import 'register.dart';
import 'reorder.dart';

/// 재구매 알림 화면 (시안: UserNotifyLock·UserReorderAsk·UserAutoOrderAsk·UserNotifySettings).
/// 서버가 하루 한 번(기본 오전 9시) 모아 보내고, 앱에서는 알림함으로 다시 볼 수 있다.

List<String> get _weekdays => [tr('월요일'), tr('화요일'), tr('수요일'), tr('목요일'), tr('금요일'), tr('토요일'), tr('일요일')];

/// "11월 21일 (27일 전)"
String dayAgo(String iso, {DateTime? today}) {
  final d = DateTime.parse(iso).toLocal();
  final t = today ?? DateTime.now();
  final n = DateTime(
    t.year,
    t.month,
    t.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  return tr('{0}월 {1}일 ({2})', [d.month, d.day, n <= 0 ? tr('오늘') : tr('{0}일 전', [n])]);
}

/// "12월 19일 금요일"
String dayName(String iso) {
  final d = DateTime.parse(iso);
  return tr('{0}월 {1}일 {2}', [d.month, d.day, _weekdays[d.weekday - 1]]);
}

String hourText(int h) =>
    h < 12 ? tr('오전 {0}:00', [h]) : (h == 12 ? tr('오후 12:00') : tr('오후 {0}:00', [h - 12]));

void _open(BuildContext context, Json n) {
  if (n['kind'] == 'registration' || n['product_id'] == null) {
    Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => NoticeDetailPage(item: n)));
    return;
  }
  final page = n['kind'] == 'auto_order_heads_up'
      ? AutoOrderAskPage(productId: n['product_id'] as String)
      : ReorderAskPage(productId: n['product_id'] as String);
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// 등록 확인 결과 같은 글 알림: 전체 글 + 다음에 할 일 버튼 하나
class NoticeDetailPage extends StatelessWidget {
  const NoticeDetailPage({super.key, required this.item});
  final Json item;

  String get _status {
    final s = item['status'] as String?;
    if (s != null) return s;
    final t = item['title'] as String? ?? '';
    if (t.startsWith('등록하지 못했어요')) return 'rejected';
    if (t.startsWith('확인됐어요')) return 'approved';
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final status = _status;
    final rewarded =
        status == 'approved' && (item['body'] as String? ?? '').contains('원');
    void toTab(int i) {
      Navigator.of(context).popUntil((r) => r.isFirst);
      homeTab.value = i;
    }

    final created = item['created_at'] as String?;
    return StepPage(
      key: const Key('notice-detail'),
      title: item['title'] as String? ?? tr('알림'),
      subtitle: item['body'] as String?,
      child: created == null
          ? null
          : Align(
              alignment: Alignment.topLeft,
              child: Text(
                dayAgo(created),
                style: TextStyle(color: context.nod.mute),
              ),
            ),
      primaryLabel: switch (status) {
        'rejected' => tr('다시 찍기'),
        'approved' => rewarded ? tr('리워드 보기') : tr('재구매 목록 보기'),
        _ => tr('확인'),
      },
      onPrimary: () {
        switch (status) {
          case 'rejected':
            final nav = Navigator.of(context);
            nav.popUntil((r) => r.isFirst);
            nav.push(
              MaterialPageRoute(
                builder: (_) => const TrackScreen('scan', child: ScanPage()),
              ),
            );
          case 'approved':
            toTab(rewarded ? 2 : 1);
          default:
            Navigator.of(context).pop();
        }
      },
    );
  }
}

/// 화면을 닫고 아래에 한 줄 알림
void _doneWith(BuildContext context, String msg) {
  showNodToast(context, msg);
  NodHaptics.success();
  Navigator.of(context).pop();
}

/// 홈 위 종 + 안 읽은 수
class InboxBell extends StatelessWidget {
  const InboxBell({super.key, required this.unread});
  final int unread;
  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('inbox'),
    tooltip: tr('알림'),
    onPressed: () => Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const InboxPage())),
    // 숫자 대신 빨간 점 하나 (하단 메뉴의 선택 점과 같은 말투)
    icon: Badge(
      key: const Key('inbox-dot'),
      isLabelVisible: unread > 0,
      backgroundColor: context.nod.red,
      smallSize: 8,
      child: Semantics(
        label: unread > 0 ? tr('안 읽은 알림 {0}개', [unread]) : null,
        child: const NodIcon(NodGlyph.bell),
      ),
    ),
  );
}

class InboxPage extends StatefulWidget {
  const InboxPage({super.key});
  @override
  State<InboxPage> createState() => _InboxPageState();
}

class _InboxPageState extends State<InboxPage> {
  @override
  void initState() {
    super.initState();
    // 열면 모두 읽음
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final d = await gateway.inboxList();
      if ((d['unread'] as int) > 0 && mounted)
        await run(context, () => gateway.inboxRead());
    });
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.surface,
      appBar: AppBar(
        backgroundColor: Theme.of(context).colorScheme.surface,
        title: Text(tr('알림')),
        actions: [
          IconButton(
            key: const Key('inbox-settings'),
            tooltip: tr('알림 설정'),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NotifySettingsPage()),
            ),
            icon: const Icon(Icons.settings_outlined),
          ),
        ],
      ),
      body: Loaded(
        load: gateway.inboxList,
        builder: (context, d) {
          final items = (d['items'] as List).cast<Json>().toList()
            ..sort(
              (a, b) => ((b['created_at'] as String?) ?? '').compareTo(
                (a['created_at'] as String?) ?? '',
              ),
            );
          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Jelly(JellyPose.sleep, size: 96),
                    const SizedBox(height: 16),
                    Text(
                      tr('받은 알림이 없어요.\n제품이 떨어질 때쯤 아침에 한 번 알려 드려요.'),
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        fontSize: 15,
                        height: 1.5,
                        color: context.nod.mute,
                      ),
                    ),
                  ],
                ),
              ),
            );
          }
          // 오늘 · 이번 주 · 지난 알림으로 묶는다
          final groups = <String, List<Json>>{};
          for (final n in items) {
            final c = n['created_at'] as String?;
            final days = c == null ? 99 : _daysAgo(c);
            groups
                .putIfAbsent(
                  days <= 0 ? tr('오늘') : (days < 7 ? tr('이번 주') : tr('지난 알림')),
                  () => [],
                )
                .add(n);
          }
          return ListView(
            padding: const EdgeInsets.only(bottom: 32),
            children: [
              for (final g in groups.entries) ...[
                SectionTitle(g.key, small: true),
                for (final n in g.value)
                  _InboxRow(
                    key: Key('ntf-${n['product_id'] ?? n['notification_id']}'),
                    item: n,
                    onTap: () => _open(context, n),
                  ),
              ],
            ],
          );
        },
      ),
    );
  }
}

int _daysAgo(String iso) {
  final d = DateTime.parse(iso).toLocal();
  final t = DateTime.now();
  return DateTime(
    t.year,
    t.month,
    t.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
}

/// 알림 한 줄: 왼쪽 동그란 표시, 종류·시간, 제목 두 줄, 본문 전부, 안 읽으면 빨간 점
class _InboxRow extends StatelessWidget {
  const _InboxRow({super.key, required this.item, required this.onTap});
  final Json item;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final unread = item['read_at'] == null;
    final kind = item['kind'] as String?;
    final status =
        item['status'] as String? ??
        ((item['title'] as String? ?? '').startsWith('등록하지 못했어요')
            ? 'rejected'
            : null);
    final bad = kind == 'registration' && status == 'rejected';
    final (label, Widget mark) = switch (kind) {
      'registration' when bad => (
        tr('등록'),
        _Mark(
          bg: NodColors.redTint,
          child: Text(
            '!',
            style: TextStyle(
              fontSize: 17,
              fontWeight: NodType.bold,
              color: nod.red,
            ),
          ),
        ),
      ),
      'registration' => (
        tr('등록'),
        _Mark(
          bg: nod.ink,
          child: Icon(
            Icons.check_rounded,
            size: 20,
            color: Theme.of(context).colorScheme.surface,
          ),
        ),
      ),
      'auto_order_heads_up' => (
        tr('비서 주문'),
        _Mark(
          bg: nod.fill,
          child: Icon(Icons.shopping_cart_outlined, size: 19, color: nod.ink),
        ),
      ),
      'reorder_due' => (
        tr('재구매'),
        _Mark(
          bg: nod.fill,
          child: Icon(Icons.inventory_2_outlined, size: 19, color: nod.ink),
        ),
      ),
      'family' || 'referral' => (
        tr('가족'),
        _Mark(
          bg: nod.fill,
          child: Icon(Icons.person_outline, size: 20, color: nod.ink),
        ),
      ),
      _ => (
        tr('알림'),
        _Mark(
          bg: nod.fill,
          child: Icon(Icons.notifications_none, size: 20, color: nod.ink),
        ),
      ),
    };
    final created = item['created_at'] as String?;
    String when() {
      if (created == null) return '';
      final d = DateTime.parse(created).toLocal();
      final days = _daysAgo(created);
      if (days <= 0) {
        final h = d.hour % 12 == 0 ? 12 : d.hour % 12;
        return '${d.hour < 12 ? tr('오전') : tr('오후')} ${h}:${d.minute.toString().padLeft(2, '0')}';
      }
      return days < 7 ? tr('{0}일 전', [days]) : tr('{0}월 {1}일', [d.month, d.day]);
    }

    return Pressable(
      onTap: onTap,
      scale: 0.98,
      child: Container(
        color: Colors.transparent,
        padding: const EdgeInsets.fromLTRB(20, 14, 20, 14),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            mark,
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Text(
                        '$label · ${when()}',
                        style: TextStyle(
                          fontSize: 13,
                          color: nod.mute,
                          fontFeatures: NodType.tabular,
                        ),
                      ),
                      const Spacer(),
                      if (unread)
                        Container(
                          width: 7,
                          height: 7,
                          decoration: BoxDecoration(
                            color: nod.red,
                            shape: BoxShape.circle,
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 4),
                  Text(
                    item['title'] as String,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      fontSize: 16,
                      height: 1.4,
                      fontWeight: unread ? NodType.bold : NodType.strong,
                    ),
                  ),
                  if ((item['body'] as String?)?.isNotEmpty ?? false) ...[
                    const SizedBox(height: 4),
                    Text(
                      kw(item['body'] as String),
                      style: TextStyle(
                        fontSize: 14,
                        height: 1.5,
                        color: nod.mute,
                      ),
                    ),
                  ],
                  if (bad) ...[
                    const SizedBox(height: 10),
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Pressable(
                        key: Key('ntf-retake-${item['notification_id']}'),
                        onTap: () {
                          final nav = Navigator.of(context);
                          nav.popUntil((r) => r.isFirst);
                          nav.push(
                            MaterialPageRoute(
                              builder: (_) =>
                                  const TrackScreen('scan', child: ScanPage()),
                            ),
                          );
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: nod.ink,
                            borderRadius: BorderRadius.circular(
                              NodRadius.smallButton,
                            ),
                          ),
                          child: Text(
                            tr('다시 찍기'),
                            style: TextStyle(
                              fontSize: 14,
                              fontWeight: NodType.strong,
                              color: Theme.of(context).colorScheme.surface,
                            ),
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Mark extends StatelessWidget {
  const _Mark({required this.bg, required this.child});
  final Color bg;
  final Widget child;
  @override
  Widget build(BuildContext context) => Container(
    width: 40,
    height: 40,
    alignment: Alignment.center,
    decoration: BoxDecoration(color: bg, shape: BoxShape.circle),
    child: child,
  );
}

Future<Json> _loadItem() async {
  final r = await Future.wait([gateway.reorderList(), gateway.mandateGet()]);
  return {'items': r[0]['items'], 'mandate': r[1]['mandate']};
}

Json? _find(Json d, String productId) {
  for (final i in (d['items'] as List).cast<Json>()) {
    if (i['product_id'] == productId) return i;
  }
  return null;
}

Widget _gone(BuildContext context) => Center(
  child: Text(tr('재구매 목록에 없는 제품이에요.'), style: TextStyle(color: context.nod.mute)),
);

/// 표 한 줄: 왼쪽 회색 이름, 오른쪽 값
class _Fact extends StatelessWidget {
  const _Fact(this.label, this.value, {this.action});
  final String label;
  final Widget value;
  final Widget? action;
  @override
  Widget build(BuildContext context) => Container(
    constraints: const BoxConstraints(minHeight: 48),
    decoration: BoxDecoration(
      border: Border(top: BorderSide(color: context.nod.fill)),
    ),
    child: Row(
      children: [
        SizedBox(
          width: 104,
          child: Text(
            label,
            style: TextStyle(fontSize: 14, color: context.nod.mute),
          ),
        ),
        Expanded(
          child: DefaultTextStyle.merge(
            style: const TextStyle(fontSize: 15),
            child: value,
          ),
        ),
        ?action,
      ],
    ),
  );
}

String _won(Json? m, String key) {
  final v = m?[key];
  return v is Map ? won(v['amount'] as int) : '—';
}

/// "곧 떨어져요" 알림을 눌렀을 때
class ReorderAskPage extends StatelessWidget {
  const ReorderAskPage({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Loaded(
        load: _loadItem,
        builder: (context, d) {
          final it = _find(d, productId);
          if (it == null) return _gone(context);
          final cycle = it['cycle_days'] as int?;
          final mandate = d['mandate'] as Json?;
          Future<void> act(Future<Object?> Function() fn, String msg) async {
            final ok = await run(context, fn);
            if (ok != null && context.mounted) {
              _doneWith(context, msg);
            }
          }

          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('곧 떨어져요'),
                    style: TextStyle(
                      fontSize: 14,
                      color: context.nod.red,
                      fontWeight: NodType.strong,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    it['title'] as String,
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 20),
                  _Fact(tr('지난번'), Text(dayAgo(it['last_purchased_at'] as String))),
                  _Fact(
                    tr('보통 쓰는 기간'),
                    Text(
                      cycle == null ? '—' : tr('{0}일', [cycle]),
                      style: const TextStyle(fontFeatures: NodType.tabular),
                    ),
                    action: TextButton(
                      key: const Key('ask-cycle'),
                      style: TextButton.styleFrom(
                        minimumSize: const Size(0, 40),
                      ),
                      onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) =>
                              ReorderDetailPage(productId: productId),
                        ),
                      ),
                      child: Text(tr('바꾸기')),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    tr('비서에게 맡기면 한도(1회 {0}) 안에서 같은 제품을 사요. 처음 보는 판매처면 앱에서 한 번 더 물어봐요.', [_won(mandate, 'per_order')]),
                    style: TextStyle(fontSize: 14, color: context.nod.mute),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('ask-auto'),
                    onPressed: cycle == null
                        ? null
                        : () => act(
                            () => gateway.reorderSetAuto(
                              productId: productId,
                              autoOrder: true,
                              cycleDays: cycle,
                            ),
                            tr('다음부터 비서가 주문해요'),
                          ),
                    child: Text(tr('비서에게 맡기기')),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('ask-snooze'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: () => act(
                            () => gateway.reorderSnooze(productId),
                            tr('7일 뒤 다시 알려 드려요'),
                          ),
                          child: Text(tr('아직 남았어요')),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: OutlinedButton(
                          key: const Key('ask-self'),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size(0, 48),
                          ),
                          onPressed: () => Navigator.of(context).pop(),
                          child: Text(tr('직접 살게요')),
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    alignment: WrapAlignment.center,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        tr('"아직 남았어요"는 7일 뒤 다시 알려요 ·'),
                        style: TextStyle(fontSize: 13, color: context.nod.mute),
                      ),
                      TextButton(
                        key: const Key('ask-stop'),
                        onPressed: () => act(
                          () => gateway.reorderStop(productId),
                          tr('재구매 목록에서 뺐어요'),
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: context.nod.mute,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: Text(
                          tr('이제 안 써요'),
                          style: TextStyle(
                            fontSize: 13,
                            decoration: TextDecoration.underline,
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// "내일 비서가 주문해요" 알림을 눌렀을 때
class AutoOrderAskPage extends StatelessWidget {
  const AutoOrderAskPage({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Loaded(
        load: _loadItem,
        builder: (context, d) {
          final it = _find(d, productId);
          if (it == null) return _gone(context);
          final mandate = d['mandate'] as Json?;
          final due = it['due_at'] as String?;
          return SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    tr('내일 비서가 주문해요'),
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  if (due != null)
                    Text(
                      tr('{0} 오전 9시', [dayName(due)]),
                      style: TextStyle(color: context.nod.mute),
                    ),
                  const SizedBox(height: 20),
                  Text(
                    it['title'] as String,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: NodType.strong,
                    ),
                  ),
                  const SizedBox(height: 12),
                  _Fact(
                    tr('왜 지금'),
                    Text(
                      tr('보통 {0}마다 샀어요 (지난번 {1})', [cycleSpan(it['cycle_days'] as int?), dayAgo(it['last_purchased_at'] as String).split(' (').first]),
                    ),
                  ),
                  _Fact(
                    tr('한도'),
                    Text(
                      tr('1회 {0} · 한 달 {1}', [_won(mandate, 'per_order'), _won(mandate, 'monthly')]),
                    ),
                  ),
                  const Spacer(),
                  FilledButton(
                    key: const Key('auto-skip'),
                    onPressed: () async {
                      final ok = await run(
                        context,
                        () => gateway.reorderSkipNext(productId),
                      );
                      if (ok != null && context.mounted) {
                        _doneWith(context, tr('이번엔 건너뛰어요. 다음 주기에 다시 챙겨요'));
                      }
                    },
                    child: Text(tr('이번엔 건너뛰기')),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    key: const Key('auto-ok'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: Text(tr('괜찮아요, 주문하게 둘게요')),
                  ),
                  Text(
                    tr('자동 주문을 끄려면 재구매 목록에서 이 제품을 누르세요.'),
                    textAlign: TextAlign.center,
                    style: TextStyle(fontSize: 13, color: context.nod.mute),
                  ),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

/// 내 정보 > 알림
class NotifySettingsPage extends StatelessWidget {
  const NotifySettingsPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('알림'))),
      body: Loaded(
        load: gateway.notifyPrefs,
        builder: (context, d) {
          final p = d['prefs'] as Json;
          final hours = (d['hours'] as List).cast<int>();
          Future<void> set(String k, Object v) async {
            await run(context, () => gateway.notifyPrefsUpdate({k: v}));
            // 광고성 정보 수신 동의·철회는 보낸 곳·날짜·결과를 알린다 (정보통신망법 제50조 제7항)
            if (k == 'marketing' && context.mounted) {
              final n = DateTime.now();
              showNodToast(
                context,
                tr('{0}년 {1}월 {2}일, nod.(주식회사 제이엠비코퍼레이션)의 광고성 정보 수신에 {3}했어요.', [n.year, n.month, n.day, v == true ? tr('동의') : tr('동의를 철회')]),
                key: const Key('marketing-receipt'),
                duration: const Duration(seconds: 5),
              );
            }
          }

          Widget sw(String k, String title, String sub) => SwitchListTile(
            key: Key('pref-$k'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text(title, style: const TextStyle(fontSize: 16)),
            subtitle: Text(
              sub,
              style: TextStyle(fontSize: 13, color: context.nod.mute),
            ),
            value: p[k] == true,
            onChanged: (v) => set(k, v),
          );
          final agreed = p['marketing_agreed_at'] as String?;
          return ListView(
            padding: const EdgeInsets.only(bottom: 8),
            children: [
              _PushStatus(
                devices: (d['push'] as Json?)?['devices'] as int? ?? 0,
              ),
              SectionTitle(tr('재구매'), small: true),
              ListGroup(
                children: [
                  sw('reorder_due', tr('곧 떨어져요'), tr('떨어지기 3일 전, 제품마다 한 번')),
                  sw(
                    'auto_order_heads_up',
                    tr('비서가 주문하기 전'),
                    tr('자동 주문 하루 전. 끄면 묻지 않고 주문해요'),
                  ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: Text(tr('알림 시간'), style: TextStyle(fontSize: 16)),
                    subtitle: Text(
                      tr('하루에 한 번 모아서'),
                      style: TextStyle(fontSize: 13, color: context.nod.mute),
                    ),
                    trailing: DropdownButton<int>(
                      key: const Key('pref-hour'),
                      value: p['hour'] as int,
                      underline: const SizedBox(),
                      items: [
                        for (final h in hours)
                          DropdownMenuItem(value: h, child: Text(hourText(h))),
                      ],
                      onChanged: (h) => h == null ? null : set('hour', h),
                    ),
                  ),
                ],
              ),
              SectionTitle(tr('리워드·주문'), small: true),
              ListGroup(
                children: [
                  sw('rewards', tr('리워드 들어옴'), tr('적립·지급 확정')),
                  sw('orders', tr('주문·배송'), tr('결제, 출고, 도착')),
                ],
              ),
              SectionTitle(tr('혜택·소식'), small: true),
              ListGroup(
                children: [
                  sw(
                    'marketing',
                    tr('할인·이벤트 (광고)'),
                    agreed == null
                        ? tr('받기로 한 날짜가 남아요. 2년마다 다시 물어봐요')
                        : tr('{0}에 받기로 했어요', [dayAgo(agreed).split(' (').first]),
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Text(
                  tr('밤 9시부터 아침 8시까지는 보내지 않아요.\n휴대폰 설정에서 nod. 알림이 꺼져 있으면 아무것도 오지 않아요.'),
                  style: TextStyle(
                    fontSize: 13,
                    color: context.nod.mute,
                    height: 1.5,
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 알림 설정 맨 위: 이 휴대폰에 푸시가 오는지. 안 오면 이유와 할 일을 알려 준다 (알림함은 늘 쌓임).
class _PushStatus extends StatelessWidget {
  const _PushStatus({required this.devices});
  final int devices;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<String?>(
      valueListenable: Push.state,
      builder: (context, s, _) {
        final on = s == 'on' || (s == null && devices > 0);
        final (title, sub) = switch (s) {
          _ when on => (tr('이 휴대폰으로 알림이 와요'), tr('꺼도 앱 안 알림함에는 그대로 쌓여요')),
          'denied' => (
            tr('휴대폰 알림이 꺼져 있어요'),
            tr('휴대폰 설정 > 알림 > nod.에서 켜 주세요. 그동안은 앱 안 알림함에서 볼 수 있어요'),
          ),
          'unavailable' => (
            tr('이 버전은 휴대폰 알림을 아직 못 받아요'),
            tr('앱 안 알림함에서 볼 수 있어요. 다음 업데이트에서 켜져요'),
          ),
          _ => (tr('휴대폰 알림을 켜지 못했어요'), tr('잠시 뒤 다시 해 보세요. 그동안은 앱 안 알림함에서 볼 수 있어요')),
        };
        return Container(
          key: const Key('push-status'),
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          decoration: BoxDecoration(
            color: context.nod.fill,
            borderRadius: BorderRadius.circular(8),
          ),
          child: Row(
            children: [
              Icon(
                on
                    ? Icons.notifications_active_outlined
                    : Icons.notifications_off_outlined,
                color: on ? context.nod.ink : context.nod.mute,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      sub,
                      style: TextStyle(fontSize: 13, color: context.nod.mute),
                    ),
                  ],
                ),
              ),
              if (!on && s != 'unavailable')
                TextButton(
                  key: const Key('push-retry'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () => Push.start(force: true),
                  child: Text(tr('다시')),
                ),
            ],
          ),
        );
      },
    );
  }
}
