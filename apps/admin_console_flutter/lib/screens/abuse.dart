import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 리워드 어뷰징: 같은 기기를 쓰는 계정을 한 사건으로 묶어 보여 주고, 대기 리워드 회수와 계정 정지를 한다.
class AbusePage extends StatelessWidget {
  const AbusePage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.abuse.list'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('처리할 어뷰징 사건이 없습니다.');
        return ListView.separated(
          padding: const EdgeInsets.all(24),
          itemCount: items.length,
          separatorBuilder: (_, _) => const SizedBox(height: 16),
          itemBuilder: (context, n) => _CaseCard(api: api, c: items[n]),
        );
      },
    );
  }
}

class _CaseCard extends StatelessWidget {
  const _CaseCard({required this.api, required this.c});
  final AdminApi api;
  final Json c;

  @override
  Widget build(BuildContext context) {
    final users = [for (final u in c['users'] as List) u as Json];
    final regs = [for (final r in c['registrations'] as List) r as Json];
    final rewards = [for (final r in c['rewards'] as List) r as Json];
    final ids = [for (final u in users) u['user_id'] as String];
    final active = [
      for (final u in users)
        if (u['status'] != 'suspended') u['user_id'] as String,
    ];
    return Section(
      title: '사건 ${c['case_id']}${c['device_id'] == null ? '' : ' · 기기 ${c['device_id']}'}',
      trailing: Text('대기 리워드 ${won(c['pending_reward'])}', style: const TextStyle(fontWeight: FontWeight.w600)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(spacing: 6, runSpacing: 6, children: [for (final s in c['signals'] as List) Pill.warn('${s['label']}')]),
          const SizedBox(height: 12),
          DataTable(
            headingRowHeight: 32,
            dataRowMinHeight: 32,
            dataRowMaxHeight: 40,
            columns: const [
              DataColumn(label: Text('계정')),
              DataColumn(label: Text('상태')),
              DataColumn(label: Text('등록')),
              DataColumn(label: Text('승인')),
            ],
            rows: [
              for (final u in users)
                DataRow(
                  cells: [
                    DataCell(Text('${u['display']} (${u['user_id']})')),
                    DataCell(Pill.status(u['status'] as String)),
                    DataCell(Text('${u['registrations']}')),
                    DataCell(Text('${u['approved']}')),
                  ],
                ),
            ],
          ),
          const SizedBox(height: 12),
          const Text('등록', style: TextStyle(fontWeight: FontWeight.w600)),
          for (final r in regs)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 2),
              child: Wrap(
                spacing: 8,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    '${when(r['created_at'])}  ${(r['user'] as Json)['user_id']}  GTIN ${r['gtin'] ?? '-'}  사진 ${(r['images'] as List).map((i) => i['upload_ref']).join(', ')}',
                    style: const TextStyle(fontSize: 13),
                  ),
                  Pill.status(r['status'] as String),
                  for (final s in r['signals'] as List) Pill.mute(signalLabels[s] ?? '$s'),
                ],
              ),
            ),
          const SizedBox(height: 12),
          const Text('리워드', style: TextStyle(fontWeight: FontWeight.w600)),
          if (rewards.isEmpty) Text('없음', style: TextStyle(color: context.nod.mute)),
          for (final e in rewards)
            Text(
              '${e['user_id']} · ${e['type']} · ${won(e['amount'])} · ${e['status']} · 확정 예정 ${when(e['available_at'])}',
              style: const TextStyle(fontSize: 13),
            ),
          const SizedBox(height: 16),
          guarded(
            api,
            'trust_safety',
            (ok) => Row(
              children: [
                FilledButton(
                  onPressed: !ok
                      ? null
                      : () async {
                          final why = await askReason(context, title: '대기 리워드 회수 (계정 ${ids.length}개)', action: '회수');
                          if (why == null || !context.mounted) return;
                          await runAction(
                            context,
                            () => api.write('admin.reward.revoke', {'user_ids': ids, 'reason': why}),
                            done: '회수했습니다. 이 계정들의 등록은 실수요 신호에서도 빠집니다.',
                          );
                        },
                  child: const Text('대기 리워드 회수'),
                ),
                const SizedBox(width: 8),
                OutlinedButton(
                  onPressed: !ok || active.isEmpty
                      ? null
                      : () async {
                          final why = await askReason(context, title: '계정 ${active.length}개 정지', action: '정지');
                          if (why == null || !context.mounted) return;
                          await runAction(context, () async {
                            for (final u in active) {
                              await api.write('admin.block.create', {'target_type': 'user', 'target_id': u, 'reason': why});
                            }
                          }, done: '정지했습니다. 이 계정들은 더 등록할 수 없습니다.');
                        },
                  child: const Text('계정 모두 정지'),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
