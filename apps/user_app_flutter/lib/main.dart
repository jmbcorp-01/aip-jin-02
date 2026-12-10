import 'package:flutter/material.dart';

import 'api/aip_api.dart';
import 'api/mock_gateway.dart';
import 'api/rpc_gateway.dart';
import 'screens/home.dart';
import 'screens/onboarding.dart';
import 'ui/kit.dart';

/// 서버 주소를 주면 실제 서버, 없으면 앱 안 데모로 돕니다.
/// 예: flutter run --dart-define=AIP_GATEWAY_URL=http://127.0.0.1:8080/rpc
const gatewayUrl = String.fromEnvironment('AIP_GATEWAY_URL');

AipApi gateway = gatewayUrl.isEmpty ? MockGateway() : RpcGateway(Uri.parse(gatewayUrl));

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  try {
    await gateway.init();
    // 로그인에서 돌아옴: ?login_code=... 또는 ?login_error=...
    final q = Uri.base.queryParameters;
    gateway.loginError = q['login_error'];
    final code = q['login_code'];
    if (gateway.loginRequired && code != null && gateway.me == null) {
      try {
        await gateway.completeLogin(code);
      } on RpcError catch (e) {
        gateway.loginError = e.message;
      }
    }
  } catch (_) {
    // 서버에 못 붙어도 앱은 띄우고, 화면마다 "다시 시도"를 보여 준다.
  }
  runApp(const AipApp());
}

class AipApp extends StatelessWidget {
  const AipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'nod.',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => gateway.accountVerified
            ? const HomeShell()
            : gateway.me != null
                ? const SmsPage() // 로그인했지만 휴대폰 확인 전 (애플·구글)
                : const WelcomePage(),
      ),
    );
  }
}
