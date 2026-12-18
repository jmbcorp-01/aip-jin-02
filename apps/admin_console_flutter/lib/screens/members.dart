import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/admin_api.dart';
import '../ui/download.dart';
import '../ui/kit.dart';

/// 회원 관리 (`admin.member.*`, 시안 AdminMembers·AdminMemberDetail).
/// 전화는 뒤 4자리만 서버에 있다. 조치는 사유를 적어야 하고 감사 로그에 남는다.
class MembersPage extends StatefulWidget {
  const MembersPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<MembersPage> createState() => _MembersPageState();
}

const providerNames = {'kakao': '카카오', 'naver': '네이버', 'apple': '애플', 'google': '구글'};
const memberSignals = {
  'shared_device': '같은 기기 다른 계정',
  'phone_unverified': '전화 확인 전',
  'many_rejected': '검수 반려 3+',
  'reward_hold': '리워드 보류 중',
};
const memberStatus = {'active': '활성', 'suspended': '정지', 'withdrawn': '탈퇴'};
const rewardTypes = {
  'first_registration': '아무도 안 올린 제품',
  'starter_bonus': '첫 등록 보너스',
  'extra_registration': '추가 등록',
  'referral_bonus': '가족·친구 초대',
  'sale_share': '내가 올린 제품 판매',
  'research_thanks': '연구 감사',
  'claim_bonus': '판매자 연결',
  'first_order_bonus': '첫 거래',
  'adjustment': '조정',
};

class _MembersPageState extends State<MembersPage> {
  final q = TextEditingController();
  String status = 'active';
  String? provider;
  int? joinedDays;
  String? signal;
  String sort = 'joined';
  int offset = 0;
  final selected = <String>{};
  String? open;

  AdminApi get api => widget.api;

  Json get filters => {
    if (q.text.trim().isNotEmpty) 'q': q.text.trim(),
    'status': status,
    'provider': ?provider,
    'joined_days': ?joinedDays,
    'signal': ?signal,
    'sort': sort,
  };

  @override
  void dispose() {
    q.dispose();
    super.dispose();
  }

  void _set(VoidCallback f) => setState(() {
    f();
    offset = 0;
    selected.clear();
  });

  @override
  Widget build(BuildContext context) {
    if (open != null) {
      return MemberDetail(api: api, userId: open!, onBack: () => setState(() => open = null), onOpen: (u) => setState(() => open = u));
    }
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Text('사용자 앱 회원입니다. 전화는 뒤 4자리만 저장하고, 이름·주소는 보여 주지 않습니다.', style: TextStyle(color: context.nod.mute, fontSize: 13)),
        const SizedBox(height: 12),
        Loaded(
          api: api,
          load: () => api.read('admin.member.search', {...filters, 'offset': offset, 'limit': 50}),
          builder: (context, d) => _list(context, d),
        ),
      ],
    );
  }

  Widget _dropdown<T>(String label, T? value, Map<T?, String> items, ValueChanged<T?> on, {double width = 170}) => SizedBox(
    width: width,
    child: DropdownButtonFormField<T?>(
      initialValue: value,
      isDense: true,
      isExpanded: true,
      decoration: InputDecoration(labelText: label),
      items: [for (final e in items.entries) DropdownMenuItem(value: e.key, child: Text(e.value, overflow: TextOverflow.ellipsis))],
      onChanged: on,
    ),
  );

  Widget _list(BuildContext context, Json d) {
    final p = context.nod;
    final items = [for (final i in d['items'] as List) i as Json];
    final total = d['total'] as int;
    final sc = d['signal_counts'] as Json;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Wrap(
          spacing: 6,
          runSpacing: 6,
          children: [
            for (final e in memberSignals.entries)
              ChoiceChip(
                key: Key('view-${e.key}'),
                label: Text('${e.value} ${sc[e.key] ?? 0}'),
                selected: signal == e.key,
                onSelected: (on) => _set(() => signal = on ? e.key : null),
              ),
          ],
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 10,
          runSpacing: 10,
          crossAxisAlignment: WrapCrossAlignment.end,
          children: [
            SizedBox(
              width: 260,
              child: TextField(
                key: const Key('member-q'),
                controller: q,
                decoration: const InputDecoration(labelText: '찾기', hintText: '회원 키 · 전화 뒤 4자리', isDense: true),
                onSubmitted: (_) => _set(() {}),
              ),
            ),
            _dropdown<String>('상태', status, {'active': '활성', 'suspended': '정지', 'withdrawn': '탈퇴', 'all': '전체'}, (v) => _set(() => status = v ?? 'active')),
            _dropdown<String>('로그인', provider, {null: '전체', ...providerNames}, (v) => _set(() => provider = v), width: 150),
            _dropdown<int>('가입', joinedDays, {null: '전체', 1: '오늘', 7: '최근 7일', 30: '최근 30일'}, (v) => _set(() => joinedDays = v), width: 150),
            _dropdown<String>('정렬', sort, {'joined': '가입 최신', 'active': '최근 활동', 'approved': '승인 등록 많은', 'reward': '리워드 많은'}, (v) => _set(() => sort = v ?? 'joined'), width: 180),
            OutlinedButton(onPressed: () => _export(context), child: const Text('CSV 내려받기')),
          ],
        ),
        const SizedBox(height: 12),
        if (selected.isNotEmpty)
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(border: Border.all(color: p.line), borderRadius: BorderRadius.circular(4)),
            child: Wrap(
              spacing: 8,
              runSpacing: 4,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                Text('${selected.length}명 선택', style: const TextStyle(fontWeight: NodType.strong)),
                guarded(api, 'trust_safety', (on) => OutlinedButton(onPressed: on ? () => _hold(context, selected.toList(), true) : null, child: const Text('리워드 보류'))),
                guarded(api, 'trust_safety', (on) => OutlinedButton(onPressed: on ? () => _suspend(context, selected.toList(), true) : null, child: Text('정지', style: TextStyle(color: on ? p.red : null)))),
                TextButton(onPressed: () => setState(selected.clear), child: const Text('선택 해제')),
              ],
            ),
          ),
        const SizedBox(height: 8),
        if (items.isEmpty)
          const EmptyState('조건에 맞는 회원이 없습니다.')
        else
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: DataTable(
              showCheckboxColumn: true,
              columns: const [
                DataColumn(label: Text('회원')),
                DataColumn(label: Text('가입')),
                DataColumn(label: Text('로그인')),
                DataColumn(label: Text('전화')),
                DataColumn(label: Text('동네')),
                DataColumn(label: Text('승인 등록'), numeric: true),
                DataColumn(label: Text('검수 대기'), numeric: true),
                DataColumn(label: Text('리워드 대기 / 지급')),
                DataColumn(label: Text('최근 활동')),
                DataColumn(label: Text('신호')),
              ],
              rows: [
                for (final m in items)
                  DataRow(
                    key: ValueKey('member-${m['user_id']}'),
                    selected: selected.contains(m['user_id']),
                    onSelectChanged: (on) => setState(() => on == true ? selected.add(m['user_id'] as String) : selected.remove(m['user_id'])),
                    cells: [
                      DataCell(
                        Text('…${_tail(m['user_id'])}', style: const TextStyle(fontFeatures: NodType.tabular, decoration: TextDecoration.underline)),
                        onTap: () => setState(() => open = m['user_id'] as String),
                      ),
                      DataCell(Text(when(m['joined_at']))),
                      DataCell(Text([for (final x in m['providers'] as List) providerNames[x] ?? '$x'].join(' · '))),
                      DataCell(Text(m['phone_verified'] == true ? '**** ${m['phone_last4']}' : '확인 전', style: const TextStyle(fontFeatures: NodType.tabular))),
                      DataCell(Text('${m['region'] ?? '-'}')),
                      DataCell(Text('${m['approved']}')),
                      DataCell(Text('${m['pending_review']}')),
                      DataCell(Text('${won(m['reward_pending'])} / ${won(m['reward_granted'])}')),
                      DataCell(Text(when(m['last_active_at']))),
                      DataCell(_signals(m)),
                    ],
                  ),
              ],
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text('$total명 중 ${total == 0 ? 0 : offset + 1}–${offset + items.length}', style: TextStyle(color: p.mute, fontSize: 12)),
            const Spacer(),
            TextButton(onPressed: offset == 0 ? null : () => setState(() => offset = (offset - 50).clamp(0, total)), child: const Text('‹ 이전')),
            TextButton(onPressed: offset + 50 >= total ? null : () => setState(() => offset += 50), child: const Text('다음 ›')),
          ],
        ),
      ],
    );
  }

  Future<void> _export(BuildContext context) async {
    final why = await askReason(context, title: '회원 목록 내려받기', hint: '쓰는 곳 (감사 로그에 남습니다)', action: '내려받기');
    if (why == null || !context.mounted) return;
    await runAction(context, () async {
      final r = await api.read('admin.member.export', {...filters, 'reason': why});
      saveTextFile(r['filename'] as String, r['csv'] as String);
    });
  }

  Future<void> _hold(BuildContext context, List<String> ids, bool hold) => holdMembers(context, api, ids, hold, then: () => setState(selected.clear));

  Future<void> _suspend(BuildContext context, List<String> ids, bool on) => suspendMembers(context, api, ids, on, then: () => setState(selected.clear));
}

String _tail(Object? id) {
  final s = '$id';
  return s.length > 4 ? s.substring(s.length - 4) : s;
}

Widget _signals(Json m) => Wrap(
  spacing: 4,
  runSpacing: 4,
  children: [
    if (m['status'] != 'active') Pill.warn(memberStatus[m['status']] ?? '${m['status']}'),
    for (final s in m['signals'] as List)
      s == 'shared_device' || s == 'many_rejected' ? Pill.warn(memberSignals[s] ?? '$s') : Pill.mute(memberSignals[s] ?? '$s'),
  ],
);

Future<void> holdMembers(BuildContext context, AdminApi api, List<String> ids, bool hold, {VoidCallback? then}) async {
  final why = await askReason(
    context,
    title: hold ? '리워드 보류 (${ids.length}명)' : '리워드 보류 풀기',
    hint: hold ? '까닭 (예: 같은 기기 두 계정, 확인 중). 보류 중에는 대기 리워드가 지급되지 않습니다.' : '푼 까닭',
    action: hold ? '보류' : '풀기',
  );
  if (why == null || !context.mounted) return;
  final ok = await runAction(context, () => api.write('admin.member.hold', {'user_ids': ids, 'hold': hold, 'reason': why}), done: hold ? '보류했습니다.' : '보류를 풀었습니다.');
  if (ok) then?.call();
}

Future<void> suspendMembers(BuildContext context, AdminApi api, List<String> ids, bool on, {VoidCallback? then}) async {
  final why = await askReason(
    context,
    title: on ? '정지 (${ids.length}명)' : '정지 풀기',
    hint: on ? '까닭. 앱에 "이용이 제한된 계정" 화면이 뜨고, 대기 리워드는 지급되지 않습니다.' : '푼 까닭 (예: 소명 확인)',
    action: on ? '정지' : '풀기',
  );
  if (why == null || !context.mounted) return;
  final ok = await runAction(context, () => api.write('admin.member.suspend', {'user_ids': ids, 'suspend': on, 'reason': why}), done: on ? '정지했습니다. 긴급 차단에도 남습니다.' : '정지를 풀었습니다.');
  if (ok) then?.call();
}

/// 회원 한 명: 기본 정보·신호·조치, 리워드(한 제품 한 줄)·등록·로그인·초대·메모·기록.
class MemberDetail extends StatefulWidget {
  const MemberDetail({super.key, required this.api, required this.userId, required this.onBack, required this.onOpen});
  final AdminApi api;
  final String userId;
  final VoidCallback onBack;
  final ValueChanged<String> onOpen;

  @override
  State<MemberDetail> createState() => _MemberDetailState();
}

class _MemberDetailState extends State<MemberDetail> {
  int tab = 0;

  AdminApi get api => widget.api;

  @override
  Widget build(BuildContext context) => Loaded(
    key: ValueKey(widget.userId),
    api: api,
    load: () => api.read('admin.member.get', {'user_id': widget.userId}),
    builder: (context, d) => _body(context, d),
  );

  Widget _body(BuildContext context, Json d) {
    final p = context.nod;
    final m = d['member'] as Json;
    final related = [for (final r in d['related'] as List) r as Json];
    final rewards = [for (final r in d['rewards'] as List) r as Json];
    final regs = [for (final r in d['registrations'] as List) r as Json];
    final notes = [for (final r in d['notes'] as List) r as Json];
    final actions = [for (final r in d['actions'] as List) r as Json];
    final login = d['login'] as Json;
    final ref = d['referral'] as Json;
    final uid = m['user_id'] as String;
    final suspended = m['status'] == 'suspended';
    final held = m['reward_hold'] == true;
    final tabs = ['리워드 ${rewards.length}', '등록 ${regs.length}', '로그인·초대', '메모 ${notes.length}', '조치 기록 ${actions.length}'];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Align(alignment: Alignment.centerLeft, child: TextButton(onPressed: widget.onBack, child: const Text('‹ 회원 관리'))),
        Text('회원 …${_tail(uid)}', style: const TextStyle(fontSize: 22, fontWeight: NodType.strong)),
        Text(
          '${when(m['joined_at'])} 가입 · 승인 등록 ${m['approved']} · 검수 대기 ${m['pending_review']} · 리워드 대기 ${won(m['reward_pending'])}',
          style: TextStyle(color: p.mute, fontSize: 13),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 16,
          runSpacing: 16,
          children: [
            SizedBox(
              width: 420,
              child: Section(
                title: '기본 정보',
                child: Column(
                  children: [
                    KV('회원 키', SelectableText(uid, style: const TextStyle(fontSize: 13, fontFeatures: NodType.tabular))),
                    KV('상태', _signals(m)),
                    KV('로그인', [for (final x in m['providers'] as List) providerNames[x] ?? '$x'].join(' · ')),
                    KV('전화', m['phone_verified'] == true ? '**** ${m['phone_last4']} · 문자 확인함' : '확인 전'),
                    KV('동네', m['region'] ?? '고르지 않음'),
                    KV('AI 비서', '연결 ${login['agents']}'),
                    if (d['withdraw_reason'] != null) KV('탈퇴', '${d['withdraw_reason']}'),
                  ],
                ),
              ),
            ),
            SizedBox(
              width: 420,
              child: Section(
                title: '신호',
                child: related.isEmpty
                    ? Text('같은 기기를 쓰는 다른 계정은 없습니다. 검수 반려 ${m['rejected'] ?? 0}건.', style: const TextStyle(fontSize: 13))
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('같은 기기에 다른 계정 ${related.length}개', style: TextStyle(color: p.red, fontWeight: NodType.strong)),
                          const SizedBox(height: 6),
                          for (final r in related)
                            ListTile(
                              dense: true,
                              contentPadding: EdgeInsets.zero,
                              title: Text('…${_tail(r['user_id'])} · ${when(r['joined_at'])} 가입 · ${memberStatus[r['status']] ?? r['status']}'),
                              subtitle: Text('승인 등록 ${r['approved']} · 리워드 대기 ${won(r['reward_pending'])}'),
                              trailing: const Icon(Icons.chevron_right),
                              onTap: () => widget.onOpen(r['user_id'] as String),
                            ),
                        ],
                      ),
              ),
            ),
            SizedBox(
              width: 260,
              child: Section(
                title: '조치',
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    guarded(api, 'trust_safety', (on) => OutlinedButton(onPressed: on ? () => holdMembers(context, api, [uid], !held) : null, child: Text(held ? '리워드 보류 풀기' : '리워드 보류'))),
                    const SizedBox(height: 8),
                    guarded(api, 'reviewer', (on) => OutlinedButton(onPressed: on ? () => _note(context, uid) : null, child: const Text('메모 남기기'))),
                    const SizedBox(height: 8),
                    if (m['status'] != 'withdrawn')
                      guarded(
                        api,
                        'trust_safety',
                        (on) => OutlinedButton(
                          onPressed: on ? () => suspendMembers(context, api, [uid], !suspended) : null,
                          child: Text(suspended ? '정지 풀기' : '정지', style: TextStyle(color: on && !suspended ? p.red : null)),
                        ),
                      ),
                    const SizedBox(height: 8),
                    Text('조치는 사유를 적어야 하고 감사 로그에 남습니다.', style: TextStyle(color: p.mute, fontSize: 12)),
                  ],
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 6,
          children: [for (var i = 0; i < tabs.length; i++) ChoiceChip(label: Text(tabs[i]), selected: tab == i, onSelected: (_) => setState(() => tab = i))],
        ),
        const SizedBox(height: 12),
        switch (tab) {
          0 => _rewards(context, rewards),
          1 => _regs(context, regs),
          2 => Section(
            title: '로그인·초대',
            child: Column(
              children: [
                KV('로그인 수단', [for (final x in login['providers'] as List) providerNames[x] ?? '$x'].join(' · ')),
                KV('살아 있는 로그인', '${login['sessions']}개'),
                KV('기기', login['device_known'] == true ? '알고 있음 (기기 값은 보여 주지 않음)' : '모름'),
                KV('초대한 사람', ref['referred_by'] == null ? '-' : '…${_tail(ref['referred_by'])}'),
                KV('초대한 회원', '${(ref['invited'] as List).length}명'),
                if (ref['blocked'] != null) KV('초대 보상 막힘', '${ref['blocked']}'),
              ],
            ),
          ),
          3 => notes.isEmpty
              ? const EmptyState('메모가 없습니다.')
              : Column(children: [for (final n in notes.reversed) ListTile(dense: true, title: Text('${n['text']}'), subtitle: Text('${when(n['at'])} · ${n['by_name']}'))]),
          _ => actions.isEmpty
              ? const EmptyState('조치 기록이 없습니다.')
              : Column(
                  children: [
                    for (final a in actions)
                      ListTile(dense: true, title: Text('${a['action']} · ${a['reason'] ?? ''}'), subtitle: Text('${when(a['at'])} · ${a['operator_name']}')),
                  ],
                ),
        },
      ],
    );
  }

  Widget _rewards(BuildContext context, List<Json> rows) {
    if (rows.isEmpty) return const EmptyState('리워드가 없습니다.');
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: DataTable(
            columns: const [
              DataColumn(label: Text('제품')),
              DataColumn(label: Text('받은 이유')),
              DataColumn(label: Text('합계'), numeric: true),
              DataColumn(label: Text('적립')),
              DataColumn(label: Text('상태')),
            ],
            rows: [
              for (final g in rows)
                DataRow(
                  cells: [
                    DataCell(Text('${g['title'] ?? rewardTypes[(g['parts'] as List).first['type']] ?? '-'}')),
                    DataCell(Text([for (final x in g['parts'] as List) '${rewardTypes[x['type']] ?? x['type']} ${x['amount']}${x['status'] == 'revoked' ? '(회수)' : ''}'].join(' + '))),
                    DataCell(Text(won(g['total']))),
                    DataCell(Text(when(g['created_at']))),
                    DataCell(Text(switch (g['status']) {
                      'pending' => '대기 · ${when(g['available_at'])} 지급',
                      'granted' => '지급 완료',
                      _ => '회수됨',
                    })),
                  ],
                ),
            ],
          ),
        ),
        const SizedBox(height: 6),
        Text('한 제품에서 받은 여러 리워드는 한 줄로 묶어 합계를 보여 줍니다.', style: TextStyle(color: context.nod.mute, fontSize: 12)),
      ],
    );
  }

  Widget _regs(BuildContext context, List<Json> rows) {
    if (rows.isEmpty) return const EmptyState('등록이 없습니다.');
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: DataTable(
        columns: const [DataColumn(label: Text('제품')), DataColumn(label: Text('상태')), DataColumn(label: Text('등록')), DataColumn(label: Text('처음 올림')), DataColumn(label: Text('신호'))],
        rows: [
          for (final r in rows)
            DataRow(
              cells: [
                DataCell(Text('${r['title'] ?? '-'}')),
                DataCell(Pill.status('${r['status']}')),
                DataCell(Text(when(r['created_at']))),
                DataCell(Text(r['first_registrant'] == true ? '예' : '')),
                DataCell(Text([for (final s in r['signals'] as List) signalLabels[s] ?? '$s'].join(', '))),
              ],
            ),
        ],
      ),
    );
  }

  Future<void> _note(BuildContext context, String uid) async {
    final text = await askReason(context, title: '메모', hint: '운영자끼리 볼 메모 (회원에게 보이지 않음)', action: '남기기');
    if (text == null || !context.mounted) return;
    await runAction(context, () => api.write('admin.member.note', {'user_id': uid, 'text': text}), done: '남겼습니다.');
  }
}
