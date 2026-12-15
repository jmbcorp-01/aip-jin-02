import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'invite.dart';

class WelcomePage extends StatelessWidget {
  const WelcomePage({super.key});

  @override
  Widget build(BuildContext context) {
    final st = gateway.reward('starter_bonus');
    return StepPage(
      showBack: false,
      title: '집에 있는 제품 ${st['count']}개를 찍으면\n${won(st['amount'] as num)}을 드려요',
      subtitle: '등록한 제품은 내 AI 비서가 떨어질 때쯤 챙겨 줘요.',
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const InviteWelcome(), // 초대 링크로 들어왔을 때만
        const Jelly(JellyPose.hello, size: 180),
        const SizedBox(height: 20),
        const NodLogo(height: 32),
        if (gateway.loginError != null) ...[
          const SizedBox(height: 24),
          Text(gateway.loginError!, style: TextStyle(color: context.nod.mute), textAlign: TextAlign.center),
        ],
      ]),
      primaryLabel: '시작하기',
      onPrimary: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => gateway.loginRequired ? const LoginPage() : const PhonePage())),
    );
  }
}

class PhonePage extends StatefulWidget {
  const PhonePage({super.key});
  @override
  State<PhonePage> createState() => _PhonePageState();
}

class _PhonePageState extends State<PhonePage> {
  final _c = TextEditingController();

  void _verify() {
    try {
      gateway.verifyAccount(_c.text.replaceAll(RegExp(r'\D'), ''));
      Navigator.of(context).popUntil((r) => r.isFirst);
    } catch (e) {
      showError(context, e);
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: '휴대폰 번호를 알려 주세요',
      subtitle: '본인인증으로 한 사람당 계정 하나만 쓸 수 있어요.',
      child: Column(children: [
        TextField(
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.phone,
          style: const TextStyle(fontSize: 22, letterSpacing: 1),
          decoration: const InputDecoration(hintText: '01012345678'),
          onSubmitted: (_) => _verify(),
        ),
        const SizedBox(height: 12),
        Text('데모에서는 형식만 확인하고 바로 인증돼요.', style: TextStyle(color: context.nod.mute)),
      ]),
      primaryLabel: '인증하기',
      onPrimary: _verify,
    );
  }
}

/// 로그인 방법 고르기. 버튼 색은 각 회사 로그인 버튼 규정을 따른다.
class LoginPage extends StatelessWidget {
  const LoginPage({super.key});

  static const _style = {
    'kakao': (Color(0xFFFEE500), Color(0xD9000000), '카카오로 시작하기'),
    'naver': (Color(0xFF03C75A), Color(0xFFFFFFFF), '네이버로 시작하기'),
    'apple': (Color(0xFF000000), Color(0xFFFFFFFF), 'Apple로 시작하기'),
    'google': (Color(0xFFFFFFFF), Color(0xFF1F1F1F), 'Google로 시작하기'),
  };

  @override
  Widget build(BuildContext context) {
    final ids = [for (final p in gateway.loginProviders) p['id'] as String];
    final order = ['kakao', 'naver', 'apple', 'google'].where(ids.contains);
    return StepPage(
      title: '로그인 방법을 골라 주세요',
      subtitle: '처음이면 바로 가입돼요. 리워드는 휴대폰 번호 하나에 계정 하나만 받을 수 있어요.',
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (order.isEmpty) Text('지금은 로그인할 수 없어요. 잠시 뒤 다시 해 주세요.', style: TextStyle(color: context.nod.mute)),
        for (final id in order)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: SizedBox(
              width: double.infinity,
              height: 52,
              child: FilledButton(
                key: Key('login-$id'),
                style: FilledButton.styleFrom(
                  backgroundColor: _style[id]!.$1,
                  foregroundColor: _style[id]!.$2,
                  side: id == 'google' ? const BorderSide(color: Color(0xFF747775)) : null,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(6)),
                ),
                onPressed: () => _login(context, id),
                child: Text(_style[id]!.$3, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
              ),
            ),
          ),
      ]),
    );
  }
}

/// 웹은 이 창에서 제공자로 갔다가 ?login_code=로 돌아오고, 휴대폰 앱은 시스템 로그인 창을 띄워 noddot://auth 로 받는다.
Future<void> _login(BuildContext context, String provider) async {
  if (kIsWeb) {
    await launchUrl(gateway.loginUrl(provider), webOnlyWindowName: '_self');
    return;
  }
  final String back;
  try {
    back = await FlutterWebAuth2.authenticate(
      url: gateway.loginUrl(provider, redirect: appLoginRedirect).toString(),
      callbackUrlScheme: appLoginScheme,
    );
  } catch (_) {
    return; // 사용자가 로그인 창을 닫음
  }
  final q = Uri.parse(back).queryParameters;
  final code = q['login_code'];
  if (code == null) {
    gateway.showLoginError(q['login_error'] ?? '로그인하지 못했어요. 다시 해 주세요.');
    return;
  }
  if (context.mounted) await run(context, () => gateway.completeLogin(code));
}

/// 애플·구글로 가입한 사람: 휴대폰 문자 인증 한 번 (네이버·카카오는 번호를 받아 와서 이 화면이 없다)
class SmsPage extends StatefulWidget {
  const SmsPage({super.key});
  @override
  State<SmsPage> createState() => _SmsPageState();
}

class _SmsPageState extends State<SmsPage> {
  final _phone = TextEditingController();
  final _code = TextEditingController();
  bool _sent = false;

  Future<void> _send() async {
    final ok = await run(context, () => gateway.phoneStart(_phone.text.replaceAll(RegExp(r'\D'), '')).then((_) => true));
    if (ok == true && mounted) setState(() => _sent = true);
  }

  Future<void> _verify() => run(context, () => gateway.phoneVerify(_code.text.trim()));

  @override
  Widget build(BuildContext context) {
    return StepPage(
      showBack: false,
      title: _sent ? '문자로 받은 번호 6자리' : '휴대폰 번호를 확인할게요',
      subtitle: _sent ? '3분 안에 넣어 주세요.' : '한 번호에 계정 하나만 리워드를 받을 수 있어요. 한 번만 하면 돼요.',
      child: Column(children: [
        TextField(
          key: const Key('sms-phone'),
          controller: _phone,
          enabled: !_sent,
          autofocus: !_sent,
          keyboardType: TextInputType.phone,
          style: const TextStyle(fontSize: 22, letterSpacing: 1),
          decoration: const InputDecoration(hintText: '01012345678'),
          onSubmitted: (_) => _send(),
        ),
        if (_sent) ...[
          const SizedBox(height: 12),
          TextField(
            key: const Key('sms-code'),
            controller: _code,
            autofocus: true,
            keyboardType: TextInputType.number,
            maxLength: 6,
            style: const TextStyle(fontSize: 22, letterSpacing: 4),
            decoration: const InputDecoration(hintText: '000000', counterText: ''),
            onSubmitted: (_) => _verify(),
          ),
          TextButton(onPressed: _send, child: const Text('다시 받기')),
        ],
      ]),
      primaryLabel: _sent ? '확인' : '인증번호 받기',
      onPrimary: _sent ? _verify : _send,
      secondaryLabel: '로그아웃',
      onSecondary: gateway.logout,
    );
  }
}
