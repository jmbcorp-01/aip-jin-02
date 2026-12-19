import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api/seller_api.dart';
import 'api/session_store.dart';
import 'api/seller_auth.dart';
import 'nav.dart';
import 'screens/bulk.dart';
import 'screens/home.dart';
import 'screens/join.dart';
import 'screens/list_product.dart';
import 'screens/offers.dart';
import 'screens/orders.dart';
import 'screens/returns.dart';
import 'screens/settlement.dart';
import 'screens/voice.dart';
import 'ui/kit.dart';
import 'ui/page_url.dart';

/// 기본 서버 주소. 예: flutter run -d chrome --dart-define=AIP_SELLER_URL=http://127.0.0.1:8080/seller/rpc
const defaultUrl = String.fromEnvironment('AIP_SELLER_URL', defaultValue: 'http://127.0.0.1:8080/seller/rpc');

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  nodEnableWebSemantics();
  await loadLanguage();
  runApp(const SellerConsoleApp());
}

/// 고른 언어(없으면 브라우저 언어)를 읽고, 바꾸면 이 기기에 저장한다.
Future<void> loadLanguage() async {
  final prefs = await SharedPreferences.getInstance();
  await NodI18n.instance.use(prefs.getString('nod.lang'));
  NodI18n.instance.saver = (c) async {
    if (c == null) {
      await prefs.remove('nod.lang');
    } else {
      await prefs.setString('nod.lang', c);
    }
  };
}

class SellerConsoleApp extends StatefulWidget {
  const SellerConsoleApp({super.key, this.initial});
  final SellerApi? initial;

  @override
  State<SellerConsoleApp> createState() => _SellerConsoleAppState();
}

class _SellerConsoleAppState extends State<SellerConsoleApp> {
  SellerApi? api;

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
    final a = SellerApi(HttpBackend(Uri.parse(saved.url), saved.token));
    try {
      await a.login();
      if (mounted) setState(() => api = a);
    } catch (_) {
      clearSession(); // 세션이 끝났거나 서버가 바뀜: 다시 로그인
    } finally {
      if (mounted) setState(() => restoring = false);
    }
  }

  void _loggedIn(SellerApi a) {
    final b = a.backend;
    if (b is HttpBackend) saveSession(b.endpoint.toString(), b.token);
    setState(() => api = a);
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([themeMode, NodI18n.instance]),
      builder: (context, _) => MaterialApp(
        key: ValueKey(NodI18n.instance.code),
        title: tr('nod. 판매자 센터'),
        locale: NodI18n.instance.lang.locale,
        supportedLocales: [for (final l in nodLangs) l.locale],
        localizationsDelegates: GlobalMaterialLocalizations.delegates,
        debugShowCheckedModeBanner: false,
        theme: buildTheme(),
        darkTheme: buildTheme(Brightness.dark),
        themeMode: themeMode.value,
        home: restoring
            ? const Scaffold(body: Center(child: CircularProgressIndicator()))
            : api == null || api!.seller == null
            ? LoginPage(onLogin: _loggedIn)
            : Shell(
                api: api!,
                onLogout: () {
                  clearSession();
                  api!.backend.logout();
                  setState(() => api = null);
                },
              ),
      ),
    );
  }
}

Map<String, String> get demoSellers => {'demo-seller-newshop': tr('새로 온 생활용품점 (가입 12일)'), 'demo-seller-beauty': tr('예시 화장품 상점'), 'demo-seller-gadget': tr('예시 가전몰')};

/// 운영 서버면(https) 데모 키 로그인은 숨긴다. 미리보기는 어디서나 된다.
final isProductionUrl = defaultUrl.startsWith('https://');

/// 첫 화면: 메일 링크로 가입·로그인 (screens/join.dart). 아래에 데모 키·미리보기.
class LoginPage extends StatefulWidget {
  const LoginPage({super.key, required this.onLogin, this.query});
  final void Function(SellerApi api) onLogin;

  /// 테스트용. 없으면 주소창의 ?invite= / ?mail= 을 읽는다.
  final Map<String, String>? query;

  @override
  State<LoginPage> createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
  final url = TextEditingController(text: defaultUrl);
  late final Map<String, String> query;
  String key = demoSellers.keys.first;
  String? error;
  bool busy = false;

  @override
  void initState() {
    super.initState();
    query = widget.query ?? pageQuery();
    if (widget.query == null) clearPageQuery(); // 링크 토큰이 주소창·기록에 남지 않게
  }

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
    final p = context.nod;
    final dev = Theme(
      data: Theme.of(context).copyWith(dividerColor: Colors.transparent),
      child: ExpansionTile(
        key: const Key('login-dev'),
        tilePadding: EdgeInsets.zero,
        title: Text(isProductionUrl ? tr('미리보기') : tr('개발 · 데모 접속'), style: TextStyle(color: p.mute, fontSize: 13)),
        children: [
          if (!isProductionUrl) ...[
            TextField(
              controller: url,
              decoration: InputDecoration(labelText: tr('서버 주소 (/seller/rpc)')),
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<String>(
              isExpanded: true,
              initialValue: key,
              decoration: InputDecoration(labelText: tr('판매자 (데모 API 키)')),
              items: [for (final e in demoSellers.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
              onChanged: (v) => setState(() => key = v!),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: busy ? null : () => _go(HttpBackend(Uri.parse(url.text.trim()), key)),
              child: Text(tr('데모 키로 로그인')),
            ),
          ],
          if (error != null) ...[const SizedBox(height: 8), Text(error!, style: TextStyle(color: p.red))],
          TextButton(onPressed: busy ? null : _preview, child: Text(tr('서버 없이 샘플 데이터로 둘러보기'))),
        ],
      ),
    );
    return SignInFlow(
      auth: SellerAuth(Uri.parse(url.text.trim())),
      query: query,
      onSession: (token) => _go(HttpBackend(Uri.parse(url.text.trim()), token)),
      footer: dev,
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
  String? productId; // 바코드 없는 제안 제품 (사진만으로 등록된 제품)
  int visit = 0; // 같은 화면을 다시 열 때도 새로 그리도록

  void go(Area a, {String? gtin, String? productId}) => setState(() {
    area = a;
    this.gtin = gtin;
    this.productId = productId;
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
        Area.list => ListProductPage(api: api, gtin: gtin, productId: productId),
        Area.bulk => BulkPage(api: api),
        Area.offers => OffersPage(api: api),
        Area.orders => OrdersPage(api: api),
        Area.returns => ReturnsPage(api: api),
        Area.settlement => SettlementPage(api: api),
        Area.voice => VoicePage(api: api),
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
            wide ? tr('판매자 센터') : areaMeta[area]!.$1,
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
          const NodLanguageButton(),
          const ThemeModeButton(),
          IconButton(tooltip: tr('로그아웃'), onPressed: widget.onLogout, icon: const Icon(Icons.logout)),
        ],
      ),
    );
    // 넓은 화면: 왼쪽 메뉴. 언어마다 메뉴 이름 길이가 달라(러시아어는 한국어의 1.9배) 위쪽 한 줄은 넘친다.
    final menu = Container(
      key: const Key('seller-menu'),
      width: 232,
      padding: const EdgeInsets.fromLTRB(12, 16, 12, 12),
      decoration: BoxDecoration(
        color: p.page,
        border: Border(right: BorderSide(color: p.line)),
      ),
      child: ListView(
        children: [
          for (final a in tabs)
            Padding(
              padding: const EdgeInsets.only(bottom: 2),
              child: Material(
                color: a == area ? p.fill : Colors.transparent,
                borderRadius: BorderRadius.circular(10),
                child: InkWell(
                  borderRadius: BorderRadius.circular(10),
                  onTap: () => go(a),
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(minHeight: 44),
                    child: Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      child: Row(
                        children: [
                          Icon(areaMeta[a]!.$2, size: 20, color: a == area ? p.ink : p.mute),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              areaMeta[a]!.$1,
                              style: TextStyle(fontSize: 14, height: 1.3, color: a == area ? p.ink : p.mute, fontWeight: a == area ? FontWeight.w600 : null),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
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
            if (api.pendingReview)
              Container(
                key: const Key('pending-banner'),
                color: p.fill,
                padding: const EdgeInsets.all(12),
                child: Text(tr('운영팀이 사업자 정보를 확인하고 있습니다 (보통 1영업일). 그동안 가격·재고를 넣어 두면 확인되는 대로 주문을 받습니다.')),
              ),
            if (api.suspended)
              Container(
                color: p.redTint,
                padding: const EdgeInsets.all(12),
                child: Text(tr('운영팀이 판매를 멈췄습니다. 판매 조건 수정과 출고 등록이 막혀 있어요. 운영팀에 문의하세요.')),
              ),
            Expanded(child: wide ? Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [menu, Expanded(child: page)]) : page),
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
