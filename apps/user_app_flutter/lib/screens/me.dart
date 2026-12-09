import 'package:flutter/material.dart';

import '../api/aip_api.dart';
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
          leading: const Icon(Icons.science_outlined, color: Palette.mute),
          title: const Text('데모 도구', style: TextStyle(color: Palette.mute)),
          subtitle: const Text('운영자 동작과 설정값 흉내'),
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

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('리워드 내역')),
      body: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) {
          final l = gateway.rewardLedger();
          final entries = (l['entries'] as List).cast<Json>();
          return ListView(padding: const EdgeInsets.all(24), children: [
            Coupon(label: '받은 리워드', amount: won(l['balance']['amount'] as int), note: '지급 대기 ${won(l['pending']['amount'] as int)}'),
            const SizedBox(height: 12),
            if (entries.isEmpty)
              const Padding(padding: EdgeInsets.all(24), child: Text('처음 등록하는 제품마다 적립돼요.', textAlign: TextAlign.center, style: TextStyle(color: Palette.mute))),
            for (final e in entries)
              ListTile(
                contentPadding: EdgeInsets.zero,
                leading: Icon(e['status'] == 'granted' ? Icons.check_circle : Icons.schedule, color: e['status'] == 'granted' ? Colors.green : Palette.mute),
                title: Text(gateway.titleOfEntry(e), style: const TextStyle(fontWeight: FontWeight.w700)),
                subtitle: Text('${_type[e['type']]} · ${_status[e['status']]}${e['status'] == 'pending' ? ' · ${(e['available_at'] as String).substring(0, 10)}' : ''}'),
                trailing: Text(won(e['amount']['amount'] as int), style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700)),
              ),
          ]);
        },
      ),
    );
  }
}

/// 운영자 동작(검수 승인, 판매자 연결, 첫 거래, 시간 경과)과 정책 설정값을 바꿔 보는 화면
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
    void say(String m) => ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));
    return Scaffold(
      appBar: AppBar(title: const Text('데모 도구')),
      body: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => ListView(padding: const EdgeInsets.all(24), children: [
          const Text('운영자 동작', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          Wrap(spacing: 8, runSpacing: 8, children: [
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => say(gateway.approveReview() != null ? '검수 승인했어요' : '검수 중인 등록이 없어요 (유산균 샘플로 해 보세요)'),
              child: const Text('검수 승인'),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => say(gateway.productEvent('claim_bonus') != null ? '판매자 연결 보너스 적립' : '처음 등록한 제품이 없거나 이미 받았어요'),
              child: const Text('판매자 연결'),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () => say(gateway.productEvent('first_order_bonus') != null ? '첫 거래 보너스 적립' : '처음 등록한 제품이 없거나 이미 받았어요'),
              child: const Text('첫 거래'),
            ),
            OutlinedButton(
              style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
              onPressed: () {
                gateway.advanceDays(gateway.pendingDays);
                say('${gateway.pendingDays}일이 지났어요');
              },
              child: const Text('지급 대기 기간 지나기'),
            ),
          ]),
          const SizedBox(height: 24),
          const Text('정책 설정값', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          const SizedBox(height: 8),
          for (final (path, label) in _fields)
            Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: TextFormField(
                key: ValueKey('$path-${gateway.policyNumber(path)}'),
                initialValue: '${gateway.policyNumber(path)}',
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(labelText: label),
                onFieldSubmitted: (v) {
                  final n = num.tryParse(v);
                  if (n != null && n >= 0) gateway.setPolicyNumber(path, n);
                },
              ),
            ),
          const SizedBox(height: 16),
          const Text('API 호출 기록 (쓰기)', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w700)),
          for (final c in gateway.callLog.take(20)) Text(c, style: const TextStyle(fontFamily: 'monospace', fontSize: 13)),
          const SizedBox(height: 24),
          TextButton(onPressed: gateway.reset, child: const Text('처음부터 다시')),
        ]),
      ),
    );
  }
}
