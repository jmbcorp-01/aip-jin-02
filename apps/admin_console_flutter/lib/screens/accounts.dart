import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

const roleNames = {'reviewer': '검수', 'trust_safety': '어뷰징·차단', 'policy_admin': '정책·계정 관리', 'proxy_ops': '역주문'};

/// 운영자 계정(인증 앱 OTP 로그인). 판매자 가입 확인·API 키는 '제조사 관리' 회사 상세로 옮김 (2026-12-18).
class AccountsPage extends StatefulWidget {
  const AccountsPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<AccountsPage> createState() => _AccountsPageState();
}

class _AccountsPageState extends State<AccountsPage> {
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
