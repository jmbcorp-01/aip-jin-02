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
/// 바코드 없이 사진으로 확인을 기다리는 등록 (바코드는 선택: 있으면 더해서 바로 확인받을 수 있다)
bool waitsWithoutBarcode(Json? r) => r?['status'] == 'pending_review' && r?['extracted']?['gtin'] == null;

/// 서버가 더 달라는 사진이 앞면인지 (예전 등록은 바코드)
bool needsFront(Json? r) => ((r?['requested_photos'] as List?) ?? const []).contains('front');

(String, bool) shotStatus(ShotItem it) {
  if (it.busy) return ('확인하는 중', false);
  final e = it.error;
  if (e != null) return (e.reason == 'ALREADY_REGISTERED' ? '이미 등록한 제품' : e.message, true);
  final r = it.reg!;
  return switch (r['status']) {
    'approved' when r['is_first_registrant'] == true => ('처음 등록 +${won(gateway.rewardAmount('first_registration'))} · 아무도 안 올린 제품', false),
    'approved' => ('등록됨 · 다른 분이 먼저 등록', false),
    'pending_review' when waitsWithoutBarcode(r) => ('사진으로 확인 중 · 확인되면 적립하고 알려 드려요', false),
    'pending_review' => ('확인 중 · 확인되면 알려 드려요', false),
    'needs_photo' when needsFront(r) => ('앞면 사진 필요 · 제품 앞면이 보이게 다시 찍어 주세요', true),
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
              images: [PhotoInput(kind: 'front', fingerprint: it.shot.fingerprint, bytes: it.shot.bytes, source: it.shot.sample == null ? it.shot.source : null)],
              barcode: it.shot.barcode ?? it.shot.sample?.frontBarcode, // 앞면에서 읽힌 바코드 (온디바이스)
              repurchaseIntent: it.intent,
              idempotencyKey: newIdempotencyKey(),
            ))['registration']
            as Json;
  } on RpcError catch (e) {
    it.error = e;
  } catch (_) {
    // 서버가 이상한 응답을 주거나 연결이 끊겨도 "확인하는 중"에 멈추지 않게 (사진은 남아 있어 다시 보낼 수 있음)
    it.error = RpcError('NETWORK', '연결이 잠깐 끊겼어요. 다시 보내 주세요.', retryable: true);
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

class ScanPage extends StatefulWidget {
  const ScanPage({super.key});

  /// 화면 안에 실제 카메라를 띄울지. 위젯 테스트는 끈다(카메라 없음 → 찍는 법 화면).
  static bool liveCamera = true;
  @override
  State<ScanPage> createState() => _ScanPageState();
}

const _cam = Color(0xFF0A0A0A);
const _camMute = Color(0xFFBDBDBD);

/// 제품 찍기 화면.
///
/// 들어오면 실제 카메라가 화면 가득 켜지고, 바코드가 보이면 바로 읽는다. 셔터를 누르면 읽힌 장면으로 등록하고
/// (그 장면을 못 받는 웹은 폰 카메라를 열어 앞면 한 장), 결과 시트를 띄운다. 카메라를 못 쓰면(권한 없음·지원 안 함)
/// 찍는 법 3단계와 "카메라 열기" 화면으로 바뀐다. 시안: 사용자 앱 캔버스 "제품 찍기 다시" (2026-12-15).
class _ScanPageState extends State<ScanPage> {
  final _items = <ShotItem>[];
  final _opened = DateTime.now();
  bool _finished = false;
  int _base = 0; // 찍기 전 승인된 내 등록 수 (첫 10개 진행 표시)

  // 1/2 앞면: camera 패키지로 화면 안에서 바로 찍는다. 2/2 바코드: mobile_scanner로 비추면 저절로 읽는다.
  // 두 컨트롤러가 같은 카메라를 쓰므로 한 번에 하나만 켠다.
  CameraController? _cam1;
  MobileScannerController? _scanner;
  bool _camOk = ScanPage.liveCamera;
  bool _barcodeStep = false;
  Uint8List? _front; // 찍어 둔 앞면 (바코드 단계에서 기다리는 중)
  String _frontSource = 'camera';
  String? _gtin; // 바코드 단계에서 읽힌 번호
  bool _shooting = false;
  bool _torch = false;

  @override
  void initState() {
    super.initState();
    track.event('scan_start', {'entry': 'home'});
    if (_camOk) _openFront();
    gateway.rewardLedger().then((l) {
      final n = (l['progress'] as Map?)?['approved'] as int?;
      if (n != null && mounted) setState(() => _base = n);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    // 한 장도 찍지 않고 나가면 "촬영 단계에서 그만둠"
    if (!_finished && _items.isEmpty) {
      track.event('scan_abandon', {'step': 'camera', 'seconds': DateTime.now().difference(_opened).inSeconds.clamp(0, 86400)});
    }
    _cam1?.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  Future<void> _openFront() async {
    final old = _scanner;
    _scanner = null;
    await old?.dispose();
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw CameraException('none', '카메라 없음');
      final back = cams.firstWhere((c) => c.lensDirection == CameraLensDirection.back, orElse: () => cams.first);
      final c = CameraController(back, ResolutionPreset.high, enableAudio: false);
      await c.initialize();
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam1 = c;
        _barcodeStep = false;
        _torch = false;
      });
    } catch (_) {
      if (mounted) setState(() => _camOk = false);
    }
  }

  Future<void> _openBarcode() async {
    final old = _cam1;
    setState(() {
      _cam1 = null;
      _barcodeStep = true;
      _gtin = null;
      _torch = false;
    });
    await old?.dispose();
    if (!mounted) return;
    setState(() => _scanner = MobileScannerController(formats: productFormats, detectionSpeed: DetectionSpeed.noDuplicates));
  }

  /// 지금까지 확인된 등록 수 (이번에 찍어 승인된 것 포함)
  int get _done => _base + _items.where((i) => i.status == 'approved').length;

  void _camFailed() {
    if (!_camOk) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) setState(() => _camOk = false);
    });
  }

  ShotItem _add(Shot shot, {String intent = 'yes'}) {
    final it = ShotItem(shot, intent)
      ..onChange = () {
        if (mounted) setState(() {});
      };
    setState(() => _items.add(it));
    _register(it);
    return it;
  }

  /// 앞면 한 장을 받았다: 사진에서 바코드가 읽히면 바로 등록, 아니면 바코드 단계로
  Future<void> _gotFront(Uint8List bytes, String? barcode, String source) async {
    track.event('photo_taken', {'kind': 'front', 'source': source});
    track.event('barcode_read', {'ok': barcode != null, 'method': 'photo'});
    if (barcode != null || !_camOk) {
      await _complete(Shot(fingerprint: sha256.convert(bytes).toString(), bytes: bytes, barcode: barcode, source: source));
      return;
    }
    _front = bytes;
    _frontSource = source;
    await _openBarcode();
  }

  /// 앞면(+바코드)로 등록하고 결과 시트를 띄운 뒤 다시 앞면 단계로
  Future<void> _complete(Shot shot) async {
    _front = null;
    _gtin = null;
    if (_camOk && _barcodeStep) {
      final old = _scanner;
      setState(() => _scanner = null);
      await old?.dispose();
    }
    if (!mounted) return;
    final it = _add(shot);
    final again = await _showResult(it);
    if (again && mounted && _camOk) await _openFront();
  }

  Future<void> _shoot() async {
    if (_shooting) return;
    _shooting = true;
    try {
      final c = _cam1;
      if (_camOk && c != null && c.value.isInitialized) {
        final f = await c.takePicture();
        final bytes = await f.readAsBytes();
        final barcode = kIsWeb ? null : await readGtinFromImage(f.path);
        if (mounted) await _gotFront(bytes, barcode, 'camera_live');
      } else if (!_camOk) {
        final s = await takePhoto(); // 카메라를 못 띄울 때: 폰 카메라 앱
        if (s != null && mounted) await _complete(s);
      }
    } catch (_) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('사진을 찍지 못했어요. 다시 눌러 주세요.')));
    } finally {
      _shooting = false;
    }
  }

  void _onDetect(BarcodeCapture c) {
    final g = firstGtin(c.barcodes);
    final front = _front;
    if (g == null || front == null || _gtin != null || !mounted) return;
    setState(() => _gtin = g);
    track.event('barcode_read', {'ok': true, 'method': 'camera_live'});
    // 읽었다는 표시를 잠깐 보여 주고 등록
    Future.delayed(const Duration(milliseconds: 450), () {
      if (mounted && _front == front) _complete(Shot(fingerprint: sha256.convert(front).toString(), bytes: front, barcode: g, source: _frontSource));
    });
  }

  /// 바코드가 없는 제품: 앞면만으로 등록 (서버가 필요하면 나중에 바코드를 다시 물음)
  Future<void> _noBarcode() async {
    final front = _front;
    if (front == null) return;
    track.event('barcode_read', {'ok': false, 'method': 'skipped'});
    await _complete(Shot(fingerprint: sha256.convert(front).toString(), bytes: front, source: _frontSource));
  }

  Future<void> _retake() async {
    _front = null;
    await _openFront();
  }

  Future<void> _toggleTorch() async {
    try {
      if (_cam1 != null) {
        await _cam1!.setFlashMode(_torch ? FlashMode.off : FlashMode.torch);
      } else {
        await _scanner?.toggleTorch();
      }
      if (mounted) setState(() => _torch = !_torch);
    } catch (_) {}
  }

  Future<void> _album() async {
    if (gateway.loginRequired) return _gallery();
    // 데모: 샘플 사진 또는 앨범
    final s = await showModalBottomSheet<Object>(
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
            ListTile(
              leading: const Icon(Icons.photo_library_outlined),
              title: const Text('앨범에서 고르기'),
              onTap: () => Navigator.of(c).pop('gallery'),
            ),
            const SizedBox(height: 12),
          ],
        ),
      ),
    );
    if (s == 'gallery') return _gallery();
    if (s is! Sample || !mounted) return;
    track.event('photo_taken', {'kind': 'front', 'source': 'gallery'});
    // 샘플은 매번 새로 찍은 사진으로 친다 (같은 사진 재사용 검사는 내 사진으로 시험)
    await _complete(Shot(fingerprint: 'sample-${s.id}-${DateTime.now().microsecondsSinceEpoch}', sample: s));
  }

  Future<void> _gallery() async {
    final f = await ImagePicker().pickImage(source: ImageSource.gallery, maxWidth: 1600, imageQuality: 85);
    if (f == null || !mounted) return;
    final bytes = await f.readAsBytes();
    final barcode = await readGtinFromImage(f.path);
    if (mounted) await _gotFront(bytes, barcode, 'gallery');
  }

  Future<void> _number() async {
    final front = _front;
    final v = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => const BarcodeNumberPage()));
    if (v == null || !mounted || front == null) return;
    track.event('barcode_read', {'ok': true, 'method': 'manual'});
    await _complete(Shot(fingerprint: sha256.convert(front).toString(), bytes: front, barcode: v, source: _frontSource));
  }

  /// 결과 시트. true = 다음 제품 찍기
  Future<bool> _showResult(ShotItem it) async {
    final next = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Theme.of(context).scaffoldBackgroundColor,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(28))),
      builder: (_) => _ResultSheet(item: it, done: () => _done),
    );
    if (!mounted) return false;
    if (next == false) {
      _finish();
      return false;
    }
    return true;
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

  String get _kokSays {
    if (_barcodeStep) {
      if (_gtin != null) return '바코드 읽었어요! 등록할게요.';
      return '박스에 바코드가 있으면 비춰 주세요. 없으면 "바코드가 없어요"를 눌러요. 사진으로 확인해요.';
    }
    if (_items.isNotEmpty) {
      final last = _items.last;
      if (!last.busy && last.reg?['is_first_registrant'] == true && last.status == 'approved') {
        return '처음 보는 제품이었어요! 다음 제품도 앞면부터 찍어 주세요.';
      }
    }
    return '제품 이름이 보이게 앞면을 찍어 주세요.';
  }

  Widget _progress({required bool dark}) {
    final st = gateway.reward('starter_bonus'), ex = gateway.reward('extra_registration');
    final count = (st['count'] as num).toInt(), done = _done;
    final ink = dark ? Colors.white : context.nod.ink, mute = dark ? const Color(0xFFD0D0D0) : context.nod.mute;
    final String right;
    if (done < count) {
      right = '${count - done}개 더 찍으면 +${won(st['amount'] as num)}';
    } else if (done < (ex['to'] as num)) {
      right = '${ex['to']}번째까지 개당 +${won(ex['amount'] as num)}';
    } else {
      right = '';
    }
    return Column(
      key: const Key('scan-progress'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (done < count)
          Row(
            children: [
              for (var i = 0; i < count; i++) ...[
                if (i > 0) const SizedBox(width: 3),
                Expanded(
                  child: Container(
                    height: 4,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(2),
                      color: i < done ? (done >= count && i == count - 1 ? context.nod.red : ink) : (dark ? const Color(0x55FFFFFF) : context.nod.line),
                    ),
                  ),
                ),
              ],
            ],
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(color: mute, fontSize: 13),
                children: [
                  TextSpan(text: done < count ? '첫 $count개 ' : '등록 '),
                  TextSpan(
                    text: done < count ? '${done.clamp(0, count)}/$count' : '$done개',
                    style: TextStyle(color: ink, fontWeight: NodType.strong, fontFeatures: NodType.tabular),
                  ),
                ],
              ),
              key: const Key('scan-count'),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                right,
                textAlign: TextAlign.right,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(color: ink, fontSize: 13, fontWeight: NodType.strong),
              ),
            ),
          ],
        ),
      ],
    );
  }

  /// "방금" 줄: 이번에 찍은 제품이 쌓이고, 결과가 나오면 표시가 바뀐다
  Widget _tray({required bool dark}) {
    if (_items.isEmpty) return const SizedBox(height: 44);
    final recent = _items.reversed.take(4).toList().reversed.toList();
    return SizedBox(
      height: 50,
      child: Row(
        children: [
          Text(
            '방금 ${_items.length}개',
            key: const Key('scan-tray'),
            style: TextStyle(fontSize: 12, color: dark ? _camMute : context.nod.mute),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              clipBehavior: Clip.none,
              child: Row(
                children: [
                  for (final it in recent) ...[_TrayThumb(item: it), const SizedBox(width: 10)],
                ],
              ),
            ),
          ),
          TextButton(
            key: const Key('scan-done'),
            onPressed: _finish,
            style: TextButton.styleFrom(
              foregroundColor: dark ? Colors.white : context.nod.ink,
              backgroundColor: dark ? const Color(0x22FFFFFF) : context.nod.fill,
              minimumSize: const Size(0, 40),
              padding: const EdgeInsets.symmetric(horizontal: 14),
              shape: const StadiumBorder(),
              textStyle: const TextStyle(fontSize: 14, fontWeight: NodType.strong),
            ),
            child: const Text('끝내기 ›'),
          ),
        ],
      ),
    );
  }

  Widget _header({required bool dark}) {
    final c = dark ? Colors.white : context.nod.ink;
    return SizedBox(
      height: 56,
      child: Row(
        children: [
          IconButton(
            key: const Key('scan-close'),
            tooltip: '닫기',
            onPressed: _finish,
            icon: Icon(Icons.close, color: c),
          ),
          Expanded(
            child: Text(
              '제품 찍기',
              textAlign: TextAlign.center,
              style: TextStyle(color: c, fontSize: 15, fontWeight: NodType.strong),
            ),
          ),
          if (dark && !kIsWeb)
            IconButton(
              tooltip: '플래시',
              onPressed: _toggleTorch,
              icon: Icon(_torch ? Icons.flash_on : Icons.flash_off_outlined, color: c, size: 22),
            )
          else
            const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _kokBubble({required bool dark}) => Row(
    crossAxisAlignment: CrossAxisAlignment.end,
    children: [
      const SizedBox(width: 56, height: 52, child: FittedBox(child: Jelly(JellyPose.hello, size: 56))),
      const SizedBox(width: 10),
      Flexible(
        child: Container(
          key: const Key('scan-kok'),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: dark ? Colors.white : context.nod.ink,
            borderRadius: const BorderRadius.only(
              topLeft: Radius.circular(16),
              topRight: Radius.circular(16),
              bottomRight: Radius.circular(16),
              bottomLeft: Radius.circular(4),
            ),
          ),
          child: Text(_kokSays, style: TextStyle(fontSize: 15, height: 1.4, color: dark ? _cam : Colors.white)),
        ),
      ),
    ],
  );

  Widget _shutter() => Semantics(
    button: true,
    label: '앞면 찍기',
    child: InkResponse(
      key: const Key('scan-shutter'),
      onTap: _shoot,
      radius: 44,
      child: Container(
        width: 78,
        height: 78,
        padding: const EdgeInsets.all(5),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        child: const DecoratedBox(
          decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white),
        ),
      ),
    ),
  );

  Widget _controls() {
    if (!_barcodeStep) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 40),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // 로그인 앱은 카메라로만 찍는다 (앨범 사진은 집에 있는 제품인지 알 수 없음)
            if (gateway.loginRequired)
              const SizedBox(width: 48)
            else
              _RoundIcon(
                key: const Key('scan-sample'),
                label: '앨범·샘플에서 고르기',
                onTap: _album,
                child: const Icon(Icons.photo_library_outlined, color: Colors.white, size: 22),
              ),
            _shutter(),
            const SizedBox(width: 48),
          ],
        ),
      );
    }
    // 바코드 단계: 셔터 없음(비추면 저절로 읽힘). 다시 찍기 · 바코드 없어요 · 번호 입력
    final front = _front;
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 24),
      child: Row(
        children: [
          Semantics(
            button: true,
            label: '앞면 다시 찍기',
            child: InkWell(
              key: const Key('scan-retake'),
              onTap: _retake,
              borderRadius: BorderRadius.circular(12),
              child: Container(
                width: 56,
                height: 56,
                decoration: BoxDecoration(
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: Colors.white, width: 2),
                ),
                clipBehavior: Clip.antiAlias,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    if (front != null) Image.memory(front, fit: BoxFit.cover),
                    const ColoredBox(color: Color(0x66000000)),
                    const Center(child: Icon(Icons.refresh, color: Colors.white, size: 20)),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: SizedBox(
              height: 52,
              child: OutlinedButton(
                key: const Key('scan-nobarcode'),
                onPressed: _noBarcode,
                style: OutlinedButton.styleFrom(
                  foregroundColor: Colors.white,
                  side: const BorderSide(color: Color(0x66FFFFFF)),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(26)),
                  textStyle: const TextStyle(fontSize: 15, fontWeight: NodType.strong),
                ),
                child: const Text('바코드가 없어요'),
              ),
            ),
          ),
          const SizedBox(width: 12),
          _RoundIcon(
            key: const Key('scan-number'),
            label: '바코드 번호 직접 입력',
            onTap: _number,
            child: const Text(
              '123',
              style: TextStyle(color: Colors.white, fontSize: 13, fontWeight: NodType.strong),
            ),
          ),
        ],
      ),
    );
  }

  /// 카메라 미리보기를 화면에 꽉 채운다 (비율 유지, 넘치는 쪽은 잘라냄)
  Widget _preview(CameraController c) {
    final v = c.value;
    final size = v.previewSize;
    double w = 1000, h = 1000;
    if (size != null) {
      final portrait = MediaQuery.of(context).orientation == Orientation.portrait;
      final long = size.longestSide, short = size.shortestSide;
      if (kIsWeb) {
        w = size.width;
        h = size.height;
      } else {
        w = portrait ? short : long;
        h = portrait ? long : short;
      }
    }
    return ClipRect(
      child: FittedBox(
        fit: BoxFit.cover,
        child: SizedBox(width: w, height: h, child: CameraPreview(c)),
      ),
    );
  }

  Widget _stepPill() => Container(
    key: const Key('scan-step'),
    height: 28,
    padding: const EdgeInsets.symmetric(horizontal: 12),
    decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(14)),
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Text(
          _barcodeStep ? '2/2' : '1/2',
          style: const TextStyle(color: _camMute, fontSize: 12, fontFeatures: NodType.tabular),
        ),
        const SizedBox(width: 6),
        Text(
          _barcodeStep ? '바코드 (있으면)' : '앞면',
          style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: NodType.strong),
        ),
      ],
    ),
  );

  Widget _live() {
    final read = _barcodeStep && _gtin != null;
    final c = _cam1;
    final Widget camera;
    if (_barcodeStep) {
      camera = _scanner == null
          ? const ColoredBox(color: _cam)
          : MobileScanner(
              controller: _scanner,
              onDetect: _onDetect,
              fit: BoxFit.cover,
              errorBuilder: (context, error) {
                _camFailed();
                return const ColoredBox(color: _cam);
              },
            );
    } else {
      camera = c == null || !c.value.isInitialized ? const ColoredBox(color: _cam) : _preview(c);
    }
    return Stack(
      fit: StackFit.expand,
      children: [
        camera,
        // 위·아래를 어둡게 해서 글자가 잘 보이게
        const IgnorePointer(
          child: Column(
            children: [
              SizedBox(
                height: 170,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0xCC000000), Color(0x00000000)],
                    ),
                  ),
                ),
              ),
              Spacer(),
              SizedBox(
                height: 340,
                width: double.infinity,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Color(0x00000000), Color(0xE6000000)],
                      stops: [0, .45],
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
        // 앞면: 세로로 긴 네모. 바코드: 가로 네모 + 빨간 선, 읽히면 흰 선으로 꽉 차고 "읽었어요"
        IgnorePointer(
          child: Align(
            alignment: const Alignment(0, -.22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                AnimatedOpacity(
                  opacity: read ? 1 : 0,
                  duration: const Duration(milliseconds: 150),
                  child: Container(
                    key: const Key('scan-read'),
                    height: 28,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.check, size: 15, color: context.nod.red),
                        const SizedBox(width: 4),
                        const Text(
                          '바코드 읽었어요',
                          style: TextStyle(color: _cam, fontSize: 12, fontWeight: NodType.strong),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 10),
                SizedBox(
                  width: _barcodeStep ? 260 : 230,
                  height: _barcodeStep ? 150 : 300,
                  child: CustomPaint(
                    painter: _FramePainter(read: read, red: context.nod.red, line: _barcodeStep),
                  ),
                ),
              ],
            ),
          ),
        ),
        SafeArea(
          child: Column(
            children: [
              _header(dark: true),
              Padding(padding: const EdgeInsets.fromLTRB(24, 4, 24, 0), child: _progress(dark: true)),
              const SizedBox(height: 14),
              _stepPill(),
              const Spacer(),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _kokBubble(dark: true)),
              const SizedBox(height: 14),
              Padding(padding: const EdgeInsets.symmetric(horizontal: 20), child: _tray(dark: true)),
              const SizedBox(height: 14),
              _controls(),
              const SizedBox(height: 24),
            ],
          ),
        ),
      ],
    );
  }

  /// 카메라를 못 쓸 때: 찍는 법 3단계 + 카메라 열기 (폰 카메라 앱)
  Widget _fallback() {
    final nod = context.nod;
    Widget step(String n, String title, String sub, Widget art, {bool dark = false}) => Expanded(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            height: 88,
            decoration: BoxDecoration(color: dark ? nod.ink : nod.fill, borderRadius: BorderRadius.circular(14)),
            alignment: Alignment.center,
            child: art,
          ),
          const SizedBox(height: 8),
          Text('$n $title', style: const TextStyle(fontSize: 13, fontWeight: NodType.strong)),
          const SizedBox(height: 2),
          Text(sub, style: TextStyle(fontSize: 12, color: nod.mute)),
        ],
      ),
    );
    return SafeArea(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _header(dark: false),
          Expanded(
            child: ListView(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 16),
              children: [
                const Padding(
                  padding: EdgeInsets.only(left: 8),
                  child: Align(alignment: Alignment.centerLeft, child: Jelly(JellyPose.hello, size: 84)),
                ),
                const SizedBox(height: 12),
                const Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    '집에 있는 제품,\n하나씩 찍어 볼까요?',
                    style: TextStyle(fontSize: 26, fontWeight: NodType.strong, letterSpacing: -0.6, height: 1.3),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    ScanPage.liveCamera
                        ? '카메라를 화면에 띄울 수 없어요. 아래 버튼을 누르면 폰 카메라가 열려요. 앞면이 보이게, 바코드도 같이 보이면 더 빨라요.'
                        : '아래 버튼을 누르면 폰 카메라가 열려요.',
                    style: TextStyle(fontSize: 15, color: nod.mute, height: 1.5),
                  ),
                ),
                const SizedBox(height: 20),
                NodCard(
                  margin: EdgeInsets.zero,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      step('1', '앞면', '이름이 보이게', const _MiniBox()),
                      const SizedBox(width: 10),
                      step('2', '바코드', '있으면 더 빨라요', const SizedBox(width: 64, height: 30, child: _Bars())),
                      const SizedBox(width: 10),
                      step(
                        '3',
                        '리워드',
                        '확인되면 적립',
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '+${won(gateway.rewardAmount('first_registration'))}',
                              style: TextStyle(color: nod.page, fontSize: 18, fontWeight: NodType.strong),
                            ),
                            Text('최초 등록', style: TextStyle(color: nod.faint, fontSize: 11)),
                          ],
                        ),
                        dark: true,
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                NodCard(margin: EdgeInsets.zero, child: _progress(dark: false)),
                if (_items.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  NodCard(
                    margin: EdgeInsets.zero,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
                    child: _tray(dark: false),
                  ),
                ],
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: SizedBox(
              height: 58,
              child: FilledButton.icon(
                key: const Key('scan-shutter'),
                onPressed: _shoot,
                style: FilledButton.styleFrom(
                  backgroundColor: nod.ink,
                  foregroundColor: nod.page,
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                  textStyle: const TextStyle(fontSize: 17, fontWeight: NodType.strong),
                ),
                icon: const Icon(Icons.photo_camera_outlined, size: 22),
                label: Text(_items.isEmpty ? '카메라 열기' : '다음 제품 찍기'),
              ),
            ),
          ),
          TextButton(
            key: const Key('scan-sample'),
            onPressed: _album,
            style: TextButton.styleFrom(foregroundColor: nod.mute, backgroundColor: Colors.transparent, minimumSize: const Size(0, 44)),
            child: Text(gateway.loginRequired ? '앨범에서 고르기 · 확인 뒤 리워드' : '앨범·샘플 사진에서 고르기'),
          ),
          const SizedBox(height: 4),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (_camOk) return Scaffold(backgroundColor: _cam, body: _live());
    return Scaffold(body: _fallback());
  }
}

/// 찍은 뒤 결과 시트: 제품, 최초 등록 리워드, 다시 살지, 10개 진행, 다음 제품 찍기
class _ResultSheet extends StatefulWidget {
  const _ResultSheet({required this.item, required this.done});
  final ShotItem item;
  final int Function() done;
  @override
  State<_ResultSheet> createState() => _ResultSheetState();
}

class _ResultSheetState extends State<_ResultSheet> {
  VoidCallback? _prev;

  @override
  void initState() {
    super.initState();
    _prev = widget.item.onChange;
    widget.item.onChange = () {
      _prev?.call();
      if (mounted) setState(() {});
    };
  }

  @override
  void dispose() {
    widget.item.onChange = _prev;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final nod = context.nod, it = widget.item;
    final (status, red) = shotStatus(it);
    final first = it.status == 'approved' && it.reg?['is_first_registrant'] == true;
    final (pose, title) = it.busy
        ? (JellyPose.think, '확인하고 있어요')
        : first
        ? (JellyPose.reward, '처음 등록한 제품이에요')
        : it.status == 'approved'
        ? (JellyPose.nod, '등록했어요')
        : it.status == 'pending_review'
        ? (JellyPose.think, '사람이 한 번 더 볼게요')
        : it.status == 'needs_photo' && needsFront(it.reg)
        ? (JellyPose.hello, '앞면 사진이 필요해요')
        : it.status == 'needs_photo'
        ? (JellyPose.hello, '바코드가 필요해요')
        : (JellyPose.oops, '등록하지 못했어요');
    final gtin = (it.reg?['extracted']?['gtin'] as String?) ?? it.shot.barcode ?? it.shot.sample?.frontBarcode;
    final st = gateway.reward('starter_bonus');
    final count = (st['count'] as num).toInt(), done = widget.done();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
        child: Column(
          key: const Key('scan-result'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Center(
              child: Container(
                width: 40,
                height: 4,
                decoration: BoxDecoration(color: nod.line, borderRadius: BorderRadius.circular(2)),
              ),
            ),
            const SizedBox(height: 16),
            Row(
              children: [
                SizedBox(width: 64, height: 58, child: FittedBox(child: Jelly(pose, size: 64))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: const TextStyle(fontSize: 21, fontWeight: NodType.strong, letterSpacing: -0.4)),
                      const SizedBox(height: 3),
                      Text(
                        it.busy
                            ? '잠깐이면 돼요'
                            : (it.status == 'needs_photo' && !needsFront(it.reg)
                                  ? '홈의 할 일에서 나중에 바코드를 더할 수 있어요'
                                  : status.split(' · ').last),
                        style: TextStyle(fontSize: 14, color: red ? nod.red : nod.mute),
                      ),
                    ],
                  ),
                ),
              ],
            ),
            const SizedBox(height: 16),
            NodCard(
              margin: EdgeInsets.zero,
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 80,
                      height: 100,
                      child: it.shot.bytes != null
                          ? Image.memory(it.shot.bytes!, fit: BoxFit.cover)
                          : ColoredBox(
                              color: nod.fill,
                              child: const Center(child: _MiniBox()),
                            ),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          it.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 17, fontWeight: NodType.strong, height: 1.3),
                        ),
                        if (gtin != null) ...[
                          const SizedBox(height: 4),
                          Text(
                            '바코드 $gtin',
                            style: TextStyle(fontSize: 13, color: nod.mute, fontFeatures: NodType.tabular),
                          ),
                        ],
                        const SizedBox(height: 10),
                        if (first)
                          Container(
                            height: 30,
                            padding: const EdgeInsets.symmetric(horizontal: 12),
                            decoration: BoxDecoration(color: nod.ink, borderRadius: BorderRadius.circular(15)),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  '최초 등록 ',
                                  style: TextStyle(color: nod.page, fontSize: 14, fontWeight: NodType.strong),
                                ),
                                Text(
                                  '+${won(gateway.rewardAmount('first_registration'))}',
                                  style: const TextStyle(color: Color(0xFFFF5A5F), fontSize: 14, fontWeight: NodType.strong),
                                ),
                              ],
                            ),
                          )
                        else if (it.busy)
                          SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: nod.mute))
                        else
                          Text(
                            status.split(' · ').first,
                            style: TextStyle(fontSize: 14, fontWeight: NodType.strong, color: red ? nod.red : nod.ink),
                          ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            NodCard(
              margin: EdgeInsets.zero,
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
              child: Row(
                children: [
                  const Expanded(child: Text('다 쓰면 다시 살 거예요', style: TextStyle(fontSize: 16))),
                  Switch(
                    key: const Key('scan-again'),
                    value: it.intent == 'yes',
                    onChanged: it.reg == null ? null : (_) => _toggleIntent(context, it, () => setState(() {})),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 14),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              child: Column(
                children: [
                  Row(
                    children: [
                      Text.rich(
                        TextSpan(
                          style: TextStyle(fontSize: 14, color: nod.mute),
                          children: [
                            TextSpan(text: done < count ? '첫 $count개 ' : '등록 '),
                            TextSpan(
                              text: done < count ? '$done/$count' : '$done개',
                              style: TextStyle(color: nod.ink, fontWeight: NodType.strong),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (done < count)
                        Expanded(
                          child: Text(
                            '${count - done}개 더 찍으면 +${won(st['amount'] as num)}',
                            style: const TextStyle(fontSize: 14, fontWeight: NodType.strong),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                  if (done < count) ...[const SizedBox(height: 8), StepBar(done: done, total: count, height: 5)],
                ],
              ),
            ),
            const SizedBox(height: 18),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 56,
                    child: TextButton(
                      key: const Key('scan-stop'),
                      onPressed: () => Navigator.of(context).pop(false),
                      style: TextButton.styleFrom(
                        backgroundColor: nod.fill,
                        foregroundColor: nod.ink,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        textStyle: const TextStyle(fontSize: 16, fontWeight: NodType.strong),
                      ),
                      child: const Text('그만 찍기'),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 56,
                    child: FilledButton.icon(
                      key: const Key('scan-next'),
                      onPressed: () => Navigator.of(context).pop(true),
                      style: FilledButton.styleFrom(
                        backgroundColor: nod.ink,
                        foregroundColor: nod.page,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                        textStyle: const TextStyle(fontSize: 16, fontWeight: NodType.strong),
                      ),
                      icon: const Icon(Icons.photo_camera_outlined, size: 20),
                      label: const Text('다음 제품 찍기'),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundIcon extends StatelessWidget {
  const _RoundIcon({super.key, required this.label, required this.onTap, required this.child});
  final String label;
  final VoidCallback onTap;
  final Widget child;
  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    label: label,
    child: Material(
      color: const Color(0x14FFFFFF),
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(12),
        side: const BorderSide(color: Color(0x44FFFFFF)),
      ),
      child: InkWell(
        onTap: onTap,
        customBorder: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
        child: SizedBox(width: 48, height: 48, child: Center(child: child)),
      ),
    ),
  );
}

/// "방금" 줄의 작은 사진: 최초 등록이면 +500, 등록됐으면 체크, 확인 중이면 점선
class _TrayThumb extends StatelessWidget {
  const _TrayThumb({required this.item});
  final ShotItem item;
  @override
  Widget build(BuildContext context) {
    final it = item, nod = context.nod;
    final first = it.status == 'approved' && it.reg?['is_first_registrant'] == true;
    final ok = it.status == 'approved';
    final bad = it.error != null || it.status == 'rejected' || it.status == 'needs_photo';
    Widget? badge;
    if (first) {
      badge = Container(
        height: 18,
        padding: const EdgeInsets.symmetric(horizontal: 5),
        decoration: BoxDecoration(color: nod.red, borderRadius: BorderRadius.circular(9)),
        child: Text(
          '+${gateway.rewardAmount('first_registration')}',
          style: const TextStyle(color: Colors.white, fontSize: 10, fontWeight: FontWeight.w700, height: 1.8),
        ),
      );
    } else if (ok || bad) {
      badge = Container(
        width: 18,
        height: 18,
        decoration: BoxDecoration(color: bad ? nod.red : Colors.white, shape: BoxShape.circle),
        child: Icon(bad ? Icons.priority_high : Icons.check, size: 12, color: bad ? Colors.white : _cam),
      );
    }
    return SizedBox(
      width: 44,
      height: 44,
      child: Stack(
        clipBehavior: Clip.none,
        children: [
          Positioned.fill(
            child: Container(
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: it.busy ? const Color(0xFF6A6A6A) : Colors.white, width: it.busy ? 1 : 2),
                color: const Color(0xFF2A2A2A),
              ),
              clipBehavior: Clip.antiAlias,
              child: it.busy
                  ? const Center(
                      child: Text('확인 중', style: TextStyle(color: _camMute, fontSize: 10)),
                    )
                  : it.shot.bytes != null
                  ? Image.memory(it.shot.bytes!, fit: BoxFit.cover)
                  : const ColoredBox(
                      color: Color(0xFFE9E2D6),
                      child: Center(child: Icon(Icons.inventory_2_outlined, size: 18, color: Color(0xFF6A6A6A))),
                    ),
            ),
          ),
          if (badge != null) Positioned(right: -6, top: -6, child: badge),
        ],
      ),
    );
  }
}

/// 바코드 네모: 모서리 4개, 읽기 전엔 빨간 선이 가운데에
class _FramePainter extends CustomPainter {
  _FramePainter({required this.read, required this.red, this.line = true});
  final bool read;
  final Color red;
  final bool line; // 바코드 단계: 가운데 빨간 선
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    if (read) {
      canvas.drawRRect(RRect.fromRectAndRadius(Offset.zero & s, const Radius.circular(10)), p..strokeWidth = 2.5);
      return;
    }
    const l = 28.0, r = 8.0;
    final path = Path()
      ..moveTo(0, l)
      ..lineTo(0, r)
      ..arcToPoint(const Offset(r, 0), radius: const Radius.circular(r))
      ..lineTo(l, 0)
      ..moveTo(s.width - l, 0)
      ..lineTo(s.width - r, 0)
      ..arcToPoint(Offset(s.width, r), radius: const Radius.circular(r))
      ..lineTo(s.width, l)
      ..moveTo(s.width, s.height - l)
      ..lineTo(s.width, s.height - r)
      ..arcToPoint(Offset(s.width - r, s.height), radius: const Radius.circular(r))
      ..lineTo(s.width - l, s.height)
      ..moveTo(l, s.height)
      ..lineTo(r, s.height)
      ..arcToPoint(Offset(0, s.height - r), radius: const Radius.circular(r))
      ..lineTo(0, s.height - l);
    canvas.drawPath(path, p);
    if (!line) return;
    canvas.drawLine(
      Offset(20, s.height / 2),
      Offset(s.width - 20, s.height / 2),
      Paint()
        ..color = red
        ..strokeWidth = 2,
    );
  }

  @override
  bool shouldRepaint(_FramePainter old) => old.read != read || old.red != red || old.line != line;
}

/// 찍는 법 그림 1: 세워 둔 상자 제품
class _MiniBox extends StatelessWidget {
  const _MiniBox();
  @override
  Widget build(BuildContext context) => Container(
    width: 44,
    height: 66,
    decoration: BoxDecoration(
      color: const Color(0xFFEDE6DA),
      borderRadius: BorderRadius.circular(5),
      boxShadow: const [BoxShadow(color: Color(0x1F000000), blurRadius: 8, offset: Offset(0, 4))],
    ),
    child: Column(
      children: [
        Container(
          height: 14,
          decoration: const BoxDecoration(
            color: Color(0xFF1F4E8C),
            borderRadius: BorderRadius.vertical(top: Radius.circular(5)),
          ),
        ),
      ],
    ),
  );
}

/// 찍는 법 그림 2: 바코드
class _Bars extends StatelessWidget {
  const _Bars();
  @override
  Widget build(BuildContext context) => Container(
    color: Colors.white,
    padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 4),
    child: Row(
      mainAxisAlignment: MainAxisAlignment.spaceBetween,
      children: [
        for (final w in [2.0, 1.0, 3.0, 1.0, 2.0, 1.0, 1.0, 3.0, 2.0, 1.0, 2.0, 3.0]) Container(width: w, color: const Color(0xFF111111)),
      ],
    ),
  );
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
      if (needPhoto > 0) '사진 필요 $needPhoto',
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
                          // 바코드가 있으면 더해서 바로 확인 (선택). 없으면 사람이 사진으로 확인해요
                          trailing: (it.status == 'needs_photo' && !needsFront(it.reg)) || waitsWithoutBarcode(it.reg)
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
                      '"다시 살 것"은 눌러서 바꿀 수 있어요. 바코드가 없는 제품은 사진으로 확인하고, 확인되면 적립하고 알려 드려요. 박스가 있으면 "바코드 비추기"로 더 빨리 확인돼요.',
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
