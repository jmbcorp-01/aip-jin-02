import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:share_plus/share_plus.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../ui/kit.dart';

/// 가족·친구 초대 (시안: UserInvite·UserInviteAccept). 서버 aip_demo/referral.py.
/// 보상은 초대받은 사람이 첫 10개를 마치면 두 사람 모두 한 번. 한 단계만(초대받은 사람이 또 초대해도 나에게는 없음).

List<(String, String, String)> get inviteModes => [
  ('parents', tr('부모님 집 같이 챙기기'), tr('부모님이 등록한 제품이 떨어질 때쯤 나에게도 알려 줘요.')),
  ('household', tr('같이 사는 사람과 같은 목록'), tr('두 사람 모두 "보여주기"를 켜면 서로의 목록을 봐요.')),
  ('reward_only', tr('리워드만 같이 받기'), tr('목록은 따로, 초대 리워드만 받아요.')),
];

/// 초대 링크: https://app.noddot.app/i/CODE?m=parents
Uri inviteLink(String link, String mode) => Uri.parse(link).replace(queryParameters: mode == 'reward_only' ? null : {'m': mode});

/// 앱 주소가 초대 링크면 기억해 둔다 (가입·로그인 뒤 자동으로 추천인 연결). main()에서 부름
void rememberInvite(Uri url) {
  final seg = url.pathSegments;
  if (seg.length == 2 && seg[0] == 'i' && RegExp(r'^[A-Za-z2-9]{6}$').hasMatch(seg[1])) {
    gateway.pendingInvite = seg[1].toUpperCase();
    final m = url.queryParameters['m'];
    if (m != null && inviteModes.any((x) => x.$1 == m)) gateway.pendingInviteMode = m;
  }
}

/// 가입이 끝났을 때(홈에 처음 들어올 때) 기억해 둔 추천인을 연결한다. 실패해도 조용히 넘어간다.
Future<void> applyPendingInvite() async {
  final code = gateway.pendingInvite;
  if (code == null) return;
  gateway.pendingInvite = null;
  try {
    await gateway.inviteApply(code, mode: gateway.pendingInviteMode, share: gateway.pendingInviteShare);
  } catch (_) {}
}

class InvitePage extends StatefulWidget {
  const InvitePage({super.key});
  @override
  State<InvitePage> createState() => _InvitePageState();
}

class _InvitePageState extends State<InvitePage> {
  String _mode = 'parents';

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('가족·친구 초대'))),
      body: Loaded(
        load: gateway.inviteGet,
        builder: (context, d) {
          final amount = won(d['amount'] as int);
          final link = inviteLink(d['link'] as String, _mode).toString();
          final invited = (d['invited'] as List).cast<Json>();
          final mute = TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5);
          return SafeArea(
            child: ListView(padding: const EdgeInsets.fromLTRB(24, 8, 24, 20), children: [
              Text(tr('집 생필품,\n같이 챙겨요'), style: Theme.of(context).textTheme.headlineMedium),
              const SizedBox(height: 8),
              Text(tr('초대받은 분이 가입하고 첫 {0}개 등록을 마치면 두 분 모두 {1}을 받아요.', [d['starter_count'], amount]),
                  style: TextStyle(color: context.nod.mute, height: 1.5)),
              const SizedBox(height: 20),
              Text(tr('어떻게 함께할까요'), style: TextStyle(fontSize: 13, color: context.nod.mute)),
              const SizedBox(height: 6),
              RadioGroup<String>(
                groupValue: _mode,
                onChanged: (v) => setState(() => _mode = v!),
                child: Column(children: [
                  for (final (id, title, sub) in inviteModes)
                    Padding(
                      padding: const EdgeInsets.only(top: 8),
                      child: InkWell(
                        key: Key('invite-mode-$id'),
                        onTap: () => setState(() => _mode = id),
                        child: Container(
                          padding: const EdgeInsets.fromLTRB(4, 10, 14, 12),
                          decoration: BoxDecoration(
                            color: Theme.of(context).colorScheme.surface,
                            border: Border.all(color: _mode == id ? context.nod.ink : Colors.transparent, width: 1.5),
                            borderRadius: BorderRadius.circular(NodRadius.inner),
                          ),
                          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            Radio<String>(value: id),
                            Expanded(
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                const SizedBox(height: 10),
                                Text(title, style: const TextStyle(fontSize: 16, fontWeight: NodType.strong)),
                                const SizedBox(height: 3),
                                Text(sub, style: mute),
                              ]),
                            ),
                          ]),
                        ),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 10),
              Text(tr('목록은 각자 "보여주기"를 켠 사람 것만 보여요. 내 목록은 아래 연결된 가족에서 직접 켜고, 언제든 끄거나 연결을 끊을 수 있어요.'), style: mute),
              const SizedBox(height: 22),
              FilledButton(
                key: const Key('invite-share'),
                onPressed: () => SharePlus.instance.share(ShareParams(
                  text: tr('집 생필품 같이 챙겨요. nod.에서 제품을 찍어 올리면 떨어질 때쯤 같이 알 수 있어요.\n{0}', [link]),
                  subject: tr('nod. 초대'),
                )),
                child: Text(tr('카카오톡 등으로 보내기')),
              ),
              const SizedBox(height: 8),
              OutlinedButton(
                key: const Key('invite-copy'),
                style: OutlinedButton.styleFrom(minimumSize: const Size(0, 48)),
                onPressed: () async {
                  await Clipboard.setData(ClipboardData(text: link));
                  if (context.mounted) {
                    showNodToast(context, tr('링크를 복사했어요'));
                  }
                },
                child: Text(tr('링크 복사')),
              ),
              const SizedBox(height: 12),
              Text(tr('추천인 번호 {0} · 같은 휴대폰·같은 번호로 만든 계정은 초대로 세지 않아요 · 남은 초대 {1}명', [d['code'], d['remaining']]),
                  textAlign: TextAlign.center, style: mute.copyWith(fontSize: 12)),
              if (invited.isNotEmpty) ...[
                const SizedBox(height: 20),
                Text(tr('초대한 분'), style: TextStyle(fontSize: 14, fontWeight: NodType.strong)),
                const SizedBox(height: 8),
                ListGroup(margin: EdgeInsets.zero, children: [
                  for (final i in invited)
                    GroupRow(
                      title: i['name'] as String,
                      sub: i['blocked'] != null
                          ? tr('같은 휴대폰·번호라 보상 없음')
                          : i['rewarded'] == true
                          ? tr('둘 다 {0} 적립', [amount])
                          : tr('첫 {0}개 중 {1}개', [d['starter_count'], i['approved']]),
                    ),
                ]),
              ],
              const FamilyLinks(),
              if (d['entry_open'] == true) ...[
                const SizedBox(height: 16),
                TextButton(
                  key: const Key('invite-enter-code'),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const InviteCodePage())),
                  child: Text(tr('나를 초대한 사람의 추천인 번호 넣기')),
                ),
              ],
            ]),
          );
        },
      ),
    );
  }
}

/// 가입 뒤 며칠 안에 추천인 번호를 직접 넣기 (링크를 거치지 않고 가입한 사람)
class InviteCodePage extends StatefulWidget {
  const InviteCodePage({super.key});
  @override
  State<InviteCodePage> createState() => _InviteCodePageState();
}

class _InviteCodePageState extends State<InviteCodePage> {
  final _code = TextEditingController();
  String _mode = 'reward_only';

  @override
  Widget build(BuildContext context) {
    final days = gateway.reward('referral_bonus')['entry_days'] ?? 7;
    return StepPage(
      title: tr('추천인 번호'),
      subtitle: tr('가입하고 {0}일 안에만 넣을 수 있어요. 나를 초대한 분의 내 정보 > 가족·친구 초대에 있어요.', [days]),
      primaryLabel: tr('넣기'),
      onPrimary: () async {
        final r = await run(context, () => gateway.inviteApply(_code.text, mode: _mode));
        if (r != null && context.mounted) {
          showNodToast(context, tr('{0} 님과 연결했어요', [r['referred_by']]));
          Navigator.of(context).pop();
        }
      },
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        TextField(
          key: const Key('invite-code'),
          controller: _code,
          textCapitalization: TextCapitalization.characters,
          maxLength: 6,
          style: const TextStyle(fontSize: 22, letterSpacing: 4, fontFeatures: NodType.tabular),
          decoration: InputDecoration(hintText: tr('예: NOD7K2')),
        ),
        const SizedBox(height: 8),
        SwitchListTile(
          key: const Key('invite-code-family'),
          contentPadding: EdgeInsets.zero,
          title: Text(tr('그분에게 내 재구매 목록 보여주기')),
          subtitle: Text(tr('제품 이름과 떨어질 날짜만. 주문·결제·리워드는 안 보여요'), style: TextStyle(fontSize: 13, color: context.nod.mute)),
          value: _mode != 'reward_only',
          onChanged: (v) => setState(() => _mode = v ? 'parents' : 'reward_only'),
        ),
      ]),
    );
  }
}

/// 초대 링크로 들어온 사람의 첫 화면 위에 얹는 안내 (WelcomePage에서 씀)
class InviteWelcome extends StatelessWidget {
  const InviteWelcome({super.key});

  @override
  Widget build(BuildContext context) {
    final code = gateway.pendingInvite;
    if (code == null) return const SizedBox.shrink();
    return FutureBuilder<Json>(
      future: gateway.invitePeek(code),
      builder: (context, snap) {
        final d = snap.data;
        if (d == null) return const SizedBox.shrink();
        final name = d['name'] as String;
        return StatefulBuilder(
          builder: (context, setState) => Container(
            key: const Key('invite-welcome'),
            margin: const EdgeInsets.only(bottom: 16),
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(border: Border.all(color: context.nod.line), borderRadius: BorderRadius.circular(NodRadius.panel)),
            child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              Text(tr('{0} 님이 집 생필품을 같이 챙기자고 해요', [name]), style: const TextStyle(fontSize: 17, fontWeight: NodType.strong)),
              const SizedBox(height: 6),
              Text(tr('첫 {0}개 등록을 마치면 두 분 모두 {1}을 받아요.', [d['starter_count'], won(d['amount'] as int)]),
                  style: TextStyle(fontSize: 14, color: context.nod.mute)),
              if (gateway.pendingInviteMode != 'reward_only')
                SwitchListTile(
                  key: const Key('invite-welcome-share'),
                  contentPadding: EdgeInsets.zero,
                  title: Text(tr('{0} 님에게 내 목록 보여주기', [name]), style: const TextStyle(fontSize: 15)),
                  subtitle: Text(tr('제품 이름과 떨어질 날짜만. 주문·결제·리워드는 안 보여요'), style: TextStyle(fontSize: 12, color: context.nod.mute)),
                  value: gateway.pendingInviteShare,
                  onChanged: (v) => setState(() => gateway.pendingInviteShare = v),
                ),
            ]),
          ),
        );
      },
    );
  }
}

/// 연결된 가족: 내 목록 보여주기 켜기·끄기, 연결 끊기 (서버 family.setShare·family.remove)
class FamilyLinks extends StatefulWidget {
  const FamilyLinks({super.key});
  @override
  State<FamilyLinks> createState() => _FamilyLinksState();
}

class _FamilyLinksState extends State<FamilyLinks> {
  late Future<Json> _load = gateway.familyList();

  void _reload() {
    final next = gateway.familyList();
    setState(() {
      _load = next;
    });
  }

  Future<void> _remove(Json f) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: Text(tr('{0} 님과 연결을 끊을까요?', [f['name']])),
        content: Text(tr('서로의 목록이 더는 보이지 않아요. 초대 리워드는 그대로예요.')),
        actions: [
          TextButton(onPressed: () => Navigator.pop(c, false), child: Text(tr('취소'))),
          TextButton(key: const Key('family-remove-confirm'), onPressed: () => Navigator.pop(c, true), child: Text(tr('끊기'))),
        ],
      ),
    );
    if (ok == true && mounted) {
      await run(context, () => gateway.familyRemove(f['link_id'] as String));
      _reload();
    }
  }

  @override
  Widget build(BuildContext context) {
    final mute = TextStyle(fontSize: 13, color: context.nod.mute);
    return FutureBuilder<Json>(
      future: _load,
      builder: (context, snap) {
        final items = ((snap.data?['items'] as List?) ?? const []).cast<Json>();
        if (items.isEmpty) return const SizedBox.shrink();
        return Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const SizedBox(height: 20),
          Text(tr('연결된 가족'), style: TextStyle(fontSize: 14, fontWeight: NodType.strong)),
          const SizedBox(height: 4),
          for (final f in items)
            Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
              SwitchListTile(
                key: Key('family-share-${f['link_id']}'),
                contentPadding: EdgeInsets.zero,
                title: Text(tr('{0} 님에게 내 목록 보여주기', [f['name']]), style: const TextStyle(fontSize: 15)),
                subtitle: Text(
                    f['they_share'] == true ? tr('{0} 님은 목록을 보여주고 있어요 · 제품 이름과 떨어질 날짜만', [f['name']]) : tr('제품 이름과 떨어질 날짜만. 주문·결제·리워드는 안 보여요'),
                    style: mute),
                value: f['i_share'] == true,
                onChanged: (v) async {
                  await run(context, () => gateway.familySetShare(f['link_id'] as String, v));
                  _reload();
                },
              ),
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: Key('family-remove-${f['link_id']}'),
                  style: TextButton.styleFrom(padding: EdgeInsets.zero, minimumSize: const Size(0, 36)),
                  onPressed: () => _remove(f),
                  child: Text(tr('연결 끊기'), style: mute.copyWith(decoration: TextDecoration.underline)),
                ),
              ),
            ]),
        ]);
      },
    );
  }
}
