import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';

/// 내 정보 탭 아래쪽의 기본 메뉴(고객센터·약관·회사 정보·버전)와 그 화면들.
/// 앱 심사(애플·구글)와 전자상거래법·개인정보 보호법이 요구하는 항목을 앱 안에서 바로 볼 수 있게 한다.

const siteUrl = 'https://noddot.app';
const supportEmail = 'jinosky.momo@gmail.com'; // 공개 문의 메일 (개인정보처리방침과 같아야 함)

/// 사업자 정보: 소개 사이트 푸터·개인정보처리방침과 같아야 한다.
const companyInfo = [
  ('상호', '주식회사 제이엠비코퍼레이션'),
  ('대표자', '서진호'),
  ('사업자등록번호', '109-87-02378'),
  ('통신판매업 신고', '2022-고양일산동-1250'),
  ('주소', '경기도 고양시 일산동구 중앙로1275번길 60-30, 401-104호(장항동, 라페스타B)'),
  ('문의', supportEmail),
];

Future<void> openWeb(String path) => launchUrl(Uri.parse('$siteUrl$path'));

Future<void> mailSupport() => launchUrl(Uri(
      scheme: 'mailto',
      path: supportEmail,
      queryParameters: {'subject': '[nod.] 문의'},
    ));

/// 로그인한 계정 요약: 로그인 수단, 휴대폰 끝 네 자리
class AccountCard extends StatelessWidget {
  const AccountCard({super.key});

  static const _names = {'kakao': '카카오', 'naver': '네이버', 'apple': 'Apple', 'google': 'Google'};

  @override
  Widget build(BuildContext context) {
    final me = gateway.me;
    final nod = context.nod;
    final String name, detail;
    if (me == null) {
      name = '데모 계정';
      detail = '로그인 없이 둘러보는 중이에요';
    } else {
      final providers = [for (final p in (me['providers'] as List? ?? const [])) _names[p] ?? '$p'];
      final last4 = me['phone_last4'];
      name = (me['display'] as String?)?.trim().isNotEmpty == true ? me['display'] as String : 'nod. 회원';
      detail = [
        if (providers.isNotEmpty) '${providers.join('·')} 로그인',
        if (last4 != null) '휴대폰 ••••$last4',
      ].join(' · ');
    }
    return Container(
      key: const Key('account-card'),
      padding: const EdgeInsets.symmetric(vertical: 14),
      decoration: BoxDecoration(border: Border(bottom: BorderSide(color: nod.line))),
      child: Row(children: [
        Icon(Icons.account_circle_outlined, size: 40, color: nod.mute),
        const SizedBox(width: 12),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
            const SizedBox(height: 2),
            Text(detail, style: TextStyle(color: nod.mute)),
          ]),
        ),
      ]),
    );
  }
}

/// 고객센터·약관·정보 메뉴 묶음
class SupportMenu extends StatelessWidget {
  const SupportMenu({super.key});

  @override
  Widget build(BuildContext context) {
    void open(String name, Widget page) =>
        Navigator.of(context).push(MaterialPageRoute(builder: (_) => TrackScreen(name, child: page)));
    Widget head(String t) => Padding(
          padding: const EdgeInsets.only(top: 20, bottom: 4),
          child: Text(t, style: TextStyle(fontSize: 13, color: context.nod.mute)),
        );
    Widget item(String key, String title, VoidCallback onTap, {String? sub, bool external = false}) => ListTile(
          key: Key(key),
          contentPadding: EdgeInsets.zero,
          title: Text(title, style: const TextStyle(fontSize: 16)),
          subtitle: sub == null ? null : Text(sub, style: TextStyle(color: context.nod.mute)),
          trailing: Icon(external ? Icons.open_in_new : Icons.chevron_right, size: 20),
          onTap: onTap,
        );
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      head('고객센터'),
      item('me-notice', '공지사항', () => open('notice', const NoticePage())),
      item('me-faq', '자주 묻는 질문', () => open('faq', const FaqPage())),
      item('me-contact', '문의하기', mailSupport, sub: supportEmail, external: true),
      head('약관 및 정보'),
      item('me-terms', '이용약관', () => openWeb('/terms'), external: true),
      item('me-privacy', '개인정보처리방침', () => openWeb('/privacy'), external: true),
      item('me-permissions', '앱 접근 권한 안내', () => open('permissions', const PermissionNoticePage(asInfo: true))),
      item('me-company', '사업자 정보', () => open('company', const CompanyInfoPage())),
      item('me-licenses', '오픈소스 라이선스', () => _licenses(context)),
      const AppVersionTile(),
    ]);
  }

  Future<void> _licenses(BuildContext context) async {
    final info = await PackageInfo.fromPlatform();
    if (!context.mounted) return;
    showLicensePage(
      context: context,
      applicationName: 'nod.',
      applicationVersion: info.version,
      applicationLegalese: '© 주식회사 제이엠비코퍼레이션',
    );
  }
}

class AppVersionTile extends StatelessWidget {
  const AppVersionTile({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, s) => ListTile(
        key: const Key('me-version'),
        contentPadding: EdgeInsets.zero,
        title: const Text('앱 버전', style: TextStyle(fontSize: 16)),
        trailing: Text(s.hasData ? '${s.data!.version} (${s.data!.buildNumber})' : '', style: TextStyle(color: context.nod.mute)),
      ),
    );
  }
}

/// 공지사항: 새 글은 위에 추가한다.
class NoticePage extends StatelessWidget {
  const NoticePage({super.key});

  static const notices = [
    (
      '2026.12.11',
      '개인정보처리방침 표기 보완 안내',
      '회원가입 때 받는 정보를 가입 방법(카카오·네이버·애플·구글)별로 목적, 필수/선택, 보유 기간과 함께 표로 정리했어요. 받는 정보는 바뀌지 않았어요.',
    ),
    (
      '2026.12.10',
      'nod. 서비스를 시작해요',
      '집에 있는 제품을 찍어 등록하면 리워드를 드리고, 떨어질 때쯤 다시 살 수 있게 챙겨 드려요.',
    ),
  ];

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('공지사항')),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 24), children: [
        for (final (date, title, body) in notices)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 16),
            expandedAlignment: Alignment.topLeft,
            title: Text(title, style: const TextStyle(fontSize: 16)),
            subtitle: Text(date, style: TextStyle(color: context.nod.mute)),
            children: [Text(body, style: const TextStyle(height: 1.6))],
          ),
      ]),
    );
  }
}

class FaqPage extends StatelessWidget {
  const FaqPage({super.key});

  @override
  Widget build(BuildContext context) {
    final st = gateway.reward('starter_bonus');
    final faqs = [
      ('리워드는 언제 들어오나요?',
          '제품을 등록하면 확인을 거쳐 적립돼요. 확인 중인 등록은 홈의 "할 일"에서 볼 수 있어요. '
              '처음 ${st['count']}개를 등록하면 ${won(st['amount'] as num)}을 드려요.'),
      ('같은 제품을 여러 번 찍어도 되나요?', '같은 사진이나 이미 등록한 제품은 리워드가 다시 쌓이지 않아요.'),
      ('왜 휴대폰 번호가 필요한가요?',
          '한 사람이 여러 계정을 만들어 리워드를 받는 것을 막으려고 번호 하나에 계정 하나만 쓸 수 있게 해요. '
              '번호는 되돌릴 수 없게 바꾼 값과 끝 네 자리만 저장해요.'),
      ('찍은 사진은 어디에 쓰이나요?',
          '제품 이름·용량·바코드를 읽는 데만 써요. 촬영 위치 같은 부가 정보는 받자마자 지워요. 자세한 내용은 개인정보처리방침에 있어요.'),
      ('AI 비서 연결은 무엇인가요?', '내가 허락한 AI 비서가 등록한 제품을 보고 다시 살 때를 챙겨 줘요. 결제 한도와 연결 해제는 "내 정보"에서 바꿀 수 있어요.'),
      ('탈퇴하면 어떻게 되나요?',
          '계정 정보와 올린 사진은 바로 지워지고, 남은 리워드는 사라져요. 부정 재가입을 막으려고 휴대폰 번호 해시값만 6개월 보관해요.'),
    ];
    return Scaffold(
      appBar: AppBar(title: const Text('자주 묻는 질문')),
      body: ListView(padding: const EdgeInsets.symmetric(horizontal: 24), children: [
        for (final (q, a) in faqs)
          ExpansionTile(
            tilePadding: EdgeInsets.zero,
            childrenPadding: const EdgeInsets.only(bottom: 16),
            expandedAlignment: Alignment.topLeft,
            title: Text(q, style: const TextStyle(fontSize: 16)),
            children: [Text(a, style: const TextStyle(height: 1.6))],
          ),
        const SizedBox(height: 16),
        OutlinedButton(onPressed: mailSupport, child: const Text('다른 문의는 메일로')),
      ]),
    );
  }
}

class CompanyInfoPage extends StatelessWidget {
  const CompanyInfoPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('사업자 정보')),
      body: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 24), children: [
        for (final (k, v) in companyInfo)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
              SizedBox(width: 120, child: Text(k, style: TextStyle(color: context.nod.mute))),
              Expanded(child: SelectableText(v)),
            ]),
          ),
      ]),
    );
  }
}

/// 앱 접근 권한 안내 (정보통신망법 제22조의2). 가입 흐름에서 한 번, 내 정보에서 언제든 본다.
class PermissionNoticePage extends StatelessWidget {
  const PermissionNoticePage({super.key, this.asInfo = false, this.onNext});
  final bool asInfo;
  final VoidCallback? onNext;

  static const items = [
    (Icons.photo_camera_outlined, '카메라', '선택', '제품 사진과 바코드를 찍을 때'),
    (Icons.photo_library_outlined, '사진', '선택', '앨범에 있는 제품 사진을 올릴 때'),
    (Icons.notifications_none, '알림', '선택', '곧 떨어질 제품, 리워드 적립을 알려 줄 때'),
  ];

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: '앱 접근 권한 안내',
      subtitle: '모두 선택 권한이에요. 허용하지 않아도 앱을 쓸 수 있지만, 그 기능은 쓸 수 없어요.',
      child: ListView(children: [
        for (final (icon, name, kind, why) in items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text('$name ($kind)', style: const TextStyle(fontSize: 16)),
            subtitle: Text(why, style: TextStyle(color: context.nod.mute)),
          ),
        const SizedBox(height: 8),
        Text('필수 접근 권한은 없어요. 권한은 기기의 설정 > 앱 > nod. 에서 언제든 바꿀 수 있어요.',
            style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5)),
      ]),
      primaryLabel: asInfo ? null : '확인',
      onPrimary: onNext,
    );
  }
}
