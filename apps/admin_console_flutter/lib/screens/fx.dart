import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 설정 > 나라별 통화 (서버 aip_demo/fx.py). 처음엔 꺼져 있다.
/// 켜도 장부·리워드 정책·판매자 정산은 원화 그대로이고, 보여 줄 때와 받을 때만 그 나라 통화로 바뀐다.
class FxSettings extends StatefulWidget {
  const FxSettings({super.key, required this.api});
  final AdminApi api;

  @override
  State<FxSettings> createState() => _FxSettingsState();
}

class _FxSettingsState extends State<FxSettings> {
  int reload = 0;

  @override
  Widget build(BuildContext context) => Loaded(
        key: ValueKey(reload),
        api: widget.api,
        load: () => widget.api.read('admin.fx.get'),
        builder: (context, d) => _FxForm(api: widget.api, fx: d['fx'] as Json, reloaded: () => setState(() => reload++)),
      );
}

class _FxForm extends StatefulWidget {
  const _FxForm({required this.api, required this.fx, required this.reloaded});
  final AdminApi api;
  final Json fx;
  final VoidCallback reloaded;

  @override
  State<_FxForm> createState() => _FxFormState();
}

class _FxFormState extends State<_FxForm> {
  late bool enabled = widget.fx['enabled'] == true;
  late final rows = [for (final r in widget.fx['countries'] as List) Map<String, Object?>.of(r as Json)];
  // 처음 값 (나라별 스위치를 바꾸기 전에 바로 잡아 둔다)
  late final Map<String, (bool, bool)> before;
  late final rewardPct = TextEditingController(text: '${(widget.fx['margin'] as Json)['reward_pct']}');
  late final salePct = TextEditingController(text: '${(widget.fx['margin'] as Json)['sale_pct']}');
  final reason = TextEditingController();

  @override
  void initState() {
    super.initState();
    before = {for (final r in rows) r['country'] as String: (r['reward'] == true, r['sale'] == true)};
  }

  @override
  void dispose() {
    rewardPct.dispose();
    salePct.dispose();
    reason.dispose();
    super.dispose();
  }

  String _rate(Json r) {
    final v = r['per_1000_krw'] as num?;
    if (v == null) return '—';
    final digits = r['digits'] as int? ?? 0;
    final s = v >= 100 ? v.round().toString() : v.toStringAsFixed(v >= 1 ? 1 : 2);
    return digits == 0 && v >= 100 ? _group(int.parse(s)) : s;
  }

  static String _group(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

  Future<void> _save() async {
    final countries = <String, Json>{};
    for (final r in rows) {
      final c = r['country'] as String;
      final (rw, sl) = before[c]!;
      final ch = <String, Object?>{if (r['reward'] != rw) 'reward': r['reward'], if (r['sale'] != sl) 'sale': r['sale']};
      if (ch.isNotEmpty) countries[c] = ch;
    }
    final m = widget.fx['margin'] as Json;
    final rp = double.tryParse(rewardPct.text.trim()), sp = double.tryParse(salePct.text.trim());
    final changes = <String, Object?>{
      if (enabled != (widget.fx['enabled'] == true)) 'enabled': enabled,
      if (countries.isNotEmpty) 'countries': countries,
      if ((rp != null && rp != (m['reward_pct'] as num)) || (sp != null && sp != (m['sale_pct'] as num)))
        'margin': {'reward_pct': ?rp, 'sale_pct': ?sp},
    };
    final ok = await runAction(context, () async {
      if (rp == null || sp == null) throw RpcError('INVALID_REQUEST', '환율 여유에 숫자를 적어 주세요.');
      if (changes.isEmpty) throw RpcError('INVALID_REQUEST', '바뀐 값이 없습니다.');
      await widget.api.write('admin.fx.update', {'changes': changes, 'reason': reason.text.trim()});
    }, done: '저장했습니다. 앱과 판매자 센터에 바로 적용됩니다');
    if (ok) widget.reloaded();
  }

  Future<void> _refresh() async {
    final ok = await runAction(context, () => widget.api.write('admin.fx.refresh', {}), done: '환율을 받았습니다');
    if (ok) widget.reloaded();
  }

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final mute = TextStyle(color: p.mute, fontSize: 12, height: 1.4);
    final fx = widget.fx;
    final fetched = rows.map((r) => r['fetched_at'] as String?).whereType<String>().fold<String?>(null, (a, b) => a == null || b.compareTo(a) > 0 ? b : a);
    return guarded(
      widget.api,
      'policy_admin',
      (ok) => Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Section(
          title: '나라별 통화 쓰기',
          trailing: Row(mainAxisSize: MainAxisSize.min, children: [
            if (enabled) Text('켜짐', style: TextStyle(color: p.red, fontWeight: FontWeight.w700)) else Text('꺼짐', style: mute),
            const SizedBox(width: 8),
            Switch(key: const Key('fx-enabled'), value: enabled, onChanged: ok ? (v) => setState(() => enabled = v) : null),
          ]),
          child: Text('끄면 모든 회원·판매자에게 원화로만 보여요. 켜도 장부와 리워드 정책은 원화 그대로이고, '
              '보여 줄 때와 받을 때만 그 나라 통화로 바뀌어요. 통화는 언어가 아니라 사는 나라(가입 휴대폰 번호)를 따라요.', style: mute),
        ),
        const SizedBox(height: 16),
        Section(
          title: '나라별 켜고 끄기',
          trailing: Text(fetched == null ? '환율을 아직 받지 않았어요' : '환율 ${fetched.substring(5, 16).replaceFirst('T', ' ')} 받음', style: mute),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: DataTable(
                key: const Key('fx-table'),
                columnSpacing: 28,
                headingTextStyle: TextStyle(fontSize: 12, color: p.mute, fontWeight: FontWeight.w600),
                columns: const [
                  DataColumn(label: Text('나라')),
                  DataColumn(label: Text('통화')),
                  DataColumn(label: Text('1,000원 =')),
                  DataColumn(label: Text('환율 출처')),
                  DataColumn(label: Text('리워드')),
                  DataColumn(label: Text('판매 가격')),
                  DataColumn(label: Text('정산 PG · 참고')),
                ],
                rows: [
                  for (final r in rows)
                    DataRow(cells: [
                      DataCell(Text(r['name'] as String, style: const TextStyle(fontWeight: FontWeight.w600))),
                      DataCell(Text(r['currency'] as String)),
                      DataCell(Text(r['currency'] == 'KRW' ? '1,000원' : _rate(r))),
                      DataCell(Text(r['currency'] == 'KRW' ? '—' : (r['source'] as String? ?? '—'))),
                      for (final k in ['reward', 'sale'])
                        DataCell(Switch(
                          key: Key('fx-${r['country']}-$k'),
                          value: r[k] == true,
                          onChanged: ok && r['blocked'] == null && r['country'] != 'KR' ? (v) => setState(() => r[k] = v) : null,
                        )),
                      DataCell(Column(mainAxisAlignment: MainAxisAlignment.center, crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Text(r['country'] == 'KR' ? 'PG 지급대행 (투자 뒤 계약)' : '나중', style: const TextStyle(fontSize: 13)),
                        if (r['blocked'] != null) Text(r['blocked'] as String, style: TextStyle(fontSize: 11, color: p.red)),
                        if (r['stale'] == true && r['fetched_at'] != null) Text('48시간 넘게 못 받음 → 원화로 보임', style: TextStyle(fontSize: 11, color: p.red)),
                      ])),
                    ]),
                ],
              ),
            ),
            const SizedBox(height: 12),
            Wrap(spacing: 12, crossAxisAlignment: WrapCrossAlignment.center, children: [
              OutlinedButton(key: const Key('fx-refresh'), onPressed: ok ? _refresh : null, child: const Text('환율 지금 받기')),
              Text(fx['exim_key'] == true ? '한국수출입은행 API 연결됨' : '수출입은행 키(AIP_EXIM_KEY)가 없어 보조 API만 써요', style: mute),
              if (fx['last_error'] != null) Text('마지막 실패: ${fx['last_error']}', style: TextStyle(fontSize: 12, color: p.red)),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(spacing: 16, runSpacing: 16, children: [
          SizedBox(
            width: 340,
            child: Section(
              title: '환율 받아오기',
              child: Text('한국수출입은행 환율 API(무료)로 하루 한 번 받아요. 없는 통화(몽골·네팔·필리핀 등)는 보조 환율 API로. '
                  '못 받으면 어제 값을 쓰고, 48시간 넘게 못 받으면 그 통화는 저절로 꺼지고 원화로 보여요.', style: mute),
            ),
          ),
          SizedBox(
            width: 340,
            child: Section(
              title: '환율 여유',
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                _pct('리워드 환산', rewardPct, 'fx-reward-pct', ok),
                _pct('해외 판매 가격', salePct, 'fx-sale-pct', ok),
                Text('환율이 하루 사이 움직여도 손해 보지 않게 두는 폭이에요. 리워드 −5~0%, 판매 0~10%.', style: mute),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 16),
        Section(
          title: '저장',
          child: Wrap(spacing: 12, runSpacing: 12, crossAxisAlignment: WrapCrossAlignment.end, children: [
            SizedBox(
              width: 420,
              child: TextField(
                key: const Key('fx-reason'),
                enabled: ok,
                controller: reason,
                decoration: const InputDecoration(labelText: '바꾸는 이유 (감사 로그)'),
              ),
            ),
            FilledButton(key: const Key('fx-save'), onPressed: ok ? _save : null, child: const Text('사유 쓰고 저장')),
          ]),
        ),
      ]),
    );
  }

  Widget _pct(String label, TextEditingController c, String key, bool ok) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Row(children: [
          SizedBox(width: 120, child: Text(label, style: const TextStyle(fontSize: 14))),
          SizedBox(
            width: 100,
            child: TextField(
              key: Key(key),
              enabled: ok,
              controller: c,
              textAlign: TextAlign.right,
              keyboardType: const TextInputType.numberWithOptions(decimal: true, signed: true),
              decoration: const InputDecoration(isDense: true, suffixText: '%'),
            ),
          ),
        ]),
      );
}
