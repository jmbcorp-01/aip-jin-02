import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 관제 설정: 운영 속도를 조절하는 값. policy_admin 한 사람이 사유를 남기고 바로 바꾼다.
/// 금액·수수료처럼 돈이 바뀌는 값은 여기 없고, '정책 버전'에서 제안 → 다른 운영자 승인으로만 바꾼다.
class SettingsPage extends StatelessWidget {
  const SettingsPage({super.key, required this.api});
  final AdminApi api;

  @override
  Widget build(BuildContext context) {
    return Loaded(
      api: api,
      load: () => api.read('admin.settings.get'),
      builder: (context, d) => ListView(
        padding: const EdgeInsets.all(24),
        children: [_PendingDays(api: api, settings: d['settings'] as Json)],
      ),
    );
  }
}

class _PendingDays extends StatefulWidget {
  const _PendingDays({required this.api, required this.settings});
  final AdminApi api;
  final Json settings;

  @override
  State<_PendingDays> createState() => _PendingDaysState();
}

class _PendingDaysState extends State<_PendingDays> {
  late final days = TextEditingController(text: '${widget.settings['pending_days']}');
  final reason = TextEditingController();
  bool applyToPending = false;

  @override
  void dispose() {
    days.dispose();
    reason.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    final n = int.tryParse(days.text.trim());
    final ok = await runAction(
      context,
      () async {
        if (n == null || n < 0 || n > 30) throw RpcError('INVALID_REQUEST', '확인 기간은 0~30일 사이 숫자로 적어 주세요.');
        await widget.api.write('admin.settings.update', {
          'pending_days': n,
          'reason': reason.text.trim(),
          'apply_to_pending': applyToPending,
        });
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
    return Section(
      title: '리워드 확인 기간',
      trailing: Pill.mute('지금 ${s['pending_days']}일'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            '검수 승인 뒤 리워드가 사용자에게 실제로 들어가기까지 기다리는 날수예요. '
            '그동안은 사용자 앱에 "확인 중"으로 보이고, 어뷰징이 드러나면 회수할 수 있어요. 0일이면 승인 즉시 들어가요.',
            style: TextStyle(color: p.mute, fontSize: 13, height: 1.5),
          ),
          const SizedBox(height: 12),
          KV('적용 중 정책', s['policy_version']),
          KV('확인 중 리워드', '$pendingCount건 · ${won(s['pending_amount'])}'),
          const SizedBox(height: 16),
          guarded(
            widget.api,
            'policy_admin',
            (ok) => Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Wrap(
                  spacing: 12,
                  runSpacing: 12,
                  crossAxisAlignment: WrapCrossAlignment.end,
                  children: [
                    SizedBox(
                      width: 160,
                      child: TextField(
                        key: const Key('settings-days'),
                        enabled: ok,
                        controller: days,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(labelText: '확인 기간 (0~30일)', suffixText: '일'),
                      ),
                    ),
                    SizedBox(
                      width: 360,
                      child: TextField(
                        key: const Key('settings-reason'),
                        enabled: ok,
                        controller: reason,
                        decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
                      ),
                    ),
                    FilledButton(
                      key: const Key('settings-save'),
                      onPressed: ok ? _save : null,
                      child: const Text('저장'),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                CheckboxListTile(
                  key: const Key('settings-apply'),
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: applyToPending,
                  onChanged: ok ? (v) => setState(() => applyToPending = v ?? false) : null,
                  title: Text('지금 확인 중인 리워드 $pendingCount건에도 적용', style: const TextStyle(fontSize: 14)),
                  subtitle: Text(
                    '켜면 지급일을 (적립일 + 새 기간)으로 다시 잡아요. 이미 지난 건은 바로 들어가요. 끄면 앞으로 승인되는 리워드에만 적용돼요.',
                    style: TextStyle(color: p.mute, fontSize: 12),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
