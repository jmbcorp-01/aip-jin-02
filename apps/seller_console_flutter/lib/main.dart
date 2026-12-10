import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/services.dart';

import 'api/seller_api.dart';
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

enum Area { list, offers, orders, returns, settlement }

const areaMeta = {
  Area.list: ('상품 걸기', Icons.qr_code_scanner),
  Area.offers: ('내 판매 조건', Icons.sell_outlined),
  Area.orders: ('주문·출고', Icons.local_shipping_outlined),
  Area.returns: ('반품', Icons.assignment_return_outlined),
  Area.settlement: ('정산', Icons.account_balance_wallet_outlined),
};

class Shell extends StatefulWidget {
  const Shell({super.key, required this.api, required this.onLogout});
  final SellerApi api;
  final VoidCallback onLogout;

  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  Area area = Area.list;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final page = switch (area) {
      Area.list => ListProductPage(api: api),
      Area.offers => OffersPage(api: api),
      Area.orders => OrdersPage(api: api),
      Area.returns => ReturnsPage(api: api),
      Area.settlement => SettlementPage(api: api),
    };
    // 판매자는 휴대폰으로도 쓴다: 좁으면 아래 탭, 넓으면 왼쪽 메뉴.
    final wide = MediaQuery.sizeOf(context).width >= 800;
    final body = Column(
      children: [
        if (api.suspended)
          Container(
            width: double.infinity,
            color: context.nod.redTint,
            padding: const EdgeInsets.all(12),
            child: const Text('운영팀이 판매를 멈췄습니다. 판매 조건 수정과 출고 등록이 막혀 있어요. 운영팀에 문의하세요.'),
          ),
        Expanded(child: page),
      ],
    );
    return Scaffold(
      appBar: AppBar(
        leadingWidth: 76,
        leading: const Padding(
          padding: EdgeInsets.only(left: 20),
          child: Center(child: NodLogo(height: 18)),
        ),
        title: Text(areaMeta[area]!.$1, style: const TextStyle(fontWeight: FontWeight.w600)),
        actions: [
          if (wide)
            Padding(
              padding: const EdgeInsets.only(right: 8),
              child: Center(
                child: Text(api.backend.label, style: TextStyle(color: context.nod.mute, fontSize: 12)),
              ),
            ),
          Chip(avatar: const Icon(Icons.storefront, size: 16), label: Text('${api.seller?['name']}')),
          const ThemeModeButton(),
          IconButton(tooltip: '로그아웃', onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
          const SizedBox(width: 8),
        ],
      ),
      body: wide
          ? Row(
              children: [
                NavigationRail(
                  selectedIndex: area.index,
                  labelType: NavigationRailLabelType.all,
                  onDestinationSelected: (i) => setState(() => area = Area.values[i]),
                  destinations: [
                    for (final a in Area.values) NavigationRailDestination(icon: Icon(areaMeta[a]!.$2), label: Text(areaMeta[a]!.$1)),
                  ],
                ),
                const VerticalDivider(width: 1),
                Expanded(child: body),
              ],
            )
          : body,
      bottomNavigationBar: wide
          ? null
          : NavigationBar(
              selectedIndex: area.index,
              onDestinationSelected: (i) => setState(() => area = Area.values[i]),
              destinations: [for (final a in Area.values) NavigationDestination(icon: Icon(areaMeta[a]!.$2), label: areaMeta[a]!.$1)],
            ),
    );
  }
}
