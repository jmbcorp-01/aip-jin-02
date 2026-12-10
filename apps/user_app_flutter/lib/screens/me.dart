import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../api/mock_gateway.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'agent.dart';

class MeTab extends StatelessWidget {
  const MeTab({super.key});

  @override
  Widget build(BuildContext context) {
    void open(Widget page) => Navigator.of(context).push(MaterialPageRoute(builder: (_) => page));
    return ListView(
      padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
      children: [
        Text('내 정보', style: Theme.of(context).textTheme.headlineMedium),
        const SizedBox(height: 12),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.savings_outlined),
          title: const Text('리워드 내역', style: TextStyle(fontSize: 17)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(const RewardsPage()),
        ),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: const Icon(Icons.smart_toy_outlined),
          title: const Text('비서 결제 한도', style: TextStyle(fontSize: 17)),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(const MandatePage()),
        ),
        const Divider(height: 32),
        ListTile(
          contentPadding: EdgeInsets.zero,
          leading: Icon(Icons.science_outlined, color: context.nod.mute),
          title: Text('데모 도구', style: TextStyle(color: context.nod.mute)),
          subtitle: Text(gateway.modeLabel),
          trailing: const Icon(Icons.chevron_right),
          onTap: () => open(const DemoPage()),
        ),
      ],
    );
  }
}

class RewardsPage extends StatelessWidget {
  const RewardsPage({super.key});
  static const _type = {'first_registration': '최초 등록', 'claim_bonus': '판매자 연결', 'first_order_bonus': '첫 거래', 'adjustment': '조정'};
  static const _status = {'pending': '지급 대기', 'granted': '지급 완료', 'revoked': '취소됨'};

  static Future<Json> _load() async {
    final r = await Future.wait([gateway.rewardLedger(), gateway.registrationList()]);
    final titles = <String, String>{
      for (final reg in (r[1]['registrations'] as List).cast<Json>())
        if (reg['product_id'] != null) reg['product_id'] as String: (reg['extracted']?['title'] as String?) ?? '상품',
    };
    return {'ledger': r[0], 'titles': titles};
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('리워드 내역')),
      body: Loaded(
        load: _load,
        builder: (context, d) {
          final l = d['ledger'] as Json;
          final titles = d['titles'] as Map<String, String>;
          final entries = (l['entries'] as List).cast<Json>();
          return ListView(padding: const EdgeInsets.all(24), children: [
            Coupon(label: '받은 리워드', amount: won(l['balance']['amount'] as int), note: '지급 대기 ${won(l['pending']['amount'] as int)}'),
            const SizedBox(height: 12),
            if (entries.isEmpty)
              Padding(padding: EdgeInsets.all(24), child: Text('처음 등록하는 제품마다 적립돼요.', textAlign: TextAlign.center, style: TextStyle(color: context.nod.mute))),
            for (final e in entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(e['status'] == 'granted' ? Icons.check_circle : Icons.schedule, color: e['status'] == 'granted' ? context.nod.ink : context.nod.mute),
                title: Text(titles[e['product_id']] ?? '상품', style: const TextStyle(fontWeight: FontWeight.w600)),
                subtitle: Text('${_type[e['type']]} · ${_status[e['status']]}${e['status'] == 'pending' ? ' · ${(e['available_at'] as String).substring(0, 10)}' : ''}'),
                trailing: Text(won(e['amount']['amount'] as int), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
          ]);
        },
      ),
    );
  }
}

/// 운영자·판매자·에이전트 동작을 흉내 내는 화면
class DemoPage extends StatelessWidget {
  const DemoPage({super.key});

  static const _fields = [
    ('reward.first_registration', '최초 등록 리워드 (원)'),
    ('reward.claim_bonus', '판매자 연결 보너스 (원)'),
    ('reward.first_order_bonus', '첫 거래 보너스 (원)'),
    ('reward.daily_registration_limit', '하루 등록 한도 (개)'),
    ('reward.pending_days', '지급 대기 (일)'),
    ('category_auto_approve_confidence', '자동 승인 신뢰도 (0~1)'),
  ];

  @override
  Widget build(BuildContext context) {
    Future<void> act(Future<String> Function() fn) async {
      final msg = await run(context, fn);
      if (msg != null && context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(msg), behavior: SnackBarBehavior.floating));
      }
    }

    Widget btn(String label, Future<String> Function() fn) =>
        OutlinedButton(style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)), onPressed: () => act(fn), child: Text(label));

    final mock = gateway is MockGateway ? gateway as MockGateway : null;
    return Scaffold(
      appBar: AppBar(title: const Text('데모 도구')),
      body: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => ListView(padding: const EdgeInsets.all(24), children: [
          Text(gateway.modeLabel, style: TextStyle(color: context.nod.mute)),
          const SizedBox(height: 16),
          const Text('다른 사람 동작', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            btn('운영 검수 승인', gateway.demoReview),
            btn('판매자 연결', gateway.demoSellerClaim),
            btn('첫 거래', gateway.demoFirstOrder),
            btn('비서가 확인 요청', gateway.demoAgentAsks),
            btn('지급 대기 기간 지나기', () => gateway.demoAdvanceDays(gateway.pendingDays)),
          ]),
          if (mock != null) ...[
            const SizedBox(height: 24),
            const Text('정책 설정값', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            for (final (path, label) in _fields)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: TextFormField(
                  key: ValueKey('$path-${mock.policyNumber(path)}'),
                  initialValue: '${mock.policyNumber(path)}',
                  keyboardType: const TextInputType.numberWithOptions(decimal: true),
                  decoration: InputDecoration(labelText: label),
                  onFieldSubmitted: (v) {
                    final n = num.tryParse(v);
                    if (n != null && n >= 0) mock.setPolicyNumber(path, n);
                  },
                ),
              ),
            TextButton(onPressed: mock.reset, child: const Text('처음부터 다시')),
          ],
          const SizedBox(height: 16),
          const Text('API 호출 기록 (쓰기)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
          for (final c in gateway.callLog.take(20)) Text(c, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
        ]),
      ),
    );
  }
}
