import 'package:flutter/foundation.dart' show PlatformDispatcher, kIsWeb;
import 'package:package_info_plus/package_info_plus.dart';
import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'a11y.dart';
import 'api/aip_api.dart';
import 'api/mock_gateway.dart';
import 'api/rpc_gateway.dart';
import 'screens/home.dart';
import 'screens/intro.dart';
import 'screens/invite.dart';
import 'screens/onboarding.dart';
import 'screens/support.dart';
import 'track.dart';
import 'update_check.dart';
import 'ui/kit.dart';

/// 서버 주소를 주면 실제 서버, 없으면 앱 안 데모로 돕니다.
/// 예: flutter run --dart-define=AIP_GATEWAY_URL=http://127.0.0.1:8080/rpc
const gatewayUrl = String.fromEnvironment('AIP_GATEWAY_URL');

AipApi gateway = gatewayUrl.isEmpty ? MockGateway() : RpcGateway(Uri.parse(gatewayUrl));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 오류는 종류만 기록 (track.dart). 원래 처리(콘솔 출력 등)는 그대로.
  final onFlutterError = FlutterError.onError;
  FlutterError.onError = (d) {
    track.error('flutter', d.exception);
    onFlutterError?.call(d);
  };
  PlatformDispatcher.instance.onError = (e, st) {
    track.error('async', e);
    return false;
  };
  AppLifecycleListener(onPause: track.appBackground, onHide: track.flush);
  try {
    await gateway.init();
    // 로그인에서 돌아옴: ?login_code=... 또는 ?login_error=...
    rememberInvite(Uri.base); // 초대 링크(/i/CODE)로 열렸으면 기억
    final q = Uri.base.queryParameters;
    gateway.loginError = q['login_error'];
    // 데모(웹 미리보기) 전용: ?demo_fill=20 이면 승인된 등록 20개로 시작해 사용기 미션 화면을 바로 본다
    // (&demo_first=N 이면 그중 N개를 '아무도 안 올린 제품'으로)
    final fill = int.tryParse(q['demo_fill'] ?? '');
    final g = gateway;
    if (fill != null && g is MockGateway) {
      g.verifyAccount('01012345678');
      g.demoFillRegistrations(fill.clamp(0, 200), first: int.tryParse(q['demo_first'] ?? '') ?? 0);
    }
    if (q['login_reason'] == 'ACCOUNT_SUSPENDED') gateway.suspendedMessage = q['login_error'];
    final code = q['login_code'];
    if (gateway.loginRequired && code != null && gateway.me == null) {
      try {
        await gateway.completeLogin(code);
      } on RpcError catch (e) {
        gateway.loginError = e.message;
      }
    }
    final min = gateway.minAppVersion;
    if (!kIsWeb && min != null) {
      gateway.updateRequired = versionBelow((await PackageInfo.fromPlatform()).version, min);
    }
  } catch (_) {
    // 서버에 못 붙어도 앱은 띄우고 "다시 시도" 화면을 보여 준다 (실서버 앱만. 데모는 서버가 없다)
    if (gatewayUrl.isNotEmpty) gateway.serverUnreachable = true;
  }
  await loadLanguage();
  await IntroPage.load();
  await A11ySettings.load();
  await FairPromise.load();
  track.appOpened();
  runApp(const AipApp());
}

/// 화면 언어: 이 휴대폰에 고른 언어 → 계정에 저장된 언어 → 휴대폰 언어(지원 안 하면 영어).
/// 바꾸면 휴대폰과 계정(로그인했으면)에 함께 저장한다.
Future<void> loadLanguage() async {
  final prefs = await SharedPreferences.getInstance();
  final saved = prefs.getString('nod.lang') ?? gateway.me?['lang'] as String?;
  await NodI18n.instance.use(saved);
  NodI18n.instance.saver = (c) async {
    if (c == null) {
      await prefs.remove('nod.lang');
    } else {
      await prefs.setString('nod.lang', c);
    }
    await gateway.languageSet(c);
  };
}

class AipApp extends StatelessWidget {
  const AipApp({super.key});

  @override
  Widget build(BuildContext context) {
    // 언어를 바꾸면 앱 전체를 새 언어로 다시 그린다
    return ListenableBuilder(
      listenable: NodI18n.instance,
      builder: (context, _) => _app(),
    );
  }

  Widget _app() {
    return MaterialApp(
      key: ValueKey(NodI18n.instance.code),
      title: 'nod.',
      debugShowCheckedModeBanner: false,
      // 기본 화면 글(라이선스·뒤로 가기 안내 등)도 고른 언어로
      locale: NodI18n.instance.lang.locale,
      supportedLocales: [for (final l in nodLangs) l.locale],
      localizationsDelegates: GlobalMaterialLocalizations.delegates,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => gateway.maintenance != null
            ? TrackScreen('maintenance', child: MaintenancePage(message: gateway.maintenance!))
            : gateway.serverUnreachable
            ? const TrackScreen('offline', child: OfflinePage())
            : gateway.updateRequired
            ? const TrackScreen('update_required', child: UpdateRequiredPage())
            : gateway.suspendedMessage != null
            ? TrackScreen('suspended', child: SuspendedPage(message: gateway.suspendedMessage!))
            : gateway.me != null && gateway.consentNeeded
            ? const TrackScreen('signup_consent', child: SignupTermsPage(afterLogin: true)) // '이미 회원이에요'로 온 새 사람
            : gateway.accountVerified
            ? const UpdateCheck(child: HomeShell()) // 새 빌드가 나왔으면 한 번 안내 (lib/update_check.dart)
            : gateway.me != null
                ? const TrackScreen('sms', child: SmsPage()) // 로그인했지만 휴대폰 확인 전 (애플·구글)
                : IntroPage.seen
                ? const TrackScreen('welcome', child: WelcomePage())
                : const TrackScreen('intro', child: IntroPage()), // 처음 켠 휴대폰: 콕 소개 예고편 → 로그인
      ),
    );
  }
}
