import 'package:flutter/material.dart';

import 'api/mock_gateway.dart';
import 'screens/home.dart';
import 'screens/onboarding.dart';
import 'ui/kit.dart';

/// 앱 전체가 쓰는 게이트웨이. 실제 서버가 생기면 JSON-RPC 클라이언트로 바꿉니다.
final gateway = MockGateway();

void main() => runApp(const AipApp());

class AipApp extends StatelessWidget {
  const AipApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: '집에 있는 제품 등록',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(Brightness.light),
      darkTheme: buildTheme(Brightness.dark),
      home: ListenableBuilder(
        listenable: gateway,
        builder: (context, _) => gateway.accountVerified ? const HomeShell() : const WelcomePage(),
      ),
    );
  }
}
