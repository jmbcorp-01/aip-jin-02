import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 사용기 검수: AI 점수가 애매한 사용기(사람 검수)와 무작위 표본을 보고 승인·반려한다.
/// 승인하면 연구 감사 리워드와 등록 칸이 열리고, 반려하면 대기 리워드를 회수한다.
class MissionReviewPage extends StatefulWidget {
  const MissionReviewPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<MissionReviewPage> createState() => _MissionReviewPageState();
}

const _rebuy = {'yes': '또 산다', 'no': '안 산다', 'unknown': '모르겠다'};
const _cycle = {'2w': '2주마다', '1m': '한 달마다', '3m': '석 달마다', 'sometimes': '가끔'};
const _reward = {'pending': '확인 중', 'available': '적립', 'revoked': '회수', 'none': '없음'};

const _tabs = {'pending_review': '사람 검수', 'sample': '무작위 표본', 'approved': '승인', 'rejected': '반려'};

class _MissionReviewPageState extends State<MissionReviewPage> {
  String status = 'pending_review';

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Loaded(
      key: ValueKey(status),
      api: api,
      load: () => api.read('admin.mission.review.list', {'status': status}),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        final st = (d['stats'] as Json?) ?? const {};
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            _Stats(st: st),
            const SizedBox(height: 16),
            Wrap(spacing: 8, children: [
              for (final e in _tabs.entries)
                ChoiceChip(
                  key: Key('mission-tab-${e.key}'),
                  label: Text(e.value),
                  selected: status == e.key,
                  onSelected: (_) => setState(() => status = e.key),
                ),
            ]),
            const SizedBox(height: 16),
            if (items.isEmpty) const EmptyState('이 목록에 사용기가 없습니다.'),
            for (final v in items) ...[_ReviewCard(api: api, v: v), const SizedBox(height: 12)],
          ],
        );
      },
    );
  }
}

class _Stats extends StatelessWidget {
  const _Stats({required this.st});
  final Json st;

  @override
  Widget build(BuildContext context) {
    final lv = (st['levels'] as Json?) ?? const {};
    final rv = (st['reviews'] as Json?) ?? const {};
    final rate = st['write_rate'] as num?;
    final budget = ((st['budget'] as Json?)?['amount'] as num?) ?? 0;
    return Section(
      title: '미션·레벨 현황',
      trailing: st['enabled'] == true ? Pill.ok('켜짐') : Pill.mute('꺼짐 (설정에서 켜기)'),
      child: Wrap(spacing: 32, runSpacing: 8, children: [
        KV('레벨', 'Lv.1 ${lv['1'] ?? 0} · Lv.2 ${lv['2'] ?? 0} · Lv.3 ${lv['3'] ?? 0}명'),
        KV('사용기', '승인 ${rv['approved'] ?? 0} · 검수 대기 ${rv['pending_review'] ?? 0} · 반려 ${rv['rejected'] ?? 0}'),
        KV('작성률', rate == null ? '-' : '${(rate * 100).round()}% (Lv.2 이상 중 1개 이상 쓴 사람)'),
        KV('이번 달 리워드', '${st['month_count'] ?? 0}건 · ${won(st['month_cost'])}${budget > 0 ? ' / 예산 ${won(st['budget'])}' : ''}'),
      ]),
    );
  }
}

class _ReviewCard extends StatelessWidget {
  const _ReviewCard({required this.api, required this.v});
  final AdminApi api;
  final Json v;

  @override
  Widget build(BuildContext context) {
    final a = (v['answers'] as Json?) ?? const {};
    final c = (v['check'] as Json?) ?? const {};
    final mute = TextStyle(color: context.nod.mute, fontSize: 12);
    Widget line(String label, List? tags, Object? text) => Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(label, style: mute),
            const SizedBox(height: 2),
            Wrap(spacing: 6, runSpacing: 4, crossAxisAlignment: WrapCrossAlignment.center, children: [
              for (final t in tags ?? const []) Pill.mute('$t'),
              if (text != null && '$text'.isNotEmpty) Text('$text', style: const TextStyle(fontSize: 14)),
            ]),
          ]),
        );
    final pending = v['status'] == 'pending_review';
    return Section(
      title: '${v['product_title'] ?? v['product_id']}',
      trailing: Wrap(spacing: 6, children: [
        Pill(
          'AI ${c['score'] ?? '-'}점',
          tone: ((c['score'] as num?) ?? 0) >= 70 ? NodTagTone.done : NodTagTone.problem,
        ),
        if (v['sample'] == true) Pill.mute('표본'),
        Pill.status('${v['status']}'),
      ]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('${v['user_id']} · ${when(v['created_at'])} · 연구 감사 리워드 ${won((v['reward'] as Json?)?['amount'])} ${_reward[(v['reward'] as Json?)?['status']] ?? ''}',
            style: mute),
        const SizedBox(height: 12),
        line('고른 이유', a['why_tags'] as List?, a['why']),
        line('아쉬운 점', a['lacking_tags'] as List?, a['lacking']),
        line('바뀌었으면 하는 점', null, a['wish']),
        line('다시 살까요 · 얼마나 자주', [if (a['rebuy'] != null) _rebuy[a['rebuy']] ?? '${a['rebuy']}', if (a['cycle'] != null) _cycle[a['cycle']] ?? '${a['cycle']}'], null),
        if ((c['reasons'] as List?)?.isNotEmpty == true)
          Text('AI 메모: ${(c['reasons'] as List).join(' · ')}${c['pii'] == true ? ' · 개인정보 의심' : ''}', style: mute),
        if (pending) ...[
          const SizedBox(height: 12),
          guarded(
            api,
            'reviewer',
            (ok) => Row(children: [
              FilledButton(
                key: Key('mission-approve-${v['review_id']}'),
                onPressed: !ok
                    ? null
                    : () => runAction(
                          context,
                          () => api.write('admin.mission.review.decide', {'review_id': v['review_id'], 'approve': true}),
                          done: '승인했습니다. 연구 감사 리워드와 등록 칸이 열립니다.',
                        ),
                child: const Text('승인'),
              ),
              const SizedBox(width: 8),
              OutlinedButton(
                key: Key('mission-reject-${v['review_id']}'),
                onPressed: !ok
                    ? null
                    : () async {
                        final why = await askReason(context, title: '사용기 반려', action: '반려');
                        if (why == null || !context.mounted) return;
                        await runAction(
                          context,
                          () => api.write('admin.mission.review.decide',
                              {'review_id': v['review_id'], 'approve': false, 'note': why}),
                          done: '반려했습니다. 대기 중인 리워드는 회수됩니다.',
                        );
                      },
                child: const Text('반려'),
              ),
            ]),
          ),
        ],
      ]),
    );
  }
}
