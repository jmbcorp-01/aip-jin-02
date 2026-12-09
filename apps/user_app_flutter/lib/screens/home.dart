import 'package:flutter/material.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'agent.dart';
import 'register.dart';
import 'reorder.dart';
import 'me.dart';

class HomeShell extends StatefulWidget {
  const HomeShell({super.key});
  @override
  State<HomeShell> createState() => _HomeShellState();
}

class _HomeShellState extends State<HomeShell> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(child: [const HomeTab(), const ReorderTab(), const MeTab()][_tab]),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) => setState(() => _tab = i),
        destinations: const [
          NavigationDestination(icon: Icon(Icons.home_outlined), selectedIcon: Icon(Icons.home), label: '홈'),
          NavigationDestination(icon: Icon(Icons.replay_outlined), selectedIcon: Icon(Icons.replay), label: '재구매'),
          NavigationDestination(icon: Icon(Icons.person_outline), selectedIcon: Icon(Icons.person), label: '내 정보'),
        ],
      ),
    );
  }
}

class HomeTab extends StatelessWidget {
  const HomeTab({super.key});

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: gateway,
      builder: (context, _) {
        final ledger = gateway.rewardLedger();
        final pendingConf = (gateway.confirmationList()['confirmations'] as List).cast<Json>().where((c) => c['status'] == 'pending').toList();
        final working = (gateway.registrationList()['registrations'] as List).cast<Json>().where((r) => r['status'] == 'pending_review' || r['status'] == 'needs_photo').length;
        final reward = gateway.rewardAmount('first_registration');
        return Padding(
          padding: const EdgeInsets.fromLTRB(24, 20, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Coupon(
                label: '받은 리워드',
                amount: won(ledger['balance']['amount'] as int),
                note: '지급 대기 ${won(ledger['pending']['amount'] as int)}',
              ),
              const SizedBox(height: 16),
              if (pendingConf.isNotEmpty)
                Card(
                  color: Palette.sunPale,
                  elevation: 0,
                  child: ListTile(
                    contentPadding: const EdgeInsets.symmetric(horizontal: 18, vertical: 6),
                    leading: const Icon(Icons.smart_toy_outlined, color: Palette.ink),
                    title: const Text('비서가 사도 되는지 물어봐요', style: TextStyle(color: Palette.ink, fontWeight: FontWeight.w700)),
                    subtitle: Text('${pendingConf.first['product_title']} · ${won(pendingConf.first['amount']['amount'] as int)}', style: const TextStyle(color: Palette.ink)),
                    trailing: const Icon(Icons.chevron_right, color: Palette.ink),
                    onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => ConfirmPage(confirmation: pendingConf.first))),
                  ),
                ),
              if (working > 0)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text('확인 중인 등록 $working건', textAlign: TextAlign.center, style: const TextStyle(color: Palette.mute)),
                ),
              const Spacer(),
              FilledButton.icon(
                icon: const Icon(Icons.photo_camera),
                label: Text('제품 찍고 ${won(reward)} 받기'),
                onPressed: () => startRegistration(context),
              ),
            ],
          ),
        );
      },
    );
  }
}
