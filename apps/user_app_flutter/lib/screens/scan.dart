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

  String get title => (reg?['extracted']?['title'] as String?) ?? shot.sample?.name ?? tr('찍은 제품');
  String? get status => reg?['status'] as String?;
}

/// 제품 하나의 상태 문구. red면 사용자가 할 일이 있음
/// 바코드 없이 사진으로 확인을 기다리는 등록 (바코드는 선택: 있으면 더해서 바로 확인받을 수 있다)
bool waitsWithoutBarcode(Json? r) => r?['status'] == 'pending_review' && r?['extracted']?['gtin'] == null;

/// 서버가 더 달라는 사진이 앞면인지 (예전 등록은 바코드)
bool needsFront(Json? r) => ((r?['requested_photos'] as List?) ?? const []).contains('front');

(String, bool) shotStatus(ShotItem it) {
  if (it.busy) return (tr('확인하는 중'), false);
  final e = it.error;
  if (e != null) {
    if (e.reason == 'PHOTO_NOT_RECENT') return (tr('방금 찍은 사진만 쓸 수 있어요'), true);
    return (e.reason == 'ALREADY_REGISTERED' ? tr('이미 등록한 제품') : e.message, true);
  }
  final r = it.reg!;
  switch (r['notice']) {
    case 'photo_seen':
      return (tr('어디서 본 사진 같아요 · 직접 찍어 주세요'), true);
    case 'photo_reused':
      return (tr('전에 올린 사진과 같아요 · 확인 중'), false);
    case 'repeat_warning':
      return (tr('비슷한 일이 반복돼 확인 중'), true);
  }
  return switch (r['status']) {
    'approved' when r['is_first_registrant'] == true => (tr('처음 올린 제품 · {0} 예정', [won(gateway.rewardAmount('first_registration'))]), false),
    'approved' => (tr('등록됨 · 다른 분이 먼저 등록'), false),
    'pending_review' when r['novelty'] == 'likely_first' =>
      (tr('처음 보는 제품 같아요 · 확인되면 {0}', [won(((r['expected_reward'] as Map?)?['amount'] as num?) ?? gateway.rewardAmount('first_registration'))]), false),
    'pending_review' when waitsWithoutBarcode(r) => (tr('사진으로 확인 중 · 확인되면 적립하고 알려 드려요'), false),
    'pending_review' => (tr('확인 중 · 확인되면 알려 드려요'), false),
    'needs_photo' when needsFront(r) => (tr('앞면 사진 필요 · 제품 앞면이 보이게 다시 찍어 주세요'), true),
    'needs_photo' => (tr('바코드 필요 · 바코드가 보이게 한 장 더'), true),
    _ => (r['rejection_reason'] == 'duplicate_photo' ? tr('이미 쓰인 사진이라 등록 못 함') : tr('등록 못 함 · 제품 사진인지 확인'), true),
  };
}

/// 찍은 제품 하나를 화면에서 어떻게 말할지 (결과 카드·결과 시트가 같이 씀)
/// 서버가 바로 판단한 novelty(first·likely_first·known·checking)를 그대로 쓴다.
class ShotView {
  const ShotView(this.pose, this.title, this.sub, {this.reward, this.red = false, this.sure = false, this.kicker});
  final JellyPose pose;
  final String title;
  final String sub;

  /// 받을(받을 수도 있는) 리워드 금액
  final int? reward;

  /// 사용자가 할 일이 있음 (빨강)
  final bool red;

  /// 리워드가 확정됨 (처음 보는 제품으로 승인)
  final bool sure;

  /// 공정 이용 안내일 때 콕 옆 작은 표시 (다시 찍어 주세요·확인 중·잠깐만요). 있으면 "공정 이용 안내 보기"도 보인다
  final String? kicker;
}

ShotView shotView(ShotItem it) {
  if (it.busy) return ShotView(JellyPose.think, tr('확인하고 있어요'), tr('잠깐이면 돼요'));
  final e = it.error;
  if (e != null) {
    if (e.reason == 'PHOTO_NOT_RECENT') {
      return ShotView(JellyPose.oops, tr('방금 찍은 사진만 쓸 수 있어요'),
          tr('찍은 지 {0}분이 넘었거나 스크린숏 같은 사진이에요. 집에 있는 제품을 지금 휴대폰 카메라로 찍어서 골라 주세요.', [gateway.assistMaxAgeMinutes]),
          red: true, kicker: tr('다시 찍어 주세요'));
    }
    return e.reason == 'ALREADY_REGISTERED'
        ? ShotView(JellyPose.nod, tr('이미 등록한 제품이에요'), tr('재구매 목록에서 볼 수 있어요'))
        : ShotView(JellyPose.oops, tr('보내지 못했어요'), e.message, red: true);
  }
  final r = it.reg!;
  final novelty = r['novelty'] as String?;
  final first = gateway.rewardAmount('first_registration');
  int? amount(Object? m) => m is Map ? (m['amount'] as num?)?.toInt() : null;
  // 공정 이용 안내: 혼내지 않고 이유와 할 일을 한 번에 (탐지 방법은 말하지 않는다)
  switch (r['notice']) {
    case 'photo_seen':
      return ShotView(JellyPose.oops, tr('이 사진, 어디서 본 것 같아요'),
          tr('다른 곳에 올라온 사진과 같아서 리워드가 안 돼요. 집에 있는 제품을 직접 찍어 주세요. 직접 찍었는데 잘못됐다면 이의 신청을 해 주세요.'),
          red: true, kicker: tr('다시 찍어 주세요'));
    case 'photo_reused':
      return ShotView(JellyPose.think, tr('전에 올린 사진과 같아요'),
          tr('같은 사진은 한 번만 리워드가 돼요. 다른 제품이라면 그 제품을 새로 찍어 주세요. 이 등록은 사람이 확인해요.'),
          kicker: tr('확인 중'));
    case 'repeat_warning':
      return ShotView(JellyPose.think, tr('리워드가 잠시 멈출 수 있어요'),
          tr('비슷한 사진이 여러 번 왔어요. 사람이 확인한 뒤 리워드가 결정돼요. 집에 있는 제품을 직접 찍으면 문제없어요.'),
          red: true, kicker: tr('잠깐만요'));
  }
  switch (r['status']) {
    case 'approved' when r['is_first_registrant'] == true || novelty == 'first':
      // 아직 돈이 들어온 게 아니다: 확인 기간 동안 문제가 생기면 취소될 수 있어 "예정"으로만 말한다
      return ShotView(JellyPose.reward, tr('처음 올린 제품이에요'), tr('문제가 없으면 {0}일 뒤 들어와요', [gateway.pendingDays]),
          reward: amount((r['reward'] as Map?)?['amount']) ?? first, sure: true);
    case 'approved':
      return ShotView(JellyPose.nod, tr('이미 있는 제품이에요'), tr('재구매 목록에 넣었어요'));
    case 'pending_review' when novelty == 'likely_first':
      final v = amount(r['expected_reward']) ?? first;
      return ShotView(JellyPose.think, tr('처음 보는 제품 같아요'), tr('확인되면 {0}을 받을 수 있어요', [won(v)]), reward: v);
    case 'pending_review' when novelty == 'known':
      return ShotView(JellyPose.think, tr('이미 있는 제품 같아요'), tr('확인되면 재구매 목록에 넣어요'));
    case 'pending_review':
      return ShotView(JellyPose.think, tr('확인하고 있어요'), tr('확인되면 알려 드려요'));
    case 'needs_photo' when needsFront(r):
      return ShotView(JellyPose.hello, tr('앞면 사진이 필요해요'), tr('제품 이름이 보이게 다시 찍어 주세요'), red: true);
    case 'needs_photo':
      return ShotView(JellyPose.hello, tr('바코드가 필요해요'), tr('홈의 할 일에서 나중에 더할 수 있어요'), red: true);
    default:
      return ShotView(JellyPose.oops, tr('등록하지 못했어요'),
          r['rejection_reason'] == 'duplicate_photo' ? tr('이미 쓰인 사진이에요') : tr('제품 사진인지 확인해 주세요'), red: true);
  }
}

/// 찍은 결과를 소리로 읽을 한 문장 (결과 카드와 같은 말)
String resultSpeech(ShotView v) => [
      v.title,
      v.sub,
      if (v.reward != null) tr('{0} 예정', [won(v.reward!)]),
    ].join('. ');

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
    it.error = RpcError('NETWORK', tr('연결이 잠깐 끊겼어요. 다시 보내 주세요.'), retryable: true);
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

  /// 테스트·화면 캡처용: 진짜 카메라 대신 이 그림을 깔고, 셔터를 누르면 [debugShot]을 찍은 사진으로 쓴다
  @visibleForTesting
  static Widget? debugCamera;
  @visibleForTesting
  static Uint8List? debugShot;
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
  bool _camOk = ScanPage.liveCamera || ScanPage.debugCamera != null;
  bool _barcodeStep = false;
  Uint8List? _front; // 찍어 둔 앞면 (바코드 단계에서 기다리는 중)
  String _frontSource = 'camera';
  String? _gtin; // 바코드 단계에서 읽힌 번호
  bool _shooting = false;
  bool _torch = false;
  ShotItem? _shown; // 위에 떠 있는 결과 카드 (카메라 화면)
  Timer? _hideT;

  @override
  void initState() {
    super.initState();
    track.event('scan_start', {'entry': 'home'});
    if (_camOk) _openFront();
    gateway.rewardLedger().then((l) {
      final n = (l['progress'] as Map?)?['approved'] as int?;
      if (n != null && mounted) setState(() => _base = n);
      // 첫 등록 전 한 번만: 콕 약속 카드 (공정 이용)
      if (n == 0 && !FairPromise.seen && mounted) showFairPromise(context);
    }, onError: (_) {});
  }

  @override
  void dispose() {
    // 한 장도 찍지 않고 나가면 "촬영 단계에서 그만둠"
    if (!_finished && _items.isEmpty) {
      track.event('scan_abandon', {'step': 'camera', 'seconds': DateTime.now().difference(_opened).inSeconds.clamp(0, 86400)});
    }
    _hideT?.cancel();
    _cam1?.dispose();
    _scanner?.dispose();
    super.dispose();
  }

  Future<void> _openFront() async {
    if (ScanPage.debugCamera != null) {
      if (_barcodeStep && mounted) setState(() => _barcodeStep = false);
      return;
    }
    final old = _scanner;
    _scanner = null;
    await old?.dispose();
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) throw CameraException('none', tr('카메라 없음'));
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
    if (!mounted || ScanPage.debugCamera != null) return;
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
    final it = ShotItem(shot, intent);
    it.onChange = () {
      if (!it.busy) {
        // 결과가 나오면 진동으로 알린다: 처음 보는 제품은 성공, 할 일이 생기면 주의
        final v = shotView(it);
        if (v.red) {
          NodHaptics.warning();
        } else if (v.reward != null) {
          NodHaptics.success();
        }
        // 화면낭독기를 쓰는 사람에게 결과를 소리로 (화면을 못 봐도 다음에 뭘 할지 알 수 있게)
        if (mounted) speak(context, resultSpeech(v));
        if (_shown == it) _hideLater();
      }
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
    // 찍기 도움(앨범)은 바코드 단계 없이 바로 보낸다 (카메라를 비추기 어려운 사람)
    if (barcode != null || !_camOk || source == 'assist') {
      if (mounted) speak(context, tr('사진을 보냈어요. 확인하고 있어요.'));
      await _complete(Shot(fingerprint: sha256.convert(bytes).toString(), bytes: bytes, barcode: barcode, source: source));
      return;
    }
    _front = bytes;
    _frontSource = source;
    if (mounted) speak(context, tr('앞면을 찍었어요. 이제 바코드를 카메라에 비추면 저절로 읽어요. 바코드가 없으면 화면 아래 바코드 없이 올리기를 눌러 주세요.'));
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
    if (_camOk) {
      // 카메라 화면: 시트로 멈추지 않고 위에 결과 카드만 띄운 채 바로 다음 제품을 찍는다
      _hideT?.cancel();
      setState(() => _shown = it);
      if (!it.busy) _hideLater();
      await _openFront();
      return;
    }
    await _showResult(it);
  }

  void _hideLater() {
    _hideT?.cancel();
    // 화면낭독기를 쓰거나 "결과 오래 보여 주기"를 켜면 다음에 찍을 때까지(또는 눌러 닫을 때까지) 둔다
    if (NodA11y.holding) return;
    _hideT = Timer(const Duration(milliseconds: 3500), () {
      if (mounted) setState(() => _shown = null);
    });
  }

  Future<void> _shoot() async {
    if (_shooting) return;
    _shooting = true;
    NodHaptics.shutter();
    try {
      final c = _cam1;
      final fake = ScanPage.debugShot;
      if (_camOk && ScanPage.debugCamera != null && fake != null) {
        await _gotFront(fake, null, 'camera_live');
      } else if (_camOk && c != null && c.value.isInitialized) {
        final f = await c.takePicture();
        final bytes = await f.readAsBytes();
        final barcode = kIsWeb ? null : await readGtinFromImage(f.path);
        if (mounted) await _gotFront(bytes, barcode, 'camera_live');
      } else if (!_camOk) {
        final s = await takePhoto(); // 카메라를 못 띄울 때: 폰 카메라 앱
        if (s != null && mounted) await _complete(s);
      }
    } catch (_) {
      if (mounted) showNodToast(context, tr('사진을 찍지 못했어요. 다시 눌러 주세요.'), error: true);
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
    speak(context, tr('바코드를 읽었어요.'));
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
            Padding(
              padding: EdgeInsets.only(bottom: 8),
              child: Text(tr('샘플 사진 고르기'), style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600)),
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
              title: Text(tr('앨범에서 고르기')),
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
    final barcode = kIsWeb ? null : await readGtinFromImage(f.path);
    // 내 정보 › 접근성 › 찍기 도움을 켠 사람의 앨범 사진은 따로 표시해 검수로 보낸다 (하루 한도 따로)
    if (mounted) await _gotFront(bytes, barcode, A11ySettings.assist.value ? 'assist' : 'gallery');
  }

  /// 찍기 도움: 앨범에서 고르기 (데모 앱이면 샘플 사진도 고를 수 있다)
  Future<void> _assistAlbum() async {
    if (!gateway.loginRequired) return _album();
    await _gallery();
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
      showDragHandle: true,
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

  /// 첫 10개 진행: 3px 가는 막대 + 한 줄 ("첫 10개 3/10 · 7개 더 찍으면 +5,000원")
  Widget _progress({required bool dark}) {
    final st = gateway.reward('starter_bonus'), ex = gateway.reward('extra_registration');
    final count = (st['count'] as num).toInt(), done = _done;
    final ink = dark ? Colors.white : context.nod.ink, mute = dark ? _camMute : context.nod.mute;
    final String right;
    if (done < count) {
      right = tr('{0}개 더 찍으면 +{1}', [count - done, won(st['amount'] as num)]);
    } else if (done < (ex['to'] as num)) {
      right = tr('{0}번째까지 개당 +{1}', [ex['to'], won(ex['amount'] as num)]);
    } else {
      right = '';
    }
    return Column(
      key: const Key('scan-progress'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (done < count)
          ClipRRect(
            borderRadius: BorderRadius.circular(2),
            child: SizedBox(
              height: 3,
              child: Stack(children: [
                Container(color: dark ? const Color(0x40FFFFFF) : context.nod.fill),
                FractionallySizedBox(widthFactor: (done / count).clamp(0.0, 1.0), child: Container(color: ink)),
              ]),
            ),
          ),
        const SizedBox(height: 8),
        Row(
          children: [
            Text.rich(
              TextSpan(
                style: TextStyle(color: mute, fontSize: 13),
                children: [
                  TextSpan(text: done < count ? tr('첫 {0}개 ', [count]) : tr('등록 ')),
                  TextSpan(
                    text: done < count ? '${done.clamp(0, count)}/$count' : tr('{0}개', [done]),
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
            tr('방금 {0}개', [_items.length]),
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
              textStyle: const TextStyle(fontFamily: NodType.family, fontSize: 14, fontWeight: NodType.strong),
            ),
            child: Text(tr('끝내기 ›')),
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
            tooltip: tr('닫기'),
            onPressed: _finish,
            icon: Icon(Icons.close, color: c),
          ),
          Expanded(
            child: Text(
              tr('제품 찍기'),
              textAlign: TextAlign.center,
              style: TextStyle(color: c, fontSize: 16, fontWeight: NodType.strong),
            ),
          ),
          // 데모 앱만: 샘플 사진 (로그인 앱은 카메라로만 찍는다. 앨범 사진은 집에 있는 제품인지 알 수 없음)
          if (dark && !gateway.loginRequired && !_barcodeStep)
            IconButton(
              key: const Key('scan-sample'),
              tooltip: tr('샘플 사진에서 고르기'),
              onPressed: _album,
              icon: Icon(Icons.photo_library_outlined, color: c, size: 22),
            ),
          if (dark && !kIsWeb)
            IconButton(
              tooltip: tr('플래시'),
              onPressed: _toggleTorch,
              icon: Icon(_torch ? Icons.flash_on : Icons.flash_off_outlined, color: c, size: 22),
            )
          else if (!(dark && !gateway.loginRequired && !_barcodeStep))
            const SizedBox(width: 48),
        ],
      ),
    );
  }

  Widget _shutter() => Semantics(
    button: true,
    label: tr('앞면 찍기'),
    child: Pressable(
      key: const Key('scan-shutter'),
      onTap: _shoot,
      haptic: false,
      scale: 0.92,
      child: Container(
        width: 80,
        height: 80,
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

  /// 찍기 도움을 켠 사람: 셔터 왼쪽에 "앨범에서" (찍은 개수는 위 진행 줄에 나온다)
  Widget _albumButton() => Semantics(
        button: true,
        label: tr('앨범에서 사진 고르기'),
        excludeSemantics: true,
        child: Pressable(
          key: const Key('scan-assist-album'),
          onTap: _assistAlbum,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 52,
              height: 52,
              decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.photo_library_outlined, color: Colors.white, size: 24),
            ),
            const SizedBox(height: 4),
            Text(tr('앨범에서'), style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: NodType.strong)),
          ]),
        ),
      );

  /// 셔터 왼쪽: 방금 찍은 사진 묶음과 개수
  Widget _stack() {
    final recent = _items.reversed.take(3).toList();
    return Semantics(
      label: tr('방금 {0}개', [_items.length]),
      child: SizedBox(
        key: const Key('scan-stack'),
        width: 64,
        height: 64,
        child: Stack(
          clipBehavior: Clip.none,
          children: [
            for (var i = recent.length - 1; i >= 0; i--)
              Positioned(
                left: 4.0 + i * 5,
                top: 8.0 - i * 4,
                child: Transform.rotate(
                  angle: i * 0.08,
                  child: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white, width: 2),
                      color: const Color(0xFF2A2A2A),
                    ),
                    clipBehavior: Clip.antiAlias,
                    child: recent[i].shot.bytes != null
                        ? Image.memory(recent[i].shot.bytes!, fit: BoxFit.cover)
                        : const ColoredBox(color: Color(0xFFE9E2D6), child: Center(child: Icon(Icons.inventory_2_outlined, size: 18, color: Color(0xFF6A6A6A)))),
                  ),
                ),
              ),
            Positioned(
              right: 0,
              top: -2,
              child: Container(
                constraints: const BoxConstraints(minWidth: 22),
                height: 22,
                padding: const EdgeInsets.symmetric(horizontal: 6),
                alignment: Alignment.center,
                decoration: BoxDecoration(color: context.nod.red, borderRadius: BorderRadius.circular(11)),
                child: Text('${_items.length}', style: const TextStyle(color: Colors.white, fontSize: 12, fontWeight: NodType.bold, fontFeatures: NodType.tabular)),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _controls() {
    if (!_barcodeStep) {
      // ① 앞면: [콕 또는 방금 찍은 사진] [셔터] [끝내기]
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Row(
          children: [
            SizedBox(
              width: 80,
              child: Align(
                alignment: Alignment.centerLeft,
                child: ValueListenableBuilder<bool>(
                  valueListenable: A11ySettings.assist,
                  builder: (context, assist, _) => assist
                      ? _albumButton()
                      : _items.isEmpty
                          ? const SizedBox(key: Key('scan-kok'), width: 56, height: 56, child: FittedBox(child: Jelly(JellyPose.hello, size: 56)))
                          : _stack(),
                ),
              ),
            ),
            const Spacer(),
            _shutter(),
            const Spacer(),
            SizedBox(
              width: 80,
              child: Align(
                alignment: Alignment.centerRight,
                child: _items.isEmpty
                    ? null
                    : Pressable(
                        key: const Key('scan-done'),
                        onTap: _finish,
                        child: Container(
                          height: 40,
                          padding: const EdgeInsets.symmetric(horizontal: 16),
                          alignment: Alignment.center,
                          decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(20)),
                          child: Text(tr('끝내기'), style: TextStyle(color: Colors.white, fontSize: 15, fontWeight: NodType.strong)),
                        ),
                      ),
              ),
            ),
          ],
        ),
      );
    }
    // ② 바코드 (있으면): 셔터 없음(비추면 저절로 읽힘). 바코드 없이 올리기 · 번호로 입력
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: 56,
            child: FilledButton(
              key: const Key('scan-nobarcode'),
              onPressed: _noBarcode,
              style: FilledButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: _cam,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.button)),
                textStyle: const TextStyle(fontFamily: NodType.family, fontSize: 17, fontWeight: NodType.bold),
              ),
              child: Text(tr('바코드 없이 올리기')),
            ),
          ),
          const SizedBox(height: 6),
          TextButton(
            key: const Key('scan-number'),
            onPressed: _number,
            style: TextButton.styleFrom(foregroundColor: _camMute, minimumSize: const Size(0, 44), textStyle: const TextStyle(fontFamily: NodType.family, fontSize: 15, fontWeight: NodType.medium)),
            child: Text(tr('번호로 입력할게요')),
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

  /// ② 위: 찍어 둔 앞면 표시. 누르면 앞면을 다시 찍는다
  Widget _frontChip() {
    final front = _front;
    return Semantics(
      button: true,
      label: tr('앞면 다시 찍기'),
      child: Pressable(
        key: const Key('scan-retake'),
        onTap: _retake,
        child: Container(
          height: 36,
          padding: const EdgeInsets.fromLTRB(4, 4, 14, 4),
          decoration: BoxDecoration(color: const Color(0x33FFFFFF), borderRadius: BorderRadius.circular(18)),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            ClipOval(child: SizedBox(width: 28, height: 28, child: front != null ? Image.memory(front, fit: BoxFit.cover) : const ColoredBox(color: Color(0xFF2A2A2A)))),
            const SizedBox(width: 8),
            Text(tr('앞면 찍었어요'), style: TextStyle(color: Colors.white, fontSize: 14, fontWeight: NodType.strong)),
            const SizedBox(width: 4),
            const Icon(Icons.check_rounded, color: Colors.white, size: 16),
            const SizedBox(width: 10),
            Text(tr('다시'), style: TextStyle(color: _camMute, fontSize: 13)),
          ]),
        ),
      ),
    );
  }

  Widget _live() {
    final read = _barcodeStep && _gtin != null;
    final c = _cam1;
    final Widget camera;
    if (ScanPage.debugCamera != null) {
      camera = ScanPage.debugCamera!;
    } else if (_barcodeStep) {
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
    final shown = _shown;
    return LayoutBuilder(builder: (context, box) {
      final w = box.maxWidth, h = box.maxHeight;
      final frame = _barcodeStep
          ? Size(math.min(320, w - 56), 170)
          : Size(math.min(280, w - 80), math.min(340, h * 0.38));
      final cy = h * 0.47;
      final rect = Rect.fromCenter(center: Offset(w / 2, cy), width: frame.width, height: frame.height);
      return Stack(
        fit: StackFit.expand,
        children: [
          camera,
          // 네모 밖은 어둡게: 어디에 담을지 한눈에
          IgnorePointer(child: CustomPaint(painter: _DimPainter(rect, radius: 24))),
          Positioned.fromRect(
            rect: rect,
            child: IgnorePointer(child: CustomPaint(painter: _FramePainter(read: read, red: context.nod.red, line: _barcodeStep))),
          ),
          // 네모 위: 큰 안내
          Positioned(
            left: 24,
            right: 24,
            bottom: h - rect.top + 20,
            child: IgnorePointer(
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Text(
                  _barcodeStep ? tr('바코드가 있으면 비춰 주세요') : tr('제품 이름이 보이게\n앞면을 담아 주세요'),
                  key: const Key('scan-guide'),
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: Colors.white, fontSize: 22, fontWeight: NodType.bold, height: 1.35, letterSpacing: -0.4),
                ),
                if (_barcodeStep) ...[
                  const SizedBox(height: 6),
                  Text(tr('읽히면 바로 올라가요'), textAlign: TextAlign.center, style: TextStyle(color: _camMute, fontSize: 15)),
                ],
              ]),
            ),
          ),
          // 네모 아래: 작은 한 줄 (바코드를 읽으면 "읽었어요")
          Positioned(
            left: 24,
            right: 24,
            top: rect.bottom + 16,
            child: IgnorePointer(
              child: Center(
                child: read
                    ? Container(
                        key: const Key('scan-read'),
                        height: 30,
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(15)),
                        child: Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.check, size: 16, color: context.nod.red),
                          const SizedBox(width: 4),
                          Text(tr('바코드 읽었어요'), style: TextStyle(color: _cam, fontSize: 13, fontWeight: NodType.strong)),
                        ]),
                      )
                    : Text(_barcodeStep ? '' : tr('바코드는 없어도 괜찮아요'), style: const TextStyle(color: _camMute, fontSize: 14)),
              ),
            ),
          ),
          SafeArea(
            child: Column(
              children: [
                _header(dark: true),
                Padding(padding: const EdgeInsets.fromLTRB(20, 0, 20, 0), child: _progress(dark: true)),
                if (_barcodeStep) ...[const SizedBox(height: 12), _frontChip()],
                const Spacer(),
                _controls(),
                const SizedBox(height: 20),
              ],
            ),
          ),
          // ③ 올린 뒤: 위에서 내려오는 흰 카드 (서버가 바로 판단한 "처음 보는 제품")
          AnimatedPositioned(
            duration: NodMotion.page,
            curve: NodMotion.ease,
            left: 16,
            right: 16,
            top: shown == null ? -160 : MediaQuery.paddingOf(context).top + 56, // 닫기 버튼은 가리지 않게
            child: shown == null ? const SizedBox.shrink() : _LiveResult(item: shown, onTap: () => setState(() => _shown = null)),
          ),
        ],
      );
    });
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
                Padding(
                  padding: EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    tr('집에 있는 제품,\n하나씩 찍어 볼까요?'),
                    style: TextStyle(fontSize: 26, fontWeight: NodType.strong, letterSpacing: -0.6, height: 1.3),
                  ),
                ),
                const SizedBox(height: 8),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 8),
                  child: Text(
                    ScanPage.liveCamera
                        ? tr('카메라를 화면에 띄울 수 없어요. 아래 버튼을 누르면 폰 카메라가 열려요. 앞면이 보이게, 바코드도 같이 보이면 더 빨라요.')
                        : tr('아래 버튼을 누르면 폰 카메라가 열려요.'),
                    style: TextStyle(fontSize: 15, color: nod.mute, height: 1.5),
                  ),
                ),
                const SizedBox(height: 20),
                NodCard(
                  margin: EdgeInsets.zero,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      step('1', tr('앞면'), tr('이름이 보이게'), const _MiniBox()),
                      const SizedBox(width: 10),
                      step('2', tr('바코드'), tr('있으면 더 빨라요'), const SizedBox(width: 64, height: 30, child: _Bars())),
                      const SizedBox(width: 10),
                      step(
                        '3',
                        tr('리워드'),
                        tr('확인되면 적립'),
                        Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              '+${won(gateway.rewardAmount('first_registration'))}',
                              style: TextStyle(color: nod.page, fontSize: 18, fontWeight: NodType.strong),
                            ),
                            Text(tr('최초 등록'), style: TextStyle(color: nod.faint, fontSize: 11)),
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
                  textStyle: const TextStyle(fontFamily: NodType.family, fontSize: 17, fontWeight: NodType.strong),
                ),
                icon: const Icon(Icons.photo_camera_outlined, size: 22),
                label: Text(_items.isEmpty ? tr('카메라 열기') : tr('다음 제품 찍기')),
              ),
            ),
          ),
          TextButton(
            key: const Key('scan-sample'),
            onPressed: _album,
            style: TextButton.styleFrom(foregroundColor: nod.mute, backgroundColor: Colors.transparent, minimumSize: const Size(0, 44)),
            child: Text(gateway.loginRequired ? tr('앨범에서 고르기 · 확인 뒤 리워드') : tr('앨범·샘플 사진에서 고르기')),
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
    final v = shotView(it);
    final gtin = (it.reg?['extracted']?['gtin'] as String?) ?? it.shot.barcode ?? it.shot.sample?.frontBarcode;
    final st = gateway.reward('starter_bonus');
    final count = (st['count'] as num).toInt(), done = widget.done();
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(20, 4, 20, 12),
        child: Column(
          key: const Key('scan-result'),
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(
              children: [
                SizedBox(width: 64, height: 58, child: FittedBox(child: Jelly(v.pose, size: 64))),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (v.kicker != null)
                        Container(
                          key: const Key('scan-result-kicker'),
                          margin: const EdgeInsets.only(bottom: 6),
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                          decoration: BoxDecoration(color: v.red ? nod.redTint : nod.fill, borderRadius: BorderRadius.circular(999)),
                          child: Text(v.kicker!, style: TextStyle(fontSize: 13, fontWeight: NodType.strong, color: v.red ? nod.red : nod.ink)),
                        ),
                      Text(v.title, key: const Key('scan-result-title'), style: const TextStyle(fontSize: 22, fontWeight: NodType.bold, letterSpacing: -0.5)),
                      const SizedBox(height: 4),
                      Text(kw(v.sub), style: TextStyle(fontSize: 15, color: v.red ? nod.red : nod.mute)),
                    ],
                  ),
                ),
              ],
            ),
            if (v.kicker != null)
              Align(
                alignment: Alignment.centerLeft,
                child: TextButton(
                  key: const Key('scan-fair-link'),
                  style: TextButton.styleFrom(minimumSize: const Size(48, 48), padding: const EdgeInsets.symmetric(horizontal: 4)),
                  onPressed: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FairUsePage())),
                  child: Text(tr('공정 이용 안내 보기')),
                ),
              ),
            const SizedBox(height: 16),
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(color: nod.fill, borderRadius: BorderRadius.circular(NodRadius.card)),
              child: Row(
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(12),
                    child: SizedBox(
                      width: 64,
                      height: 80,
                      child: it.shot.bytes != null
                          ? Image.memory(it.shot.bytes!, fit: BoxFit.cover)
                          : ColoredBox(color: nod.page, child: const Center(child: _MiniBox())),
                    ),
                  ),
                  const SizedBox(width: 14),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(it.title, maxLines: 2, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: NodType.strong, height: 1.35)),
                        if (gtin != null) ...[
                          const SizedBox(height: 4),
                          Text(tr('바코드 {0}', [gtin]), style: TextStyle(fontSize: 13, color: nod.mute, fontFeatures: NodType.tabular)),
                        ],
                      ],
                    ),
                  ),
                  if (it.busy)
                    SizedBox(width: 20, height: 20, child: CircularProgressIndicator(strokeWidth: 2, color: nod.mute))
                  else if (v.reward != null)
                    Text(
                      tr('{0} 예정', [won(v.reward!)]),
                      key: const Key('scan-result-reward'),
                      style: TextStyle(fontSize: 18, fontWeight: NodType.bold, color: nod.ink, fontFeatures: NodType.tabular),
                    ),
                ],
              ),
            ),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.fromLTRB(16, 4, 8, 4),
              constraints: const BoxConstraints(minHeight: 56),
              decoration: BoxDecoration(color: nod.fill, borderRadius: BorderRadius.circular(NodRadius.card)),
              child: Row(
                children: [
                  Expanded(child: Text(tr('다 쓰면 다시 살 거예요'), style: TextStyle(fontSize: 16))),
                  Switch(
                    key: const Key('scan-again'),
                    value: it.intent == 'yes',
                    onChanged: it.reg == null ? null : (_) => _toggleIntent(context, it, () => setState(() {})),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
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
                            TextSpan(text: done < count ? tr('첫 {0}개 ', [count]) : tr('등록 ')),
                            TextSpan(
                              text: done < count ? '$done/$count' : tr('{0}개', [done]),
                              style: TextStyle(color: nod.ink, fontWeight: NodType.strong, fontFeatures: NodType.tabular),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(width: 8),
                      if (done < count)
                        Expanded(
                          child: Text(
                            tr('{0}개 더 찍으면 +{1}', [count - done, won(st['amount'] as num)]),
                            style: const TextStyle(fontSize: 14, fontWeight: NodType.strong),
                            textAlign: TextAlign.right,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                          ),
                        ),
                    ],
                  ),
                  if (done < count) ...[const SizedBox(height: 8), StepBar(done: done, total: count, height: 4)],
                ],
              ),
            ),
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(
                  child: SizedBox(
                    height: 56,
                    child: OutlinedButton(
                      key: const Key('scan-stop'),
                      onPressed: () => Navigator.of(context).pop(false),
                      child: Text(tr('그만 찍기')),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  flex: 2,
                  child: SizedBox(
                    height: 56,
                    child: FilledButton(
                      key: const Key('scan-next'),
                      onPressed: () => Navigator.of(context).pop(true),
                      child: Text(tr('다음 제품 찍기')),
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

/// 카메라 화면 위 결과 카드: 콕 + "처음 보는 제품이에요" + 금액. 누르면 접힌다
class _LiveResult extends StatelessWidget {
  const _LiveResult({required this.item, required this.onTap});
  final ShotItem item;
  final VoidCallback onTap;
  @override
  Widget build(BuildContext context) {
    final nod = context.nod, v = shotView(item);
    return Pressable(
      key: const Key('scan-result-top'),
      onTap: onTap,
      haptic: false,
      child: Material(
        color: Colors.white,
        elevation: 0,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.card)),
        child: Semantics(
          liveRegion: true,
          child: Padding(
            padding: const EdgeInsets.fromLTRB(14, 14, 18, 14),
            child: Row(children: [
              SizedBox(width: 48, height: 44, child: FittedBox(child: Jelly(v.pose, size: 48))),
              const SizedBox(width: 12),
              Expanded(
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                  Text(v.title, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 17, fontWeight: NodType.bold, color: NodGray.g900)),
                  const SizedBox(height: 2),
                  // 콕 안내(공정 이용)는 잘리지 않게 다 보여 주고, 안내 페이지로 가는 길을 둔다
                  Text(kw(v.sub), maxLines: v.kicker == null ? 2 : 5, overflow: TextOverflow.ellipsis, style: TextStyle(fontSize: 14, color: v.red ? nod.red : NodGray.g500)),
                  if (v.kicker != null)
                    GestureDetector(
                      key: const Key('scan-live-fair'),
                      behavior: HitTestBehavior.opaque,
                      onTap: () => Navigator.of(context).push(MaterialPageRoute(builder: (_) => const FairUsePage())),
                      child: Padding(
                        padding: const EdgeInsets.only(top: 8, bottom: 2),
                        child: Text(tr('공정 이용 안내 보기') + ' ›', style: const TextStyle(fontSize: 14, fontWeight: NodType.strong, color: NodGray.g900, decoration: TextDecoration.underline)),
                      ),
                    ),
                ]),
              ),
              if (v.reward != null) ...[
                const SizedBox(width: 10),
                Text(tr('{0} 예정', [won(v.reward!)]), style: TextStyle(fontSize: 16, fontWeight: NodType.bold, color: NodGray.g900, fontFeatures: NodType.tabular)),
              ],
            ]),
          ),
        ),
      ),
    );
  }
}

/// 네모 밖을 어둡게
class _DimPainter extends CustomPainter {
  _DimPainter(this.hole, {this.radius = 24});
  final Rect hole;
  final double radius;
  @override
  void paint(Canvas canvas, Size s) {
    final path = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(Offset.zero & s)
      ..addRRect(RRect.fromRectAndRadius(hole, Radius.circular(radius)));
    canvas.drawPath(path, Paint()..color = const Color(0x8C000000));
  }

  @override
  bool shouldRepaint(_DimPainter old) => old.hole != hole;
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
                  ? Center(
                      child: Text(tr('확인 중'), style: TextStyle(color: _camMute, fontSize: 10)),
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

/// 담을 네모: 둥근 흰 테두리. 바코드 단계는 가운데 빨간 선, 읽히면 테두리가 굵어진다
class _FramePainter extends CustomPainter {
  _FramePainter({required this.read, required this.red, this.line = true});
  final bool read;
  final Color red;
  final bool line;
  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = read ? 4 : 2.5;
    canvas.drawRRect(RRect.fromRectAndRadius((Offset.zero & s).deflate(1), const Radius.circular(24)), p);
    if (!line || read) return;
    canvas.drawLine(
      Offset(24, s.height / 2),
      Offset(s.width - 24, s.height / 2),
      Paint()
        ..color = red
        ..strokeWidth = 2
        ..strokeCap = StrokeCap.round,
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
      if (first > 0) tr('{0} 예정', [won(first * gateway.rewardAmount('first_registration'))]),
      if (reviewing > 0) tr('확인 중 {0}', [reviewing]),
      if (needPhoto > 0) tr('사진 필요 {0}', [needPhoto]),
      if (failed > 0) tr('등록 못 함 {0}', [failed]),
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
                        Text(tr('{0}개 찍었어요', [items.length]), style: Theme.of(context).textTheme.headlineMedium),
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
                  SectionHead(tr('제품'), trailing: tr('다시 살 것')),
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
                                  child: Text(it.shot.sample?.barcodePhoto != null ? tr('샘플 바코드') : tr('바코드 비추기')),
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
                                  child: Text(it.intent == 'yes' ? tr('예') : tr('아니요')),
                                ),
                        );
                      },
                    ),
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 16, 24, 0),
                    child: Text(
                      tr('"다시 살 것"은 눌러서 바꿀 수 있어요. 바코드가 없는 제품은 사진으로 확인하고, 확인되면 적립하고 알려 드려요. 박스가 있으면 "바코드 비추기"로 더 빨리 확인돼요.'),
                      style: TextStyle(fontSize: 13, color: context.nod.mute, height: 1.5),
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(24, 12, 24, 16),
              child: FilledButton(key: const Key('batch-ok'), onPressed: () => Navigator.of(context).pop(), child: Text(tr('확인'))),
            ),
          ],
        ),
      ),
    );
  }
}
