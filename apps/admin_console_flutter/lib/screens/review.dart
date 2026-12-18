import 'package:nod_ui/nod_ui.dart';
import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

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
  List<Json> items = const [];
  final focus = FocusNode(debugLabel: 'review');
  final detailKeys = <String, GlobalKey<_ReviewDetailState>>{};
  String? curId;
  GlobalKey<_ReviewDetailState>? get detail => detailKeys[curId];

  @override
  void dispose() {
    focus.dispose();
    super.dispose();
  }

  void _move(int step) {
    if (items.isEmpty) return;
    final at = items.indexWhere((i) => i['registration_id'] == curId);
    final next = ((at < 0 ? 0 : at) + step).clamp(0, items.length - 1);
    setState(() => selected = items[next]['registration_id'] as String);
  }

  /// J/K 이동, A 승인, R 거절, E 어뷰징 사건으로 보내기. 입력 칸에 글을 쓰는 중에는 단축키를 쓰지 않는다.
  KeyEventResult _onKey(FocusNode _, KeyEvent e) {
    if (e is! KeyDownEvent) return KeyEventResult.ignored;
    final ctx = FocusManager.instance.primaryFocus?.context;
    if (ctx != null && (ctx.widget is EditableText || ctx.findAncestorWidgetOfExactType<EditableText>() != null)) {
      return KeyEventResult.ignored;
    }
    final k = e.logicalKey;
    if (k == LogicalKeyboardKey.keyJ || k == LogicalKeyboardKey.arrowDown) {
      _move(1);
    } else if (k == LogicalKeyboardKey.keyK || k == LogicalKeyboardKey.arrowUp) {
      _move(-1);
    } else if (k == LogicalKeyboardKey.keyA) {
      detail?.currentState?.decideByKey(true);
    } else if (k == LogicalKeyboardKey.keyR) {
      detail?.currentState?.decideByKey(false);
    } else if (k == LogicalKeyboardKey.keyE) {
      detail?.currentState?.flag();
    } else {
      return KeyEventResult.ignored;
    }
    return KeyEventResult.handled;
  }

  @override
  Widget build(BuildContext context) {
    final api = widget.api;
    return Focus(
      focusNode: focus,
      autofocus: true,
      onKeyEvent: _onKey,
      child: Loaded(
        api: api,
        load: () => api.read('admin.review.list', {'status': 'pending_review'}),
        builder: (context, d) {
          items = [for (final i in d['items'] as List) i as Json];
          if (items.isEmpty) return const EmptyState('검수할 등록이 없습니다.');
          final cur = items.firstWhere((i) => i['registration_id'] == selected, orElse: () => items.first);
          curId = cur['registration_id'] as String;
          final p = context.nod;
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              SizedBox(
                width: 380,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Container(
                      padding: const EdgeInsets.fromLTRB(16, 12, 16, 8),
                      child: Text('대기 ${items.length}건 (먼저 들어온 순)', style: TextStyle(color: p.mute, fontSize: 13)),
                    ),
                    _ReviewHeader(),
                    Expanded(
                      child: ListView.builder(
                        itemCount: items.length,
                        itemExtent: 52,
                        itemBuilder: (context, n) {
                          final i = items[n];
                          return _ReviewRow(
                            key: Key('review-row-${i['registration_id']}'),
                            item: i,
                            active: i == cur,
                            onTap: () {
                              setState(() => selected = i['registration_id'] as String);
                              focus.requestFocus();
                            },
                          );
                        },
                      ),
                    ),
                    Container(
                      key: const Key('review-keys'),
                      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                      decoration: BoxDecoration(
                        border: Border(top: BorderSide(color: p.line)),
                      ),
                      child: Text('J·K 이동   A 승인   R 거절   E 어뷰징 사건으로', style: TextStyle(color: p.mute, fontSize: 12)),
                    ),
                  ],
                ),
              ),
              VerticalDivider(width: 1, color: p.line),
              Expanded(
                child: ReviewDetail(
                  key: detailKeys.putIfAbsent(cur['registration_id'] as String, GlobalKey<_ReviewDetailState>.new),
                  api: api,
                  item: cur,
                  photoAi: d['photo_ai'] == true,
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class _ReviewHeader extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final st = TextStyle(color: p.mute, fontSize: 12);
    return Container(
      height: 30,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: p.fill,
        border: Border.symmetric(horizontal: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          Expanded(child: Text('상품 · 등록자', style: st)),
          SizedBox(width: 72, child: Text('신호', style: st)),
          SizedBox(
            width: 56,
            child: Text('대기', style: st, textAlign: TextAlign.right),
          ),
        ],
      ),
    );
  }
}

/// 대기 시간: 분·시간·일 단위로 짧게.
String waited(Object? ts) {
  final t = DateTime.tryParse('${ts ?? ''}');
  if (t == null) return '-';
  final m = DateTime.now().toUtc().difference(t.toUtc()).inMinutes;
  if (m < 60) return '${m < 0 ? 0 : m}분';
  if (m < 60 * 24) return '${m ~/ 60}시간';
  return '${m ~/ (60 * 24)}일';
}

class _ReviewRow extends StatelessWidget {
  const _ReviewRow({super.key, required this.item, required this.active, required this.onTap});
  final Json item;
  final bool active;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final i = item;
    final signals = i['signals'] as List;
    return InkWell(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        decoration: BoxDecoration(
          color: active ? p.fill : null,
          border: Border(
            left: BorderSide(color: active ? p.ink : Colors.transparent, width: 2),
            bottom: BorderSide(color: p.line),
          ),
        ),
        child: Row(
          children: [
            Expanded(
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    (i['extracted'] as Json?)?['title'] as String? ?? '이름 없음 · ${i['gtin'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13),
                  ),
                  Text(
                    '${(i['user'] as Json)['display']} · ${i['gtin'] ?? ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(color: p.mute, fontSize: 12),
                  ),
                ],
              ),
            ),
            SizedBox(
              width: 72,
              child: i['source'] == 'seller'
                  ? Text('판매자', style: TextStyle(color: p.mute, fontSize: 12))
                  : signals.isEmpty
                  ? Text('-', style: TextStyle(color: p.faint, fontSize: 12))
                  : Text('신호 ${signals.length}', style: TextStyle(color: p.red, fontSize: 12)),
            ),
            SizedBox(
              width: 56,
              child: Text(
                waited(i['created_at']),
                textAlign: TextAlign.right,
                style: const TextStyle(fontSize: 12, fontFeatures: [FontFeature.tabularFigures()]),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class ReviewDetail extends StatefulWidget {
  const ReviewDetail({super.key, required this.api, required this.item, this.photoAi = false});
  final AdminApi api;
  final Json item;

  /// 서버 사진 AI가 켜져 있으면, 빈 칸인 등록은 열 때 사진을 다시 읽어 채운다 (AI를 켜기 전에 올라온 등록)
  final bool photoAi;

  @override
  State<ReviewDetail> createState() => _ReviewDetailState();
}

class _ReviewDetailState extends State<ReviewDetail> {
  late Json item = widget.item;
  Json get ex => (item['extracted'] as Json?) ?? const {};
  late final title = TextEditingController(text: ex['title'] as String? ?? '');
  late final brand = TextEditingController(text: ex['brand'] as String? ?? '');
  late final maker = TextEditingController(text: ex['manufacturer'] as String? ?? '');
  late final category = TextEditingController(text: (ex['category'] as Json?)?['internal'] as String? ?? '');
  late final categoryNames = TextEditingController(text: _names(item));
  final note = TextEditingController();

  /// 사진 AI 다시 읽기: null 아직, true 읽는 중
  bool reading = false;
  String? aiNote;

  static String _names(Json i) => [for (final n in (i['category_names'] as List? ?? const [])) n as String].join(' > ');

  @override
  void initState() {
    super.initState();
    if (widget.photoAi && (ex['title'] as String? ?? '').isEmpty && item['status'] == 'pending_review') {
      WidgetsBinding.instance.addPostFrameCallback((_) => recognize());
    }
  }

  /// 사진을 다시 읽어 빈 칸을 채운다. 검수자가 이미 쓴 칸은 건드리지 않는다.
  Future<void> recognize() async {
    if (reading) return;
    setState(() => reading = true);
    try {
      final r = await widget.api.read('admin.review.recognize', {'registration_id': item['registration_id']});
      if (!mounted) return;
      final filled = r['filled'] == true;
      setState(() {
        item = r['item'] as Json;
        void fill(TextEditingController c, String? v) {
          if (c.text.trim().isEmpty && (v ?? '').isNotEmpty) c.text = v!;
        }
        fill(title, ex['title'] as String?);
        fill(brand, ex['brand'] as String?);
        fill(maker, ex['manufacturer'] as String?);
        fill(category, (ex['category'] as Json?)?['internal'] as String?);
        fill(categoryNames, _names(item));
        aiNote = filled ? '사진 AI가 채웠습니다. 맞는지 보고 승인하세요.' : '사진에서 읽지 못했습니다. 직접 채워 주세요.';
      });
    } catch (e) {
      if (mounted) setState(() => aiNote = '사진 AI를 부르지 못했습니다 ($e)');
    } finally {
      if (mounted) setState(() => reading = false);
    }
  }
  /// 바코드 없는 등록이 이미 있는 상품이면 그 상품 ID (상품 조회 화면에서 찾음). 넣으면 그 상품으로 확정, 리워드 없음
  final linkTo = TextEditingController();
  /// 이름이 비슷한 상품이 있어도 다른 제품이 맞다고 검수자가 확인함 (서버 confirm_new)
  bool confirmNew = false;
  String rejection = 'fraud_suspected';

  /// 키보드 단축키에서 부른다. 권한이 없으면 아무것도 하지 않는다.
  void decideByKey(bool approve) {
    if (widget.api.can('reviewer')) _decide(approve);
  }

  /// 어뷰징이 의심되면 사건으로 보낸다. 등록은 검수 대기로 남고, 리워드 어뷰징 화면에서 같은 기기 계정과 함께 본다.
  Future<void> flag() async {
    final api = widget.api;
    if (!api.can('reviewer') || widget.item['source'] == 'seller') return;
    if ((widget.item['signals'] as List).contains('operator_flag')) return;
    final why = await askReason(context, title: '어뷰징 사건으로 보내기', hint: '무엇이 의심스러운지 (감사 로그에 남습니다)', action: '보내기');
    if (why == null || !mounted) return;
    await runAction(context, () async {
      await api.write('admin.review.flag', {'registration_id': widget.item['registration_id'], 'reason': why});
    }, done: '어뷰징 사건으로 보냈습니다. 리워드 어뷰징 화면에서 이어서 처리하세요.');
  }

  Future<void> _decide(bool approve) async {
    final api = widget.api;
    await runAction(context, () async {
      await api.write('admin.review.decide', {
        'registration_id': widget.item['registration_id'],
        'approve': approve,
        if (approve && linkTo.text.trim().isNotEmpty)
          'product_id': linkTo.text.trim()
        else if (approve) ...{
          if (confirmNew) 'confirm_new': true,
          if (title.text.trim().isNotEmpty) 'title': title.text.trim(),
          'brand': brand.text.trim(),
          'manufacturer': maker.text.trim(),
          if (category.text.trim().isNotEmpty) 'category': category.text.trim(),
          if (categoryNames.text.trim().isNotEmpty)
            'category_names': [for (final n in categoryNames.text.split('>')) if (n.trim().isNotEmpty) n.trim()],
        } else
          'rejection_reason': rejection,
        if (note.text.trim().isNotEmpty) 'note': note.text.trim(),
      });
    }, done: approve ? '승인했습니다' : '거절했습니다');
  }

  @override
  Widget build(BuildContext context) {
    final i = item;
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
              KV('바코드(GTIN)', i['gtin'] ?? '없음 · 박스 없는 제품 (앞면 사진으로 확인)'),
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
                      _Photo(api: widget.api, kind: img['kind'] as String, uploadRef: img['upload_ref'] as String),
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
              Text(
                i['photo_ai'] != null || aiNote != null
                    ? '사진 AI가 읽은 값으로 채워 두었습니다. 틀린 것만 고치고 승인하세요. 분류 목록에 없는 경로는 승인할 때 새로 만들어집니다.'
                    : '승인하면 카탈로그에 올라갑니다. 분류 목록에 없는 경로는 승인할 때 새로 만들어집니다 (영문 소문자 1~3단계, 예: food/sauce/syrup).',
                style: TextStyle(color: context.nod.mute, fontSize: 13),
              ),
              if (reading || aiNote != null || (widget.photoAi && i['photo_ai'] == null)) ...[
                const SizedBox(height: 8),
                Row(
                  children: [
                    if (reading) ...[
                      const SizedBox(width: 14, height: 14, child: CircularProgressIndicator(strokeWidth: 2)),
                      const SizedBox(width: 8),
                      Text('사진 AI가 읽는 중…', style: TextStyle(color: context.nod.mute, fontSize: 13)),
                    ] else ...[
                      if (aiNote != null) Flexible(child: Text(aiNote!, style: TextStyle(color: context.nod.mute, fontSize: 13))),
                      const SizedBox(width: 8),
                      TextButton(onPressed: recognize, child: const Text('사진 AI로 다시 읽기')),
                    ],
                  ],
                ),
              ],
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
                      controller: maker,
                      decoration: const InputDecoration(labelText: '제조사 (포장 표기, 확인 전)'),
                    ),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: TextField(
                      controller: category,
                      decoration: const InputDecoration(labelText: '분류 경로 (예: food/sauce/syrup)'),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: TextField(
                      controller: categoryNames,
                      decoration: InputDecoration(
                        labelText: '분류 이름 (예: 식품 > 소스 > 시럽)',
                        helperText: i['category_new'] == true ? '새 분류 · 승인하면 분류 목록에 추가됩니다' : null,
                      ),
                    ),
                  ),
                ],
              ),
              if (i['gtin'] == null && (i['similar_products'] as List?)?.isNotEmpty == true) ...[
                const SizedBox(height: 12),
                _SimilarProducts(
                  items: [for (final c in i['similar_products'] as List) c as Json],
                  linked: linkTo.text.trim(),
                  confirmNew: confirmNew,
                  onLink: (id) => setState(() {
                    linkTo.text = id;
                    confirmNew = false;
                  }),
                  onConfirmNew: (v) => setState(() {
                    confirmNew = v;
                    if (v) linkTo.clear();
                  }),
                ),
              ],
              if (i['gtin'] == null) ...[
                const SizedBox(height: 8),
                TextField(
                  controller: linkTo,
                  decoration: const InputDecoration(
                    labelText: '이미 있는 상품이면 상품 ID (prd_…) · 비우면 위 값으로 새 상품',
                    helperText: '상품 조회 화면에서 브랜드·이름으로 찾으세요. 기존 상품에 연결하면 리워드는 없습니다.',
                  ),
                ),
              ],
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
                    const SizedBox(width: 24),
                    if (i['source'] != 'seller')
                      TextButton(
                        onPressed: ok && !signals.contains('operator_flag') ? flag : null,
                        child: Text(signals.contains('operator_flag') ? '어뷰징 사건으로 보냄' : '어뷰징 사건으로 보내기'),
                      ),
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

/// 검수 사진 한 장: 서버에서 원본을 받아 보여 준다. 누르면 크게.
class _Photo extends StatefulWidget {
  const _Photo({required this.api, required this.kind, required this.uploadRef});
  final AdminApi api;
  final String kind;
  final String uploadRef;

  @override
  State<_Photo> createState() => _PhotoState();
}

class _PhotoState extends State<_Photo> {
  late final Future<Uint8List?> _bytes = widget.api.backend.photo(widget.uploadRef); // 한 번만 받는다

  @override
  Widget build(BuildContext context) {
    final kind = widget.kind, uploadRef = widget.uploadRef;
    final label = {'front': '앞면', 'barcode': '바코드', 'label': '라벨', 'other': '기타'}[kind] ?? kind;
    return FutureBuilder<Uint8List?>(
      future: _bytes,
      builder: (context, snap) {
        final bytes = snap.data;
        final box = Container(
          width: bytes == null ? 120 : 180,
          height: bytes == null ? 90 : 180,
          alignment: Alignment.center,
          decoration: BoxDecoration(color: context.nod.fill),
          child: bytes == null
              ? Text(
                  snap.connectionState == ConnectionState.waiting ? '불러오는 중' : '$label\n$uploadRef\n(사진 없음)',
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 11),
                )
              : Image.memory(bytes, fit: BoxFit.contain),
        );
        if (bytes == null) return box;
        return Tooltip(
          message: '$label · 눌러서 크게',
          child: InkWell(
            onTap: () => showDialog<void>(
              context: context,
              builder: (_) => Dialog(child: InteractiveViewer(child: Image.memory(bytes))),
            ),
            child: box,
          ),
        );
      },
    );
  }
}


/// 바코드 없는 등록과 이름이 비슷한 승인 상품. 같은 제품이면 그 상품으로 연결(리워드 없음),
/// 등록자 본인이 이미 올린 상품이면 서버가 새 상품 승인을 막는다.
class _SimilarProducts extends StatelessWidget {
  const _SimilarProducts({required this.items, required this.linked, required this.confirmNew, required this.onLink, required this.onConfirmNew});
  final List<Json> items;
  final String linked;
  final bool confirmNew;
  final ValueChanged<String> onLink;
  final ValueChanged<bool> onConfirmNew;

  @override
  Widget build(BuildContext context) {
    final mine = items.any((c) => c['mine'] == true);
    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(border: Border.all(color: context.nod.line), borderRadius: BorderRadius.circular(12)),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text('이름이 비슷한 상품이 있어요', style: const TextStyle(fontWeight: FontWeight.w700)),
          const SizedBox(height: 4),
          Text(
            mine
                ? '등록자가 이미 올린 상품이 있습니다. 같은 제품이면 그 상품으로 연결하거나 중복으로 거절하세요. 새 상품으로는 승인되지 않습니다.'
                : '같은 제품이면 그 상품으로 연결하세요 (최초 등록 리워드 없음). 다른 제품이 맞으면 아래에서 확인하고 승인하세요.',
            style: TextStyle(color: context.nod.mute, fontSize: 13),
          ),
          const SizedBox(height: 8),
          for (final c in items)
            Padding(
              key: ValueKey('similar-${c['product_id']}'),
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  Expanded(
                    child: Text(
                      '${c['brand'] ?? ''} ${c['title']}'.trim(),
                      overflow: TextOverflow.ellipsis,
                    ),
                  ),
                  const SizedBox(width: 8),
                  Text('${((c['score'] as num) * 100).round()}%', style: TextStyle(color: context.nod.mute, fontSize: 12)),
                  const SizedBox(width: 8),
                  if (c['mine'] == true) ...[Pill.warn('등록자가 이미 등록'), const SizedBox(width: 8)],
                  linked == c['product_id']
                      ? Pill.ok('연결함')
                      : OutlinedButton(onPressed: () => onLink(c['product_id'] as String), child: const Text('이 상품과 같아요')),
                ],
              ),
            ),
          if (!mine)
            CheckboxListTile(
              key: const ValueKey('confirm-new'),
              contentPadding: EdgeInsets.zero,
              controlAffinity: ListTileControlAffinity.leading,
              value: confirmNew,
              onChanged: (v) => onConfirmNew(v ?? false),
              title: const Text('다른 제품이 맞아요 (새 상품으로 승인, 최초 등록 리워드)'),
            ),
        ],
      ),
    );
  }
}
