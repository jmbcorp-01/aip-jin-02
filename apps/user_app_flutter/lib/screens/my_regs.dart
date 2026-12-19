import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'register.dart';
import 'rewards.dart' show rewardWon;

/// 내 등록: 찍어 올린 제품이 어디까지 왔는지 (찍음 → 확인 중 → 확정 → 리워드)
/// 홈 할 일 "확인 중인 등록"과 리워드 맨 위 한 줄에서 들어온다.
class MyRegsPage extends StatefulWidget {
  const MyRegsPage({super.key, this.filter});

  /// 처음 고를 칸: reviewing · needs_photo · approved · rejected (없으면 전체)
  final String? filter;

  static Future<void> open(BuildContext context, {String? filter}) {
    track.event('my_regs_open', {'filter': filter ?? 'all'});
    return Navigator.of(context).push(MaterialPageRoute(builder: (_) => MyRegsPage(filter: filter)));
  }

  /// 서버 상태 → 화면 칸
  static String group(String status) => switch (status) {
        'processing' || 'pending_review' => 'reviewing',
        'needs_photo' => 'needs_photo',
        'approved' => 'approved',
        _ => 'rejected',
      };

  @override
  State<MyRegsPage> createState() => _MyRegsPageState();
}

class _MyRegsPageState extends State<MyRegsPage> {
  late String? _filter = widget.filter;

  static const _groups = ['reviewing', 'needs_photo', 'approved', 'rejected'];

  String _label(String g) => switch (g) {
        'reviewing' => tr('확인 중'),
        'needs_photo' => tr('다시 찍어 주세요'),
        'approved' => tr('확정'),
        _ => tr('반려'),
      };

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final surface = Theme.of(context).colorScheme.surface;
    return Scaffold(
      appBar: AppBar(title: Text(tr('내 등록'))),
      body: Loaded(
        load: gateway.registrationList,
        builder: (context, d) {
          final regs = (d['registrations'] as List).cast<Json>();
          final counts = {for (final g in _groups) g: 0};
          for (final r in regs) {
            counts[MyRegsPage.group(r['status'] as String)] = counts[MyRegsPage.group(r['status'] as String)]! + 1;
          }
          final shown = _filter == null ? regs : regs.where((r) => MyRegsPage.group(r['status'] as String) == _filter).toList();
          final first = rewardWon(gateway.rewardAmount('first_registration'));

          Widget tile(String g) {
            final on = _filter == g;
            final red = g == 'needs_photo' && counts[g]! > 0;
            return Expanded(
              child: Pressable(
                key: Key('regs-tile-$g'),
                onTap: () => setState(() => _filter = on ? null : g),
                child: Semantics(
                  selected: on,
                  button: true,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 14),
                    decoration: BoxDecoration(
                      color: on ? nod.ink : surface,
                      borderRadius: BorderRadius.circular(NodRadius.field),
                      border: Border.all(color: on ? nod.ink : nod.line),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Text(_label(g), style: TextStyle(fontSize: 14, color: on ? surface : nod.mute)),
                      const SizedBox(height: 4),
                      Text('${counts[g]}',
                          style: TextStyle(
                            fontSize: 26,
                            fontWeight: NodType.bold,
                            fontFeatures: NodType.tabular,
                            color: red ? nod.red : (on ? surface : nod.ink),
                          )),
                    ]),
                  ),
                ),
              ),
            );
          }

          return ListView(
            padding: const EdgeInsets.fromLTRB(20, 4, 20, 40),
            children: [
              Row(children: [tile('reviewing'), const SizedBox(width: 10), tile('needs_photo')]),
              const SizedBox(height: 10),
              Row(children: [tile('approved'), const SizedBox(width: 10), tile('rejected')]),
              const SizedBox(height: 20),
              if (shown.isEmpty)
                Padding(
                  key: const Key('regs-empty'),
                  padding: const EdgeInsets.symmetric(vertical: 24),
                  child: Text(regs.isEmpty ? tr('아직 올린 제품이 없어요.') : tr('여기엔 없어요.'),
                      textAlign: TextAlign.center, style: TextStyle(fontSize: 15, color: nod.mute)),
                )
              else
                for (final r in shown) _RegCard(reg: r, first: first),
            ],
          );
        },
      ),
    );
  }
}

class _RegCard extends StatelessWidget {
  const _RegCard({required this.reg, required this.first});
  final Json reg;
  final String first;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final status = reg['status'] as String;
    final g = MyRegsPage.group(status);
    final title = (reg['extracted'] as Map?)?['title'] as String? ?? tr('확인 중인 제품');
    final at = DateTime.tryParse(reg['created_at'] as String? ?? '')?.toLocal();
    final reward = (reg['reward'] as Map?) ?? const {};
    final amount = ((reward['amount'] as Map?)?['amount'] as num?)?.toInt();
    // 0 찍음 · 1 확인 중 · 2 확정 · 3 리워드
    final step = switch (g) {
      'reviewing' => 1,
      'approved' => reward['status'] == 'granted' || reward['status'] == 'pending' ? 3 : 2,
      _ => 1,
    };
    final (String text, Color color) = switch (g) {
      'reviewing' => (tr('확인 중'), nod.ink),
      'needs_photo' => (tr('다시 찍어 주세요'), nod.red),
      'approved' => (tr('확정'), nod.ink),
      _ => (tr('반려'), nod.mute),
    };
    final String note = switch (g) {
      'reviewing' => tr('처음 올린 제품이면 +{0}', [first]),
      'needs_photo' => ((reg['requested_photos'] as List?) ?? const []).contains('front') ? tr('앞면 이름이 잘 안 보였어요') : tr('바코드가 잘 안 보였어요'),
      'approved' => amount != null && amount > 0
          ? (reward['status'] == 'granted' ? tr('리워드 +{0} 받았어요', [rewardWon(amount)]) : tr('리워드 +{0} 들어올 예정', [rewardWon(amount)]))
          : tr('이미 누가 올린 제품이라 리워드는 없어요'),
      _ => reg['rejection_reason'] == 'duplicate_photo' ? tr('이미 등록에 쓰인 사진이에요') : tr('제품 사진이 맞는지 확인해 주세요'),
    };
    final tap = g == 'needs_photo' || g == 'rejected'
        ? () => Navigator.of(context).push(MaterialPageRoute(
            builder: (_) => ResultPage(registration: reg, shot: Shot(fingerprint: 'regs-${reg['registration_id']}'))))
        : null;

    return NodCard(
      key: Key('reg-${reg['registration_id']}'),
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      onTap: tap,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontSize: 16, fontWeight: NodType.strong)),
              if (at != null)
                Padding(
                  padding: const EdgeInsets.only(top: 2),
                  child: Text(tr('{0}월 {1}일 찍음', [at.month, at.day]), style: TextStyle(fontSize: 13, color: nod.mute)),
                ),
            ]),
          ),
          const SizedBox(width: 12),
          Text(text, style: TextStyle(fontSize: 14, fontWeight: NodType.strong, color: color)),
        ]),
        if (g != 'rejected') ...[
          const SizedBox(height: 14),
          _Steps(step: step, warn: g == 'needs_photo'),
        ],
        const SizedBox(height: 10),
        Text(note, style: TextStyle(fontSize: 14, color: nod.mute)),
      ]),
    );
  }
}

/// 찍음 → 확인 중 → 확정 → 리워드
class _Steps extends StatelessWidget {
  const _Steps({required this.step, this.warn = false});
  final int step;
  final bool warn;

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    final names = [tr('찍음'), tr('확인 중'), tr('확정'), tr('리워드')];
    return Semantics(
      label: tr('{0}단계 중 {1}단계: {2}', [names.length, step + 1, names[step]]),
      excludeSemantics: true,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(children: [
          for (var i = 0; i < names.length; i++)
            Expanded(
              child: Container(
                height: 4,
                margin: EdgeInsets.only(right: i < names.length - 1 ? 4 : 0),
                decoration: BoxDecoration(
                  color: i > step ? nod.line : (warn && i == step ? nod.red : nod.ink),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
        ]),
        const SizedBox(height: 6),
        Row(children: [
          for (var i = 0; i < names.length; i++)
            Expanded(
              child: Text(names[i],
                  style: TextStyle(fontSize: 12, color: i == step ? (warn ? nod.red : nod.ink) : nod.mute, fontWeight: i == step ? NodType.strong : null)),
            ),
        ]),
      ]),
    );
  }
}
