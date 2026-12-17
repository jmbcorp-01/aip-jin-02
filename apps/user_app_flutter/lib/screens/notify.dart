import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../push.dart';
import '../ui/kit.dart';
import 'home.dart' show homeTab;
import 'register.dart' show startRegistration;
import 'reorder.dart';

/// 재구매 알림 화면 (시안: UserNotifyLock·UserReorderAsk·UserAutoOrderAsk·UserNotifySettings).
/// 서버가 하루 한 번(기본 오전 9시) 모아 보내고, 앱에서는 알림함으로 다시 볼 수 있다.

const _weekdays = ['월', '화', '수', '목', '금', '토', '일'];

/// "11월 21일 (27일 전)"
String dayAgo(String iso, {DateTime? today}) {
  final d = DateTime.parse(iso).toLocal();
  final t = today ?? DateTime.now();
  final n = DateTime(
    t.year,
    t.month,
    t.day,
  ).difference(DateTime(d.year, d.month, d.day)).inDays;
  return '${d.month}월 ${d.day}일 (${n <= 0 ? '오늘' : '$n일 전'})';
}

/// "12월 19일 금요일"
String dayName(String iso) {
  final d = DateTime.parse(iso);
  return '${d.month}월 ${d.day}일 ${_weekdays[d.weekday - 1]}요일';
}

String hourText(int h) =>
    h < 12 ? '오전 $h:00' : (h == 12 ? '오후 12:00' : '오후 ${h - 12}:00');

void _open(BuildContext context, Json n) {
  // 등록 확인 결과 등 재구매 화면이 없는 알림: 글 전체와 다음 할 일을 보여 주는 화면
  if (n['kind'] == 'registration' || n['product_id'] == null) {
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => NoticeDetailPage(notice: n)));
    return;
  }
  final page = n['kind'] == 'auto_order_heads_up'
      ? AutoOrderAskPage(productId: n['product_id'] as String)
      : ReorderAskPage(productId: n['product_id'] as String);
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
}

/// 화면을 닫고 아래에 한 줄 알림
void _doneWith(BuildContext context, String msg) {
  final m = ScaffoldMessenger.of(context);
  Navigator.of(context).pop();
  m.showSnackBar(
    SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating),
  );
}

/// 홈 위 종 + 안 읽은 수
class InboxBell extends StatelessWidget {
  const InboxBell({super.key, required this.unread});
  final int unread;
  @override
  Widget build(BuildContext context) => IconButton(
    key: const Key('inbox'),
    tooltip: '알림',
    onPressed: () => Navigator.of(
      context,
    ).push(MaterialPageRoute(builder: (_) => const InboxPage())),
    icon: Badge(
      isLabelVisible: unread > 0,
      backgroundColor: context.nod.red,
      label: Text(
        '$unread',
        style: const TextStyle(fontFeatures: NodType.tabular),
      ),
      child: const NodIcon(NodGlyph.bell),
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
      appBar: AppBar(
        title: const Text('알림'),
        actions: [
          TextButton(
            key: const Key('inbox-settings'),
            style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute(builder: (_) => const NotifySettingsPage()),
            ),
            child: const Text('설정'),
          ),
        ],
      ),
      body: Loaded(
        load: gateway.inboxList,
        builder: (context, d) {
          final items = (d['items'] as List).cast<Json>();
          if (items.isEmpty) {
            return Center(
              child: Padding(
                padding: const EdgeInsets.all(32),
                child: Text(
                  '받은 알림이 없어요.\n제품이 떨어질 때쯤 아침에 한 번 알려 드려요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.nod.mute),
                ),
              ),
            );
          }
          return ListView(
            padding: const EdgeInsets.only(top: 8, bottom: 24),
            children: [
              NodCard(
                padding: EdgeInsets.zero,
                child: Column(
                  children: [
                    for (final n in items)
                      Row2(
                        key: Key('ntf-${n['product_id'] ?? n['notification_id']}'),
                        dot: n['read_at'] == null ? context.nod.red : null,
                        title: n['title'] as String,
                        sub: n['body'] as String,
                        strong: n['read_at'] == null,
                        onTap: () => _open(context, n),
                      ),
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 알림 한 건 (등록 확인 결과처럼 따로 갈 화면이 없는 알림).
/// 목록에서는 두 줄로 잘리니 글 전체를 보여 주고, 다음 할 일 버튼을 하나 둔다.
class NoticeDetailPage extends StatelessWidget {
  const NoticeDetailPage({super.key, required this.notice});
  final Json notice;

  @override
  Widget build(BuildContext context) {
    final title = notice['title'] as String? ?? '알림';
    final body = notice['body'] as String? ?? '';
    final created = notice['created_at'] as String?;
    final registration = notice['kind'] == 'registration';
    final rejected = registration && title.startsWith('등록하지 못했어요');
    // 알림함·이 화면을 닫고 홈 탭으로 (이 화면의 context는 닫힌 뒤 못 쓰니 Navigator를 먼저 잡아 둔다)
    NavigatorState home(int tab) {
      final nav = Navigator.of(context)..popUntil((r) => r.isFirst);
      homeTab.value = tab;
      return nav;
    }

    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            if (created != null)
              Text(dayAgo(created), style: TextStyle(fontSize: 13, color: context.nod.mute)),
            const SizedBox(height: 6),
            Text(title, key: const Key('notice-title'), style: Theme.of(context).textTheme.headlineSmall),
            const SizedBox(height: 14),
            Text(body, key: const Key('notice-body'), style: const TextStyle(fontSize: 16, height: 1.5)),
            const Spacer(),
            if (rejected)
              FilledButton(
                key: const Key('notice-retake'),
                onPressed: () => startRegistration(home(0).context),
                child: const Text('다시 찍기'),
              )
            else if (registration)
              FilledButton(
                key: const Key('notice-rewards'),
                onPressed: () => home(2),
                child: const Text('리워드 보기'),
              ),
          ]),
        ),
      ),
    );
  }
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
  child: Text('재구매 목록에 없는 제품이에요.', style: TextStyle(color: context.nod.mute)),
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
                    '곧 떨어져요',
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
                  _Fact('지난번', Text(dayAgo(it['last_purchased_at'] as String))),
                  _Fact(
                    '보통 쓰는 기간',
                    Text(
                      cycle == null ? '—' : '$cycle일',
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
                      child: const Text('바꾸기'),
                    ),
                  ),
                  const SizedBox(height: 14),
                  Text(
                    '비서에게 맡기면 한도(1회 ${_won(mandate, 'per_order')}) 안에서 같은 제품을 사요. 처음 보는 판매처면 앱에서 한 번 더 물어봐요.',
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
                            '다음부터 비서가 주문해요',
                          ),
                    child: const Text('비서에게 맡기기'),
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
                            '7일 뒤 다시 알려 드려요',
                          ),
                          child: const Text('아직 남았어요'),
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
                          child: const Text('직접 살게요'),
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
                        '"아직 남았어요"는 7일 뒤 다시 알려요 ·',
                        style: TextStyle(fontSize: 13, color: context.nod.mute),
                      ),
                      TextButton(
                        key: const Key('ask-stop'),
                        onPressed: () => act(
                          () => gateway.reorderStop(productId),
                          '재구매 목록에서 뺐어요',
                        ),
                        style: TextButton.styleFrom(
                          foregroundColor: context.nod.mute,
                          minimumSize: const Size(0, 40),
                          padding: const EdgeInsets.symmetric(horizontal: 6),
                        ),
                        child: const Text(
                          '이제 안 써요',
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
                    '내일 비서가 주문해요',
                    style: Theme.of(context).textTheme.headlineMedium,
                  ),
                  const SizedBox(height: 6),
                  if (due != null)
                    Text(
                      '${dayName(due)} 오전 9시',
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
                    '왜 지금',
                    Text(
                      '보통 ${cycleText(it['cycle_days'] as int?).replaceAll('마다', '')}마다 샀어요 (지난번 ${dayAgo(it['last_purchased_at'] as String).split(' (').first})',
                    ),
                  ),
                  _Fact(
                    '한도',
                    Text(
                      '1회 ${_won(mandate, 'per_order')} · 한 달 ${_won(mandate, 'monthly')}',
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
                        _doneWith(context, '이번엔 건너뛰어요. 다음 주기에 다시 챙겨요');
                      }
                    },
                    child: const Text('이번엔 건너뛰기'),
                  ),
                  const SizedBox(height: 6),
                  TextButton(
                    key: const Key('auto-ok'),
                    onPressed: () => Navigator.of(context).pop(),
                    child: const Text('괜찮아요, 주문하게 둘게요'),
                  ),
                  Text(
                    '자동 주문을 끄려면 재구매 목록에서 이 제품을 누르세요.',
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
      appBar: AppBar(title: const Text('알림')),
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
              ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                key: const Key('marketing-receipt'),
                behavior: SnackBarBehavior.floating,
                content: Text('${n.year}년 ${n.month}월 ${n.day}일, nod.(주식회사 제이엠비코퍼레이션)의 '
                    '광고성 정보 수신에 ${v == true ? '동의' : '동의를 철회'}했어요.'),
              ));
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
              _PushStatus(devices: (d['push'] as Json?)?['devices'] as int? ?? 0),
              const SectionTitle('재구매', small: true),
              ListGroup(
                children: [
                  sw('reorder_due', '곧 떨어져요', '떨어지기 3일 전, 제품마다 한 번'),
                  sw(
                    'auto_order_heads_up',
                    '비서가 주문하기 전',
                    '자동 주문 하루 전. 끄면 묻지 않고 주문해요',
                  ),
                  ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 16),
                    title: const Text('알림 시간', style: TextStyle(fontSize: 16)),
                    subtitle: Text(
                      '하루에 한 번 모아서',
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
              const SectionTitle('리워드·주문', small: true),
              ListGroup(
                children: [
                  sw('rewards', '리워드 들어옴', '적립·지급 확정'),
                  sw('orders', '주문·배송', '결제, 출고, 도착'),
                ],
              ),
              const SectionTitle('혜택·소식', small: true),
              ListGroup(
                children: [
                  sw(
                    'marketing',
                    '할인·이벤트 (광고)',
                    agreed == null
                        ? '받기로 한 날짜가 남아요. 2년마다 다시 물어봐요'
                        : '${dayAgo(agreed).split(' (').first}에 받기로 했어요',
                  ),
                ],
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
                child: Text(
                  '밤 9시부터 아침 8시까지는 보내지 않아요.\n휴대폰 설정에서 nod. 알림이 꺼져 있으면 아무것도 오지 않아요.',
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
          _ when on => ('이 휴대폰으로 알림이 와요', '꺼도 앱 안 알림함에는 그대로 쌓여요'),
          'denied' => ('휴대폰 알림이 꺼져 있어요', '휴대폰 설정 > 알림 > nod.에서 켜 주세요. 그동안은 앱 안 알림함에서 볼 수 있어요'),
          'unavailable' => ('이 버전은 휴대폰 알림을 아직 못 받아요', '앱 안 알림함에서 볼 수 있어요. 다음 업데이트에서 켜져요'),
          _ => ('휴대폰 알림을 켜지 못했어요', '잠시 뒤 다시 해 보세요. 그동안은 앱 안 알림함에서 볼 수 있어요'),
        };
        return Container(
          key: const Key('push-status'),
          margin: const EdgeInsets.fromLTRB(16, 8, 16, 4),
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 12),
          decoration: BoxDecoration(color: context.nod.fill, borderRadius: BorderRadius.circular(8)),
          child: Row(children: [
            Icon(on ? Icons.notifications_active_outlined : Icons.notifications_off_outlined, color: on ? context.nod.ink : context.nod.mute),
            const SizedBox(width: 12),
            Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(title, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w600)),
                const SizedBox(height: 2),
                Text(sub, style: TextStyle(fontSize: 13, color: context.nod.mute)),
              ]),
            ),
            if (!on && s != 'unavailable')
              TextButton(key: const Key('push-retry'), style: TextButton.styleFrom(minimumSize: const Size(48, 48)), onPressed: () => Push.start(force: true), child: const Text('다시')),
          ]),
        );
      },
    );
  }
}
