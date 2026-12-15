import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'home.dart';
import 'invite.dart';
import 'notify.dart';
import 'register.dart';

const _cycles = {14: '2주', 30: '한 달', 45: '한 달 반', 60: '두 달', 90: '석 달'};
String cycleText(int? days) =>
    days == null ? '주기 없음' : '${_cycles[days] ?? '$days일'}마다';

/// 다음에 살 날짜로 묶음: 이번 주(지난 것 포함) · 이번 달 · 나중에 · 주기 없음
String dueGroup(String? due, DateTime today) {
  if (due == null) return '주기 없음';
  final d = DateTime.parse(
    due,
  ).difference(DateTime(today.year, today.month, today.day)).inDays;
  if (d <= 7) return '이번 주';
  if (d <= 31) return '이번 달';
  return '나중에';
}

const _groups = ['이번 주', '이번 달', '나중에', '주기 없음'];

class ReorderTab extends StatefulWidget {
  const ReorderTab({super.key});
  @override
  State<ReorderTab> createState() => _ReorderTabState();
}

class _ReorderTabState extends State<ReorderTab> {
  String _q = '';
  int _filter = 0; // 0 전체, 1 비서 주문, 2 주기 없음
  String? _house; // 가족 목록 (link_id). null이면 우리 집

  static Future<Json> _load() async {
    final r = await Future.wait([
      gateway.reorderList(),
      gateway.familyList(),
      gateway.inboxList(),
    ]);
    return {
      'items': r[0]['items'],
      'family': r[1]['items'],
      'unread': r[2]['unread'],
    };
  }

  /// 우리 집 · 엄마네 · + 초대 (가족과 연결했을 때만)
  Widget _houses(BuildContext context, int mine, List<Json> family) {
    final shown = family.where((f) => f['they_share'] == true).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final labels = [
      '우리 집 $mine',
      for (final f in shown) '${f['name']}네 ${f['count']}',
      '+ 초대',
    ];
    final sel = _house == null
        ? 0
        : 1 + shown.indexWhere((f) => f['link_id'] == _house);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 16, 4),
      child: Segments(
        keyPrefix: 'house',
        labels: labels,
        selected: sel < 0 ? 0 : sel,
        onSelect: (i) {
          if (i == labels.length - 1) {
            Navigator.of(
              context,
            ).push(MaterialPageRoute(builder: (_) => const InvitePage()));
          } else {
            setState(
              () => _house = i == 0 ? null : shown[i - 1]['link_id'] as String,
            );
          }
        },
      ),
    );
  }

  /// 숫자 칸 필터 (전체 · 비서 주문 · 주기 없음). 고른 칸은 검정.
  Widget _filters(BuildContext context, List<(String, int)> tiles) {
    final nod = context.nod;
    final surface = Theme.of(context).colorScheme.surface;
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
      child: Row(
        children: [
          for (final (i, (label, n)) in tiles.indexed) ...[
            if (i > 0) const SizedBox(width: 8),
            Expanded(
              child: Semantics(
                selected: i == _filter,
                button: true,
                child: Material(
                  color: i == _filter ? nod.ink : surface,
                  borderRadius: BorderRadius.circular(18),
                  clipBehavior: Clip.antiAlias,
                  child: InkWell(
                    key: Key('seg-$i'),
                    onTap: () => setState(() => _filter = i),
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(14, 12, 10, 12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '$n',
                            style: TextStyle(
                              fontSize: 26,
                              height: 1.1,
                              fontWeight: NodType.strong,
                              fontFeatures: NodType.tabular,
                              color: i == _filter ? surface : nod.ink,
                            ),
                          ),
                          const SizedBox(height: 6),
                          Text(
                            label,
                            style: TextStyle(
                              fontSize: 13,
                              color: i == _filter ? surface : nod.mute,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Loaded(
      load: _load,
      builder: (context, d) {
        final all = (d['items'] as List).cast<Json>();
        final family = (d['family'] as List).cast<Json>();
        final header = TabHeader(
          title: '재구매',
          actions: [InboxBell(unread: (d['unread'] as int?) ?? 0)],
        );
        if (_house != null &&
            family.any(
              (f) => f['link_id'] == _house && f['they_share'] == true,
            )) {
          final f = family.firstWhere((f) => f['link_id'] == _house);
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              _houses(context, all.length, family),
              Padding(
                padding: const EdgeInsets.fromLTRB(24, 8, 24, 0),
                child: Text(
                  '${f['name']} 님이 등록한 제품 · ${f['name']} 님이 보여주기로 했어요',
                  style: TextStyle(fontSize: 13, color: context.nod.mute),
                ),
              ),
              Expanded(
                child: FamilyItemsView(key: ValueKey(_house), link: f),
              ),
            ],
          );
        }
        final auto = all.where((i) => i['auto_order'] == true).length;
        final noCycle = all.where((i) => i['cycle_days'] == null).length;
        final q = _q.trim().toLowerCase();
        final items =
            all.where((i) {
              if (_filter == 1 && i['auto_order'] != true) return false;
              if (_filter == 2 && i['cycle_days'] != null) return false;
              return q.isEmpty ||
                  (i['title'] as String).toLowerCase().contains(q);
            }).toList()..sort(
              (a, b) => ((a['due_at'] as String?) ?? '9999').compareTo(
                (b['due_at'] as String?) ?? '9999',
              ),
            );
        final today = DateTime.now();
        final byGroup = <String, List<Json>>{};
        for (final it in items) {
          byGroup
              .putIfAbsent(dueGroup(it['due_at'] as String?, today), () => [])
              .add(it);
        }
        if (all.isEmpty) {
          return Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              header,
              _houses(context, 0, family),
              NodCard(
                margin: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                padding: EdgeInsets.zero,
                radius: NodRadius.panel,
                child: Stack(children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(22, 22, 110, 22),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const Text('아직 등록한 제품이 없어요', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                      const SizedBox(height: 6),
                      Text('가운데 콕을 눌러 첫 제품을 찍어 보세요. 다 떨어질 때쯤 여기서 알려 드려요.',
                          style: TextStyle(color: context.nod.mute, height: 1.5)),
                      const SizedBox(height: 16),
                      FilledButton(
                        style: FilledButton.styleFrom(minimumSize: const Size(0, 44), padding: const EdgeInsets.symmetric(horizontal: 20)),
                        onPressed: () => startRegistration(context),
                        child: const Text('첫 제품 찍기'),
                      ),
                    ]),
                  ),
                  const Positioned(right: 0, bottom: 8, child: KokPeek(size: 130)),
                ]),
              ),
            ],
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 140),
          children: [
            header,
            _houses(context, all.length, family),
            _filters(context, [
              ('전체 제품', all.length),
              ('비서가 주문', auto),
              ('주기 없음', noCycle),
            ]),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: TextField(
                key: const Key('reorder-search'),
                onChanged: (v) => setState(() => _q = v),
                decoration: const InputDecoration(
                  hintText: '제품 이름으로 찾기',
                  prefixIcon: Icon(Icons.search, size: 20),
                  isDense: true,
                  contentPadding: EdgeInsets.symmetric(vertical: 12),
                ),
              ),
            ),
            if (items.isEmpty)
              Padding(
                padding: const EdgeInsets.all(40),
                child: Text(
                  '맞는 제품이 없어요.',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: context.nod.mute),
                ),
              ),
            for (final g in _groups)
              if (byGroup[g] != null) ...[
                SectionTitle(g, small: true),
                ListGroup(
                  children: [for (final it in byGroup[g]!) _ItemRow(item: it)],
                ),
              ],
          ],
        );
      },
    );
  }
}

/// 재구매 한 줄: 아이콘 칸 · 이름 · 주기 · 남은 양 막대 · 오른쪽 큰 남은 날
class _ItemRow extends StatelessWidget {
  const _ItemRow({required this.item});
  final Json item;

  @override
  Widget build(BuildContext context) {
    final it = item;
    final due = it['due_at'] as String?;
    final left = due == null ? null : daysLeft(due);
    final soon = left != null && left <= 7;
    final mute = context.nod.mute;
    return InkWell(
      onTap: () => Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) =>
              ReorderDetailPage(productId: it['product_id'] as String),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        child: Row(
          children: [
            const IconTile(Icon(Icons.inventory_2_outlined)),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    it['title'] as String,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 16,
                      fontWeight: NodType.strong,
                    ),
                  ),
                  const SizedBox(height: 3),
                  Text(
                    it['cycle_days'] == null
                        ? '주기를 정하면 비서가 챙겨요'
                        : [
                            cycleText(it['cycle_days'] as int?),
                            if (it['auto_order'] == true) '비서가 주문',
                          ].join(' · '),
                    style: TextStyle(fontSize: 13, color: mute),
                  ),
                  if (due != null) ...[
                    const SizedBox(height: 8),
                    RemainBar(leftRatio(it), strong: soon),
                  ],
                ],
              ),
            ),
            const SizedBox(width: 12),
            SizedBox(
              width: 56,
              child: Align(
                alignment: Alignment.centerRight,
                child: left == null
                    ? Text('—', style: TextStyle(fontSize: 18, color: mute))
                    : left < 0
                    ? Text(
                        '${-left}일 지남',
                        style: TextStyle(
                          fontSize: 13,
                          fontWeight: NodType.strong,
                          color: context.nod.red,
                        ),
                      )
                    : bigNumber(
                        '$left',
                        '일',
                        size: 22,
                        color: soon ? null : mute,
                      ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReorderDetailPage extends StatelessWidget {
  const ReorderDetailPage({super.key, required this.productId});
  final String productId;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(),
      body: Loaded(
        load: gateway.reorderList,
        builder: (context, d) {
          final it = (d['items'] as List).cast<Json>().firstWhere(
            (i) => i['product_id'] == productId,
          );
          final cycle = it['cycle_days'] as int?;
          Future<void> change({int? c, bool? auto}) => run(
            context,
            () => gateway.reorderSetAuto(
              productId: productId,
              autoOrder: auto ?? (it['auto_order'] as bool),
              cycleDays: c ?? cycle,
            ),
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              Text(
                it['title'] as String,
                style: Theme.of(context).textTheme.headlineMedium,
              ),
              const SizedBox(height: 20),
              NodCard(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.fromLTRB(18, 18, 18, 18),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      '얼마마다 다시 사나요?',
                      style: TextStyle(
                        fontSize: 18,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      children: [
                        for (final e in _cycles.entries)
                          ChoiceChip(
                            label: Text(e.value),
                            selected: cycle == e.key,
                            onSelected: (_) => change(c: e.key),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 10),
              NodCard(
                margin: EdgeInsets.zero,
                padding: const EdgeInsets.fromLTRB(18, 6, 8, 6),
                child: SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text(
                    '떨어지면 비서가 주문',
                    style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600),
                  ),
                  subtitle: Text(
                    cycle == null ? '주기를 먼저 정해 주세요' : '정해 둔 결제 한도 안에서만 사요',
                  ),
                  value: it['auto_order'] == true,
                  onChanged: cycle == null ? null : (v) => change(auto: v),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

/// 가족 목록 (시안 UserFamilyList). 제품 이름·주기·떨어질 날짜만 보이고, 사는 건 그분이 정한 대로.
class FamilyItemsView extends StatelessWidget {
  const FamilyItemsView({super.key, required this.link});
  final Json link;

  @override
  Widget build(BuildContext context) {
    final id = link['link_id'] as String, name = link['name'] as String;
    return Loaded(
      load: () => gateway.familyItems(id),
      builder: (context, d) {
        final items = (d['items'] as List).cast<Json>();
        final today = DateTime.now();
        final byGroup = <String, List<Json>>{};
        for (final it in items) {
          byGroup
              .putIfAbsent(dueGroup(it['due_at'] as String?, today), () => [])
              .add(it);
        }
        void ask(Json it) => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Text(
                    it['title'] as String,
                    style: const TextStyle(
                      fontSize: 18,
                      fontWeight: NodType.strong,
                    ),
                  ),
                  const SizedBox(height: 6),
                  Text(
                    '곧 떨어지면 $name 님과 나에게 같이 알려요. 사는 건 $name 님이 정한 대로, $name 님의 비서 한도 안에서만 주문돼요.',
                    style: TextStyle(
                      fontSize: 13,
                      color: context.nod.mute,
                      height: 1.5,
                    ),
                  ),
                  const SizedBox(height: 16),
                  FilledButton(
                    key: const Key('family-nudge'),
                    onPressed: () async {
                      final m = ScaffoldMessenger.of(context);
                      Navigator.of(c).pop();
                      final r = await run(
                        context,
                        () =>
                            gateway.familyNudge(id, it['product_id'] as String),
                      );
                      if (r != null)
                        m.showSnackBar(
                          SnackBar(
                            content: Text('$name 님에게 알렸어요'),
                            behavior: SnackBarBehavior.floating,
                          ),
                        );
                    },
                    child: Text('$name 님에게 알려 주기'),
                  ),
                  const SizedBox(height: 8),
                  OutlinedButton(
                    style: OutlinedButton.styleFrom(
                      minimumSize: const Size(0, 48),
                    ),
                    onPressed: null, // 결제(PG) 연결 뒤에 열림
                    child: const Text('내가 대신 사기 · 결제 연결 뒤에 열려요'),
                  ),
                ],
              ),
            ),
          ),
        );
        if (items.isEmpty) {
          return Center(
            child: Text(
              '$name 님이 아직 등록한 제품이 없어요.',
              style: TextStyle(color: context.nod.mute),
            ),
          );
        }
        return ListView(
          padding: const EdgeInsets.only(bottom: 40),
          children: [
            for (final g in _groups)
              if (byGroup[g] != null) ...[
                SectionTitle(g, small: true),
                ListGroup(
                  children: [
                    for (final it in byGroup[g]!)
                      GroupRow(
                        key: Key('family-item-${it['product_id']}'),
                        icon: const Icon(Icons.inventory_2_outlined),
                        title: it['title'] as String,
                        sub: cycleText(it['cycle_days'] as int?),
                        value: it['due_at'] == null
                            ? '—'
                            : dueText(it['due_at'] as String),
                        onTap: () => ask(it),
                      ),
                  ],
                ),
              ],
          ],
        );
      },
    );
  }
}
