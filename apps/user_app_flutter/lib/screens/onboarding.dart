import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_svg/flutter_svg.dart';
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
      actions: const [NodLanguageButton(), SizedBox(width: 8)],
      title: tr('집에 있는 제품 {0}개를 찍으면\n{1}을 드려요', [st['count'], won(st['amount'] as num)]),
      subtitle: tr('등록한 제품은 내 AI 비서가 떨어질 때쯤 챙겨 줘요.'),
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
      primaryLabel: tr('시작하기'),
      // 실서비스: 로그인 먼저. 이미 회원이면 바로 홈, 처음인 사람만 로그인 뒤 가입 동의·권한 안내·문자 인증
      onPrimary: () => Navigator.of(context).push(MaterialPageRoute(builder: startFlowPage)),
    );
  }
}

/// 시작하기 다음 화면: 실서비스는 로그인, 데모는 권한 안내 → 가입 동의 (콕 소개 예고편 끝에서도 씀)
Widget startFlowPage(BuildContext c) => gateway.loginRequired
    ? const LoginPage()
    : PermissionNoticePage(onNext: () => Navigator.of(c).push(MaterialPageRoute(builder: (_) => const SignupTermsPage())));

/// 회원가입 동의: 소셜 로그인 전에 수집 항목·목적·필수/선택·보유 기간을 보여 주고 동의를 받는다.
/// 표의 내용은 개인정보처리방침(deploy/legal/privacy.html) 1-1과 같아야 한다.
class SignupTermsPage extends StatefulWidget {
  const SignupTermsPage({super.key, this.afterLogin = false});

  /// 로그인했더니 새 계정: 가입 동의를 받는다 (실서비스는 언제나 이 경우)
  final bool afterLogin;
  @override
  State<SignupTermsPage> createState() => _SignupTermsPageState();
}

class _SignupTermsPageState extends State<SignupTermsPage> {
  bool _age = false, _terms = false, _privacy = false;
  bool get _all => _age && _terms && _privacy;

  static List<(String, String, String, String)> get rows => [
    // 수집 항목, 목적, 필수/선택, 보유 기간
    (tr('소셜 로그인 회원번호\n(카카오·네이버·애플·구글)'), tr('회원가입 및 회원 식별, 로그인'), tr('필수'), tr('회원 탈퇴 시까지')),
    (tr('휴대폰 번호\n네이버: 휴대전화번호\n카카오·애플·구글: 직접 입력 후 문자 인증'), tr('회원가입 시 본인 식별 및 중복 가입 확인 (휴대폰 번호 1개당 계정 1개)'), tr('필수'), tr('회원 탈퇴 시까지')),
    (tr('이름 또는 닉네임'), tr('앱 화면에 이용자 이름 표시'), tr('선택'), tr('회원 탈퇴 시까지')),
  ];

  Future<void> _next() async {
    if (widget.afterLogin) {
      // 권한 안내를 아직 못 봤으니 보여 주고, 확인하면 동의를 남긴다
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (c) => PermissionNoticePage(onNext: () async {
                Navigator.of(c).pop();
                if (mounted) await run(context, gateway.consent); // 닫힌 화면 대신 동의 화면에서 오류를 보인다
              })));
      return;
    }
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
                  child: Text(tr('보기'), style: TextStyle(color: nod.mute, decoration: TextDecoration.underline)),
                ),
            ]),
          ),
        );
    Widget cell(String t, {bool head = false}) => Padding(
          padding: const EdgeInsets.all(6),
          child: Text(kw(t), semanticsLabel: t, style: head ? small.copyWith(fontWeight: FontWeight.w600) : small),
        );
    return StepPage(
      showBack: !widget.afterLogin,
      title: tr('회원가입'),
      subtitle: widget.afterLogin ? tr('처음 오셨네요. 가입에 필요한 동의를 받을게요.') : tr('처음 로그인하면 가입돼요. 가입에 필요한 동의를 받을게요.'),
      child: ListView(children: [
        check('agree-all', tr('전체 동의'), _all, (v) => _age = _terms = _privacy = v),
        Divider(color: nod.line, height: 8),
        check('agree-age', tr('[필수] 만 14세 이상이에요'), _age, (v) => _age = v),
        check('agree-terms', tr('[필수] 이용약관 동의'), _terms, (v) => _terms = v, link: legalUrl('terms')),
        check('agree-privacy', tr('[필수] 개인정보 수집·이용 동의'), _privacy, (v) => _privacy = v, link: legalUrl('privacy')),
        const SizedBox(height: 8),
        Table(
          key: const Key('privacy-table'),
          border: TableBorder.all(color: nod.line),
          columnWidths: const {0: FlexColumnWidth(3), 1: FlexColumnWidth(3), 2: FlexColumnWidth(1.4), 3: FlexColumnWidth(1.8)},
          children: [
            TableRow(children: [cell(tr('수집 항목'), head: true), cell(tr('목적'), head: true), cell(tr('필수/선택'), head: true), cell(tr('보유 기간'), head: true)]),
            for (final r in rows) TableRow(children: [cell(r.$1), cell(r.$2), cell(r.$3), cell(r.$4)]),
          ],
        ),
        const SizedBox(height: 10),
        Text(
          tr('필수 항목은 로그인할 때 각 서비스의 동의 화면에서도 한 번 더 동의를 받아요. 필수 항목에 동의하지 않으면 가입할 수 없고, 선택 항목은 동의하지 않아도 가입할 수 있어요. 휴대폰 번호는 되돌릴 수 없게 바꾼 값(해시)과 끝 네 자리만 저장하고, 부정 이용 방지를 위해 해시값은 탈퇴 후 6개월 보관해요.'),
          style: TextStyle(fontSize: 12, color: nod.mute, height: 1.5),
        ),
      ]),
      primaryLabel: tr('동의하고 가입하기'),
      onPrimary: _all ? _next : null,
      secondaryLabel: widget.afterLogin ? tr('가입하지 않을게요') : null,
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
      title: tr('휴대폰 번호를 알려 주세요'),
      subtitle: tr('본인인증으로 한 사람당 계정 하나만 쓸 수 있어요.'),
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
        Text(tr('데모에서는 형식만 확인하고 바로 인증돼요.'), style: TextStyle(color: context.nod.mute)),
      ]),
      primaryLabel: tr('인증하기'),
      onPrimary: _verify,
    );
  }
}

/// 로그인 방법 고르기. 버튼 색은 각 회사 로그인 버튼 규정을 따른다.
class LoginPage extends StatelessWidget {
  const LoginPage({super.key});

  static Map<String, (Color, Color, String)> get _style => {
    'kakao': (Color(0xFFFEE500), Color(0xD9000000), tr('카카오로 시작하기')),
    'naver': (Color(0xFF03C75A), Color(0xFFFFFFFF), tr('네이버로 시작하기')),
    'apple': (Color(0xFF000000), Color(0xFFFFFFFF), tr('Apple로 계속하기')),
    'google': (Color(0xFFFFFFFF), Color(0xFF1F1F1F), tr('Google로 시작하기')),
  };

  /// 각 회사 로그인 버튼 규정의 심볼(카카오 말풍선, 네이버 N, Apple 로고, Google G). 버튼 왼쪽에 두고 글자는 가운데.
  static const _logo = {
    'kakao': '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="#000000" d="M12 3C6.48 3 2 6.48 2 10.8c0 2.78 1.86 5.22 4.66 6.6l-.95 3.48c-.08.3.26.54.52.37l4.13-2.74c.54.06 1.08.09 1.64.09 5.52 0 10-3.48 10-7.8S17.52 3 12 3z"/></svg>',
    'naver': '<svg viewBox="-3 -3 30 30" xmlns="http://www.w3.org/2000/svg"><path fill="#FFFFFF" d="M16.27 12.84 7.46 0H0v24h7.73V11.16L16.54 24H24V0h-7.73z"/></svg>',
    'apple': '<svg viewBox="0 0 24 24" xmlns="http://www.w3.org/2000/svg"><path fill="#FFFFFF" d="M12.152 6.896c-.948 0-2.415-1.078-3.96-1.04-2.04.027-3.91 1.183-4.961 3.014-2.117 3.675-.546 9.103 1.519 12.09 1.013 1.454 2.208 3.09 3.792 3.039 1.52-.065 2.09-.987 3.935-.987 1.831 0 2.35.987 3.96.948 1.637-.026 2.676-1.48 3.676-2.948 1.156-1.688 1.636-3.325 1.662-3.415-.039-.013-3.182-1.221-3.22-4.857-.026-3.04 2.48-4.494 2.597-4.559-1.429-2.09-3.623-2.324-4.39-2.376-2-.156-3.675 1.09-4.61 1.09zM15.53 3.83c.843-1.012 1.4-2.427 1.245-3.83-1.207.052-2.662.805-3.532 1.818-.78.896-1.454 2.338-1.273 3.714 1.338.104 2.715-.688 3.559-1.701"/></svg>',
    'google': '<svg viewBox="0 0 48 48" xmlns="http://www.w3.org/2000/svg"><path fill="#EA4335" d="M24 9.5c3.54 0 6.71 1.22 9.21 3.6l6.85-6.85C35.9 2.38 30.47 0 24 0 14.62 0 6.51 5.38 2.56 13.22l7.98 6.19C12.43 13.72 17.74 9.5 24 9.5z"/><path fill="#4285F4" d="M46.98 24.55c0-1.57-.15-3.09-.38-4.55H24v9.02h12.94c-.58 2.96-2.26 5.48-4.78 7.18l7.73 6c4.51-4.18 7.09-10.36 7.09-17.65z"/><path fill="#FBBC05" d="M10.53 28.59c-.48-1.45-.76-2.99-.76-4.59s.27-3.14.76-4.59l-7.98-6.19C.92 16.46 0 20.12 0 24c0 3.88.92 7.54 2.56 10.78l7.97-6.19z"/><path fill="#34A853" d="M24 48c6.48 0 11.93-2.13 15.89-5.81l-7.73-6c-2.15 1.45-4.92 2.3-8.16 2.3-6.26 0-11.57-4.22-13.47-9.91l-7.98 6.19C6.51 42.62 14.62 48 24 48z"/></svg>',
  };

  @override
  Widget build(BuildContext context) {
    final ids = [for (final p in gateway.loginProviders) p['id'] as String];
    final order = ['kakao', 'naver', 'apple', 'google'].where(ids.contains);
    return StepPage(
      title: tr('로그인하고 시작해요'),
      subtitle: tr('이미 회원이면 바로 들어가요. 처음이면 로그인 뒤에 가입 동의를 받아요.'),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        if (order.isEmpty) Text(tr('지금은 로그인할 수 없어요. 잠시 뒤 다시 해 주세요.'), style: TextStyle(color: context.nod.mute)),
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
                child: Stack(alignment: Alignment.center, children: [
                  Align(alignment: Alignment.centerLeft, child: SvgPicture.string(_logo[id]!, width: 20, height: 20)),
                  Text(_style[id]!.$3, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600)),
                ]),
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
    gateway.showSuspended(q['login_error'] ?? tr('이용이 제한된 계정이에요.'));
    return;
  }
  if (code == null) {
    gateway.showLoginError(q['login_error'] ?? tr('로그인하지 못했어요. 다시 해 주세요.'));
    return;
  }
  if (!context.mounted) return;
  final ok = await run(context, () => gateway.completeLogin(code).then((_) => true));
  // 로그인됐으면 위에 쌓인 시작·로그인 화면을 닫는다(뒤로 가기로 다시 나오지 않게). 첫 화면은 로그인 상태에 따라 홈·동의·문자 인증으로 바뀐다.
  if (ok == true && context.mounted) Navigator.of(context).popUntil((r) => r.isFirst);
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
      title: _sent ? tr('문자로 받은 번호 6자리') : tr('휴대폰 번호를 확인할게요'),
      subtitle: _sent ? tr('{0}로 보냈어요. 3분 안에 넣어 주세요.', [_masked]) : tr('한 번호에 계정 하나만 리워드를 받을 수 있어요. 한 번만 하면 돼요.'),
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
            TextButton(onPressed: _send, child: Text(tr('다시 받기'))),
            TextButton(key: const Key('sms-change'), onPressed: _changeNumber, child: Text(tr('번호 바꾸기'))),
          ]),
        ],
      ]),
      primaryLabel: _sent ? tr('확인') : tr('인증번호 받기'),
      onPrimary: _sent ? _verify : _send,
      secondaryLabel: tr('로그아웃'),
      onSecondary: gateway.logout,
    );
  }
}
