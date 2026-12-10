import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../api/aip_api.dart';
import '../barcode.dart';
import '../main.dart';
import '../samples.dart';
import '../ui/kit.dart';

/// 등록 흐름: 사진(1/2) → 다시 살 건가요?(2/2) → 확인 중 → 결과
void startRegistration(BuildContext context) {
  Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PhotoStep()));
}

/// 찍었거나 고른 사진
class Shot {
  Shot({required this.fingerprint, this.bytes, this.sample, this.barcode});
  final String fingerprint;
  final Uint8List? bytes;
  final Sample? sample;

  /// 사진에서 읽힌 바코드 (휴대폰에서 바로 읽음)
  final String? barcode;
}

Future<Shot?> takePhoto() async {
  final f = await ImagePicker().pickImage(source: ImageSource.camera, maxWidth: 1600, imageQuality: 85);
  if (f == null) return null;
  final bytes = await f.readAsBytes();
  final barcode = await readGtinFromImage(f.path);
  return Shot(fingerprint: sha256.convert(bytes).toString(), bytes: bytes, barcode: barcode);
}

class PhotoStep extends StatelessWidget {
  const PhotoStep({super.key});

  Future<void> _shoot(BuildContext context) async {
    final shot = await takePhoto();
    if (shot != null && context.mounted) _next(context, shot);
  }

  void _next(BuildContext context, Shot shot) =>
      Navigator.of(context).push(MaterialPageRoute(builder: (_) => AskStep(shot: shot)));

  Future<void> _sample(BuildContext context) async {
    final s = await showModalBottomSheet<Sample>(
      context: context,
      showDragHandle: true,
      builder: (c) => SafeArea(
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          const Padding(padding: EdgeInsets.only(bottom: 8), child: Text('샘플 사진 고르기', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
          for (final s in samples)
            ListTile(
              leading: const Icon(Icons.image_outlined),
              title: Text(s.name),
              subtitle: Text(s.hint),
              onTap: () => Navigator.of(c).pop(s),
            ),
          const SizedBox(height: 12),
        ]),
      ),
    );
    if (s != null && context.mounted) {
      // 샘플은 매번 새로 찍은 사진으로 친다 (같은 사진 재사용 검사는 내 사진으로 시험)
      _next(context, Shot(fingerprint: 'sample-${s.id}-${DateTime.now().microsecondsSinceEpoch}', sample: s));
    }
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      step: '1/2',
      title: '제품 앞면을 찍어 주세요',
      subtitle: '바코드까지 보이면 더 빨라요.',
      primaryLabel: '사진 찍기',
      onPrimary: () => _shoot(context),
      secondaryLabel: '샘플 사진으로 해 보기',
      onSecondary: () => _sample(context),
      child: _BigTarget(icon: Icons.photo_camera_outlined, onTap: () => _shoot(context)),
    );
  }
}

class _BigTarget extends StatelessWidget {
  const _BigTarget({required this.icon, required this.onTap});
  final IconData icon;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    return InkWell(
      borderRadius: BorderRadius.circular(4),
      onTap: onTap,
      child: Ink(
        decoration: BoxDecoration(color: context.nod.fill, borderRadius: BorderRadius.circular(4)),
        child: Center(child: Icon(icon, size: 96, color: context.nod.ink)),
      ),
    );
  }
}

class AskStep extends StatelessWidget {
  const AskStep({super.key, required this.shot});
  final Shot shot;

  void _answer(BuildContext context, String intent) {
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ProcessingPage(shot: shot, intent: intent)));
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      step: '2/2',
      title: '다 쓰면 다시 살 건가요?',
      subtitle: '"네"라고 하면 비서가 떨어질 때쯤 챙겨요.',
      primaryLabel: '네, 또 살 거예요',
      onPrimary: () => _answer(context, 'yes'),
      secondaryLabel: '아니요',
      onSecondary: () => _answer(context, 'no'),
      child: Center(child: _Thumb(shot: shot)),
    );
  }
}

class _Thumb extends StatelessWidget {
  const _Thumb({required this.shot});
  final Shot shot;

  @override
  Widget build(BuildContext context) {
    return ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: SizedBox(
        width: 180,
        height: 180,
        child: shot.bytes != null
            ? Image.memory(shot.bytes!, fit: BoxFit.cover)
            : Container(
                color: context.nod.fill,
                alignment: Alignment.center,
                child: Text(shot.sample?.name ?? '', style: TextStyle(color: context.nod.ink, fontSize: 18, fontWeight: FontWeight.w600)),
              ),
      ),
    );
  }
}

/// 서버 판정을 기다리는 화면. 끝나면 결과 화면으로 바뀜
class ProcessingPage extends StatefulWidget {
  const ProcessingPage({super.key, required this.shot, required this.intent});
  final Shot shot;
  final String intent;
  @override
  State<ProcessingPage> createState() => _ProcessingPageState();
}

class _ProcessingPageState extends State<ProcessingPage> {
  @override
  void initState() {
    super.initState();
    _run();
  }

  Future<void> _run() async {
    final started = DateTime.now();
    Json? reg;
    RpcError? err;
    try {
      reg = (await gateway.registrationCreate(
        images: [PhotoInput(kind: 'front', fingerprint: widget.shot.fingerprint)],
        barcode: widget.shot.barcode ?? widget.shot.sample?.frontBarcode, // 앞면에서 읽힌 바코드 (온디바이스)
        repurchaseIntent: widget.intent,
        idempotencyKey: newIdempotencyKey(),
      ))['registration'] as Json;
    } on RpcError catch (e) {
      err = e;
    }
    // 너무 빨리 바뀌면 무슨 일이 있었는지 모르므로 잠깐은 보여 준다
    final left = const Duration(milliseconds: 900) - DateTime.now().difference(started);
    if (!left.isNegative) await Future<void>.delayed(left);
    if (!mounted) return;
    Navigator.of(context).pushReplacement(MaterialPageRoute(builder: (_) => ResultPage(registration: reg, error: err, shot: widget.shot)));
  }

  @override
  Widget build(BuildContext context) {
    return const StepPage(
      showBack: false,
      title: '확인하고 있어요',
      subtitle: '같은 제품이 있는지 보고, 종류를 알아서 정해요.',
      child: Center(child: SizedBox(width: 64, height: 64, child: CircularProgressIndicator(strokeWidth: 6))),
    );
  }
}

class ResultPage extends StatefulWidget {
  const ResultPage({super.key, this.registration, this.error, required this.shot});
  final Json? registration;
  final RpcError? error;
  final Shot shot;
  @override
  State<ResultPage> createState() => _ResultPageState();
}

class _ResultPageState extends State<ResultPage> {
  late Json? reg = widget.registration;

  void _home() => Navigator.of(context).popUntil((r) => r.isFirst);
  void _again() {
    final nav = Navigator.of(context);
    nav.popUntil((r) => r.isFirst);
    nav.push(MaterialPageRoute(builder: (_) => const PhotoStep()));
  }

  Future<void> _addBarcode({String? barcode, Shot? shot}) async {
    final s = shot ?? Shot(fingerprint: 'barcode-${DateTime.now().microsecondsSinceEpoch}');
    final r = await run(context, () => gateway.registrationAddPhotos(
          registrationId: reg!['registration_id'] as String,
          images: [PhotoInput(kind: 'barcode', fingerprint: s.fingerprint)],
          barcode: barcode,
          idempotencyKey: newIdempotencyKey(),
        ));
    if (r != null && mounted) setState(() => reg = r['registration'] as Json);
  }

  /// 카메라로 바코드를 비추면 바로 읽음. 카메라를 못 쓰면 숫자로 적음
  Future<void> _shootBarcode() async {
    final gtin = await Navigator.of(context).push<String>(
      MaterialPageRoute(builder: (_) => BarcodeScanPage(manualEntry: () => const BarcodeNumberPage())),
    );
    if (gtin != null) await _addBarcode(barcode: gtin, shot: Shot(fingerprint: 'scan-$gtin-${DateTime.now().microsecondsSinceEpoch}'));
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.error;
    if (e != null) {
      return StepPage(
        showBack: false,
        title: e.reason == 'ALREADY_REGISTERED' ? '이미 등록한 제품이에요' : '지금은 등록할 수 없어요',
        primaryLabel: '확인',
        onPrimary: _home,
        child: BigMessage(icon: Icons.info_outline, color: context.nod.fill, lines: [e.message]),
      );
    }
    final r = reg!;
    final title = (r['extracted']?['title'] as String?) ?? '이 제품';
    final first = gateway.rewardAmount('first_registration');
    final days = gateway.pendingDays;
    final sample = widget.shot.sample;
    switch (r['status']) {
      case 'approved' when r['is_first_registrant'] == true:
        return StepPage(
          showBack: false,
          title: '${won(first)} 적립됐어요',
          subtitle: '$title · 처음 등록한 사람이에요',
          primaryLabel: '확인',
          onPrimary: _home,
          secondaryLabel: '하나 더 등록',
          onSecondary: _again,
          child: _RewardSteps(days: days),
        );
      case 'approved':
        return StepPage(
          showBack: false,
          title: '등록됐어요',
          subtitle: title,
          primaryLabel: '확인',
          onPrimary: _home,
          secondaryLabel: '하나 더 등록',
          onSecondary: _again,
          child: BigMessage(icon: Icons.check, color: context.nod.ink, lines: ['다른 분이 먼저 등록한 제품이라 리워드는 없어요.', '내 재구매 목록에는 들어갔어요.']),
        );
      case 'pending_review':
        return StepPage(
          showBack: false,
          title: '확인 중이에요',
          subtitle: title,
          primaryLabel: '확인',
          onPrimary: _home,
          child: BigMessage(icon: Icons.hourglass_top, color: context.nod.fill, lines: ['어떤 제품인지 한 번 더 보고 있어요.', '처음 등록한 제품이면 승인될 때 ${won(first)}이 적립돼요.']),
        );
      case 'needs_photo':
        return StepPage(
          showBack: false,
          title: '바코드도 찍어 주세요',
          subtitle: '바코드는 보통 뒷면이나 바닥에 있어요.',
          primaryLabel: '바코드 비추기',
          onPrimary: _shootBarcode,
          secondaryLabel: sample?.barcodePhoto != null ? '샘플 바코드 사진 쓰기' : '나중에 할게요',
          onSecondary: sample?.barcodePhoto != null ? () => _addBarcode(barcode: sample!.barcodePhoto) : _home,
          child: _BigTarget(icon: Icons.qr_code_scanner, onTap: _shootBarcode),
        );
      default: // rejected
        return StepPage(
          showBack: false,
          title: '등록하지 못했어요',
          primaryLabel: '다시 찍기',
          onPrimary: _again,
          secondaryLabel: '홈으로',
          onSecondary: _home,
          child: BigMessage(
            icon: Icons.close,
            color: context.nod.red,
            lines: [r['rejection_reason'] == 'duplicate_photo' ? '이미 등록에 쓰인 사진이에요. 직접 찍은 새 사진으로 해 주세요.' : '제품 사진이 맞는지 확인해 주세요.'],
          ),
        );
    }
  }
}

/// 바코드 아래 숫자 입력 (카메라를 못 쓸 때)
class BarcodeNumberPage extends StatefulWidget {
  const BarcodeNumberPage({super.key});
  @override
  State<BarcodeNumberPage> createState() => _BarcodeNumberPageState();
}

class _BarcodeNumberPageState extends State<BarcodeNumberPage> {
  final _c = TextEditingController();

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  void _done() {
    final v = _c.text.replaceAll(RegExp(r'\D'), '');
    if (!RegExp(r'^\d{8,14}$').hasMatch(v)) {
      showError(context, RpcError('INVALID_REQUEST', '바코드 아래 숫자 8~14자리를 적어 주세요.'));
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: '바코드 아래 숫자를 적어 주세요',
      subtitle: '바코드 줄무늬 아래에 있는 숫자예요.',
      primaryLabel: '확인',
      onPrimary: _done,
      child: Column(children: [
        TextField(
          controller: _c,
          autofocus: true,
          keyboardType: TextInputType.number,
          style: const TextStyle(fontSize: 22, letterSpacing: 1),
          decoration: const InputDecoration(hintText: '8801234567893'),
          onSubmitted: (_) => _done(),
        ),
      ]),
    );
  }
}

/// 분할 지급 3단계
class _RewardSteps extends StatelessWidget {
  const _RewardSteps({required this.days});
  final int days;

  @override
  Widget build(BuildContext context) {
    final rows = [
      ('first_registration', '지금 적립', '$days일 뒤 들어와요'),
      ('claim_bonus', '판매자가 연결되면', '이 제품을 파는 곳이 생기면'),
      ('first_order_bonus', '첫 거래가 생기면', '누군가 이 제품을 사면'),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        for (final (i, row) in rows.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              color: i == 0 ? context.nod.ink : context.nod.fill,
              child: Text('${i + 1}', style: TextStyle(color: i == 0 ? Theme.of(context).colorScheme.onPrimary : context.nod.ink, fontWeight: FontWeight.w600)),
            ),
            title: Text(row.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(row.$3),
            trailing: Text(won(gateway.rewardAmount(row.$1)), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}
