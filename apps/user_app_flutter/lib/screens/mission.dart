import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';

/// 미션·레벨과 사용기 (서버 aip_demo/missions.py, 2026-12-18 사용자 결정).
/// 등록 20개를 채우면 "사용기 1개 = 연구 감사 리워드 500원 + 등록 칸 5개", 20개를 다 쓰면 100칸.

int _int(Object? v) => (v as num?)?.toInt() ?? 0;

/// 레벨 카드: 지금 레벨, 사용기 진행, 등록 칸, 사용기 쓰기 버튼
class MissionCard extends StatelessWidget {
  const MissionCard({super.key, required this.mission, this.margin = const EdgeInsets.fromLTRB(20, 12, 20, 0)});
  final Json mission;
  final EdgeInsets margin;

  @override
  Widget build(BuildContext context) {
    final m = mission;
    final nod = context.nod;
    final level = _int(m['level']);
    final done = _int(m['reviews_done']);
    final need = _int(m['reviews_needed']);
    final left = _int(m['to_write_count']);
    final amount = _int((m['review_amount'] as Map?)?['amount']);
    final per = _int(m['slots_per_review']);
    return NodCard(
      key: const Key('mission-card'),
      margin: margin,
      padding: const EdgeInsets.fromLTRB(22, 20, 22, 20),
      onTap: level >= 2 ? () => openReviews(context) : null,
      child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(color: nod.ink, borderRadius: BorderRadius.circular(6)),
            child: Text('Lv.$level', style: TextStyle(fontSize: 12, fontWeight: NodType.bold, color: Theme.of(context).colorScheme.surface)),
          ),
          const SizedBox(width: 8),
          Expanded(child: Text('${m['level_name']}', style: const TextStyle(fontSize: 17, fontWeight: NodType.bold))),
          Text.rich(
            TextSpan(children: [
              TextSpan(text: tr('등록 칸 '), style: TextStyle(color: nod.mute)),
              TextSpan(text: '${_int(m['used'])}', style: const TextStyle(fontWeight: NodType.bold)),
              TextSpan(text: '/${_int(m['slots'])}', style: TextStyle(color: nod.mute)),
            ]),
            key: const Key('mission-slots'),
            style: const TextStyle(fontSize: 14, fontFeatures: NodType.tabular),
          ),
        ]),
        const SizedBox(height: 14),
        if (level == 1) ...[
          StepBar(done: _int(m['approved']).clamp(0, _int(m['base_slots'])), total: _int(m['base_slots']).clamp(1, 40)),
          const SizedBox(height: 10),
          Text(kw(tr('처음 {0}개가 확인되면 사용기 미션이 열려요. 사용기 1개마다 등록 칸이 늘어나요.', [m['base_slots']])),
              style: TextStyle(fontSize: 14, color: nod.mute, height: 1.45)),
        ] else if (level == 2) ...[
          Row(children: [
            Expanded(child: Text(tr('사용기 {0}/{1}', [done, need]), style: const TextStyle(fontSize: 14, fontWeight: NodType.strong, fontFeatures: NodType.tabular))),
            Text(tr('다 쓰면 등록 칸 {0}개', [m['level3_slots']]), style: TextStyle(fontSize: 13, color: nod.mute)),
          ]),
          const SizedBox(height: 8),
          StepBar(done: done, total: need.clamp(1, 40), on: nod.red),
          const SizedBox(height: 14),
          FilledButton(
            key: const Key('mission-write'),
            onPressed: left > 0 ? () => openReviews(context) : null,
            child: Text(left > 0 ? tr('사용기 쓰기 · +{0} · 칸 +{1}', [won(amount), per]) : tr('확인 중인 사용기를 기다려요')),
          ),
        ] else ...[
          Text(kw(tr('사용기 {0}개를 모두 써서 등록 칸 {1}개가 열렸어요. 고마워요, 우리 집 연구원!', [need, m['level3_slots']])),
              style: TextStyle(fontSize: 14, color: nod.mute, height: 1.45)),
          if (left > 0) ...[
            const SizedBox(height: 12),
            OutlinedButton(onPressed: () => openReviews(context), child: Text(tr('다른 제품 사용기 쓰기 ({0})', [left]))),
          ],
        ],
      ]),
    );
  }
}

void openReviews(BuildContext context) =>
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrackScreen('reviews', child: ReviewListPage())));

/// 등록 칸이 다 찼을 때: 사진을 찍기 전에 사용기로 칸을 여는 길을 보여 준다
Future<void> showSlotsFull(BuildContext context, Json m) {
  track.event('mission_slots_full', {'level': m['level']});
  final level = _int(m['level']);
  return showModalBottomSheet<void>(
    context: context,
    showDragHandle: true,
    builder: (sheet) => SafeArea(
      child: Padding(
        key: const Key('slots-full'),
        padding: const EdgeInsets.fromLTRB(24, 0, 24, 20),
        child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Center(child: Jelly(JellyPose.hello, size: 110)),
          const SizedBox(height: 8),
          Text(tr('등록 칸 {0}개가 다 찼어요', [m['slots']]), textAlign: TextAlign.center, style: Theme.of(context).textTheme.titleLarge),
          const SizedBox(height: 8),
          Text(
            kw(level == 2
                ? tr('이미 찍은 제품 이야기를 들려주세요. 사용기 1개마다 {0}과 등록 칸 {1}개를 드려요.', [won(_int((m['review_amount'] as Map?)?['amount'])), m['slots_per_review']])
                : level == 1
                    ? tr('확인 중인 등록이 끝나면 사용기로 칸을 더 열 수 있어요.')
                    : tr('더 열리는 미션은 곧 알려 드릴게요.')),
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 15, color: context.nod.mute, height: 1.5),
          ),
          const SizedBox(height: 20),
          if (level == 2)
            FilledButton(
              key: const Key('slots-full-write'),
              onPressed: () {
                Navigator.of(sheet).pop();
                openReviews(context);
              },
              child: Text(tr('사용기 쓰러 가기')),
            )
          else
            FilledButton(onPressed: () => Navigator.of(sheet).pop(), child: Text(tr('확인'))),
        ]),
      ),
    ),
  );
}

/// 사용기 쓸 제품 목록 + 쓴 사용기
class ReviewListPage extends StatelessWidget {
  const ReviewListPage({super.key});

  static Future<Json> _load() async {
    final r = await Future.wait([gateway.reviewList(), gateway.registrationList()]);
    final titles = <String, String>{
      for (final reg in (r[1]['registrations'] as List).cast<Json>())
        if (reg['product_id'] != null) reg['product_id'] as String: (reg['extracted']?['title'] as String?) ?? tr('제품'),
    };
    return {...r[0], 'titles': titles};
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: Text(tr('사용기 쓰기'))),
      body: Loaded(
        load: _load,
        builder: (context, d) {
          final m = (d['mission'] as Json?) ?? const {};
          final titles = d['titles'] as Map<String, String>;
          final todo = ((m['to_write'] as List?) ?? const []).cast<String>();
          final written = (d['items'] as List).cast<Json>();
          final amount = _int((m['review_amount'] as Map?)?['amount']);
          final per = _int(m['slots_per_review']);
          return ListView(
            key: const Key('review-list'),
            padding: const EdgeInsets.only(bottom: 40),
            children: [
              if (m['enabled'] == true) MissionCard(mission: m, margin: const EdgeInsets.fromLTRB(20, 8, 20, 0)),
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 16, 20, 0),
                child: Text(
                  kw(tr('쓰고 있는 제품을 왜 골랐는지, 무엇이 아쉬운지 알려 주세요. 제품을 만드는 회사와 AI 비서가 더 좋은 제품과 추천을 만드는 데 써요. 이름은 함께 가지 않아요.')),
                  style: TextStyle(fontSize: 14, color: context.nod.mute, height: 1.5),
                ),
              ),
              SectionTitle(tr('쓸 제품'), count: todo.length),
              if (todo.isEmpty)
                Padding(
                  padding: const EdgeInsets.fromLTRB(20, 0, 20, 0),
                  child: Text(tr('지금 쓸 제품이 없어요.'), style: TextStyle(color: context.nod.mute)),
                )
              else
                ListGroup(children: [
                  for (final pid in todo)
                    GroupRow(
                      key: Key('review-todo-$pid'),
                      title: titles[pid] ?? tr('제품'),
                      sub: amount > 0 ? '+${won(amount)}${per > 0 ? tr(' · 등록 칸 +{0}', [per]) : ''}' : tr('연구에 보태기'),
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                          builder: (_) => ReviewWritePage(
                                productId: pid,
                                title: titles[pid] ?? tr('제품'),
                                why: ((d['tags'] as Map)['why'] as List).cast<String>(),
                                lacking: ((d['tags'] as Map)['lacking'] as List).cast<String>(),
                                minChars: _int(d['min_chars']).clamp(1, 100),
                              ))),
                    ),
                ]),
              if (written.isNotEmpty) ...[
                SectionTitle(tr('쓴 사용기')),
                ListGroup(children: [
                  for (final v in written)
                    GroupRow(
                      title: (v['product_title'] as String?) ?? titles[v['product_id']] ?? tr('제품'),
                      sub: switch (v['status']) {
                        'pending_review' => tr('한 번 더 살펴보는 중'),
                        'rejected' => tr('반려됨'),
                        _ => (v['reward'] as Map?)?['status'] == 'pending' ? tr('리워드 확인 중') : tr('고마워요'),
                      },
                    ),
                ]),
              ],
            ],
          );
        },
      ),
    );
  }
}

/// 사용기 4단계: 왜 골랐어요 → 아쉬운 점 → 바뀌면 좋겠어요 → 또 살 거예요
class ReviewWritePage extends StatefulWidget {
  const ReviewWritePage({super.key, required this.productId, required this.title, required this.why, required this.lacking, this.minChars = 10});
  final String productId;
  final String title;
  final List<String> why;
  final List<String> lacking;
  final int minChars;
  @override
  State<ReviewWritePage> createState() => _ReviewWritePageState();
}

class _ReviewWritePageState extends State<ReviewWritePage> {
  int step = 0;
  final whyTags = <String>{};
  final lackTags = <String>{};
  final whyText = TextEditingController();
  final lackText = TextEditingController();
  final wishText = TextEditingController();
  String? rebuy;
  String? cycle;
  bool busy = false;
  late final String key = newIdempotencyKey();

  @override
  void dispose() {
    whyText.dispose();
    lackText.dispose();
    wishText.dispose();
    super.dispose();
  }

  int _len(TextEditingController c) => c.text.replaceAll(RegExp(r'\s'), '').length;

  bool get _ok => switch (step) {
        0 => whyTags.isNotEmpty && _len(whyText) >= widget.minChars,
        1 => lackTags.isNotEmpty && _len(lackText) >= widget.minChars,
        2 => _len(wishText) >= widget.minChars,
        _ => rebuy != null,
      };

  Future<void> _submit() async {
    setState(() => busy = true);
    try {
      final r = await gateway.reviewCreate(productId: widget.productId, idempotencyKey: key, answers: {
        'why_tags': whyTags.toList(), 'why': whyText.text.trim(),
        'lacking_tags': lackTags.toList(), 'lacking': lackText.text.trim(),
        'wish': wishText.text.trim(), 'rebuy': rebuy, 'cycle': cycle,
      });
      track.event('review_submit', {'status': (r['review'] as Json)['status']});
      if (!mounted) return;
      await Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => _ReviewDone(result: r)));
    } on RpcError catch (e) {
      track.event('review_submit', {'status': 'error', 'reason': e.reason});
      if (!mounted) return;
      showError(context, e);
      if (e.reason == 'REVIEW_TOO_WEAK' || e.reason == 'INVALID_REQUEST') setState(() => step = 0);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Widget _chips(List<String> all, Set<String> picked) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final t in all)
          FilterChip(
            key: Key('chip-$t'),
            label: Text(t),
            selected: picked.contains(t),
            showCheckmark: false,
            onSelected: (v) => setState(() => v ? picked.add(t) : picked.remove(t)),
          ),
      ]);

  Widget _field(TextEditingController c, String hint, String k) => TextField(
        key: Key(k),
        controller: c,
        maxLength: 300,
        minLines: 2,
        maxLines: 4,
        onChanged: (_) => setState(() {}),
        decoration: InputDecoration(hintText: hint, helperText: tr('{0}자 이상 · 지금 {1}자', [widget.minChars, _len(c)])),
      );

  Widget _choices(Map<String, String> all, String? cur, ValueChanged<String> pick, String k) => Wrap(spacing: 8, runSpacing: 8, children: [
        for (final e in all.entries)
          ChoiceChip(key: Key('$k-${e.key}'), label: Text(e.value), selected: cur == e.key, showCheckmark: false, onSelected: (_) => setState(() => pick(e.key))),
      ]);

  @override
  Widget build(BuildContext context) {
    final (title, sub, body) = switch (step) {
      0 => (tr('왜 이 제품을 골랐어요?'), widget.title, ListView(children: [
            _chips(widget.why, whyTags),
            const SizedBox(height: 16),
            _field(whyText, tr('예: 아이 피부에 순해서 3년째 써요'), 'review-why'),
          ])),
      1 => (tr('아쉬운 점은요?'), widget.title, ListView(children: [
            _chips(widget.lacking, lackTags),
            const SizedBox(height: 16),
            _field(lackText, tr('예: 한 통이 2주면 떨어져요'), 'review-lacking'),
          ])),
      2 => (tr('이렇게 바뀌면 좋겠어요'), tr('만드는 회사에 바로 전해져요'), ListView(children: [
            _field(wishText, tr('예: 리필 파우치가 1리터로 나오면 좋겠어요'), 'review-wish'),
          ])),
      _ => (tr('다 쓰면 또 살 거예요?'), widget.title, ListView(children: [
            _choices({'yes': tr('또 살래요'), 'no': tr('안 살래요'), 'unknown': tr('모르겠어요')}, rebuy, (v) => rebuy = v, 'rebuy'),
            const SizedBox(height: 24),
            Text(tr('얼마나 자주 사요?'), style: TextStyle(fontSize: 15, color: context.nod.mute)),
            const SizedBox(height: 10),
            _choices({'2w': tr('2주'), '1m': tr('한 달'), '3m': tr('석 달'), 'sometimes': tr('가끔')}, cycle, (v) => cycle = v, 'cycle'),
          ])),
    };
    return PopScope(
      canPop: step == 0,
      onPopInvokedWithResult: (did, _) {
        if (!did) setState(() => step--);
      },
      child: StepPage(
        key: Key('review-step-$step'),
        title: title,
        subtitle: sub,
        step: '${step + 1}/4',
        primaryLabel: step < 3 ? tr('다음') : (busy ? tr('보내는 중') : tr('보내기')),
        onPrimary: !_ok || busy ? null : (step < 3 ? () => setState(() => step++) : _submit),
        child: body,
      ),
    );
  }
}

class _ReviewDone extends StatelessWidget {
  const _ReviewDone({required this.result});
  final Json result;
  @override
  Widget build(BuildContext context) {
    final v = result['review'] as Json;
    final ok = v['status'] == 'approved';
    final m = result['mission'] as Json;
    final more = _int(m['to_write_count']) > 0;
    return StepPage(
      key: const Key('review-done'),
      title: ok ? tr('고마워요!') : tr('잘 받았어요'),
      showBack: false,
      primaryLabel: more ? tr('다음 사용기 쓰기') : tr('확인'),
      onPrimary: () => Navigator.of(context).pop(),
      secondaryLabel: more ? tr('나중에 할게요') : null,
      onSecondary: () => Navigator.of(context).popUntil((r) => r.isFirst),
      child: BigMessage(
        jelly: ok ? JellyPose.reward : JellyPose.think,
        lines: [
          (result['message'] as String?) ?? '',
          if (ok && m['level'] == 2) tr('등록 칸 {0}/{1} · 사용기 {2}/{3}', [m['used'], m['slots'], m['reviews_done'], m['reviews_needed']]),
        ],
      ),
    );
  }
}
