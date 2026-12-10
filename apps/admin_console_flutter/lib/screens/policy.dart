import 'package:nod_ui/nod_ui.dart';
import 'dart:convert';

import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 정책 버전: 수수료·리워드·운영 설정값을 새 버전으로 제안하고, 다른 운영자가 승인하면 예약 시각부터 적용된다.
/// 지난 주문의 정산은 그 주문이 기록한 버전으로 계산되므로 바뀌지 않는다.
class PolicyPage extends StatelessWidget {
  const PolicyPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.policy.list'),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        final active = items.firstWhere((p) => p['status'] == 'active', orElse: () => items.first);
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Row(
              children: [
                Expanded(
                  child: Text('제안한 사람은 승인할 수 없습니다. 승인된 버전은 적용 시각부터 새 홀드에 쓰입니다.', style: TextStyle(color: context.nod.mute)),
                ),
                guarded(
                  api,
                  'policy_admin',
                  (ok) => FilledButton.icon(
                    onPressed: !ok
                        ? null
                        : () => Navigator.of(context).push(
                            MaterialPageRoute(
                              builder: (_) => ProposePolicyPage(api: api, baseVersion: active['version'] as String),
                            ),
                          ),
                    icon: const Icon(Icons.add),
                    label: const Text('새 버전 제안'),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            for (final p in items) ...[_VersionCard(api: api, p: p), const SizedBox(height: 12)],
          ],
        );
      },
    );
  }
}

class _VersionCard extends StatelessWidget {
  const _VersionCard({required this.api, required this.p});
  final AdminApi api;
  final Json p;

  @override
  Widget build(BuildContext context) {
    final changes = [for (final c in (p['changes'] as List? ?? const [])) c as Json];
    final pending = p['status'] == 'pending_approval';
    final mine = p['proposed_by'] == api.operator?['operator_id'];
    return Section(
      title: p['version'] as String,
      trailing: Pill.status(p['status'] as String),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          KV('적용 시각', p['effective_from']),
          KV('제안', '${p['proposed_by']} · ${when(p['proposed_at'])}'),
          if (p['decided_by'] != null) KV('결정', '${p['decided_by']} · ${when(p['decided_at'])}'),
          if (p['note'] != null) KV('메모', p['note']),
          if (p['status'] != 'active') ...[
            const SizedBox(height: 8),
            Text(
              changes.isEmpty ? '지금 적용 중인 정책과 같습니다.' : '지금 적용 중인 정책과 다른 점 ${changes.length}개',
              style: const TextStyle(fontWeight: FontWeight.w600),
            ),
            for (final c in changes)
              Text(
                '${c['path']}: ${jsonEncode(c['before'])} → ${jsonEncode(c['after'])}',
                style: const TextStyle(fontSize: 13, fontFamily: 'monospace'),
              ),
          ],
          if (pending) ...[
            const SizedBox(height: 12),
            guarded(api, 'policy_admin', (ok) {
              final can = ok && !mine;
              final row = Row(
                children: [
                  FilledButton(
                    onPressed: !can
                        ? null
                        : () async {
                            final note = await askReason(
                              context,
                              title: '${p['version']} 승인',
                              hint: '메모 (선택)',
                              required: false,
                              action: '승인',
                            );
                            if (note == null || !context.mounted) return;
                            await runAction(
                              context,
                              () => api.write('admin.policy.decide', {
                                'version': p['version'],
                                'approve': true,
                                if (note.isNotEmpty) 'note': note,
                              }),
                              done: '승인했습니다. 적용 시각부터 새 홀드에 쓰입니다.',
                            );
                          },
                    child: const Text('승인'),
                  ),
                  const SizedBox(width: 8),
                  OutlinedButton(
                    onPressed: !can
                        ? null
                        : () async {
                            final note = await askReason(context, title: '${p['version']} 반려 사유', action: '반려');
                            if (note == null || !context.mounted) return;
                            await runAction(
                              context,
                              () => api.write('admin.policy.decide', {'version': p['version'], 'approve': false, 'note': note}),
                              done: '반려했습니다',
                            );
                          },
                    child: const Text('반려'),
                  ),
                ],
              );
              return mine ? Tooltip(message: '내가 제안한 버전은 다른 운영자가 승인합니다', child: row) : row;
            }),
          ],
        ],
      ),
    );
  }
}

/// 자주 바꾸는 값만 칸으로 두고, 나머지는 지금 정책을 그대로 이어받는다.
class ProposePolicyPage extends StatefulWidget {
  const ProposePolicyPage({super.key, required this.api, required this.baseVersion});
  final AdminApi api;
  final String baseVersion;

  @override
  State<ProposePolicyPage> createState() => _ProposePolicyPageState();
}

class _Field {
  _Field(this.label, this.path, this.help);
  final String label;
  final List<Object> path; // operational.reward.first_registration.amount 또는 rules[type] 등
  final String help;
  final c = TextEditingController();
}

class _ProposePolicyPageState extends State<ProposePolicyPage> {
  Json? base;
  String? error;
  final version = TextEditingController();
  final effective = TextEditingController();
  final note = TextEditingController();
  final categories = TextEditingController();
  final fields = [
    _Field('플랫폼 수수료 (bps)', ['rule', 'platform_fee', 10, 'rate_bps'], '100 = 1%'),
    _Field('리워드 적립 (bps)', ['rule', 'reward_fund', 10, 'rate_bps'], '거래액 중 리워드 재원'),
    _Field('역주문 손실 한도 (원)', ['rule', 'proxy_cost_cap', 10, 'fixed', 'amount'], '1건당 게이트웨이가 부담할 최대 손실'),
    _Field('최초 등록 리워드 (원)', ['operational', 'reward', 'first_registration', 'amount'], ''),
    _Field('Claim 보너스 (원)', ['operational', 'reward', 'claim_bonus', 'amount'], ''),
    _Field('첫 거래 보너스 (원)', ['operational', 'reward', 'first_order_bonus', 'amount'], ''),
    _Field('지급 대기 (일)', ['operational', 'reward', 'pending_days'], '어뷰징 회수 여지'),
    _Field('하루 등록 한도', ['operational', 'reward', 'daily_registration_limit'], ''),
    _Field('자동 승인 신뢰도', ['operational', 'category_auto_approve_confidence'], '0~1'),
    _Field('다계정 기준 (계정 수)', ['operational', 'abuse', 'gtin_burst_users'], '같은 GTIN을 이 수 이상 계정이 등록하면 검수'),
    _Field('홀드 유지 (초)', ['operational', 'hold_ttl_seconds'], ''),
    _Field('자동 구매 확정 (일)', ['operational', 'auto_confirm_days'], ''),
  ];

  @override
  void initState() {
    super.initState();
    widget.api.read('admin.policy.get', {'version': widget.baseVersion}).then((r) {
      final p = r['policy'] as Json;
      final tomorrow = DateTime.now().toUtc().add(const Duration(hours: 9 + 24));
      final d = '${tomorrow.year}-${_pad(tomorrow.month)}-${_pad(tomorrow.day)}';
      setState(() {
        base = p;
        version.text = '${p['version']}-next';
        effective.text = '${d}T00:00:00+09:00';
        categories.text = ((p['operational'] as Json)['claim_review_categories'] as List? ?? const []).join(', ');
        for (final f in fields) {
          f.c.text = '${_get(p, f.path) ?? ''}';
        }
      });
    }, onError: (Object e) => setState(() => error = '$e'));
  }

  static String _pad(int n) => n.toString().padLeft(2, '0');

  static Json? _rule(Json p, String type, int priority) {
    for (final r in p['rules'] as List) {
      if (r['type'] == type && r['priority'] == priority) return r as Json;
    }
    return null;
  }

  static Object? _get(Json p, List<Object> path) {
    Object? cur = path.first == 'rule' ? _rule(p, path[1] as String, path[2] as int) : p['operational'];
    for (final k in path.skip(path.first == 'rule' ? 3 : 1)) {
      cur = cur is Map ? cur[k] : null;
    }
    return cur;
  }

  static void _set(Json p, List<Object> path, num v) {
    Map cur = path.first == 'rule' ? _rule(p, path[1] as String, path[2] as int)! : p['operational'] as Map;
    final keys = path.skip(path.first == 'rule' ? 3 : 1).toList();
    // 빈 값은 건너뛰므로(_build) 경로는 늘 이미 있다.
    for (final k in keys.take(keys.length - 1)) {
      cur = cur[k] as Map;
    }
    cur[keys.last] = v;
  }

  Json _build() {
    final p = jsonDecode(jsonEncode(base)) as Json;
    p['version'] = version.text.trim();
    p['effective_from'] = effective.text.trim();
    p.remove('approved_by');
    for (final f in fields) {
      final t = f.c.text.trim();
      if (t.isEmpty || _get(base!, f.path) == null) continue;
      final v = num.tryParse(t);
      if (v == null) throw RpcError('INVALID_REQUEST', '${f.label}: 숫자를 넣어 주세요.');
      _set(p, f.path, v);
    }
    (p['operational'] as Json)['claim_review_categories'] = [
      for (final c in categories.text.split(','))
        if (c.trim().isNotEmpty) c.trim(),
    ];
    return p;
  }

  Future<void> _submit() async {
    final ok = await runAction(context, () async {
      await widget.api.write('admin.policy.propose', {'policy': _build(), if (note.text.trim().isNotEmpty) 'note': note.text.trim()});
    }, done: '제안했습니다. 다른 운영자가 승인하면 적용됩니다.');
    if (ok && mounted) Navigator.of(context).pop();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text('새 정책 버전 제안 (기준 ${widget.baseVersion})')),
      body: base == null
          ? Center(child: error == null ? const CircularProgressIndicator() : Text(error!))
          : ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Section(
                  title: '버전과 적용 시각',
                  child: Row(
                    children: [
                      Expanded(
                        child: TextField(
                          controller: version,
                          decoration: const InputDecoration(labelText: '버전 이름'),
                        ),
                      ),
                      const SizedBox(width: 12),
                      Expanded(
                        child: TextField(
                          controller: effective,
                          decoration: const InputDecoration(labelText: '적용 시각 (RFC 3339, 지금 이후)'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                Section(
                  title: '값 (비워 두거나 그대로 두면 지금 값)',
                  child: Wrap(
                    spacing: 12,
                    runSpacing: 12,
                    children: [
                      for (final f in fields)
                        if (_get(base!, f.path) != null)
                          SizedBox(
                            width: 260,
                            child: TextField(
                              controller: f.c,
                              decoration: InputDecoration(labelText: f.label, helperText: f.help.isEmpty ? null : f.help),
                            ),
                          ),
                      SizedBox(
                        width: 532,
                        child: TextField(
                          controller: categories,
                          decoration: const InputDecoration(labelText: 'Claim 심사 카테고리 (쉼표로 구분)', helperText: '이 카테고리에 판매 조건을 걸면 심사'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 16),
                TextField(
                  controller: note,
                  decoration: const InputDecoration(labelText: '제안 이유 (승인자가 봅니다)'),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton(onPressed: _submit, child: const Text('제안하기')),
                ),
              ],
            ),
    );
  }
}
