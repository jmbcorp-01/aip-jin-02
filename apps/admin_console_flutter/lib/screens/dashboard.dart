import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../main.dart';
import '../ui/kit.dart';

class DashboardPage extends StatelessWidget {
  const DashboardPage({super.key, required this.api, required this.open});
  final AdminApi api;
  final void Function(Area tab) open;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.dashboard'),
      builder: (context, d) {
        final c = d['counts'] as Json;
        final tiles = [
          ('등록 검수 대기', c['review_queue'], Area.review, '분류 신뢰도 미달, 다계정 의심 등록'),
          ('Claim 심사 대기', c['claims_pending'], Area.claims, '판매 조건을 걸겠다는 판매자 신청'),
          ('어뷰징 사건', c['abuse_cases'], Area.abuse, '같은 기기·같은 사진·단시간 다계정'),
          ('진행 중 분쟁', c['disputes_open'], Area.disputes, '반품·분쟁 신청된 주문'),
          ('대신 살 주문', c['proxy_queue'], Area.proxy, '미가입 판매처에서 직접 구매 · 마감 지남 ${c['proxy_overdue']}건'),
          ('확정할 제조사', c['makers_ready'] ?? 0, Area.makers, '등록 가구 수 기준을 넘은 입점 제안 후보'),
          ('사용기 검수 대기', c['mission_reviews'] ?? 0, Area.missions, 'AI 점수가 애매한 사용기 · 승인하면 연구 감사 리워드'),
          ('가입 확인 대기', c['sellers_pending'] ?? 0, Area.companies, '스스로 가입한 판매자 · 사업자 정보 확인 뒤 판매 시작'),
          ('승인 대기 정책', c['policies_pending'], Area.policy, '다른 운영자의 승인이 필요'),
          ('걸려 있는 차단', c['blocks_active'], Area.blocks, '에이전트·판매자·상품·계정'),
        ];
        final policy = d['policy'] as Json;
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            Wrap(
              spacing: 16,
              runSpacing: 16,
              children: [
                for (final t in tiles)
                  SizedBox(
                    width: 260,
                    child: Card(
                      child: InkWell(
                        borderRadius: BorderRadius.zero,
                        onTap: () => open(t.$3),
                        child: Padding(
                          padding: const EdgeInsets.all(18),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(t.$1, style: TextStyle(color: context.nod.mute)),
                              const SizedBox(height: 6),
                              Text(
                                '${t.$2}',
                                style: TextStyle(
                                  fontSize: 34,
                                  fontWeight: FontWeight.w600,
                                  color: (t.$2 as int) > 0 ? context.nod.ink : context.nod.mute,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Text(t.$4, style: TextStyle(fontSize: 12, color: context.nod.mute)),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 24),
            Section(
              title: '지금 적용 중인 정책',
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  KV('버전', policy['version']),
                  KV('적용 시각', policy['effective_from']),
                  KV('지급 대기 리워드', '${c['rewards_pending']}건'),
                  KV('서버 시각', d['now']),
                ],
              ),
            ),
          ],
        );
      },
    );
  }
}
