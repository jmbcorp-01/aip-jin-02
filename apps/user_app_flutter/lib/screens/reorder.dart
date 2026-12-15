import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'invite.dart';
import 'register.dart';

const _cycles = {14: '2주', 30: '한 달', 45: '한 달 반', 60: '두 달', 90: '석 달'};
String cycleText(int? days) => days == null ? '주기 없음' : '${_cycles[days] ?? '$days일'}마다';

/// 다음에 살 날짜로 묶음: 이번 주(지난 것 포함) · 이번 달 · 나중에 · 주기 없음
String dueGroup(String? due, DateTime today) {
  if (due == null) return '주기 없음';
  final d = DateTime.parse(due).difference(DateTime(today.year, today.month, today.day)).inDays;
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
    final r = await Future.wait([gateway.reorderList(), gateway.familyList()]);
    return {'items': r[0]['items'], 'family': r[1]['items']};
  }

  /// 우리 집 · 엄마네 · + 초대 (가족과 연결했을 때만)
  Widget _houses(BuildContext context, int mine, List<Json> family) {
    final shown = family.where((f) => f['they_share'] == true).toList();
    if (shown.isEmpty) return const SizedBox.shrink();
    final labels = ['우리 집 $mine', for (final f in shown) '${f['name']}네 ${f['count']}', '+ 초대'];
    final sel = _house == null ? 0 : 1 + shown.indexWhere((f) => f['link_id'] == _house);
    return Padding(
      padding: const EdgeInsets.only(top: 12),
      child: Segments(
        keyPrefix: 'house',
        labels: labels,
        selected: sel < 0 ? 0 : sel,
        onSelect: (i) {
          if (i == labels.length - 1) {
            Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InvitePage()));
          } else {
            setState(() => _house = i == 0 ? null : shown[i - 1]['link_id'] as String);
          }
        },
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
        if (_house != null && family.any((f) => f['link_id'] == _house && f['they_share'] == true)) {
          final f = family.firstWhere((f) => f['link_id'] == _house);
          return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text('재구매 목록', style: Theme.of(context).textTheme.headlineSmall),
                _houses(context, all.length, family),
                const SizedBox(height: 10),
                Text('${f['name']} 님이 등록한 제품 · ${f['name']} 님이 보여주기로 했어요',
                    style: TextStyle(fontSize: 12, color: context.nod.mute)),
              ]),
            ),
            Expanded(child: FamilyItemsView(key: ValueKey(_house), link: f)),
          ]);
        }
        final auto = all.where((i) => i['auto_order'] == true).length;
        final noCycle = all.where((i) => i['cycle_days'] == null).length;
        final q = _q.trim().toLowerCase();
        final items = all.where((i) {
          if (_filter == 1 && i['auto_order'] != true) return false;
          if (_filter == 2 && i['cycle_days'] != null) return false;
          return q.isEmpty || (i['title'] as String).toLowerCase().contains(q);
        }).toList()..sort((a, b) => ((a['due_at'] as String?) ?? '9999').compareTo((b['due_at'] as String?) ?? '9999'));
        final today = DateTime.now();
        final byGroup = <String, List<Json>>{};
        for (final it in items) {
          byGroup.putIfAbsent(dueGroup(it['due_at'] as String?, today), () => []).add(it);
        }
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 20, 24, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.baseline,
                    textBaseline: TextBaseline.alphabetic,
                    children: [
                      Text('재구매 목록', style: Theme.of(context).textTheme.headlineSmall),
                      const SizedBox(width: 8),
                      Text(
                        '${all.length}',
                        style: TextStyle(color: context.nod.mute, fontFeatures: NodType.tabular),
                      ),
                    ],
                  ),
                  _houses(context, all.length, family),
                  if (all.isNotEmpty) ...[
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('reorder-search'),
                      onChanged: (v) => setState(() => _q = v),
                      decoration: const InputDecoration(
                        hintText: '제품 이름',
                        prefixIcon: Icon(Icons.search, size: 20),
                        isDense: true,
                        contentPadding: EdgeInsets.symmetric(vertical: 10),
                      ),
                    ),
                    const SizedBox(height: 10),
                    Segments(
                      labels: ['전체 ${all.length}', '비서 주문 $auto', '주기 없음 $noCycle'],
                      selected: _filter,
                      onSelect: (i) => setState(() => _filter = i),
                    ),
                  ],
                ],
              ),
            ),
            Expanded(
              child: all.isEmpty
                  ? Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const Jelly(JellyPose.sleep, size: 140),
                        const SizedBox(height: 8),
                        Text('아직 등록한 제품이 없어요.', style: TextStyle(color: context.nod.mute)),
                        const SizedBox(height: 16),
                        FilledButton(onPressed: () => startRegistration(context), child: const Text('첫 제품 등록하기')),
                      ],
                    )
                  : items.isEmpty
                  ? Center(
                      child: Text('맞는 제품이 없어요.', style: TextStyle(color: context.nod.mute)),
                    )
                  : ListView(
                      children: [
                        for (final g in _groups)
                          if (byGroup[g] != null) ...[
                            SectionHead(g),
                            for (final it in byGroup[g]!)
                              Row2(
                                title: it['title'] as String,
                                sub: it['cycle_days'] == null
                                    ? '주기를 정하면 비서가 챙겨요'
                                    : [cycleText(it['cycle_days'] as int?), if (it['auto_order'] == true) '비서가 주문'].join(' · '),
                                trailing: Text(
                                  it['due_at'] == null ? '—' : (it['due_at'] as String).substring(5).replaceAll('-', '.'),
                                  style: TextStyle(
                                    fontSize: 14,
                                    fontFeatures: NodType.tabular,
                                    color: it['due_at'] == null ? context.nod.mute : context.nod.ink,
                                  ),
                                ),
                                onTap: () => Navigator.of(
                                  context,
                                ).push(MaterialPageRoute(builder: (_) => ReorderDetailPage(productId: it['product_id'] as String))),
                              ),
                          ],
                      ],
                    ),
            ),
          ],
        );
      },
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
          final it = (d['items'] as List).cast<Json>().firstWhere((i) => i['product_id'] == productId);
          final cycle = it['cycle_days'] as int?;
          Future<void> change({int? c, bool? auto}) => run(
            context,
            () => gateway.reorderSetAuto(productId: productId, autoOrder: auto ?? (it['auto_order'] as bool), cycleDays: c ?? cycle),
          );
          return ListView(
            padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
            children: [
              Text(it['title'] as String, style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 24),
              const Text('얼마마다 다시 사나요?', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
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
              const SizedBox(height: 24),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('떨어지면 비서가 주문', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
                subtitle: Text(cycle == null ? '주기를 먼저 정해 주세요' : '정해 둔 결제 한도 안에서만 사요'),
                value: it['auto_order'] == true,
                onChanged: cycle == null ? null : (v) => change(auto: v),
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
          byGroup.putIfAbsent(dueGroup(it['due_at'] as String?, today), () => []).add(it);
        }
        void ask(Json it) => showModalBottomSheet<void>(
          context: context,
          showDragHandle: true,
          builder: (c) => SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 24, 16),
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(it['title'] as String, style: const TextStyle(fontSize: 18, fontWeight: NodType.strong)),
                const SizedBox(height: 6),
                Text('곧 떨어지면 $name 님과 나에게 같이 알려요. 사는 건 $name 님이 정한 대로, $name 님의 비서 한도 안에서만 주문돼요.',
                    style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5)),
                const SizedBox(height: 16),
                FilledButton(
                  key: const Key('family-nudge'),
                  onPressed: () async {
                    final m = ScaffoldMessenger.of(context);
                    Navigator.of(c).pop();
                    final r = await run(context, () => gateway.familyNudge(id, it['product_id'] as String));
                    if (r != null) m.showSnackBar(SnackBar(content: Text('$name 님에게 알렸어요'), behavior: SnackBarBehavior.floating));
                  },
                  child: Text('$name 님에게 알려 주기'),
                ),
                const SizedBox(height: 8),
                OutlinedButton(
                  style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                  onPressed: null, // 결제(PG) 연결 뒤에 열림
                  child: const Text('내가 대신 사기 · 결제 연결 뒤에 열려요'),
                ),
              ]),
            ),
          ),
        );
        if (items.isEmpty) {
          return Center(child: Text('$name 님이 아직 등록한 제품이 없어요.', style: TextStyle(color: context.nod.mute)));
        }
        return ListView(children: [
          for (final g in _groups)
            if (byGroup[g] != null) ...[
              SectionHead(g),
              for (final it in byGroup[g]!)
                Row2(
                  key: Key('family-item-${it['product_id']}'),
                  dot: g == '이번 주' ? context.nod.red : null,
                  title: it['title'] as String,
                  sub: cycleText(it['cycle_days'] as int?),
                  trailing: Text(
                    it['due_at'] == null ? '—' : (it['due_at'] as String).substring(5).replaceAll('-', '.'),
                    style: const TextStyle(fontSize: 14, fontFeatures: NodType.tabular),
                  ),
                  onTap: () => ask(it),
                ),
            ],
        ]);
      },
    );
  }
}
