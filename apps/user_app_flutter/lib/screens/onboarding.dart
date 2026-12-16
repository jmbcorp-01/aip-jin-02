import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_web_auth_2/flutter_web_auth_2.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';
import 'invite.dart';
import 'support.dart';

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
          builder: (c) => PermissionNoticePage(
              onNext: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => const SignupTermsPage()))))),
      // 다시 로그인하는 회원은 권한 안내·가입 동의를 건너뛴다 (새 사람이면 로그인 뒤에 동의를 받는다)
      secondaryLabel: gateway.loginRequired ? '이미 회원이에요 · 로그인' : null,
      onSecondary: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const LoginPage(returning: true))),
    );
  }
}

/// 회원가입 동의: 소셜 로그인 전에 수집 항목·목적·필수/선택·보유 기간을 보여 주고 동의를 받는다.
/// 표의 내용은 개인정보처리방침(deploy/legal/privacy.html) 1-1과 같아야 한다.
class SignupTermsPage extends StatefulWidget {
  const SignupTermsPage({super.key, this.afterLogin = false});

  /// 이미 로그인한 새 계정에게 받는 동의 ('이미 회원이에요'로 들어왔는데 처음인 사람)
  final bool afterLogin;
  @override
  State<SignupTermsPage> createState() => _SignupTermsPageState();
}

class _SignupTermsPageState extends State<SignupTermsPage> {
  bool _age = false, _terms = false, _privacy = false;
  bool get _all => _age && _terms && _privacy;

  static const rows = [
    // 수집 항목, 목적, 필수/선택, 보유 기간
    ('소셜 로그인 회원번호\n(카카오·네이버·애플·구글)', '회원가입 및 회원 식별, 로그인', '필수', '회원 탈퇴 시까지'),
    ('휴대폰 번호\n네이버: 휴대전화번호\n카카오·애플·구글: 직접 입력 후 문자 인증', '회원가입 시 본인 식별 및 중복 가입 확인 (휴대폰 번호 1개당 계정 1개)', '필수', '회원 탈퇴 시까지'),
    ('이름 또는 닉네임', '앱 화면에 이용자 이름 표시', '선택', '회원 탈퇴 시까지'),
  ];

  Future<void> _next() async {
    if (widget.afterLogin) {
      // 권한 안내를 아직 못 봤으니 보여 주고, 확인하면 동의를 남긴다
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (c) => PermissionNoticePage(onNext: () async {
                Navigator.of(c).pop();
                await run(c, gateway.consent);
              })));
      return;
    }
    if (gateway.loginRequired) await gateway.rememberSignupAgreed();
    if (!mounted) return;
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => gateway.loginRequired ? const LoginPage() : const PhonePage()));
  }

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final small = TextStyle(fontSize: 13, color: nod.ink, height: 1.4);
    Widget check(String key, String label, bool v, ValueChanged<bool> on, {String? link}) => InkWell(
          key: Key(key),
          onTap: () => setState(() => on(!v)),
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Row(children: [
              Icon(v ? Icons.check_box : Icons.check_box_outline_blank, size: 22, color: v ? nod.ink : nod.mute),
              const SizedBox(width: 10),
              Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
              if (link != null)
                TextButton(
                  style: TextButton.styleFrom(minimumSize: const Size(0, 40)),
                  onPressed: () => launchUrl(Uri.parse(link)),
                  child: Text('보기', style: TextStyle(color: nod.mute, decoration: TextDecoration.underline)),
                ),
            ]),
          ),
        );
    Widget cell(String t, {bool head = false}) => Padding(
          padding: const EdgeInsets.all(6),
          child: Text(t, style: head ? small.copyWith(fontWeight: FontWeight.w600) : small),
        );
    return StepPage(
      showBack: !widget.afterLogin,
      title: widget.afterLogin ? '처음 오셨네요' : '회원가입',
      subtitle: widget.afterLogin ? '아직 가입 전이에요. 가입에 필요한 동의를 받을게요.' : '처음 로그인하면 가입돼요. 가입에 필요한 동의를 받을게요.',
      child: ListView(children: [
        check('agree-all', '전체 동의', _all, (v) => _age = _terms = _privacy = v),
        Divider(color: nod.line, height: 8),
        check('agree-age', '[필수] 만 14세 이상이에요', _age, (v) => _age = v),
        check('agree-terms', '[필수] 이용약관 동의', _terms, (v) => _terms = v, link: 'https://noddot.app/terms'),
        check('agree-privacy', '[필수] 개인정보 수집·이용 동의', _privacy, (v) => _privacy = v, link: 'https://noddot.app/privacy'),
        const SizedBox(height: 8),
        Table(
          key: const Key('privacy-table'),
          border: TableBorder.all(color: nod.line),
          columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(3), 2: FlexColumnWidth(1.4), 3: FlexColumnWidth(1.8)},
          children: [
            TableRow(children: [cell('수집 항목', head: true), cell('목적', head: true), cell('필수/선택', head: true), cell('보유 기간', head: true)]),
            for (final r in rows) TableRow(children: [cell(r.$1), cell(r.$2), cell(r.$3), cell(r.$4)]),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          '필수 항목은 로그인할 때 각 서비스의 동의 화면에서도 한 번 더 동의를 받아요. 필수 항목에 동의하지 않으면 가입할 수 없고, '
          '선택 항목은 동의하지 않아도 가입할 수 있어요. 휴대폰 번호는 되돌릴 수 없게 바꾼 값(해시)과 끝 네 자리만 저장하고, '
          '부정 이용 방지를 위해 해시값은 탈퇴 후 6개월 보관해요.',
          style: TextStyle(fontSize: 12, color: nod.mute, height: 1.5),
        ),
      ]),
      primaryLabel: '동의하고 가입하기',
      onPrimary: _all ? _next : null,
      secondaryLabel: widget.afterLogin ? '가입하지 않을게요' : null,
      onSecondary: widget.afterLogin ? gateway.logout : null,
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
  const LoginPage({super.key, this.returning = false});

  /// 첫 화면 '이미 회원이에요'로 들어옴
  final bool returning;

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
      title: returning ? '가입한 방법으로 로그인해 주세요' : '로그인 방법을 골라 주세요',
      subtitle: returning
          ? '처음이라면 로그인 뒤에 가입 동의를 받을게요.'
          : '처음이면 바로 가입돼요. 리워드는 휴대폰 번호 하나에 계정 하나만 받을 수 있어요.',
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
  if (code == null && q['login_reason'] == 'ACCOUNT_SUSPENDED') {
    gateway.showSuspended(q['login_error'] ?? '이용이 제한된 계정이에요.');
    return;
  }
  if (code == null) {
    gateway.showLoginError(q['login_error'] ?? '로그인하지 못했어요. 다시 해 주세요.');
    return;
  }
  if (context.mounted) await run(context, () => gateway.completeLogin(code));
}

/// 카카오·애플·구글로 가입한 사람: 휴대폰 문자 인증 한 번 (네이버는 번호를 받아 와서 이 화면이 없다)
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

  void _changeNumber() => setState(() {
        _sent = false;
        _code.clear();
      });

  String get _masked {
    final d = _phone.text.replaceAll(RegExp(r'\D'), '');
    return d.length < 8 ? d : '${d.substring(0, 3)}-****-${d.substring(d.length - 4)}';
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      showBack: false,
      title: _sent ? '문자로 받은 번호 6자리' : '휴대폰 번호를 확인할게요',
      subtitle: _sent ? '$_masked로 보냈어요. 3분 안에 넣어 주세요.' : '한 번호에 계정 하나만 리워드를 받을 수 있어요. 한 번만 하면 돼요.',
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
          Wrap(alignment: WrapAlignment.center, children: [
            TextButton(onPressed: _send, child: const Text('다시 받기')),
            TextButton(key: const Key('sms-change'), onPressed: _changeNumber, child: const Text('번호 바꾸기')),
          ]),
        ],
      ]),
      primaryLabel: _sent ? '확인' : '인증번호 받기',
      onPrimary: _sent ? _verify : _send,
      secondaryLabel: '로그아웃',
      onSecondary: gateway.logout,
    );
  }
}
