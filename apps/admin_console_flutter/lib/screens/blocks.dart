import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

const targetLabels = {
  'agent': '에이전트 (모든 호출 AGENT_BLOCKED)',
  'seller': '판매자 (판매 조건 모두 중지, 홀드 해제)',
  'offer': '판매 조건 하나',
  'product': '상품 (검색에서 빠지고 살 수 없음)',
  'user': '사용자 계정 (등록 차단)',
};

/// 긴급 차단: 즉시 효력. 이미 들어온 주문은 그대로 두고 분쟁·취소 절차로 처리한다.
class BlocksPage extends StatefulWidget {
  const BlocksPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<BlocksPage> createState() => _BlocksPageState();
}

class _BlocksPageState extends State<BlocksPage> {
  String type = 'agent';
  final target = TextEditingController();
  final reason = TextEditingController();

  Future<void> _create() async {
    final ok = await runAction(
      context,
      () => widget.api.write('admin.block.create', {'target_type': type, 'target_id': target.text.trim(), 'reason': reason.text.trim()}),
      done: '차단했습니다',
    );
    if (ok) {
      target.clear();
      reason.clear();
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Section(
          title: '새 차단',
          child: guarded(
            api,
            'trust_safety',
            (ok) => Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SizedBox(
                  width: 320,
                  child: DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: type,
                    decoration: const InputDecoration(labelText: '대상 종류'),
                    items: [for (final e in targetLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: ok ? (v) => setState(() => type = v!) : null,
                  ),
                ),
                SizedBox(
                  width: 240,
                  child: TextField(
                    enabled: ok,
                    controller: target,
                    decoration: const InputDecoration(labelText: 'ID (예: agt_..., slr_...)'),
                  ),
                ),
                SizedBox(
                  width: 320,
                  child: TextField(
                    enabled: ok,
                    controller: reason,
                    decoration: const InputDecoration(labelText: '사유 (감사 로그)'),
                  ),
                ),
                FilledButton.icon(
                  style: FilledButton.styleFrom(backgroundColor: context.nod.red),
                  onPressed: ok ? _create : null,
                  icon: const Icon(Icons.block),
                  label: const Text('지금 차단'),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 16),
        Loaded(
          api: api,
          load: () => api.read('admin.block.list'),
          builder: (context, d) {
            final items = [for (final i in d['items'] as List) i as Json];
            if (items.isEmpty) return const EmptyState('차단 기록이 없습니다.');
            return Column(
              children: [
                for (final b in items)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 12),
                    child: Section(
                      title: '${b['target_type']} · ${b['target_id']}',
                      trailing: b['lifted_at'] == null ? Pill.warn('차단 중') : Pill.mute('해제됨'),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          KV('사유', b['reason']),
                          KV('차단', '${b['created_by']} · ${when(b['created_at'])}'),
                          if ((b['suspended_offers'] as List).isNotEmpty) KV('중지된 판매 조건', (b['suspended_offers'] as List).join(', ')),
                          if (b['released_holds'] != null) KV('해제된 홀드', '${b['released_holds']}개'),
                          if (b['lifted_at'] != null) KV('해제', '${b['lifted_by']} · ${when(b['lifted_at'])} · ${b['lift_reason']}'),
                          if (b['lifted_at'] == null) ...[
                            const SizedBox(height: 8),
                            guarded(
                              api,
                              'trust_safety',
                              (ok) => OutlinedButton(
                                onPressed: !ok
                                    ? null
                                    : () async {
                                        final why = await askReason(context, title: '차단 해제 사유', action: '해제');
                                        if (why == null || !context.mounted) return;
                                        await runAction(
                                          context,
                                          () => api.write('admin.block.lift', {'block_id': b['block_id'], 'reason': why}),
                                          done: '해제했습니다',
                                        );
                                      },
                                child: const Text('해제'),
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    );
  }
}
