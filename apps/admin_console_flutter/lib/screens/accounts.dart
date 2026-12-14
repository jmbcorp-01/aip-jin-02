import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

const roleNames = {'reviewer': '검수', 'trust_safety': '어뷰징·차단', 'policy_admin': '정책·계정 관리', 'proxy_ops': '역주문'};

/// 계정: 운영자(인증 앱 OTP 로그인)와 판매자 API 키.
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
  String? seller;

  AdminApi get api => widget.api;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Loaded(
          api: api,
          load: () => api.read('admin.operator.list'),
          builder: (context, d) => _operators(context, [for (final o in d['items'] as List) o as Json]),
        ),
        const SizedBox(height: 16),
        Loaded(
          api: api,
          load: () => api.read('admin.seller.list', {'status': 'pending_review'}),
          builder: (context, d) => _pending(context, [for (final s in d['items'] as List) s as Json]),
        ),
        const SizedBox(height: 16),
        Loaded(
          api: api,
          load: () async {
            final s = await api.read('admin.seller.list');
            final k = await api.read('admin.seller.key.list', {'seller_id': ?seller});
            return {'sellers': s['items'], 'keys': k['items']};
          },
          builder: (context, d) => _sellers(
            context,
            [for (final s in d['sellers'] as List) s as Json],
            [for (final k in d['keys'] as List) k as Json],
          ),
        ),
      ],
    );
  }

  // ---------------------------------------------------------------- 운영자

  Widget _operators(BuildContext context, List<Json> items) {
    return Section(
      title: '운영자',
      trailing: guarded(
        api,
        'policy_admin',
        (on) => FilledButton(onPressed: on ? () => _createOperator(context) : null, child: const Text('운영자 추가')),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '운영자는 인증 앱(Google Authenticator 등)의 6자리 코드로 로그인합니다. 메일·비밀번호는 쓰지 않습니다.',
            style: TextStyle(color: context.nod.mute, fontSize: 13),
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            const EmptyState('아직 OTP 운영자가 없습니다. 먼저 본인 계정을 추가하세요.')
          else
            DataTable(
              columns: const [
                DataColumn(label: Text('이름')),
                DataColumn(label: Text('운영자 ID')),
                DataColumn(label: Text('역할')),
                DataColumn(label: Text('상태')),
                DataColumn(label: Text('마지막 로그인')),
                DataColumn(label: Text('')),
              ],
              rows: [
                for (final o in items)
                  DataRow(
                    cells: [
                      DataCell(Text('${o['name']}')),
                      DataCell(
                        SelectableText('${o['operator_id']}', style: const TextStyle(fontFeatures: NodType.tabular)),
                      ),
                      DataCell(Text([for (final r in o['roles'] as List) roleNames[r] ?? '$r'].join(' · '))),
                      DataCell(Pill.status('${o['status']}')),
                      DataCell(Text(o['last_login_at'] == null ? '-' : when(_epoch(o['last_login_at'])))),
                      DataCell(
                        guarded(
                          api,
                          'policy_admin',
                          (on) => Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TextButton(
                                onPressed: on ? () => _toggle(context, o) : null,
                                child: Text(o['status'] == 'active' ? '끄기' : '켜기'),
                              ),
                              TextButton(
                                onPressed: on ? () => _resetOtp(context, o) : null,
                                child: const Text('OTP 재설정'),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ],
                  ),
              ],
            ),
        ],
      ),
    );
  }

  static String _epoch(Object? s) =>
      DateTime.fromMillisecondsSinceEpoch(((s as num) * 1000).round(), isUtc: true).toIso8601String();

  Future<void> _createOperator(BuildContext context) async {
    final name = TextEditingController();
    final roles = <String>{'reviewer'};
    final ok = await showDialog<bool>(
      context: context,
      builder: (context) => StatefulBuilder(
        builder: (context, setState) => AlertDialog(
          title: const Text('운영자 추가'),
          content: SizedBox(
            width: 420,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: name,
                  autofocus: true,
                  decoration: const InputDecoration(labelText: '이름'),
                  onChanged: (_) => setState(() {}),
                ),
                const SizedBox(height: 12),
                for (final e in roleNames.entries)
                  CheckboxListTile(
                    contentPadding: EdgeInsets.zero,
                    dense: true,
                    title: Text(e.value),
                    subtitle: Text(e.key),
                    value: roles.contains(e.key),
                    onChanged: (v) => setState(() => v! ? roles.add(e.key) : roles.remove(e.key)),
                  ),
              ],
            ),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
            FilledButton(
              onPressed: name.text.trim().isEmpty ? null : () => Navigator.pop(context, true),
              child: const Text('추가'),
            ),
          ],
        ),
      ),
    );
    if (ok != true || !context.mounted) return;
    Json? out;
    await runAction(context, () async {
      out = await api.write('admin.operator.create', {'name': name.text.trim(), 'roles': roles.toList()});
    });
    if (out != null && context.mounted) await showOtpSecret(context, out!);
  }

  Future<void> _toggle(BuildContext context, Json o) async {
    final off = o['status'] == 'active';
    final why = await askReason(context, title: off ? '${o['name']} 끄기' : '${o['name']} 다시 켜기');
    if (why == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.operator.update', {
        'operator_id': o['operator_id'],
        'status': off ? 'disabled' : 'active',
        'reason': why,
      }),
      done: off ? '껐습니다. 로그인한 세션도 끊었습니다.' : '켰습니다.',
    );
  }

  Future<void> _resetOtp(BuildContext context, Json o) async {
    final why = await askReason(context, title: '${o['name']} OTP 재설정', hint: '사유 (예: 휴대폰 교체)');
    if (why == null || !context.mounted) return;
    Json? out;
    await runAction(context, () async {
      out = await api.write('admin.operator.reset_otp', {'operator_id': o['operator_id'], 'reason': why});
    });
    if (out != null && context.mounted) await showOtpSecret(context, out!);
  }

  // ---------------------------------------------------------------- 가입 확인 대기

  static const _ntsState = {'01': '계속사업자', '02': '휴업자', '03': '폐업자'};

  Widget _pending(BuildContext context, List<Json> items) {
    final p = context.nod;
    return Section(
      title: '가입 확인 대기',
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(
            '제안 링크나 메일로 스스로 가입한 판매자입니다. 사업자 정보와 국세청 상태를 보고 확인하면 판매가 켜집니다. 확인 전에는 상품이 주문되지 않습니다.',
            style: TextStyle(color: p.mute, fontSize: 13),
          ),
          const SizedBox(height: 8),
          if (items.isEmpty)
            const EmptyState('확인할 판매자가 없습니다.')
          else
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                columns: const [
                  DataColumn(label: Text('상호 · 대표자')),
                  DataColumn(label: Text('사업자번호')),
                  DataColumn(label: Text('국세청')),
                  DataColumn(label: Text('통신판매업')),
                  DataColumn(label: Text('메일 · 고객 문의')),
                  DataColumn(label: Text('제안')),
                  DataColumn(label: Text('')),
                ],
                rows: [
                  for (final s in items)
                    DataRow(
                      key: ValueKey('pending-${s['seller_id']}'),
                      cells: [
                        DataCell(_two(context, '${_b(s, 'company')}', '${_b(s, 'ceo')}')),
                        DataCell(Text(_brn('${_b(s, 'brn')}'), style: const TextStyle(fontFeatures: NodType.tabular))),
                        DataCell(_nts(context, _b(s, 'nts'))),
                        DataCell(Text('${_b(s, 'mail_order_no') ?? '-'}')),
                        DataCell(_two(context, '${s['email'] ?? '-'}', '${_b(s, 'cs_phone')}')),
                        DataCell(
                          Text(
                            s['invite_company'] == null
                                ? '-'
                                : '${s['invite_company']} · 제품 ${(s['invited_gtins'] as List? ?? const []).length}개',
                          ),
                        ),
                        DataCell(
                          guarded(
                            api,
                            'trust_safety',
                            (on) => FilledButton(
                              key: Key('approve-${s['seller_id']}'),
                              onPressed: on ? () => _approve(context, s) : null,
                              child: const Text('확인'),
                            ),
                          ),
                        ),
                      ],
                    ),
                ],
              ),
            ),
        ],
      ),
    );
  }

  static Widget _two(BuildContext context, String a, String b) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(a),
      Text(
        b,
        style: TextStyle(color: context.nod.mute, fontSize: 12, fontFeatures: NodType.tabular),
      ),
    ],
  );

  static Object? _b(Json s, String k) => (s['business'] as Json? ?? const {})[k];

  static String _brn(String b) => b.length == 10 ? '${b.substring(0, 3)}-${b.substring(3, 5)}-${b.substring(5)}' : b;

  Widget _nts(BuildContext context, Object? nts) {
    if (nts is! Json) return Text('조회 안 함', style: TextStyle(color: context.nod.mute));
    final code = '${nts['code'] ?? ''}';
    final label = _ntsState[code] ?? '${nts['status'] ?? '알 수 없음'}';
    return code == '01' ? Pill.ok(label) : Pill.warn(label);
  }

  Future<void> _approve(BuildContext context, Json s) async {
    final why = await askReason(
      context,
      title: '${_b(s, 'company')} 판매 시작',
      hint: '확인한 내용 (예: 국세청 계속사업자, 통신판매업 번호 정부24 조회 일치)',
      action: '확인',
    );
    if (why == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.seller.approve', {'seller_id': s['seller_id'], 'reason': why}),
      done: '확인했습니다. 이제 판매할 수 있습니다.',
    );
  }

  // ---------------------------------------------------------------- 판매자 API 키

  Widget _sellers(BuildContext context, List<Json> sellers, List<Json> keys) {
    final p = context.nod;
    return Section(
      title: '판매자 API 키',
      trailing: seller == null
          ? null
          : guarded(
              api,
              'policy_admin',
              (on) => FilledButton(onPressed: on ? () => _issue(context, seller!) : null, child: const Text('키 발급')),
            ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text('판매자 콘솔은 이 키로 들어갑니다. 키는 발급할 때 한 번만 보이고, 서버에는 남지 않습니다.', style: TextStyle(color: p.mute, fontSize: 13)),
          const SizedBox(height: 8),
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 280,
                child: Column(
                  children: [
                    for (final s in sellers)
                      ListTile(
                        dense: true,
                        selected: s['seller_id'] == seller,
                        title: Text('${s['name'] ?? s['seller_id']}'),
                        subtitle: Text('${s['seller_id']}'),
                        trailing: Text('키 ${s['active_keys']}', style: TextStyle(color: p.mute, fontSize: 12)),
                        onTap: () => setState(() => seller = s['seller_id'] as String),
                      ),
                  ],
                ),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: seller == null
                    ? const EmptyState('왼쪽에서 판매자를 고르세요.')
                    : keys.isEmpty
                    ? const EmptyState('발급한 키가 없습니다.')
                    : DataTable(
                        columns: const [
                          DataColumn(label: Text('이름표')),
                          DataColumn(label: Text('앞자리')),
                          DataColumn(label: Text('발급')),
                          DataColumn(label: Text('마지막 사용')),
                          DataColumn(label: Text('상태')),
                          DataColumn(label: Text('')),
                        ],
                        rows: [
                          for (final k in keys)
                            DataRow(
                              cells: [
                                DataCell(Text('${k['label']}')),
                                DataCell(
                                  Text('${k['prefix']}…', style: const TextStyle(fontFeatures: NodType.tabular)),
                                ),
                                DataCell(Text(when(_epoch(k['created_at'])))),
                                DataCell(Text(k['last_used_at'] == null ? '-' : when(_epoch(k['last_used_at'])))),
                                DataCell(Pill.status('${k['status']}')),
                                DataCell(
                                  k['status'] != 'active'
                                      ? const SizedBox()
                                      : guarded(
                                          api,
                                          'policy_admin',
                                          (on) => TextButton(
                                            onPressed: on ? () => _revoke(context, k) : null,
                                            child: Text('폐기', style: TextStyle(color: on ? p.red : null)),
                                          ),
                                        ),
                                ),
                              ],
                            ),
                        ],
                      ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Future<void> _issue(BuildContext context, String sellerId) async {
    final f = await formDialog(
      context,
      title: '키 발급',
      action: '발급',
      fields: const [FormFieldSpec('label', '이름표 (예: 사무실 PC)', required: false)],
    );
    if (f == null || !context.mounted) return;
    Json? out;
    await runAction(context, () async {
      out = await api.write('admin.seller.key.issue', {'seller_id': sellerId, 'label': f['label']});
    });
    if (out == null || !context.mounted) return;
    await showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (context) => AlertDialog(
        title: const Text('발급한 키'),
        content: SizedBox(
          width: 480,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text('지금 복사해 판매자에게 안전하게 전달하세요. 이 창을 닫으면 다시 볼 수 없습니다.'),
              const SizedBox(height: 12),
              SelectableText('${out!['key']}', style: const TextStyle(fontFeatures: NodType.tabular)),
            ],
          ),
        ),
        actions: [
          TextButton(
            onPressed: () => Clipboard.setData(ClipboardData(text: '${out!['key']}')),
            child: const Text('복사'),
          ),
          FilledButton(onPressed: () => Navigator.pop(context), child: const Text('닫기')),
        ],
      ),
    );
  }

  Future<void> _revoke(BuildContext context, Json k) async {
    final why = await askReason(context, title: '키 폐기 (${k['prefix']}…)', action: '폐기');
    if (why == null || !context.mounted) return;
    await runAction(
      context,
      () => api.write('admin.seller.key.revoke', {'key_id': k['key_id'], 'reason': why}),
      done: '폐기했습니다. 이 키로는 더 들어올 수 없습니다.',
    );
  }
}

/// 운영자 OTP 비밀값을 한 번 보여 준다: QR + 직접 입력용 문자열.
Future<void> showOtpSecret(BuildContext context, Json out) {
  final op = out['operator'] as Json;
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => AlertDialog(
      title: Text('${op['name']} 인증 앱 등록'),
      content: SizedBox(
        width: 440,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            const Text('본인 휴대폰의 인증 앱으로 QR을 찍게 하세요. 이 창을 닫으면 다시 볼 수 없습니다.'),
            const SizedBox(height: 16),
            Center(
              child: Container(
                color: Colors.white,
                padding: const EdgeInsets.all(8),
                child: QrImageView(data: '${out['otpauth_uri']}', size: 200),
              ),
            ),
            const SizedBox(height: 16),
            KV('운영자 ID', '${op['operator_id']}'),
            KV('직접 입력 키', '${out['otp_secret']}'),
            const SizedBox(height: 8),
            Text('로그인할 때는 운영자 ID와 인증 앱의 6자리 코드를 넣습니다.', style: TextStyle(color: context.nod.mute, fontSize: 13)),
          ],
        ),
      ),
      actions: [FilledButton(onPressed: () => Navigator.pop(context), child: const Text('등록했습니다'))],
    ),
  );
}
