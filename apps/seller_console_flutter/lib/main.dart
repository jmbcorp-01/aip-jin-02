import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/services.dart';

import 'api/seller_api.dart';
import 'nav.dart';
import 'screens/bulk.dart';
import 'screens/home.dart';
import 'screens/list_product.dart';
import 'screens/offers.dart';
import 'screens/orders.dart';
import 'screens/returns.dart';
import 'screens/settlement.dart';
import 'ui/kit.dart';

/// 기본 서버 주소. 예: flutter run -d chrome --dart-define=AIP_SELLER_URL=http://127.0.0.1:8080/seller/rpc
const defaultUrl = String.fromEnvironment('AIP_SELLER_URL', defaultValue: 'http://127.0.0.1:8080/seller/rpc');

void main() => runApp(const SellerConsoleApp());

class SellerConsoleApp extends StatefulWidget {
  const SellerConsoleApp({super.key, this.initial});
  final SellerApi? initial;

  @override
  State<SellerConsoleApp> createState() => _SellerConsoleAppState();
}

class _SellerConsoleAppState extends State<SellerConsoleApp> {
  SellerApi? api;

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
        title: 'nod. 판매자 센터',
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: mode,
        home: api == null || api!.seller == null
            ? LoginPage(onLogin: (a) => setState(() => api = a))
            : Shell(api: api!, onLogout: () => setState(() => api = null)),
      ),
    );
  }
}

const demoSellers = {'demo-seller-newshop': '새로 온 생활용품점 (가입 12일)', 'demo-seller-beauty': '예시 화장품 상점', 'demo-seller-gadget': '예시 가전몰'};

class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin});
  final void Function(SellerApi api) onLogin;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final url = TextEditingController(text: defaultUrl);
  String key = demoSellers.keys.first;
  String? error;
  bool busy = false;

  Future<void> _go(SellerBackend backend) async {
    setState(() {
      busy = true;
      error = null;
    });
    final api = SellerApi(backend);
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
        child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 420),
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
                        Text('판매자 센터', style: TextStyle(fontSize: 20, fontWeight: FontWeight.w600, height: 1.0)),
                      ],
                    ),
                    const SizedBox(height: 12),
                    const SizedBox(height: 4),
                    Text('상품 정보는 산 사람들이 만듭니다. 바코드로 찾아 가격·재고·배송만 거세요.', style: TextStyle(color: context.nod.mute)),
                    const SizedBox(height: 24),
                    TextField(
                      controller: url,
                      decoration: const InputDecoration(labelText: '서버 주소 (/seller/rpc)'),
                    ),
                    const SizedBox(height: 12),
                    DropdownButtonFormField<String>(
                      isExpanded: true,
                      initialValue: key,
                      decoration: const InputDecoration(labelText: '판매자 (데모 API 키)'),
                      items: [for (final e in demoSellers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                      onChanged: (v) => setState(() => key = v!),
                    ),
                    if (error != null) ...[const SizedBox(height: 12), Text(error!, style: TextStyle(color: context.nod.red))],
                    const SizedBox(height: 20),
                    FilledButton(
                      onPressed: busy ? null : () => _go(HttpBackend(Uri.parse(url.text.trim()), key)),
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
      ),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout});
  final SellerApi api;
  final VoidCallback onLogout;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Area area = Area.home;
  String? gtin; // 홈에서 '판매 시작'으로 넘긴 바코드
  int visit = 0; // 같은 화면을 다시 열 때도 새로 그리도록

  void go(Area a, {String? gtin}) => setState(() {
    area = a;
    this.gtin = gtin;
    visit++;
  });

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final p = context.nod;
    final page = KeyedSubtree(
      key: ValueKey('$area-$visit'),
      child: switch (area) {
        Area.home => HomePage(api: api, go: go),
        Area.list => ListProductPage(api: api, gtin: gtin),
        Area.bulk => BulkPage(api: api),
        Area.offers => OffersPage(api: api),
        Area.orders => OrdersPage(api: api),
        Area.returns => ReturnsPage(api: api),
        Area.settlement => SettlementPage(api: api),
      },
    );
    // 판매자는 휴대폰으로도 쓴다: 좁으면 아래 탭, 넓으면 위쪽 메뉴.
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final tabs = wide ? Area.values : phoneAreas;
    final header = Container(
      key: const Key('seller-header'),
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        color: p.page,
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          const NodLogo(height: 18),
          const SizedBox(width: 10),
          Text(
            wide ? '판매자 센터' : areaMeta[area]!.$1,
            style: TextStyle(fontWeight: FontWeight.w600, color: p.ink),
          ),
          const SizedBox(width: 16),
          if (wide)
            ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 260),
              child: Text(
                '${api.seller?['name']}',
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: p.mute, fontSize: 13),
              ),
            ),
          const Spacer(),
          if (wide) Text(api.backend.label, style: TextStyle(color: p.mute, fontSize: 12)),
          const ThemeModeButton(),
          IconButton(tooltip: '로그아웃', onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
        ],
      ),
    );
    final menu = Container(
      key: const Key('seller-menu'),
      height: 42,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      decoration: BoxDecoration(
        color: p.page,
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: ListView(
        scrollDirection: Axis.horizontal,
        children: [
          for (final a in tabs)
            InkWell(
              onTap: () => go(a),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 12),
                alignment: Alignment.center,
                decoration: BoxDecoration(
                  border: Border(bottom: BorderSide(color: a == area ? p.ink : Colors.transparent, width: 2)),
                ),
                child: Text(
                  areaMeta[a]!.$1,
                  style: TextStyle(fontSize: 14, color: a == area ? p.ink : p.mute, fontWeight: a == area ? FontWeight.w600 : null),
                ),
              ),
            ),
        ],
      ),
    );
    return Scaffold(
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            header,
            if (wide) menu,
            if (api.suspended)
              Container(
                color: p.redTint,
                padding: const EdgeInsets.all(12),
                child: const Text('운영팀이 판매를 멈췄습니다. 판매 조건 수정과 출고 등록이 막혀 있어요. 운영팀에 문의하세요.'),
              ),
            Expanded(child: page),
          ],
        ),
      ),
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: phoneAreas.contains(area) ? phoneAreas.indexOf(area) : (area == Area.returns ? 2 : 0),
              onDestinationSelected: (i) => go(phoneAreas[i]),
              destinations: [for (final a in phoneAreas) NavigationDestination(icon: Icon(areaMeta[a]!.$2), label: areaMeta[a]!.$1)],
            ),
    );
  }
}
