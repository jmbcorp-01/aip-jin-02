import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api/seller_api.dart';
import '../api/seller_auth.dart';

/// 판매자 가입·로그인 단계. 시안 SellerJoin1~4: 메일 → 사업자 → 인증 앱 → (홈에서) 가격.
enum JoinStage { email, sent, business, otpSetup, recovery, otp }

/// 메일 링크로 가입·로그인하는 화면. 비밀번호는 없다.
///
/// - `?invite=` 로 열면: 제안 요약(회사, 등록 가구 수, 제품별 수)을 먼저 보여 주고 메일을 받는다.
/// - `?mail=` 로 열면: 링크를 확인해 처음이면 사업자 정보, 가입했으면 인증 앱 6자리로 넘어간다.
class SignInFlow extends StatefulWidget {
  const SignInFlow({super.key, required this.auth, required this.onSession, this.query = const {}, this.footer});

  final SellerAuth auth;

  /// 세션 토큰이 나왔을 때. 받은 쪽이 SellerApi를 만들어 로그인한다.
  final Future<void> Function(String token) onSession;

  /// 주소창 쿼리 (invite, mail). 읽은 뒤에는 주소창에서 지운다.
  final Map<String, String> query;

  /// 아래쪽에 붙일 것 (개발·데모 접속).
  final Widget? footer;

  @override
  State<SignInFlow> createState() => _SignInFlowState();
}

class _SignInFlowState extends State<SignInFlow> {
  JoinStage stage = JoinStage.email;
  String? inviteToken;
  Json? invite; // 제안 요약
  String? email;
  String? ticket;
  Json? setup; // totp_secret, otpauth_uri, nts
  List<String> recovery = const [];
  String? session;
  String? devLink;
  String? error;
  bool busy = false;
  bool saved = false;
  bool agreeTerms = false;
  bool agreePrivacy = false;

  final mail = TextEditingController();
  final brn = TextEditingController();
  final company = TextEditingController();
  final ceo = TextEditingController();
  final mailOrder = TextEditingController();
  final csPhone = TextEditingController();
  final code = TextEditingController();

  SellerAuth get auth => widget.auth;

  @override
  void initState() {
    super.initState();
    final q = widget.query;
    if (q['mail'] != null) {
      _run(() => _verify(q['mail']!));
    } else if (q['invite'] != null) {
      inviteToken = q['invite'];
      _run(() async => invite = await auth.invite(inviteToken!));
    }
  }

  @override
  void dispose() {
    for (final c in [mail, brn, company, ceo, mailOrder, csPhone, code]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _run(Future<void> Function() step) async {
    setState(() {
      busy = true;
      error = null;
    });
    try {
      await step();
    } on RpcError catch (e) {
      if (mounted) setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _verify(String token) async {
    final v = await auth.verify(token);
    setState(() {
      email = v['email'] as String?;
      ticket = v['ticket'] as String;
      if (v['invite'] is Json) invite = v['invite'] as Json;
      stage = v['stage'] == 'otp' ? JoinStage.otp : JoinStage.business;
      if (stage == JoinStage.business && invite != null && company.text.isEmpty) {
        company.text = '${invite!['company'] ?? ''}';
      }
    });
  }

  Future<void> _start() async {
    final r = await auth.start(mail.text.trim(), invite: inviteToken);
    setState(() {
      email = mail.text.trim();
      devLink = r['dev_link'] as String?;
      stage = JoinStage.sent;
    });
  }

  Future<void> _business() async {
    final r = await auth.business(ticket!, {
      'brn': brn.text.trim(),
      'company': company.text.trim(),
      'ceo': ceo.text.trim(),
      'cs_phone': csPhone.text.trim(),
      if (mailOrder.text.trim().isNotEmpty) 'mail_order_no': mailOrder.text.trim(),
      'agree_terms': agreeTerms,
      'agree_privacy': agreePrivacy,
    });
    setState(() {
      setup = r;
      ticket = r['ticket'] as String;
      code.clear();
      stage = JoinStage.otpSetup;
    });
  }

  Future<void> _otp() async {
    final r = await auth.otp(ticket!, code.text.trim());
    final token = r['token'] as String;
    if (stage == JoinStage.otpSetup) {
      setState(() {
        session = token;
        recovery = [for (final c in r['recovery_codes'] as List) '$c'];
        stage = JoinStage.recovery;
      });
      return;
    }
    await widget.onSession(token);
  }

  // ------------------------------------------------------------------ 화면

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final joining = stage != JoinStage.otp && (invite != null || stage.index >= JoinStage.business.index);
    return Scaffold(
      body: Center(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 32),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 560),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.end,
                  children: [
                    const NodLogo(height: 24),
                    const SizedBox(width: 10),
                    Text(
                      tr('판매자 센터'),
                      style: TextStyle(fontSize: 17, fontWeight: FontWeight.w600, color: p.ink, height: 1),
                    ),
                  ],
                ),
                const SizedBox(height: 20),
                if (joining) ...[_Steps(at: _stepIndex), const SizedBox(height: 20)],
                Container(
                  decoration: BoxDecoration(
                    color: p.page,
                    border: Border.all(color: p.line),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  padding: const EdgeInsets.all(28),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      ..._body(context),
                      if (error != null) ...[
                        const SizedBox(height: 12),
                        Text(
                          error!,
                          key: const Key('join-error'),
                          style: TextStyle(color: p.red),
                        ),
                      ],
                    ],
                  ),
                ),
                if (widget.footer != null) ...[const SizedBox(height: 16), widget.footer!],
              ],
            ),
          ),
        ),
      ),
    );
  }

  int get _stepIndex => switch (stage) {
    JoinStage.email || JoinStage.sent => 0,
    JoinStage.business => 1,
    JoinStage.otpSetup || JoinStage.recovery => 2,
    JoinStage.otp => 0,
  };

  List<Widget> _body(BuildContext context) => switch (stage) {
    JoinStage.email => _emailStep(context),
    JoinStage.sent => _sentStep(context),
    JoinStage.business => _businessStep(context),
    JoinStage.otpSetup => _otpSetupStep(context),
    JoinStage.recovery => _recoveryStep(context),
    JoinStage.otp => _otpStep(context),
  };

  TextStyle _title(BuildContext context) =>
      TextStyle(fontSize: 20, fontWeight: FontWeight.w600, color: context.nod.ink, height: 1.35);
  TextStyle _note(BuildContext context) => TextStyle(color: context.nod.mute, fontSize: 13, height: 1.6);

  Widget _primary(String label, VoidCallback? onPressed, {Key? key}) => FilledButton(
    key: key,
    onPressed: busy ? null : onPressed,
    child: Padding(padding: const EdgeInsets.symmetric(vertical: 12), child: Text(label)),
  );

  // 1. 메일 (제안 링크로 왔으면 요약 먼저)
  List<Widget> _emailStep(BuildContext context) {
    final p = context.nod;
    final ok = RegExp(r'^[^@\s]+@[^@\s]+\.[^@\s]+$').hasMatch(mail.text.trim());
    final inv = invite;
    return [
      if (inv != null) ...[
        Text(tr('{0} 제품을\n{1}가구가 집에 두고 쓰고 있습니다.', [inv['company'], fmtInt(inv['households'])]), style: _title(context)),
        const SizedBox(height: 8),
        Text(tr('nod. 사용자가 집에 있는 제품을 직접 찍어 등록한 수입니다. 가입하면 이 사람들의 AI 비서가 다시 살 때 바로 주문합니다.'), style: _note(context)),
        const SizedBox(height: 16),
        _InviteTable(products: [for (final x in inv['products'] as List) x as Json]),
        const SizedBox(height: 24),
      ] else ...[
        Text(tr('로그인 · 가입'), style: _title(context)),
        const SizedBox(height: 8),
        Text(tr('업무용 메일로 링크를 보내 드립니다. 처음이면 가입, 이미 가입했으면 로그인으로 이어집니다.'), style: _note(context)),
        const SizedBox(height: 20),
      ],
      TextField(
        key: const Key('join-email'),
        controller: mail,
        keyboardType: TextInputType.emailAddress,
        autofillHints: const [AutofillHints.email],
        decoration: InputDecoration(labelText: tr('업무용 메일')),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => ok ? _run(_start) : null,
      ),
      const SizedBox(height: 12),
      _primary(tr('메일로 링크 받기'), ok ? () => _run(_start) : null, key: const Key('join-start')),
      const SizedBox(height: 10),
      Text(tr('비밀번호는 없습니다. 링크는 30분 동안 한 번만 쓸 수 있습니다.'), style: TextStyle(color: p.mute, fontSize: 12)),
    ];
  }

  List<Widget> _sentStep(BuildContext context) => [
    Text(tr('메일을 보냈습니다'), style: _title(context)),
    const SizedBox(height: 8),
    Text(tr('{0} 받은편지함에서 nod. 메일의 링크를 눌러 주세요. 30분 안에 한 번만 쓸 수 있습니다.', [email]), style: _note(context)),
    const SizedBox(height: 20),
    if (devLink != null) ...[
      OutlinedButton(
        key: const Key('join-dev-link'),
        onPressed: busy ? null : () => _run(() => _verify(Uri.parse(devLink!).queryParameters['mail'] ?? '')),
        child: Text(tr('데모 서버: 메일 대신 바로 열기')),
      ),
      const SizedBox(height: 8),
    ],
    TextButton(
      onPressed: busy ? null : () => setState(() => stage = JoinStage.email),
      child: Text(tr('메일 주소 바꾸기 · 다시 받기')),
    ),
  ];

  // 2. 사업자 정보
  List<Widget> _businessStep(BuildContext context) {
    final p = context.nod;
    final digits = brn.text.replaceAll(RegExp(r'\D'), '');
    final ok =
        digits.length == 10 &&
        company.text.trim().isNotEmpty &&
        ceo.text.trim().isNotEmpty &&
        csPhone.text.replaceAll(RegExp(r'\D'), '').length >= 8 &&
        agreeTerms &&
        agreePrivacy;
    Widget field(TextEditingController c, String label, {String? hint, Key? key, TextInputType? type}) => Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: TextField(
        key: key,
        controller: c,
        keyboardType: type,
        decoration: InputDecoration(labelText: label, hintText: hint),
        onChanged: (_) => setState(() {}),
      ),
    );
    return [
      Text(tr('사업자 정보'), style: _title(context)),
      const SizedBox(height: 8),
      Text(tr('{0} 로 가입합니다. 사업자등록증과 같게 적어 주세요. 국세청에 사업자 상태(계속·휴업·폐업)를 조회합니다.', [email]), style: _note(context)),
      const SizedBox(height: 20),
      field(brn, tr('사업자등록번호'), hint: '000-00-00000', key: const Key('join-brn'), type: TextInputType.number),
      field(company, tr('상호'), key: const Key('join-company')),
      field(ceo, tr('대표자'), key: const Key('join-ceo')),
      field(mailOrder, tr('통신판매업 신고번호 (있으면)'), hint: tr('예: 2026-서울강남-0000')),
      field(csPhone, tr('고객 문의 전화'), hint: tr('구매자에게 보이는 번호'), key: const Key('join-phone'), type: TextInputType.phone),
      const SizedBox(height: 4),
      _check(
        tr('판매자 이용약관 동의 (필수)'),
        'https://noddot.app/terms',
        agreeTerms,
        (v) => setState(() => agreeTerms = v),
        key: const Key('join-agree-terms'),
      ),
      _check(
        tr('개인정보 수집·이용 동의 (필수)'),
        'https://noddot.app/privacy',
        agreePrivacy,
        (v) => setState(() => agreePrivacy = v),
        key: const Key('join-agree-privacy'),
      ),
      const SizedBox(height: 16),
      _primary(tr('다음'), ok ? () => _run(_business) : null, key: const Key('join-business')),
      const SizedBox(height: 10),
      Text(tr('가입 뒤 운영팀이 확인하면 판매가 시작됩니다. 확인 전에도 가격·재고는 넣어 둘 수 있습니다.'), style: TextStyle(color: p.mute, fontSize: 12)),
    ];
  }

  Widget _check(String label, String url, bool value, ValueChanged<bool> on, {Key? key}) => Row(
    children: [
      Checkbox(key: key, value: value, onChanged: (v) => on(v ?? false)),
      Expanded(child: Text(label)),
      SelectableText(url.replaceFirst('https://', ''), style: TextStyle(color: context.nod.mute, fontSize: 12)),
    ],
  );

  // 3. 인증 앱
  List<Widget> _otpSetupStep(BuildContext context) {
    final p = context.nod;
    final s = setup!;
    final nts = s['nts'] as Json?;
    return [
      Text(tr('인증 앱 연결'), style: _title(context)),
      const SizedBox(height: 8),
      Text(
        tr('다음부터는 메일 링크 + 인증 앱 6자리로 들어옵니다. Google Authenticator, Microsoft Authenticator 등으로 QR을 찍어 주세요.'),
        style: _note(context),
      ),
      if (nts != null) ...[
        const SizedBox(height: 8),
        Text(tr('국세청 조회: {0}', [nts['status'] ?? tr('확인됨')]), style: TextStyle(color: p.mute, fontSize: 12)),
      ],
      const SizedBox(height: 20),
      Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            color: Colors.white,
            padding: const EdgeInsets.all(8),
            child: QrImageView(data: '${s['otpauth_uri']}', size: 168),
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(tr('QR을 못 찍으면 직접 입력'), style: TextStyle(color: p.mute, fontSize: 12)),
                const SizedBox(height: 4),
                SelectableText(
                  _groups('${s['totp_secret']}'),
                  key: const Key('join-secret'),
                  style: TextStyle(fontFeatures: NodType.tabular, color: p.ink, height: 1.5),
                ),
                const SizedBox(height: 16),
                TextField(
                  key: const Key('join-code'),
                  controller: code,
                  keyboardType: TextInputType.number,
                  maxLength: 6,
                  decoration: InputDecoration(labelText: tr('인증 앱의 6자리'), counterText: ''),
                  onChanged: (_) => setState(() {}),
                  onSubmitted: (_) => code.text.trim().length == 6 ? _run(_otp) : null,
                ),
              ],
            ),
          ),
        ],
      ),
      const SizedBox(height: 16),
      _primary(tr('연결 확인'), code.text.trim().length == 6 ? () => _run(_otp) : null, key: const Key('join-otp')),
    ];
  }

  static String _groups(String s) =>
      [for (var i = 0; i < s.length; i += 4) s.substring(i, (i + 4).clamp(0, s.length))].join(' ');

  List<Widget> _recoveryStep(BuildContext context) {
    final p = context.nod;
    return [
      Text(tr('복구 코드 8개'), style: _title(context)),
      const SizedBox(height: 8),
      Text(tr('휴대폰을 잃어버렸을 때 인증 앱 대신 쓰는 코드입니다. 하나씩 한 번만 쓸 수 있고, 지금만 보입니다.'), style: _note(context)),
      const SizedBox(height: 16),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: p.fill,
          border: Border.all(color: p.line),
        ),
        child: Wrap(
          spacing: 28,
          runSpacing: 8,
          children: [
            for (final c in recovery)
              Text(
                c,
                style: TextStyle(fontFeatures: NodType.tabular, fontSize: 15, color: p.ink),
              ),
          ],
        ),
      ),
      Align(
        alignment: Alignment.centerLeft,
        child: TextButton(
          onPressed: () => Clipboard.setData(ClipboardData(text: recovery.join('\n'))),
          child: Text(tr('복사')),
        ),
      ),
      Row(
        children: [
          Checkbox(key: const Key('join-saved'), value: saved, onChanged: (v) => setState(() => saved = v ?? false)),
          Expanded(child: Text(tr('안전한 곳에 적어 두었습니다'))),
        ],
      ),
      const SizedBox(height: 12),
      _primary(tr('판매자 센터로'), saved ? () => _run(() => widget.onSession(session!)) : null, key: const Key('join-done')),
    ];
  }

  // 로그인: 인증 앱 6자리 또는 복구 코드
  List<Widget> _otpStep(BuildContext context) {
    final raw = code.text.trim().toLowerCase();
    final ok = RegExp(r'^\d{6}$').hasMatch(raw) || RegExp(r'^[0-9a-f]{4}-[0-9a-f]{4}$').hasMatch(raw);
    return [
      Text(tr('로그인'), style: _title(context)),
      const SizedBox(height: 8),
      Text(tr('{0} · 인증 앱의 6자리를 넣어 주세요. 휴대폰이 없으면 복구 코드(xxxx-xxxx)를 넣어도 됩니다.', [email]), style: _note(context)),
      const SizedBox(height: 20),
      TextField(
        key: const Key('join-code'),
        controller: code,
        autofocus: true,
        decoration: InputDecoration(labelText: tr('6자리 또는 복구 코드')),
        onChanged: (_) => setState(() {}),
        onSubmitted: (_) => ok ? _run(_otp) : null,
      ),
      const SizedBox(height: 12),
      _primary(tr('로그인'), ok ? () => _run(_otp) : null, key: const Key('join-otp')),
    ];
  }
}

String fmtInt(Object? n) => '${n ?? 0}'.replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

/// 단계 표시: 1 메일 · 2 사업자 · 3 인증 앱 · 4 가격
class _Steps extends StatelessWidget {
  const _Steps({required this.at});
  final int at;

  static List<String> get labels => [tr('메일'), tr('사업자'), tr('인증 앱'), tr('가격')];

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return Row(
      children: [
        for (var i = 0; i < labels.length; i++)
          Expanded(
            child: Container(
              padding: const EdgeInsets.only(top: 8),
              decoration: BoxDecoration(
                border: Border(top: BorderSide(color: i <= at ? p.ink : p.line, width: 2)),
              ),
              child: Text(
                '${i + 1} ${labels[i]}',
                style: TextStyle(
                  fontSize: 12,
                  color: i <= at ? p.ink : p.mute,
                  fontWeight: i == at ? FontWeight.w600 : null,
                ),
              ),
            ),
          ),
      ],
    );
  }
}

/// 제안 요약 표: 제품, 등록 가구, 다시 살 가구.
class _InviteTable extends StatelessWidget {
  const _InviteTable({required this.products});
  final List<Json> products;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final head = TextStyle(color: p.mute, fontSize: 12);
    final num = TextStyle(fontFeatures: NodType.tabular, color: p.ink);
    Widget row(List<Widget> cells, {bool header = false}) => Container(
      padding: const EdgeInsets.symmetric(vertical: 8),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(child: cells[0]),
          SizedBox(
            width: 72,
            child: Align(alignment: Alignment.centerRight, child: cells[1]),
          ),
          SizedBox(
            width: 72,
            child: Align(alignment: Alignment.centerRight, child: cells[2]),
          ),
        ],
      ),
    );
    return Column(
      children: [
        row([Text(tr('제품'), style: head), Text(tr('등록 가구'), style: head), Text(tr('다시 살'), style: head)], header: true),
        for (final x in products.take(8))
          row([
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('${x['title'] ?? tr('이름 없는 제품')}', overflow: TextOverflow.ellipsis),
                Text(
                  '${x['gtin']}',
                  style: TextStyle(color: p.mute, fontSize: 12, fontFeatures: NodType.tabular),
                ),
              ],
            ),
            Text(fmtInt(x['households']), style: num),
            Text(fmtInt(x['repurchase_households']), style: num),
          ]),
        if (products.length > 8)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(tr('제품 {0}개 더 있음', [products.length - 8]), style: head),
            ),
          ),
      ],
    );
  }
}
