import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/services.dart';

import 'api/admin_api.dart';
import 'screens/abuse.dart';
import 'screens/audit.dart';
import 'screens/blocks.dart';
import 'screens/claims.dart';
import 'screens/dashboard.dart';
import 'screens/disputes.dart';
import 'screens/policy.dart';
import 'screens/proxy.dart';
import 'screens/review.dart';
import 'ui/kit.dart';

/// 기본 서버 주소. 예: flutter run -d chrome --dart-define=AIP_ADMIN_URL=http://127.0.0.1:8080/admin/rpc
const defaultUrl = String.fromEnvironment('AIP_ADMIN_URL', defaultValue: 'http://127.0.0.1:8080/admin/rpc');

void main() => runApp(const AdminConsoleApp());

class AdminConsoleApp extends StatefulWidget {
  const AdminConsoleApp({super.key, this.initial});

  /// 테스트에서 미리 만든 세션을 넣는다.
  final AdminApi? initial;

  @override
  State<AdminConsoleApp> createState() => _AdminConsoleAppState();
}

class _AdminConsoleAppState extends State<AdminConsoleApp> {
  AdminApi? api;

  @override
  void initState() {
    super.initState();
    api = widget.initial;
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder(
      valueListenable: themeMode,
      builder: (context, mode, _) => MaterialApp(
        title: 'nod. 관제 콘솔',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        home: api == null || api!.operator == null
            ? LoginPage(onLogin: (a) => setState(() => api = a))
            : Shell(api: api!, onLogout: () => setState(() => api = null)),
      ),
    );
  }
}

// ------------------------------------------------------------------ 로그인

const demoOperators = {'demo-op-alice': '운영자 A (검수·어뷰징·정책·역주문)', 'demo-op-bob': '운영자 B (검수·정책·역주문)', 'demo-op-viewer': '조회 전용'};

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin});
  final void Function(AdminApi api) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final url = TextEditingController(text: defaultUrl);
  String token = demoOperators.keys.first;
  String? error;
  bool busy = false;

  Future<void> _go(AdminBackend backend) async {
    setState(() {
      busy = true;
      error = null;
    });
    final api = AdminApi(backend);
    try {
      await api.login();
      widget.onLogin(api);
    } on RpcError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _preview() async {
    final raw = await rootBundle.loadString('assets/sample_responses.json');
    await _go(SampleBackend(jsonDecode(raw) as Json));
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: SizedBox(
          width: 420,
          child: Card(
            child: Padding(
              padding: const EdgeInsets.all(28),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  const Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      NodLogo(height: 28),
                      SizedBox(width: 10),
                      Text('관제 콘솔', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, height: 1.0)),
                    ],
                  ),
                  const SizedBox(height: 12),
                  const SizedBox(height: 4),
                  Text('검수, Claim 심사, 어뷰징, 분쟁, 역주문, 정책, 긴급 차단', style: TextStyle(color: context.nod.mute)),
                  const SizedBox(height: 24),
                  TextField(
                    controller: url,
                    decoration: const InputDecoration(labelText: '서버 주소 (/admin/rpc)'),
                  ),
                  const SizedBox(height: 12),
                  DropdownButtonFormField<String>(
                    isExpanded: true,
                    initialValue: token,
                    decoration: const InputDecoration(labelText: '운영자 (데모 토큰, 실서비스는 사내 SSO)'),
                    items: [for (final e in demoOperators.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                    onChanged: (v) => setState(() => token = v!),
                  ),
                  if (error != null) ...[const SizedBox(height: 12), Text(error!, style: TextStyle(color: context.nod.red))],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: busy ? null : () => _go(HttpBackend(Uri.parse(url.text.trim()), token)),
                    child: const Padding(padding: EdgeInsets.all(12), child: Text('로그인')),
                  ),
                  const SizedBox(height: 8),
                  TextButton(onPressed: busy ? null : _preview, child: const Text('서버 없이 샘플 데이터로 둘러보기')),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

// ------------------------------------------------------------------ 메뉴 틀

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout});
  final AdminApi api;
  final VoidCallback onLogout;

  @override
  State<Shell> createState() => _ShellState();
}

enum Area { dashboard, review, claims, abuse, disputes, proxy, policy, blocks, audit }

const tabMeta = {
  Area.dashboard: ('대시보드', Icons.space_dashboard_outlined),
  Area.review: ('등록 검수', Icons.fact_check_outlined),
  Area.claims: ('Claim 심사', Icons.storefront_outlined),
  Area.abuse: ('리워드 어뷰징', Icons.gpp_maybe_outlined),
  Area.disputes: ('분쟁', Icons.balance_outlined),
  Area.proxy: ('역주문', Icons.shopping_bag_outlined),
  Area.policy: ('정책 버전', Icons.tune),
  Area.blocks: ('긴급 차단', Icons.block),
  Area.audit: ('감사 로그', Icons.history),
};

class _ShellState extends State<Shell> {
  Area tab = Area.dashboard;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final page = switch (tab) {
      Area.dashboard => DashboardPage(api: api, open: (t) => setState(() => tab = t)),
      Area.review => ReviewPage(api: api),
      Area.claims => ClaimsPage(api: api),
      Area.abuse => AbusePage(api: api),
      Area.disputes => DisputesPage(api: api),
      Area.proxy => ProxyPage(api: api),
      Area.policy => PolicyPage(api: api),
      Area.blocks => BlocksPage(api: api),
      Area.audit => AuditPage(api: api),
    };
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 76,
        leading: const Padding(
          padding: EdgeInsets.only(left: 20),
          child: Center(child: NodLogo(height: 18)),
        ),
        title: Text(tabMeta[tab]!.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          Padding(
            padding: const EdgeInsets.only(right: 8),
            child: Center(
              child: Text(api.backend.label, style: TextStyle(color: context.nod.mute, fontSize: 12)),
            ),
          ),
          Chip(
            avatar: const Icon(Icons.person_outline, size: 16),
            label: Text('${api.operator?['name']} · ${api.roles.isEmpty ? '조회 전용' : api.roles.join(', ')}'),
          ),
          const ThemeModeButton(),
          IconButton(tooltip: '로그아웃', onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
          const SizedBox(width: 8),
        ],
      ),
      body: Row(
        children: [
          NavigationRail(
            selectedIndex: tab.index,
            labelType: NavigationRailLabelType.all,
            onDestinationSelected: (i) => setState(() => tab = Area.values[i]),
            destinations: [for (final t in Area.values) NavigationRailDestination(icon: Icon(tabMeta[t]!.$2), label: Text(tabMeta[t]!.$1))],
          ),
          const VerticalDivider(width: 1),
          Expanded(child: page),
        ],
      ),
    );
  }
}
