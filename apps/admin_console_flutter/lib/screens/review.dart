import 'package:flutter/material.dart';

import '../api/admin_api.dart';
import '../ui/kit.dart';

/// 등록 검수: 바코드 DB에 없거나 분류 신뢰도가 낮거나 어뷰징 신호가 있는 등록을 승인·거절한다.
class ReviewPage extends StatefulWidget {
  const ReviewPage({super.key, required this.api});
  final AdminApi api;

  @override
  State<ReviewPage> createState() => _ReviewPageState();
}

class _ReviewPageState extends State<ReviewPage> {
  String? selected;

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Loaded(
      api: api,
      load: () => api.read('admin.review.list', {'status': 'pending_review'}),
      builder: (context, d) {
        final items = [for (final i in d['items'] as List) i as Json];
        if (items.isEmpty) return const EmptyState('검수할 등록이 없습니다.');
        final cur = items.firstWhere((i) => i['registration_id'] == selected, orElse: () => items.first);
        return Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            SizedBox(
              width: 340,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text('대기 ${items.length}건 (먼저 들어온 순)', style: const TextStyle(color: Palette.mute)),
                  const SizedBox(height: 8),
                  for (final i in items)
                    Card(
                      color: i == cur ? Palette.sunPale : null,
                      child: ListTile(
                        onTap: () => setState(() => selected = i['registration_id'] as String),
                        title: Text((i['extracted'] as Json?)?['title'] as String? ?? '이름 없음 · ${i['gtin'] ?? ''}'),
                        subtitle: Text('${(i['user'] as Json)['display']} · ${when(i['created_at'])}'),
                        trailing: i['source'] == 'seller'
                            ? Pill.mute('판매자 요청')
                            : (i['signals'] as List).isEmpty
                            ? null
                            : Pill.warn('신호 ${(i['signals'] as List).length}'),
                      ),
                    ),
                ],
              ),
            ),
            const VerticalDivider(width: 1),
            Expanded(
              child: ReviewDetail(key: ValueKey(cur['registration_id']), api: api, item: cur),
            ),
          ],
        );
      },
    );
  }
}

class ReviewDetail extends StatefulWidget {
  const ReviewDetail({super.key, required this.api, required this.item});
  final AdminApi api;
  final Json item;

  @override
  State<ReviewDetail> createState() => _ReviewDetailState();
}

class _ReviewDetailState extends State<ReviewDetail> {
  late final Json ex = (widget.item['extracted'] as Json?) ?? {};
  late final title = TextEditingController(text: ex['title'] as String? ?? '');
  late final brand = TextEditingController(text: ex['brand'] as String? ?? '');
  late final category = TextEditingController(text: (ex['category'] as Json?)?['internal'] as String? ?? '');
  final note = TextEditingController();
  String rejection = 'fraud_suspected';

  Future<void> _decide(bool approve) async {
    final api = widget.api;
    await runAction(context, () async {
      await api.write('admin.review.decide', {
        'registration_id': widget.item['registration_id'],
        'approve': approve,
        if (approve) ...{
          if (title.text.trim().isNotEmpty) 'title': title.text.trim(),
          'brand': brand.text.trim(),
          if (category.text.trim().isNotEmpty) 'category': category.text.trim(),
        } else
          'rejection_reason': rejection,
        if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
      });
    }, done: approve ? '승인했습니다' : '거절했습니다');
  }

  @override
  Widget build(BuildContext context) {
    final i = widget.item;
    final user = i['user'] as Json;
    final signals = [for (final s in i['signals'] as List) s as String];
    final conf = (ex['category'] as Json?)?['confidence'];
    return ListView(
      padding: const EdgeInsets.all(24),
      children: [
        Section(
          title: '등록 ${i['registration_id']}',
          trailing: Pill.status(i['status'] as String),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              KV('바코드(GTIN)', i['gtin']),
              KV('같은 GTIN 등록', '${i['same_gtin_registrations']}건'),
              KV('카탈로그', i['existing_product_id'] == null ? '없음 (승인하면 새 상품, 최초 등록 리워드)' : '이미 있음 ${i['existing_product_id']} (리워드 없음)'),
              KV('자동 분류', conf == null ? '없음 (바코드 DB에 없는 상품)' : '${(ex['category'] as Json)['internal']} · 신뢰도 $conf'),
              if (i['source'] == 'seller') const KV('출처', '판매자의 카탈로그 등록 요청 (보유자 수·리워드에 넣지 않음)'),
              KV('등록자', '${user['display']} (${user['user_id']}) · 기기 ${user['device_id'] ?? '-'}'),
              KV(
                '사진',
                Wrap(
                  spacing: 8,
                  runSpacing: 8,
                  children: [
                    for (final img in i['images'] as List)
                      Container(
                        width: 120,
                        height: 90,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(color: const Color(0xFFF1EEE4), borderRadius: BorderRadius.circular(8)),
                        child: Text(
                          '${img['kind']}\n${img['upload_ref']}',
                          textAlign: TextAlign.center,
                          style: const TextStyle(fontSize: 11),
                        ),
                      ),
                  ],
                ),
              ),
              if (signals.isNotEmpty) KV('어뷰징 신호', Wrap(spacing: 6, children: [for (final s in signals) Pill.warn(signalLabels[s] ?? s)])),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Section(
          title: '결정',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Text(
                '승인하면 카탈로그에 올라갑니다. 사실이 아닌 값은 고치세요. 카테고리 최상위는 beauty, household, health, appliance, electronics.',
                style: TextStyle(color: Palette.mute, fontSize: 13),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: title,
                decoration: const InputDecoration(labelText: '상품명'),
              ),
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: TextField(
                      controller: brand,
                      decoration: const InputDecoration(labelText: '브랜드'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: category,
                      decoration: const InputDecoration(labelText: '카테고리 경로 (예: beauty/skincare/cream)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              TextField(
                controller: note,
                decoration: const InputDecoration(labelText: '메모 (감사 로그)'),
              ),
              const SizedBox(height: 16),
              guarded(
                widget.api,
                'reviewer',
                (ok) => Row(
                  children: [
                    FilledButton.icon(onPressed: ok ? () => _decide(true) : null, icon: const Icon(Icons.check), label: const Text('승인')),
                    const SizedBox(width: 24),
                    SizedBox(
                      width: 180,
                      child: DropdownButtonFormField<String>(
                        isExpanded: true,
                        initialValue: rejection,
                        decoration: const InputDecoration(labelText: '거절 사유'),
                        items: [for (final e in rejectionLabels.entries) DropdownMenuItem(value: e.key, child: Text(e.value))],
                        onChanged: ok ? (v) => setState(() => rejection = v!) : null,
                      ),
                    ),
                    const SizedBox(width: 8),
                    OutlinedButton(onPressed: ok ? () => _decide(false) : null, child: const Text('거절')),
                  ],
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }
}
