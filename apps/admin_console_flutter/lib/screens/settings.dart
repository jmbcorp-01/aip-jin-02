import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';
import 'fx.dart';
import 'space_map.dart';

/// 관제 설정: 리워드 금액·조건. policy_admin 한 사람이 사유를 남기고 바로 바꾼다 (새 정책 버전 + 감사 로그).
/// 사용자 앱의 '리워드 이용 안내'·알림 문구가 이 값을 그대로 읽는다.
class SettingsPage extends StatefulWidget {
  const SettingsPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<SettingsPage> createState() => _SettingsPageState();
}

class _SettingsPageState extends State<SettingsPage> {
  int tab = 0;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    final tabs = Wrap(spacing: 8, children: [
      for (final (i, label) in const ['리워드', '나라별 통화', '3D 공간 표'].indexed)
        ChoiceChip(key: Key('settings-tab-$i'), label: Text(label), selected: tab == i, onSelected: (_) => setState(() => tab = i)),
    ]);
    if (tab == 1) {
      return ListView(padding: const EdgeInsets.all(24), children: [tabs, const SizedBox(height: 16), FxSettings(api: api)]);
    }
    if (tab == 2) {
      return ListView(padding: const EdgeInsets.all(24), children: [tabs, const SizedBox(height: 16), SpaceMapSettings(api: api)]);
    }
    return Loaded(
      api: api,
      load: () => api.read('admin.settings.get'),
      builder: (context, d) => ListView(
        padding: const EdgeInsets.all(24),
        children: [tabs, const SizedBox(height: 16), _RewardSettings(api: api, settings: d['settings'] as Json)],
      ),
    );
  }
}

/// (키, 이름, 단위, 앱 안내에 나오는 설명)
typedef _Field = (String, String, String, String);

const _amounts = <_Field>[
  ('starter_bonus.amount', '처음 등록 보너스', '원', '처음 N개가 모두 확인되면 한 번에'),
  ('starter_bonus.count', '└ 보너스 기준 개수', '개', ''),
  ('first_registration.amount', '아무도 안 올린 제품', '원', '그 제품을 처음 올린 사람에게, 개당'),
  ('extra_registration.amount', '추가 등록', '원', '개당'),
  ('extra_registration.from', '└ 몇 번째부터', '번째', ''),
  ('extra_registration.to', '└ 몇 번째까지', '번째', ''),
  ('referral_bonus.amount', '가족·친구 초대', '원', '초대받은 사람이 처음 N개를 마치면 둘 다'),
  ('referral_bonus.max_referrals', '└ 최대 인원', '명', ''),
  ('sale_share_bps', '내가 올린 제품이 팔리면', 'bp', '100bp = 1%'),
];

/// 미션·레벨: 등록 칸이 다 차면 사용기로 칸을 연다 (aip_demo/missions.py)
const _missions = <_Field>[
  ('missions.base_slots', '기본 등록 칸', '개', '이만큼 등록이 확인되면 Lv.2 사용기 미션이 열려요'),
  ('missions.review_amount', '연구 감사 리워드', '원', '사용기 1개당 (처음 기본 칸 제품까지)'),
  ('missions.slots_per_review', '└ 사용기 1개당 여는 칸', '개', ''),
  ('missions.level3_reviews', 'Lv.3 기준 사용기', '개', '이만큼 쓰면 Lv.3 우리 집 연구원'),
  ('missions.level3_slots', '└ Lv.3이 여는 칸', '개', '사용기 칸 대신 한 번에'),
  ('missions.after_level3_amount', 'Lv.3 뒤 사용기', '원', '0이면 리워드 없이 칸만'),
  ('missions.monthly_budget', '월 예산', '원', '넘으면 다음 달 1일 적립. 0이면 한도 없음'),
  ('missions.daily_reviews', '하루 사용기 한도', '개', ''),
  ('missions.min_chars', '한 줄 최소 글자', '자', ''),
  ('missions.ai_pass', 'AI 자동 통과 점수', '점', '이 점수 이상은 바로 적립'),
  ('missions.ai_reject', 'AI 다시 쓰기 점수', '점', '이 점수 미만은 다시 써 달라고 안내. 사이는 사람 검수'),
  ('missions.sample_pct', '무작위 사람 검수', '%', '자동 통과 중 이 비율을 사람이 한 번 더'),
];

/// 승인 축하 화면 (aip_demo/celebrate.py)
const _celebrate = <_Field>[
  ('celebrate.daily_full', '하루 전체 화면 축하', '번', '넘으면 위에 뜨는 한 줄 알림으로. 보너스·레벨업은 늘 전체 화면'),
];

const _rules = <_Field>[
  ('pending_days', '리워드 확인 기간', '일', '승인 뒤 "모은 리워드"로 넘어가기까지. 0이면 바로'),
  ('daily_registration_limit', '하루 등록 한도', '개', '한 사람이 하루에 등록할 수 있는 개수'),
  ('assist_daily_limit', '찍기 도움 하루 한도', '개', '카메라가 어려운 분이 앨범 사진으로 등록할 수 있는 개수 (접근성, 검수 뒤 리워드)'),
  ('assist_max_age_minutes', '찍기 도움 사진 유효 시간', '분', '찍은 지 이 시간 안의 카메라 사진만 받아요. 스크린숏·오래된 사진은 막혀요 (0이면 검사 안 함)'),
  ('abuse_review_after', '반복 의심 검수 시작', '번째', '한 달에 의심 등록이 이만큼 쌓이면 그 회원의 등록은 전부 사람이 확인해요 (0이면 끔)'),
];

class _RewardSettings extends StatefulWidget {
  const _RewardSettings({required this.api, required this.settings});
  final AdminApi api;
  final Json settings;

  @override
  State<_RewardSettings> createState() => _RewardSettingsState();
}

class _RewardSettingsState extends State<_RewardSettings> {
  // 예전 서버엔 없는 값은 기본값으로 (찍기 도움 하루 한도 20)
  late Json values = {'assist_daily_limit': 20, 'assist_max_age_minutes': 5, 'abuse_review_after': 3, ...Map.of(widget.settings['values'] as Json? ?? {'pending_days': widget.settings['pending_days']})};
  late final controllers = {
    for (final f in [..._amounts, ..._missions, ..._celebrate, ..._rules]) f.$1: TextEditingController(text: '${values[f.$1] ?? ''}'),
  };
  late bool showShare = values['sale_share_confirmed'] == true;
  late bool missionsOn = values['missions.enabled'] == true;
  late bool celebrateOn = values['celebrate.enabled'] != false;
  final reason = TextEditingController();
  bool applyToPending = false;

  @override
  void dispose() {
    for (final c in controllers.values) {
      c.dispose();
    }
    reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final changed = <String, Object>{};
    String? bad;
    for (final f in [..._amounts, ..._missions, ..._celebrate, ..._rules]) {
      final n = int.tryParse(controllers[f.$1]!.text.trim().replaceAll(',', ''));
      if (n == null) {
        bad = '${f.$2.replaceAll('└ ', '')}에 숫자를 적어 주세요.';
        break;
      }
      if (n != values[f.$1]) changed[f.$1] = n;
    }
    if (showShare != (values['sale_share_confirmed'] == true)) changed['sale_share_confirmed'] = showShare;
    if (missionsOn != (values['missions.enabled'] == true)) changed['missions.enabled'] = missionsOn;
    if (celebrateOn != (values['celebrate.enabled'] != false)) changed['celebrate.enabled'] = celebrateOn;
    final ok = await runAction(
      context,
      () async {
        if (bad != null) throw RpcError('INVALID_REQUEST', bad);
        if (changed.isEmpty && !applyToPending) throw RpcError('INVALID_REQUEST', '바뀐 값이 없습니다.');
        final r = await widget.api.write('admin.settings.update', {
          'values': changed,
          'reason': reason.text.trim(),
          'apply_to_pending': applyToPending,
        });
        final s = r['settings'] as Json?;
        if (s?['values'] is Map) setState(() => values = Map.of(s!['values'] as Json));
      },
      done: '저장했습니다. 지금부터 적용됩니다',
    );
    if (ok) reason.clear();
  }

  @override
  Widget build(BuildContext context) {
    final s = widget.settings;
    final p = context.nod;
    final pendingCount = s['pending_rewards'] as int? ?? 0;
    final payout = (s['payout'] as Json?) ?? const {};
    final mute = TextStyle(color: p.mute, fontSize: 12, height: 1.4);
    return guarded(
      widget.api,
      'policy_admin',
      (ok) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Section(
            title: '리워드 금액',
            trailing: Pill.mute('정책 ${s['policy_version']}'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('사용자 앱 "리워드 이용 안내"와 적립 알림에 그대로 나와요. 바꾼 날부터 쌓이는 리워드에 적용되고, 이미 쌓인 리워드는 그대로예요.', style: mute),
                const SizedBox(height: 12),
                for (final f in _amounts) _row(f, ok),
                CheckboxListTile(
                  key: const Key('settings-share-show'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: showShare,
                  onChanged: ok ? (v) => setState(() => showShare = v ?? false) : null,
                  title: const Text('판매 나눔 비율을 앱 안내에 보이기', style: TextStyle(fontSize: 14)),
                  subtitle: Text('끄면 앱에는 "비율은 곧 알려 드려요"로 보여요.', style: mute),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '미션·레벨 (사용기)',
            trailing: missionsOn ? Pill.ok('켜짐') : Pill.mute('꺼짐'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('기본 칸이 다 차면 새 등록을 멈추고, 등록한 제품의 사용기를 쓰면 칸을 열어 줘요. '
                    '켜기 전에 개인정보처리방침에 사용기 수집·제공(제조사·AI 비서, 이름 없이 5명 이상 모아서)을 먼저 알려 주세요.', style: mute),
                CheckboxListTile(
                  key: const Key('settings-missions-on'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: missionsOn,
                  onChanged: ok ? (v) => setState(() => missionsOn = v ?? false) : null,
                  title: const Text('미션·레벨 켜기', style: TextStyle(fontSize: 14)),
                  subtitle: Text('켜기 전에 이미 기본 칸보다 많이 등록한 사람은 그만큼 칸을 그대로 둬요.', style: mute),
                ),
                const SizedBox(height: 8),
                for (final f in _missions) _row(f, ok),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '승인 축하 화면',
            trailing: celebrateOn ? Pill.ok('켜짐') : Pill.mute('꺼짐'),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('등록이 승인되면 사용자가 앱을 켜거나 알림을 눌러 들어올 때 콕이 전체 화면으로 축하하고 들어올 리워드를 알려 줘요. '
                    '여러 개를 한꺼번에 승인해도 한 화면에 묶어요. 금액은 위 리워드 설정을 그대로 따라요.', style: mute),
                CheckboxListTile(
                  key: const Key('settings-celebrate-on'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: celebrateOn,
                  onChanged: ok ? (v) => setState(() => celebrateOn = v ?? false) : null,
                  title: const Text('승인 축하 화면 켜기', style: TextStyle(fontSize: 14)),
                  subtitle: Text('끄면 앱에 아무것도 띄우지 않아요. 알림함의 승인 알림은 그대로예요.', style: mute),
                ),
                const SizedBox(height: 8),
                for (final f in _celebrate) _row(f, ok),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '확인과 지급',
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                for (final f in _rules) _row(f, ok),
                KV('확인 중 리워드', '$pendingCount건 · ${won(s['pending_amount'])}'),
                KV('받는 방법', payout['bank_withdraw'] == true ? '계좌 출금 켜짐 · ${won(payout['min_withdraw'])}부터' : '아직 닫힘 (법률 검토 뒤 정책 버전으로 켬)'),
                CheckboxListTile(
                  key: const Key('settings-apply'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: applyToPending,
                  onChanged: ok ? (v) => setState(() => applyToPending = v ?? false) : null,
                  title: Text('지금 확인 중인 리워드 $pendingCount건에도 확인 기간 적용', style: const TextStyle(fontSize: 14)),
                  subtitle: Text('켜면 지급일을 (적립일 + 확인 기간)으로 다시 잡아요. 이미 지난 건은 바로 들어가요.', style: mute),
                ),
              ],
            ),
          ),
          const SizedBox(height: 16),
          Section(
            title: '저장',
            child: Wrap(
              spacing: 12,
              runSpacing: 12,
              crossAxisAlignment: WrapCrossAlignment.end,
              children: [
                SizedBox(
                  width: 420,
                  child: TextField(
                    key: const Key('settings-reason'),
                    enabled: ok,
                    controller: reason,
                    decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
                  ),
                ),
                FilledButton(key: const Key('settings-save'), onPressed: ok ? _save : null, child: const Text('저장')),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _row(_Field f, bool ok) {
    final (key, label, unit, hint) = f;
    final mute = TextStyle(color: context.nod.mute, fontSize: 12);
    return Padding(
      padding: const EdgeInsets.only(bottom: 10),
      child: Row(
        children: [
          SizedBox(width: 200, child: Text(label, style: const TextStyle(fontSize: 14))),
          SizedBox(
            width: 140,
            child: TextField(
              key: Key('settings-$key'),
              enabled: ok,
              controller: controllers[key],
              keyboardType: TextInputType.number,
              textAlign: TextAlign.right,
              decoration: InputDecoration(isDense: true, suffixText: unit),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(child: Text(hint, style: mute)),
        ],
      ),
    );
  }
}
