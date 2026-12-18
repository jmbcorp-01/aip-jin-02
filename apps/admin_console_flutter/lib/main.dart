import 'dart:convert';

import 'package:http/http.dart' as http;

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/services.dart';

import 'api/admin_api.dart';
import 'api/session_store.dart';
import 'screens/abuse.dart';
import 'screens/accounts.dart';
import 'screens/companies.dart';
import 'screens/maker.dart';
import 'screens/members.dart';
import 'screens/missions.dart';
import 'screens/audit.dart';
import 'screens/blocks.dart';
import 'screens/catalog.dart';
import 'screens/claims.dart';
import 'screens/dashboard.dart';
import 'screens/stats.dart';
import 'screens/billing.dart';
import 'screens/disputes.dart';
import 'screens/policy.dart';
import 'screens/proxy.dart';
import 'screens/review.dart';
import 'screens/content.dart';
import 'screens/settings.dart';
import 'screens/options.dart';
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

  /// 새로고침 뒤 탭에 남은 세션으로 다시 들어가는 중
  bool restoring = false;

  @override
  void initState() {
    super.initState();
    api = widget.initial;
    if (api == null) _restore();
  }

  Future<void> _restore() async {
    final saved = loadSession();
    if (saved == null) return;
    setState(() => restoring = true);
    final a = AdminApi(HttpBackend(Uri.parse(saved.url), saved.token));
    try {
      await a.login();
      if (mounted) setState(() => api = a);
    } catch (_) {
      clearSession(); // 세션이 끝났거나 서버가 바뀜: 다시 로그인
    } finally {
      if (mounted) setState(() => restoring = false);
    }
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
        home: restoring
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : api == null || api!.operator == null
            ? LoginPage(onLogin: (a) => setState(() => api = a))
            : Shell(
                api: api!,
                onLogout: () {
                  clearSession();
                  setState(() => api = null);
                },
              ),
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
  final operatorId = TextEditingController();
  final code = TextEditingController();
  final token = TextEditingController(text: demoOperators.keys.first);
  bool withToken = false;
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
      if (backend is HttpBackend) saveSession(backend.endpoint.toString(), backend.token);
      widget.onLogin(api);
    } on RpcError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  /// 운영자 ID + 인증 앱 6자리 → 세션 토큰 (POST /auth/operator/login).
  Future<void> _otp() async {
    setState(() {
      busy = true;
      error = null;
    });
    final endpoint = Uri.parse(url.text.trim());
    try {
      final res = await http.post(
        endpoint.replace(path: '/auth/operator/login'),
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'operator_id': operatorId.text.trim(), 'code': code.text.trim()}),
      );
      final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
      if (res.statusCode != 200) {
        setState(() => error = ((body['error'] as Json?)?['message'] as String?) ?? '로그인하지 못했습니다.');
        return;
      }
      await _go(HttpBackend(endpoint, body['token'] as String));
    } catch (_) {
      setState(() => error = '서버에 연결할 수 없습니다. 주소를 확인하세요.');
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
    final ready = operatorId.text.trim().isNotEmpty && code.text.trim().length == 6;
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
                  const SizedBox(height: 16),
                  Text('검수, Claim 심사, 어뷰징, 분쟁, 역주문, 정책, 긴급 차단', style: TextStyle(color: context.nod.mute)),
                  const SizedBox(height: 24),
                  TextField(
                    controller: url,
                    decoration: const InputDecoration(labelText: '서버 주소 (/admin/rpc)'),
                  ),
                  const SizedBox(height: 12),
                  if (!withToken) ...[
                    TextField(
                      key: const Key('operator-id'),
                      controller: operatorId,
                      decoration: const InputDecoration(labelText: '운영자 ID (opr_…)'),
                      onChanged: (_) => setState(() {}),
                    ),
                    const SizedBox(height: 12),
                    TextField(
                      key: const Key('otp-code'),
                      controller: code,
                      keyboardType: TextInputType.number,
                      maxLength: 6,
                      inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                      decoration: const InputDecoration(labelText: '인증 앱 6자리 코드', counterText: ''),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => ready && !busy ? _otp() : null,
                    ),
                  ] else ...[
                    TextField(
                      key: const Key('token'),
                      controller: token,
                      decoration: const InputDecoration(
                        labelText: '운영자 토큰',
                        helperText: '데모: demo-op-alice · demo-op-bob · demo-op-viewer',
                      ),
                    ),
                  ],
                  if (error != null) ...[const SizedBox(height: 12), Text(error!, style: TextStyle(color: context.nod.red))],
                  const SizedBox(height: 20),
                  FilledButton(
                    onPressed: busy
                        ? null
                        : withToken
                        ? () => _go(HttpBackend(Uri.parse(url.text.trim()), token.text.trim()))
                        : (ready ? _otp : null),
                    child: const Padding(padding: EdgeInsets.all(12), child: Text('로그인')),
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: busy ? null : () => setState(() => withToken = !withToken),
                    child: Text(withToken ? '인증 앱 코드로 로그인' : '토큰으로 로그인 (처음 설정·데모)'),
                  ),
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

enum Area { dashboard, stats, members, catalog, review, missions, makers, companies, claims, proxy, disputes, billing, abuse, blocks, policy, settings, options, content, accounts, audit }

const tabMeta = {
  Area.dashboard: ('대시보드', Icons.space_dashboard_outlined),
  Area.stats: ('통계', Icons.insights_outlined),
  Area.members: ('회원 관리', Icons.people_outline),
  Area.catalog: ('상품 조회', Icons.inventory_2_outlined),
  Area.review: ('등록 검수', Icons.fact_check_outlined),
  Area.missions: ('사용기 검수', Icons.rate_review_outlined),
  Area.claims: ('Claim 심사', Icons.storefront_outlined),
  Area.abuse: ('리워드 어뷰징', Icons.gpp_maybe_outlined),
  Area.disputes: ('분쟁', Icons.balance_outlined),
  Area.proxy: ('역주문', Icons.shopping_bag_outlined),
  Area.makers: ('제조사 후보', Icons.factory_outlined),
  Area.companies: ('제조사 관리', Icons.business_outlined),
  Area.billing: ('비서 이용료', Icons.receipt_long_outlined),
  Area.policy: ('정책 버전', Icons.tune),
  Area.settings: ('설정', Icons.settings_outlined),
  Area.options: ('옵션 항목', Icons.tune_outlined),
  Area.content: ('안내 글', Icons.article_outlined),
  Area.blocks: ('긴급 차단', Icons.block),
  Area.accounts: ('운영자 계정', Icons.badge_outlined),
  Area.audit: ('감사 로그', Icons.history),
};

/// 사이드바 숫자: 대시보드의 처리할 일 개수.
const areaCount = {
  Area.review: 'review_queue',
  Area.missions: 'mission_reviews',
  Area.claims: 'claims_pending',
  Area.abuse: 'abuse_cases',
  Area.disputes: 'disputes_open',
  Area.proxy: 'proxy_queue',
  Area.makers: 'makers_ready',
  Area.policy: 'policies_pending',
  Area.blocks: 'blocks_active',
  Area.companies: 'sellers_pending',
};

/// 숫자를 레드로 보여 줄 곳(사람·돈이 걸린 일).
const urgentAreas = {Area.abuse, Area.disputes};

/// 메뉴 묶음 (시안 AdminMenu, 2026-12-18). 설정 묶음은 흐리게.
const areaGroups = [
  ('운영', [Area.dashboard, Area.stats]),
  ('회원', [Area.members]),
  ('상품', [Area.catalog, Area.review, Area.missions]),
  ('제조사·판매자', [Area.makers, Area.companies, Area.claims]),
  ('거래', [Area.proxy, Area.disputes, Area.billing]),
  ('위험', [Area.abuse, Area.blocks]),
  ('설정', [Area.policy, Area.settings, Area.options, Area.content, Area.accounts, Area.audit]),
];

/// 아래쪽에 흐리게 두는 관리 메뉴.
const adminAreas = {Area.policy, Area.settings, Area.options, Area.content, Area.accounts, Area.audit};

class _ShellState extends State<Shell> {
  Area tab = Area.dashboard;
  Json counts = {};
  int _rev = -1;

  @override
  void initState() {
    super.initState();
    widget.api.addListener(_refreshCounts);
    _refreshCounts();
  }

  @override
  void dispose() {
    widget.api.removeListener(_refreshCounts);
    super.dispose();
  }

  Future<void> _refreshCounts() async {
    if (_rev == widget.api.revision) return;
    _rev = widget.api.revision;
    try {
      final d = await widget.api.read('admin.dashboard');
      if (mounted) setState(() => counts = d['counts'] as Json);
    } on RpcError {
      // 숫자는 보조 정보라 못 읽어도 화면은 쓴다.
    }
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final p = context.nod;
    final page = switch (tab) {
      Area.dashboard => DashboardPage(api: api, open: (t) => setState(() => tab = t)),
      Area.stats => StatsPage(api: api),
      Area.members => MembersPage(api: api),
      Area.catalog => CatalogPage(api: api),
      Area.review => ReviewPage(api: api),
      Area.missions => MissionReviewPage(api: api),
      Area.claims => ClaimsPage(api: api),
      Area.abuse => AbusePage(api: api),
      Area.disputes => DisputesPage(api: api),
      Area.proxy => ProxyPage(api: api),
      Area.makers => MakerPage(api: api),
      Area.companies => CompaniesPage(api: api, openMakers: () => setState(() => tab = Area.makers)),
      Area.billing => BillingPage(api: api),
      Area.policy => PolicyPage(api: api),
      Area.settings => SettingsPage(api: api),
      Area.options => OptionsPage(api: api),
      Area.content => ContentPage(api: api),
      Area.blocks => BlocksPage(api: api),
      Area.accounts => AccountsPage(api: api),
      Area.audit => AuditPage(api: api),
    };
    return Scaffold(
      body: Row(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Sidebar(
            key: const Key('sidebar'),
            current: tab,
            counts: counts,
            operator: '${api.operator?['name']}',
            roles: api.roles.isEmpty ? '조회 전용' : api.roles.join(' · '),
            onSelect: (t) => setState(() => tab = t),
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Container(
                  height: 52,
                  padding: const EdgeInsets.only(left: 24, right: 8),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.surface,
                    border: Border(bottom: BorderSide(color: p.line)),
                  ),
                  child: Row(
                    children: [
                      Text(tabMeta[tab]!.$1, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                      const Spacer(),
                      Text(api.backend.label, style: TextStyle(color: p.mute, fontSize: 12)),
                      const SizedBox(width: 8),
                      const ThemeModeButton(),
                      IconButton(tooltip: '로그아웃', onPressed: () {
                        api.backend.logout();
                        widget.onLogout();
                      }, icon: const Icon(Icons.logout)),
                    ],
                  ),
                ),
                Expanded(child: page),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// 왼쪽 검정 사이드바. 낮에도 검정이라 로고는 밝은 버전, 지금 메뉴는 레드 선으로 표시.
class Sidebar extends StatelessWidget {
  const Sidebar({
    super.key,
    required this.current,
    required this.counts,
    required this.operator,
    required this.roles,
    required this.onSelect,
  });
  final Area current;
  final Json counts;
  final String operator;
  final String roles;
  final ValueChanged<Area> onSelect;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    const text = Color(0xFFBDBDBD);
    const dim = Color(0xFF7A7A7A);
    Widget item(Area a) {
      final on = a == current;
      final n = counts[areaCount[a]] as int?;
      final admin = adminAreas.contains(a);
      return InkWell(
        onTap: () => onSelect(a),
        child: Container(
          height: 34,
          padding: const EdgeInsets.only(left: 16, right: 16),
          decoration: BoxDecoration(
            color: on ? const Color(0xFF1E1E1E) : null,
            border: Border(left: BorderSide(color: on ? NodColors.redOnDark : Colors.transparent, width: 2)),
          ),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  tabMeta[a]!.$1,
                  style: TextStyle(
                    color: on ? NodColors.white : (admin ? dim : text),
                    fontSize: 13,
                    fontWeight: on ? NodType.medium : NodType.regular,
                  ),
                ),
              ),
              if (n != null && n > 0)
                Text(
                  '$n',
                  style: TextStyle(
                    color: urgentAreas.contains(a) ? NodColors.redOnDark : (on ? NodColors.white : text),
                    fontSize: 12,
                    fontFeatures: NodType.tabular,
                  ),
                ),
            ],
          ),
        ),
      );
    }

    return Container(
      width: 208,
      decoration: BoxDecoration(
        color: p.sidebar,
        border: p.dark ? Border(right: BorderSide(color: p.line)) : null,
      ),
      padding: const EdgeInsets.symmetric(vertical: 16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          const Padding(
            padding: EdgeInsets.fromLTRB(18, 0, 18, 18),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                NodLogo(height: 18, inverse: true),
                SizedBox(width: 8),
                Text('관제', style: TextStyle(color: dim, fontSize: 12, height: 1.0)),
              ],
            ),
          ),
          Expanded(
            child: ListView(
              padding: EdgeInsets.zero,
              children: [
                for (final (name, areas) in areaGroups) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(18, 10, 18, 4),
                    child: Text(name, style: const TextStyle(color: dim, fontSize: 11, height: 1.0)),
                  ),
                  for (final a in areas) item(a),
                ],
              ],
            ),
          ),
          const SizedBox(height: 8),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 18),
            child: Text('$operator\n$roles', style: const TextStyle(color: dim, fontSize: 12, height: 1.5)),
          ),
        ],
      ),
    );
  }
}
