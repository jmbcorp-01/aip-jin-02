part of 'register.dart';

/// 이어서 찍은 제품 하나. 찍는 즉시 서버에 등록하고 결과를 채운다.
class ShotItem {
  ShotItem(this.shot, this.intent);
  final Shot shot;
  String intent; // yes, no (등록 뒤에도 정리 화면에서 바꿀 수 있음)
  Json? reg;
  RpcError? error;
  bool busy = true;

  /// 지금 이 제품을 보여 주는 화면에 알림 (찍는 화면 → 정리 화면으로 넘어감)
  VoidCallback? onChange;

  String get title => (reg?['extracted']?['title'] as String?) ?? shot.sample?.name ?? '찍은 제품';
  String? get status => reg?['status'] as String?;
}

/// 제품 하나의 상태 문구. red면 사용자가 할 일이 있음
(String, bool) shotStatus(ShotItem it) {
  if (it.busy) return ('확인하는 중', false);
  final e = it.error;
  if (e != null) return (e.reason == 'ALREADY_REGISTERED' ? '이미 등록한 제품' : e.message, true);
  final r = it.reg!;
  return switch (r['status']) {
    'approved' when r['is_first_registrant'] == true => ('처음 등록 +${won(gateway.rewardAmount('first_registration'))} · 아무도 안 올린 제품', false),
    'approved' => ('등록됨 · 다른 분이 먼저 등록', false),
    'pending_review' => ('확인 중 · 승인되면 알려 드려요', false),
    'needs_photo' => ('바코드 필요 · 바코드가 보이게 한 장 더', true),
    _ => (r['rejection_reason'] == 'duplicate_photo' ? '이미 쓰인 사진이라 등록 못 함' : '등록 못 함 · 제품 사진인지 확인', true),
  };
}

Future<void> _register(ShotItem it) async {
  final sw = Stopwatch()..start();
  final hasBarcode = (it.shot.barcode ?? it.shot.sample?.frontBarcode) != null;
  track.event('registration_submit', {'photos': 1, 'has_barcode': hasBarcode, 'intent': it.intent});
  try {
    it.reg =
        (await gateway.registrationCreate(
              images: [PhotoInput(kind: 'front', fingerprint: it.shot.fingerprint, bytes: it.shot.bytes)],
              barcode: it.shot.barcode ?? it.shot.sample?.frontBarcode, // 앞면에서 읽힌 바코드 (온디바이스)
              repurchaseIntent: it.intent,
              idempotencyKey: newIdempotencyKey(),
            ))['registration']
            as Json;
  } on RpcError catch (e) {
    it.error = e;
  }
  final st = it.reg?['status'] as String?;
  track.event('registration_result', {
    'status': it.error != null ? 'error' : (st ?? 'processing'),
    if (it.error != null) 'reason': it.error!.reason,
    if (it.reg?['rejection_reason'] != null) 'reason': it.reg!['rejection_reason'],
    'ms': sw.elapsedMilliseconds,
    'first': it.reg?['is_first_registrant'] == true,
  });
  it.busy = false;
  it.onChange?.call();
}

/// 바코드 사진을 더 받아 등록을 이어 감. 샘플은 샘플 바코드 사진을 씀
Future<void> _addBarcode(BuildContext context, ShotItem it, VoidCallback changed) async {
  String? gtin = it.shot.sample?.barcodePhoto;
  if (gtin == null) {
    gtin = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => BarcodeScanPage(manualEntry: () => const BarcodeNumberPage())));
    if (gtin == null || !context.mounted) return;
    track.event('barcode_read', {'ok': true, 'method': 'camera_live'});
  }
  final r = await run(
    context,
    () => gateway.registrationAddPhotos(
      registrationId: it.reg!['registration_id'] as String,
      images: [PhotoInput(kind: 'barcode', fingerprint: 'scan-$gtin-${DateTime.now().microsecondsSinceEpoch}')],
      barcode: gtin,
      idempotencyKey: newIdempotencyKey(),
    ),
  );
  if (r != null) {
    it.reg = r['registration'] as Json;
    changed();
  }
}

/// 정리 화면에서 "다시 살 것"을 바꿈. 등록이 끝난 제품만 (실패한 제품은 바꿀 게 없음)
Future<void> _toggleIntent(BuildContext context, ShotItem it, VoidCallback changed) async {
  final next = it.intent == 'yes' ? 'no' : 'yes';
  final r = await run(
    context,
    () => gateway.registrationSetIntent(
      registrationId: it.reg!['registration_id'] as String,
      repurchaseIntent: next,
      idempotencyKey: newIdempotencyKey(),
    ),
  );
  if (r != null) {
    it.intent = next;
    it.reg = r['registration'] as Json;
    changed();
  }
}

const _cam = Color(0xFF111111);
const _camText = Color(0xFFE6E6E6);

/// 카메라 화면: 여러 제품을 계속 찍고, 아래에 방금 찍은 것들의 결과가 쌓인다.
class ScanPage extends StatefulWidget {
  const ScanPage({super.key});
  @override
  State<ScanPage> createState() => _ScanPageState();
}

class _ScanPageState extends State<ScanPage> {
  final _items = <ShotItem>[];
  bool _again = true; // 다 쓰면 다시 살 건가요?
  final _opened = DateTime.now();
  bool _finished = false;

  int _base = 0; // 찍기 전 승인된 내 등록 수 (첫 10개 진행 표시)

  @override
  void initState() {
    super.initState();
    track.event('scan_start', {'entry': 'home'});
    gateway.rewardLedger().then((l) {
      final n = (l['progress'] as Map?)?['approved'] as int?;
      if (n != null && mounted) setState(() => _base = n);
    }, onError: (_) {});
  }

  /// 지금까지 확인된 등록 수 (이번에 찍어 승인된 것 포함)
  int get _done => _base + _items.where((i) => i.status == 'approved').length;

  Widget _progress() {
    final st = gateway.reward('starter_bonus'), ex = gateway.reward('extra_registration');
    final count = (st['count'] as num).toInt(), done = _done;
    const dim = TextStyle(color: Color(0xFFBDBDBD), fontSize: 13);
    final String line;
    if (done < count) {
      line = '${count - done}개 더 하면 ';
    } else if (done < (ex['to'] as num)) {
      line = '${ex['to']}번째까지 개당 ';
    } else {
      line = '';
    }
    final amount = done < count ? won(st['amount'] as num) : (done < (ex['to'] as num) ? won(ex['amount'] as num) : '');
    return Padding(
      key: const Key('scan-progress'),
      padding: const EdgeInsets.fromLTRB(20, 0, 20, 6),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (done < count) StepBar(done: done, total: count, height: 4, on: Colors.white, off: const Color(0xFF3A3A3A)),
          const SizedBox(height: 8),
          Text.rich(
            TextSpan(
              style: dim,
              children: [
                TextSpan(text: line),
                TextSpan(
                  text: amount,
                  style: const TextStyle(color: Colors.white, fontWeight: NodType.strong),
                ),
                if (line.isEmpty) const TextSpan(text: '제품 하나씩, 바코드가 보이게'),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  void dispose() {
    // 한 장도 찍지 않고 나가면 "촬영 단계에서 그만둠"
    if (!_finished && _items.isEmpty) {
      track.event('scan_abandon', {'step': 'camera', 'seconds': DateTime.now().difference(_opened).inSeconds.clamp(0, 86400)});
    }
    super.dispose();
  }

  void _add(Shot shot) {
    final it = ShotItem(shot, _again ? 'yes' : 'no')
      ..onChange = () {
        if (mounted) setState(() {});
      };
    setState(() => _items.add(it));
    _register(it);
  }

  Future<void> _shoot() async {
    final shot = await takePhoto();
    if (shot != null && mounted) _add(shot);
  }

  Future<void> _sample() async {
    final s = await showModalBottomSheet<Sample>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text('샘플 사진 고르기', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
            ),
            for (final s in samples)
              ListTile(
                leading: const Icon(Icons.image_outlined),
                title: Text(s.name),
                subtitle: Text(s.hint),
                onTap: () => Navigator.of(c).pop(s),
              ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    // 샘플은 매번 새로 찍은 사진으로 친다 (같은 사진 재사용 검사는 내 사진으로 시험)
    if (s != null) track.event('photo_taken', {'kind': 'front', 'source': 'gallery'});
    if (s != null && mounted) _add(Shot(fingerprint: 'sample-${s.id}-${DateTime.now().microsecondsSinceEpoch}', sample: s));
  }

  void _finish() {
    _finished = _items.isNotEmpty;
    if (_items.isEmpty) {
      Navigator.of(context).pop();
    } else {
      Navigator.of(context).pushReplacement(
        MaterialPageRoute(
          builder: (_) => TrackScreen('scan_result', child: BatchPage(items: _items)),
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final recent = _items.reversed.take(3).toList();
    return Scaffold(
      backgroundColor: _cam,
      body: SafeArea(
        bottom: _items.isEmpty,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            SizedBox(
              height: 56,
              child: Row(
                children: [
                  IconButton(
                    key: const Key('scan-close'),
                    tooltip: '닫기',
                    onPressed: _finish,
                    icon: const Icon(Icons.close, color: Colors.white),
                  ),
                  const Expanded(
                    child: Text('제품 하나씩, 바코드가 보이게', style: TextStyle(color: Color(0xFFE6E6E6), fontSize: 14)),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(border: Border.all(color: const Color(0xFF444444))),
                    child: Text(
                      '${_done.clamp(0, 999)} / ${gateway.reward('starter_bonus')['count']}',
                      key: const Key('scan-count'),
                      style: const TextStyle(color: Colors.white, fontSize: 13, fontFeatures: NodType.tabular),
                    ),
                  ),
                  const SizedBox(width: 16),
                ],
              ),
            ),
            _progress(),
            // 가짜 뷰파인더를 두지 않는다: 누르면 폰 카메라가 열린다는 걸 바로 알 수 있게, 찍는 법과 큰 버튼만.
            Expanded(
              child: LayoutBuilder(
                builder: (c, box) => Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.symmetric(horizontal: 28, vertical: 8),
                    child: _ShotGuide(compact: box.maxHeight < 300),
                  ),
                ),
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 16, 0),
              child: Row(
                children: [
                  Expanded(
                    child: Row(
                      children: [
                        const Flexible(
                          child: Text('다 쓰면 다시 살 거예요', style: TextStyle(color: _camText, fontSize: 14)),
                        ),
                        const SizedBox(width: 8),
                        Switch(
                          key: const Key('scan-again'),
                          value: _again,
                          onChanged: (v) => setState(() => _again = v),
                          activeThumbColor: _cam,
                          activeTrackColor: Colors.white,
                          inactiveThumbColor: const Color(0xFF8A8A8A),
                          inactiveTrackColor: const Color(0xFF2A2A2A),
                        ),
                      ],
                    ),
                  ),
                  if (!gateway.loginRequired) // 시연용: 실제 로그인 서버에서는 숨김
                    TextButton(
                      key: const Key('scan-sample'),
                      onPressed: _sample,
                      style: TextButton.styleFrom(foregroundColor: _camText, minimumSize: const Size(0, 44)),
                      child: const Text('샘플 사진'),
                    ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 16),
              child: SizedBox(
                height: 56,
                child: FilledButton.icon(
                  key: const Key('scan-shutter'),
                  onPressed: _shoot,
                  style: FilledButton.styleFrom(
                    backgroundColor: Colors.white,
                    foregroundColor: _cam,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
                    textStyle: const TextStyle(fontSize: 17, fontWeight: NodType.strong),
                  ),
                  icon: const Icon(Icons.photo_camera_outlined, size: 22),
                  label: Text(_items.isEmpty ? '카메라 열기' : '다음 제품 찍기'),
                ),
              ),
            ),
            if (_items.isNotEmpty)
              Material(
                color: Theme.of(context).colorScheme.surface,
                child: SafeArea(
                  top: false,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Padding(
                        padding: const EdgeInsets.fromLTRB(24, 6, 8, 0),
                        child: Row(
                          children: [
                            Expanded(
                              child: Text('이번에 찍은 ${_items.length}개', style: TextStyle(fontSize: 12, color: context.nod.mute)),
                            ),
                            TextButton(
                              key: const Key('scan-done'),
                              onPressed: _finish,
                              style: TextButton.styleFrom(minimumSize: const Size(0, 44)),
                              child: const Text('끝내기 ›'),
                            ),
                          ],
                        ),
                      ),
                      for (final it in recent) _TrayRow(item: it),
                      const SizedBox(height: 8),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// 찍는 법: 잘 찍은 예시 그림 + 세 줄 안내. 뷰파인더처럼 보이지 않게 테두리·모서리 표시는 쓰지 않는다.
class _ShotGuide extends StatelessWidget {
  const _ShotGuide({this.compact = false});
  final bool compact;

  @override
  Widget build(BuildContext context) {
    const tips = ['제품 하나만 화면에 가득', '앞면 이름이 읽히게', '바코드가 같이 보이면 더 빨라요'];
    return Column(
      key: const Key('scan-guide'),
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compact) ...[
          const _ExampleShot(),
          const SizedBox(height: 10),
          const Text('이렇게 찍어 주세요', style: TextStyle(color: Color(0xFF9A9A9A), fontSize: 13)),
          const SizedBox(height: 22),
        ],
        for (var i = 0; i < tips.length; i++)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 5),
            child: Row(
              children: [
                Container(
                  width: 22,
                  height: 22,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(border: Border.all(color: const Color(0xFF555555))),
                  child: Text(
                    '${i + 1}',
                    style: const TextStyle(color: _camText, fontSize: 12, fontFeatures: NodType.tabular),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(tips[i], style: const TextStyle(color: _camText, fontSize: 15)),
                ),
              ],
            ),
          ),
      ],
    );
  }
}

/// 예시 그림: 세워 둔 상자 제품 하나, 앞면 이름과 아래 바코드가 보이는 모습.
class _ExampleShot extends StatelessWidget {
  const _ExampleShot();

  @override
  Widget build(BuildContext context) {
    Widget bar(double w) => Container(width: w, color: const Color(0xFF111111));
    return Container(
      width: 168,
      height: 168,
      color: const Color(0xFF1E1E1E),
      alignment: Alignment.center,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Container(
            width: 92,
            height: 128,
            padding: const EdgeInsets.fromLTRB(10, 14, 10, 10),
            decoration: BoxDecoration(color: const Color(0xFFEDEDED), borderRadius: BorderRadius.circular(3)),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(width: 46, height: 7, color: const Color(0xFF8A8A8A)),
                const SizedBox(height: 6),
                const Text(
                  '제품 이름',
                  style: TextStyle(color: Color(0xFF111111), fontSize: 12, fontWeight: NodType.strong),
                ),
                const Spacer(),
                Container(
                  height: 26,
                  color: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 3),
                  child: Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      for (final w in [2.0, 1.0, 3.0, 1.0, 2.0, 1.0, 1.0, 3.0, 2.0, 1.0, 2.0, 1.0, 3.0]) bar(w),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Positioned(
            right: -10,
            top: -10,
            child: Container(
              width: 24,
              height: 24,
              decoration: const BoxDecoration(color: Color(0xFFD7191F), shape: BoxShape.circle),
              child: const Icon(Icons.check, color: Colors.white, size: 16),
            ),
          ),
        ],
      ),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.shot, this.size = 36});
  final Shot shot;
  final double size;
  @override
  Widget build(BuildContext context) => SizedBox(
    width: size,
    height: size,
    child: shot.bytes != null ? Image.memory(shot.bytes!, fit: BoxFit.cover) : ColoredBox(color: context.nod.fill),
  );
}

class _TrayRow extends StatelessWidget {
  const _TrayRow({required this.item});
  final ShotItem item;
  @override
  Widget build(BuildContext context) {
    final (text, red) = shotStatus(item);
    return Container(
      height: 52,
      padding: const EdgeInsets.symmetric(horizontal: 24),
      decoration: BoxDecoration(
        border: Border(top: BorderSide(color: context.nod.fill)),
      ),
      child: Row(
        children: [
          _Thumb(shot: item.shot),
          const SizedBox(width: 12),
          Expanded(
            child: Text(
              item.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: NodType.strong),
            ),
          ),
          const SizedBox(width: 12),
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 150),
            child: Text(
              text.split(' · ').first,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                fontSize: 13,
                fontWeight: NodType.strong,
                color: red || text.startsWith('처음 등록') ? context.nod.red : context.nod.ink,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// 다 찍고 나서 한 번에 보는 정리 화면
class BatchPage extends StatefulWidget {
  const BatchPage({super.key, required this.items});
  final List<ShotItem> items;
  @override
  State<BatchPage> createState() => _BatchPageState();
}

class _BatchPageState extends State<BatchPage> {
  @override
  void initState() {
    super.initState();
    for (final it in widget.items) {
      it.onChange = _changed;
    }
  }

  void _changed() {
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final items = widget.items;
    final first = items.where((i) => i.status == 'approved' && i.reg?['is_first_registrant'] == true).length;
    final reviewing = items.where((i) => i.status == 'pending_review').length;
    final needPhoto = items.where((i) => i.status == 'needs_photo').length;
    final failed = items.where((i) => i.error != null || i.status == 'rejected').length;
    final summary = [
      if (first > 0) '지금 ${won(first * gateway.rewardAmount('first_registration'))} 적립',
      if (reviewing > 0) '확인 중 $reviewing',
      if (needPhoto > 0) '바코드 필요 $needPhoto',
      if (failed > 0) '등록 못 함 $failed',
    ].join(' · ');
    return Scaffold(
      appBar: AppBar(),
      body: SafeArea(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 0, 16, 12),
              child: Row(
                children: [
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text('${items.length}개 찍었어요', style: Theme.of(context).textTheme.headlineMedium),
                        if (summary.isNotEmpty) ...[
                          const SizedBox(height: 8),
                          Text(summary, style: TextStyle(color: context.nod.mute, fontSize: 15)),
                        ],
                      ],
                    ),
                  ),
                  Jelly(
                    first > 0
                        ? JellyPose.reward
                        : failed == items.length
                        ? JellyPose.oops
                        : reviewing + needPhoto > 0
                        ? JellyPose.think
                        : JellyPose.nod,
                    size: 96,
                  ),
                ],
              ),
            ),
            Expanded(
              child: ListView(
                children: [
                  const SectionHead('제품', trailing: '다시 살 것'),
                  for (final it in items)
                    Builder(
                      builder: (context) {
                        final (text, red) = shotStatus(it);
                        return Row2(
                          leading: _Thumb(shot: it.shot, size: 40),
                          title: it.title,
                          sub: text,
                          subColor: red ? context.nod.red : null,
                          trailing: it.status == 'needs_photo'
                              ? OutlinedButton(
                                  key: Key('batch-barcode-${items.indexOf(it)}'),
                                  style: OutlinedButton.styleFrom(
                                    minimumSize: const Size(0, 40),
                                    padding: const EdgeInsets.symmetric(horizontal: 12),
                                  ),
                                  onPressed: () => _addBarcode(context, it, _changed),
                                  child: Text(it.shot.sample?.barcodePhoto != null ? '샘플 바코드' : '바코드 비추기'),
                                )
                              : it.reg == null || it.status == 'rejected'
                              ? const SizedBox.shrink()
                              : TextButton(
                                  key: Key('batch-intent-${items.indexOf(it)}'),
                                  style: TextButton.styleFrom(
                                    minimumSize: const Size(64, 40),
                                    foregroundColor: it.intent == 'yes' ? context.nod.ink : context.nod.mute,
                                  ),
                                  onPressed: () => _toggleIntent(context, it, _changed),
                                  child: Text(it.intent == 'yes' ? '예' : '아니요'),
                                ),
                        );
                      },
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: Text(
                      '"다시 살 것"은 눌러서 바꿀 수 있어요. 확인 중인 제품과 바코드가 필요한 제품은 홈의 할 일에 남아요.',
                      style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: FilledButton(key: const Key('batch-ok'), onPressed: () => Navigator.of(context).pop(), child: const Text('확인')),
            ),
          ],
        ),
      ),
    );
  }
}
