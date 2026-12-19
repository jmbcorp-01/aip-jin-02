import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/jelly.dart';
import '../ui/kit.dart';

/// 내 정보 탭 아래쪽의 기본 메뉴(고객센터·약관·회사 정보·버전)와 그 화면들.
/// 앱 심사(애플·구글)와 전자상거래법·개인정보 보호법이 요구하는 항목을 앱 안에서 바로 볼 수 있게 한다.

const siteUrl = 'https://noddot.app';
const supportEmail = 'help@noddot.app'; // 공개 문의 메일 (개인정보처리방침과 같아야 함)

/// 사업자 정보: 소개 사이트 푸터·개인정보처리방침과 같아야 한다.
List<(String, String)> get companyInfo => [
  (tr('상호'), tr('주식회사 제이엠비코퍼레이션')),
  (tr('대표자'), '서진호'),
  (tr('사업자등록번호'), '109-87-02378'),
  (tr('통신판매업 신고'), '2022-고양일산동-1250'),
  (tr('주소'), tr('경기도 고양시 일산동구 중앙로1275번길 60-30, 401-104호(장항동, 라페스타B)')),
  (tr('문의'), supportEmail),
];

Future<void> openWeb(String path) => launchUrl(Uri.parse('$siteUrl$path'));

/// 이용약관·개인정보처리방침 주소. 한국어가 아니면 번역본(참고용, 한국어 원문 우선)으로.
String legalUrl(String doc) => '$siteUrl/$doc${isKorean ? '' : '?lang=${NodI18n.instance.code}'}';

Future<void> mailSupport() => launchUrl(Uri(
      scheme: 'mailto',
      path: supportEmail,
      queryParameters: {'subject': tr('[nod.] 문의')},
    ));

/// 로그인한 계정 요약: 로그인 수단, 휴대폰 끝 네 자리
class AccountCard extends StatelessWidget {
  const AccountCard({super.key});

  static Map<String, String> get _names => {'kakao': tr('카카오'), 'naver': tr('네이버'), 'apple': 'Apple', 'google': 'Google'};

  @override
  Widget build(BuildContext context) {
    final me = gateway.me;
    final nod = context.nod;
    final String name, detail;
    if (me == null) {
      name = tr('데모 계정');
      detail = tr('로그인 없이 둘러보는 중이에요');
    } else {
      final providers = [for (final p in (me['providers'] as List? ?? const [])) _names[p] ?? '$p'];
      final last4 = me['phone_last4'];
      name = (me['display'] as String?)?.trim().isNotEmpty == true ? me['display'] as String : tr('nod. 회원');
      detail = [
        if (providers.isNotEmpty) tr('{0} 로그인', [providers.join('·')]),
        if (last4 != null) tr('휴대폰 ••••{0}', [last4]),
      ].join(' · ');
    }
    return NodCard(
      key: const Key('account-card'),
      radius: NodRadius.panel,
      margin: const EdgeInsets.fromLTRB(16, 4, 16, 12),
      padding: const EdgeInsets.fromLTRB(20, 18, 20, 18),
      child: Row(children: [
        Container(
          width: 52,
          height: 52,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: nod.ink, shape: BoxShape.circle),
          child: Text(name.characters.first, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600, color: Theme.of(context).colorScheme.surface)),
        ),
        const SizedBox(width: 14),
        Expanded(
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            const SizedBox(height: 3),
            Text(detail, style: TextStyle(fontSize: 13, color: nod.mute)),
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
    Widget item(String key, String title, VoidCallback onTap, {String? sub, bool external = false}) =>
        GroupRow(key: Key(key), title: title, sub: sub, onTap: onTap, external: external);
    return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      SectionTitle(tr('고객센터'), small: true),
      ListGroup(children: [
        item('me-notice', tr('공지사항'), () => open('notice', const NoticePage())),
        item('me-faq', tr('자주 묻는 질문'), () => open('faq', const FaqPage())),
        item('me-reward-guide', tr('리워드 이용 안내'), () => open('reward_guide', const RewardGuidePage())),
        item('me-contact', tr('문의하기'), mailSupport, sub: supportEmail, external: true),
      ]),
      SectionTitle(tr('약관 및 정보'), small: true),
      ListGroup(children: [
        item('me-terms', tr('이용약관'), () => launchUrl(Uri.parse(legalUrl('terms'))), external: true),
        item('me-privacy', tr('개인정보처리방침'), () => launchUrl(Uri.parse(legalUrl('privacy'))), external: true),
        item('me-permissions', tr('앱 접근 권한 안내'), () => open('permissions', const PermissionNoticePage(asInfo: true))),
        item('me-company', tr('사업자 정보'), () => open('company', const CompanyInfoPage())),
        item('me-licenses', tr('오픈소스 라이선스'), () => _licenses(context)),
        const AppVersionTile(),
      ]),
    ]);
  }

  Future<void> _licenses(BuildContext context) async {
    final info = await PackageInfo.fromPlatform();
    if (!context.mounted) return;
    showLicensePage(
      context: context,
      applicationName: 'nod.',
      applicationVersion: info.version,
      applicationLegalese: tr('© 주식회사 제이엠비코퍼레이션'),
    );
  }
}

class AppVersionTile extends StatelessWidget {
  const AppVersionTile({super.key});

  @override
  Widget build(BuildContext context) {
    return FutureBuilder<PackageInfo>(
      future: PackageInfo.fromPlatform(),
      builder: (context, s) => GroupRow(
        key: const Key('me-version'),
        title: tr('앱 버전'),
        value: s.hasData ? '${s.data!.version} (${s.data!.buildNumber})' : '',
      ),
    );
  }
}

/// 공지사항: 관제 '안내 글 > 공지사항'에서 쓰고 고친다 (content.get). 고정 글이 맨 위.
class NoticePage extends StatelessWidget {
  const NoticePage({super.key});

  static String date(String iso) {
    final d = DateTime.parse(iso).toLocal();
    return '${d.year}.${d.month.toString().padLeft(2, '0')}.${d.day.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('공지사항'))),
      body: Loaded(
        load: gateway.contentGet,
        builder: (context, d) {
          final items = (d['notices'] as List).cast<Json>();
          if (items.isEmpty) {
            return Center(child: Text(tr('공지사항이 없어요.'), style: TextStyle(color: context.nod.mute)));
          }
          return ListView(padding: const EdgeInsets.only(top: 8, bottom: 24), children: [
            ListGroup(children: [
              for (final n in items)
                ExpansionTile(
                  key: Key('notice-${n['notice_id']}'),
                  shape: const Border(),
                  collapsedShape: const Border(),
                  tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                  childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  expandedAlignment: Alignment.topLeft,
                  title: Text(n['title'] as String, style: const TextStyle(fontSize: 16, fontWeight: NodType.medium)),
                  subtitle: Text('${n['pinned'] == true ? tr('중요 · ') : ''}${date(n['created_at'] as String)}',
                      style: TextStyle(fontSize: 13, color: n['pinned'] == true ? context.nod.red : context.nod.mute)),
                  children: [Text(n['body'] as String, style: const TextStyle(height: 1.6))],
                ),
            ]),
          ]);
        },
      ),
    );
  }
}

/// 자주 묻는 질문: 관제 '안내 글 > 자주 묻는 질문'에서 고친다. 답변의 금액·일수는 서버가 지금 정책 값으로 채워 준다.
class FaqPage extends StatelessWidget {
  const FaqPage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('자주 묻는 질문'))),
      body: Loaded(
        load: gateway.contentGet,
        builder: (context, d) => ListView(padding: const EdgeInsets.only(top: 8, bottom: 24), children: [
          ListGroup(children: [
            for (final f in (d['faq'] as List).cast<Json>())
              ExpansionTile(
                shape: const Border(),
                collapsedShape: const Border(),
                tilePadding: const EdgeInsets.symmetric(horizontal: 16),
                childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                expandedAlignment: Alignment.topLeft,
                title: Text(f['q'] as String, style: const TextStyle(fontSize: 16, fontWeight: NodType.medium)),
                children: [Text(f['a'] as String, style: const TextStyle(height: 1.6))],
              ),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: OutlinedButton(onPressed: mailSupport, child: Text(tr('다른 문의는 메일로'))),
          ),
        ]),
      ),
    );
  }
}

/// 사업자 정보: 관제 '안내 글 > 사업자 정보'에서 고친다. 서버에 닿지 않으면 앱에 넣어 둔 값을 보인다.
class CompanyInfoPage extends StatefulWidget {
  const CompanyInfoPage({super.key});

  @override
  State<CompanyInfoPage> createState() => _CompanyInfoPageState();
}

class _CompanyInfoPageState extends State<CompanyInfoPage> {
  late final Future<Json> _load = gateway.contentGet(); // 한 번만 부른다 (다시 그릴 때마다 부르면 끝없이 돈다)

  @override
  Widget build(BuildContext context) {
    Widget list(List<(String, String)> rows) => ListView(padding: const EdgeInsets.only(top: 8, bottom: 24), children: [
          ListGroup(children: [
            for (final (k, v) in rows)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  SizedBox(width: 110, child: Text(k, style: TextStyle(color: context.nod.mute))),
                  Expanded(child: SelectableText(v)),
                ]),
              ),
          ]),
        ]);
    return Scaffold(
      appBar: AppBar(title: Text(tr('사업자 정보'))),
      body: FutureBuilder<Json>(
        future: _load,
        builder: (context, s) {
          if (s.connectionState != ConnectionState.done) return const NodSkeleton(card: false, lines: 5);
          final rows = s.data?['company'] as List?;
          return list(rows == null
              ? companyInfo
              : [for (final r in rows.cast<Json>()) (r['label'] as String, r['value'] as String)]);
        },
      ),
    );
  }
}

/// 앱 접근 권한 안내 (정보통신망법 제22조의2). 가입 흐름에서 한 번, 내 정보에서 언제든 본다.
class PermissionNoticePage extends StatelessWidget {
  const PermissionNoticePage({super.key, this.asInfo = false, this.onNext});
  final bool asInfo;
  final VoidCallback? onNext;

  static List<(IconData, String, String, String)> get items => [
    (Icons.photo_camera_outlined, tr('카메라'), tr('선택'), tr('제품 사진과 바코드를 찍을 때')),
    (Icons.photo_library_outlined, tr('사진'), tr('선택'), tr('카메라를 쓸 수 없는 기기에서만, 앨범 사진을 올릴 때')),
    (Icons.notifications_none, tr('알림'), tr('선택'), tr('곧 떨어질 제품, 리워드 적립을 알려 줄 때')),
  ];

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: tr('앱 접근 권한 안내'),
      subtitle: tr('모두 선택 권한이에요. 허용하지 않아도 앱을 쓸 수 있지만, 그 기능은 쓸 수 없어요.'),
      child: ListView(children: [
        for (final (icon, name, kind, why) in items)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Icon(icon),
            title: Text('$name ($kind)', style: const TextStyle(fontSize: 16)),
            subtitle: Text(why, style: TextStyle(color: context.nod.mute)),
          ),
        const SizedBox(height: 8),
        Text(tr('필수 접근 권한은 없어요. 권한은 기기의 설정 > 앱 > nod. 에서 언제든 바꿀 수 있어요.'),
            style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5)),
      ]),
      primaryLabel: asInfo ? null : tr('확인'),
      onPrimary: onNext,
    );
  }
}

/// 리워드 이용 안내: 금액·조건은 모두 서버 운영 정책(operational.reward)에서 읽는다.
class RewardGuidePage extends StatefulWidget {
  const RewardGuidePage({super.key});
  @override
  State<RewardGuidePage> createState() => _RewardGuidePageState();
}

class _RewardGuidePageState extends State<RewardGuidePage> {
  Map? _mission; // 미션·레벨 (관제에서 켰을 때만 안내)

  @override
  void initState() {
    super.initState();
    gateway.missionGet().then((r) {
      if (mounted) setState(() => _mission = r['mission'] as Map?);
    }).catchError((_) {});
  }

  @override
  Widget build(BuildContext context) {
    final m = _mission;
    final missionOn = m != null && m['enabled'] == true && m['guide'] is Map;
    final g = missionOn ? (m['guide'] as Map) : const {};
    int n(Object? v) => (v as num?)?.toInt() ?? 0;
    final st = gateway.reward('starter_bonus');
    final ex = gateway.reward('extra_registration');
    final ref = gateway.reward('referral_bonus');
    final payout = gateway.reward('payout');
    final first = gateway.rewardAmount('first_registration');
    final daily = (((gateway.policy['reward'] as Map)['daily_registration_limit'] as num?) ?? 20).toInt();
    final mute = TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5);
    Widget row(String title, String value, String sub) => GroupRow(title: title, value: value, sub: sub);
    Widget para(String t) => Padding(padding: const EdgeInsets.fromLTRB(24, 0, 24, 10), child: Text(t, style: mute));
    return Scaffold(
      appBar: AppBar(title: Text(tr('리워드 이용 안내'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        SectionTitle(tr('이렇게 쌓여요'), small: true),
        ListGroup(children: [
          row(tr('처음 {0}개 등록', [st['count']]), won(st['amount'] as num), tr('{0}개가 모두 확인되면 한 번에', [st['count']])),
          row(tr('아무도 안 올린 제품'), tr('개당 {0}', [won(first)]), tr('그 제품을 처음 올린 사람에게')),
          row(tr('{0}~{1}번째 등록', [ex['from'], ex['to']]), tr('개당 {0}', [won(ex['amount'] as num)]), missionOn ? tr('{0}개 넘으면 아무도 안 올린 제품만 쌓여요', [ex['to']]) : tr('{0}개 넘게 등록하면 더 쌓이지 않아요', [ex['to']])),
          row(
            tr('내가 올린 제품이 팔리면'),
            (gateway.policy['reward'] as Map)['sale_share_confirmed'] == true
                ? '${_pct(((gateway.policy['reward'] as Map)['sale_share_bps'] as num?) ?? 0)}%'
                : tr('곧 알려 드려요'),
            tr('nod.에서 팔릴 때마다 나눠 드려요'),
          ),
          row(tr('가족·친구 초대'), tr('둘 다 {0}', [won(ref['amount'] as num)]), tr('초대받은 사람이 처음 {0}개를 마치면 · 최대 {1}명', [st['count'], ref['max_referrals']])),
          if (missionOn)
            row(tr('사용기 (연구 감사 리워드)'), tr('개당 {0}', [won(n((g['review_amount'] as Map?)?['amount']))]),
                tr('처음 {0}개 제품의 사용기를 쓰면', [n(g['base_slots'])])),
        ]),
        if (missionOn) ...[
          SectionTitle(tr('등록 칸과 사용기 미션'), small: true),
          ListGroup(children: [
            row(tr('Lv.1 우리 집 시작'), tr('등록 {0}칸', [n(g['base_slots'])]), tr('처음 {0}개가 확인되면 Lv.2가 열려요', [n(g['base_slots'])])),
            row(tr('Lv.2 연구 파트너'), tr('사용기 1개 = 칸 +{0}', [n(g['slots_per_review'])]),
                tr('1개마다 {0}도 함께', [won(n((g['review_amount'] as Map?)?['amount']))])),
            row(tr('Lv.3 우리 집 연구원'), tr('등록 {0}칸', [n(g['base_slots']) + n(g['level3_slots'])]),
                tr('사용기 {0}개를 모두 쓰면 칸 {1}개가 한 번에', [n(g['level3_reviews']), n(g['level3_slots'])])),
          ]),
          para(tr('등록 칸이 다 차면 새 제품 등록은 잠시 멈춰요. 이미 등록한 제품의 사용기를 쓰면 다시 열려요.')),
          para(tr('사용기는 고른 이유, 아쉬운 점, 바라는 점, 다시 살지를 물어요. 버튼을 고르고 한 줄만 적으면 돼요. 하루에 {0}개까지 쓸 수 있어요.', [n(g['daily_reviews'])])),
          para(n((g['after_level3_amount'] as Map?)?['amount']) > 0
              ? tr('Lv.3이 된 뒤에 쓰는 사용기는 개당 {0}이 쌓여요.', [won(n((g['after_level3_amount'] as Map?)?['amount']))])
              : tr('Lv.3이 된 뒤에도 사용기는 쓸 수 있지만, 연구 감사 리워드는 처음 {0}개 제품까지만 쌓여요.', [n(g['base_slots'])])),
          para(tr('성의 없는 글, 같은 말 반복, 다른 사람 글을 옮긴 사용기는 다시 써 달라고 하거나 리워드가 쌓이지 않아요. 일부는 사람이 한 번 더 확인해요.')),
          para(tr('연구 감사 리워드는 그달 예산이 다 차면 다음 달 1일에 적립될 수 있어요.')),
          SectionTitle(tr('사용기는 이렇게 쓰여요'), small: true),
          para(tr('사용기는 이름 없이 모아서, 같은 제품에 5명 이상 모였을 때만 제조사와 AI 비서에게 전해져요. 제조사는 더 좋은 제품을 만드는 데, AI 비서는 우리 집에 맞는 제품을 고르는 데 써요.')),
          para(tr('내가 쓴 사용기 원문은 내가 켠 내 AI 비서에게만 가요. 처음에는 꺼져 있고, 내 정보 > AI 비서에서 켜고 끌 수 있어요. 이름·전화번호 같은 개인정보는 사용기에 적지 말아 주세요.')),
        ],
        SectionTitle(tr('확인과 지급'), small: true),
        para(tr('등록한 제품은 확인을 거쳐 보통 {0}일 안에 적립돼요. 확인 중일 때는 "지급 대기"로 보여요.', [gateway.pendingDays])),
        para(tr('하루에 {0}개까지 등록할 수 있어요. 같은 사진, 이미 올린 제품, 같은 기기나 같은 번호로 만든 다른 계정은 리워드가 쌓이지 않아요.', [daily])),
        para(payout['bank_withdraw'] == true
            ? tr('모은 리워드는 {0}부터 본인 확인 후 본인 계좌로 받을 수 있어요.', [won(payout['min_withdraw'] as num)])
            : tr('모은 리워드를 받는 방법은 곧 열려요. 쌓인 리워드는 그대로 남아요.')),
        SectionTitle(tr('사라지는 경우'), small: true),
        para(tr('부정한 방법으로 등록한 것이 확인되면 그 리워드는 회수하고 이용을 제한할 수 있어요.')),
        ListGroup(children: [
          GroupRow(
            key: const Key('reward-guide-fair'),
            title: tr('공정 이용'),
            sub: tr('리워드가 되는 사진과 안 되는 경우'),
            onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FairUsePage())),
          ),
        ]),
        para(tr('탈퇴하면 남은 리워드와 지급 대기 리워드는 사라져요.')),
        para(tr('리워드 유효기간은 지금은 따로 없어요. 정하게 되면 30일 전에 공지사항으로 먼저 알려 드려요.')),
        para(tr('금액과 조건은 바뀔 수 있고, 바뀌면 바뀐 날부터 등록한 것에 적용돼요. 이미 쌓인 리워드는 그대로예요.')),
      ]),
    );
  }
}

String _pct(num bps) => (bps / 100).toStringAsFixed(bps % 100 == 0 ? 0 : (bps % 10 == 0 ? 1 : 2));

/// 이용이 제한된 계정 (로그인 때 ACCOUNT_SUSPENDED)
class SuspendedPage extends StatelessWidget {
  const SuspendedPage({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return StepPage(
      showBack: false,
      title: tr('이용이 제한된 계정이에요'),
      subtitle: message,
      child: ListView(children: [
        const Jelly(JellyPose.oops, size: 140),
        const SizedBox(height: 16),
        Text(
          tr('여러 계정으로 리워드를 받거나 같은 사진을 반복해 올리는 등 부정 이용이 확인되면 이용이 제한돼요. 제한 중에는 로그인과 리워드 지급이 멈춰요.\n\n잘못 제한됐다고 생각되면 이의를 신청해 주세요. 가입한 로그인 방법과 휴대폰 끝 네 자리를 적어 주시면 확인 후 7일 안에 답해 드려요.'),
          style: TextStyle(fontSize: 14, color: context.nod.mute, height: 1.6),
        ),
      ]),
      primaryLabel: tr('이의 신청하기'),
      onPrimary: () => launchUrl(Uri(scheme: 'mailto', path: supportEmail, queryParameters: {'subject': tr('[nod.] 이용 제한 이의 신청')})),
      secondaryLabel: tr('처음 화면으로'),
      onSecondary: () {
        gateway.suspendedMessage = null;
        gateway.loginError = null;
        gateway.logout();
      },
    );
  }
}

/// 서버 점검 중 (서버 환경 AIP_MAINTENANCE)
class MaintenancePage extends StatelessWidget {
  const MaintenancePage({super.key, required this.message});
  final String message;

  @override
  Widget build(BuildContext context) {
    return StepPage(
      showBack: false,
      title: tr('지금은 점검 중이에요'),
      subtitle: message,
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Jelly(JellyPose.sleep, size: 160),
        const SizedBox(height: 16),
        Text(tr('등록한 제품과 리워드는 그대로 있어요. 점검이 끝나면 다시 열어 주세요.'),
            textAlign: TextAlign.center, style: TextStyle(color: context.nod.mute)),
      ]),
      secondaryLabel: tr('공지사항 보기'),
      onSecondary: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const NoticePage())),
    );
  }
}

/// 앱을 켰는데 서버에 닿지 않음 (인터넷 끊김·서버 장애)
class OfflinePage extends StatefulWidget {
  const OfflinePage({super.key});
  @override
  State<OfflinePage> createState() => _OfflinePageState();
}

class _OfflinePageState extends State<OfflinePage> {
  bool _busy = false;

  Future<void> _retry() async {
    setState(() => _busy = true);
    await gateway.retryConnect();
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      showBack: false,
      title: tr('연결할 수 없어요'),
      subtitle: tr('인터넷 연결을 확인하고 다시 시도해 주세요.'),
      child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
        const Jelly(JellyPose.sleep, size: 160),
        const SizedBox(height: 16),
        Text(tr('등록한 제품과 리워드는 그대로 있어요.'), textAlign: TextAlign.center, style: TextStyle(color: context.nod.mute)),
      ]),
      primaryLabel: _busy ? tr('연결하는 중…') : tr('다시 시도'),
      onPrimary: _busy ? null : _retry,
    );
  }
}

/// 설치된 앱이 너무 오래됨 (서버 환경 AIP_MIN_APP_VERSION)
class UpdateRequiredPage extends StatelessWidget {
  const UpdateRequiredPage({super.key});

  static const playUrl = 'https://play.google.com/store/apps/details?id=app.noddot.user';
  static const appStoreUrl = 'https://apps.apple.com/kr/search?term=nod.'; // 앱 스토어 등록 후 앱 주소로 바꿀 것

  @override
  Widget build(BuildContext context) {
    final ios = Theme.of(context).platform == TargetPlatform.iOS;
    return StepPage(
      showBack: false,
      title: tr('새 버전으로 업데이트해 주세요'),
      subtitle: tr('더 안전하고 정확하게 쓰도록 바뀐 부분이 있어서, 지금 버전으로는 이어서 쓸 수 없어요.'),
      child: const Center(child: Jelly(JellyPose.hello, size: 160)),
      primaryLabel: tr('업데이트하기'),
      onPrimary: () => launchUrl(Uri.parse(ios ? appStoreUrl : playUrl), mode: LaunchMode.externalApplication),
    );
  }
}


/// 공정 이용 안내 (시안 "어뷰징 안내 · 공정 이용" 12/19). 탐지 방법·기준 숫자는 쓰지 않는다.
class FairUsePage extends StatelessWidget {
  const FairUsePage({super.key});

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    Widget card(String title, List<(bool, String)> items) => Container(
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 12),
          padding: const EdgeInsets.fromLTRB(18, 16, 18, 8),
          decoration: BoxDecoration(color: Theme.of(context).colorScheme.surface, borderRadius: BorderRadius.circular(NodRadius.card)),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Semantics(header: true, child: Text(title, style: const TextStyle(fontSize: 16, fontWeight: NodType.bold))),
              const SizedBox(height: 8),
              for (final (bad, t) in items)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // 색만으로 구분하지 않게 표시도 다르게 (되는 것 ✓, 안 되는 것 ✕)
                      Padding(
                        padding: const EdgeInsets.only(top: 2, right: 8),
                        child: Icon(bad ? Icons.close : Icons.check, size: 18, color: bad ? nod.red : nod.ink, semanticLabel: bad ? tr('안 돼요') : tr('돼요')),
                      ),
                      Expanded(child: Text(t, style: const TextStyle(fontSize: 15, height: 1.5))),
                    ],
                  ),
                ),
            ],
          ),
        );
    final minutes = gateway.assistMaxAgeMinutes;
    return Scaffold(
      appBar: AppBar(title: Text(tr('공정 이용'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 24), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(tr('모두에게 공정하게'), style: const TextStyle(fontSize: 26, fontWeight: NodType.bold, letterSpacing: -0.6)),
            const SizedBox(height: 6),
            Text(tr('nod. 리워드는 우리 집에 있는 제품을 직접 찍어 알려 준 데 대한 감사예요.'), style: TextStyle(fontSize: 15, color: nod.mute, height: 1.5)),
          ]),
        ),
        card(tr('리워드가 되는 사진'), [
          (false, tr('집에 있는 제품을 지금 직접 찍은 사진')),
          (false, tr('찍기 도움을 켰다면 이 휴대폰으로 {0}분 안에 찍은 앨범 사진', [minutes])),
        ]),
        card(tr('리워드가 안 되는 경우'), [
          (true, tr('인터넷·쇼핑몰 사진, 스크린숏, 남이 보내 준 사진')),
          (true, tr('같은 사진·같은 제품을 다시 올리기')),
          (true, tr('가게에 진열된 제품처럼 우리 집 것이 아닌 제품')),
          (true, tr('한 사람이 여러 계정, 자동 프로그램 사용')),
        ]),
        card(tr('의심되면 이렇게 돼요'), [
          (false, tr('처음엔 콕이 알려 드리고, 사람이 확인한 뒤 리워드가 결정돼요')),
          (false, tr('계속되면 리워드가 잠시 멈추고, 부정이 확인되면 회수·이용 제한')),
          (false, tr('잘못 막혔다면 이의 신청: 7일 안에 답해 드려요')),
        ]),
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 4, 20, 0),
          child: OutlinedButton(
            key: const Key('fair-appeal'),
            style: OutlinedButton.styleFrom(minimumSize: const Size.fromHeight(52)),
            onPressed: () => launchUrl(Uri(scheme: 'mailto', path: supportEmail, queryParameters: {'subject': tr('[nod.] 이용 제한 이의 신청')})),
            child: Text(tr('이의 신청하기')),
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 4, 12, 0),
          child: TextButton(
            style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
            onPressed: () => openWeb('/fair${isKorean ? '' : '-en'}'),
            child: Text(tr('웹에서 보기')),
          ),
        ),
      ]),
    );
  }
}

/// 첫 등록 전 한 번만 보여 주는 콕 약속 카드 (이 휴대폰에 저장)
class FairPromise {
  FairPromise._();
  static const _key = 'nod.fair.promise_seen';
  static bool seen = false;

  static Future<void> load() async => seen = (await SharedPreferences.getInstance()).getBool(_key) ?? false;

  static Future<void> markSeen() async {
    seen = true;
    await (await SharedPreferences.getInstance()).setBool(_key, true);
  }
}

/// 콕 약속 카드. 동의 버튼 없이 "알겠어요"만.
Future<void> showFairPromise(BuildContext context) async {
  await FairPromise.markSeen();
  if (!context.mounted) return;
  await showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    showDragHandle: true,
    builder: (c) {
      final nod = c.nod;
      return SafeArea(
        child: SingleChildScrollView(
          key: const Key('fair-promise'),
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(width: 72, height: 66, child: FittedBox(child: Jelly(JellyPose.hello, size: 72))),
              const SizedBox(height: 12),
              Text(tr('콕과 약속 하나만 해요'), style: const TextStyle(fontSize: 23, fontWeight: NodType.bold, letterSpacing: -0.5)),
              const SizedBox(height: 12),
              for (final t in [tr('① 우리 집에 있는 제품을'), tr('② 지금 직접 찍어서'), tr('③ 한 제품은 한 번만')])
                Padding(padding: const EdgeInsets.only(bottom: 8), child: Text(t, style: const TextStyle(fontSize: 16, height: 1.5))),
              const SizedBox(height: 4),
              Text(tr('이렇게 하면 리워드가 빨리 들어와요. 다른 사진은 사람이 확인하느라 늦어지거나 리워드가 안 될 수 있어요.'),
                  style: TextStyle(fontSize: 14, color: nod.mute, height: 1.55)),
              const SizedBox(height: 18),
              FilledButton(
                key: const Key('fair-promise-ok'),
                style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(54)),
                onPressed: () => Navigator.of(c).pop(),
                child: Text(tr('알겠어요, 찍으러 가기')),
              ),
              Center(
                child: TextButton(
                  key: const Key('fair-promise-more'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                  onPressed: () {
                    Navigator.of(c).pop();
                    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FairUsePage()));
                  },
                  child: Text(tr('공정 이용 안내 자세히')),
                ),
              ),
            ],
          ),
        ),
      );
    },
  );
}
