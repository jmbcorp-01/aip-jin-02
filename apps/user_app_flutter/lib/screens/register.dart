import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:camera/camera.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:image_picker/image_picker.dart';

import '../a11y.dart';
import '../api/aip_api.dart';
import '../barcode.dart';
import '../main.dart';
import '../samples.dart';
import '../track.dart';
import '../ui/jelly.dart';
import '../ui/kit.dart';
import 'mission.dart';
import 'support.dart';

part 'scan.dart';

/// 등록 흐름: 이어서 찍기(찍을 때마다 바로 등록) → 찍은 제품 정리
/// 등록 칸(미션·레벨)이 다 찼으면 카메라 대신 사용기 안내를 띄운다.
Future<void> startRegistration(BuildContext context) async {
  try {
    final m = (await gateway.missionGet())['mission'] as Json;
    if (m['enabled'] == true && ((m['remaining'] as num?) ?? 1) <= 0) {
      if (context.mounted) await showSlotsFull(context, m);
      return;
    }
  } catch (_) {
    // 미션을 못 읽어도 찍기는 막지 않는다 (서버가 등록 때 다시 확인)
  }
  if (!context.mounted) return;
  await Navigator.of(context).push(MaterialPageRoute(builder: (_) => const TrackScreen('scan', child: ScanPage())));
}

/// 찍었거나 고른 사진
class Shot {
  Shot({required this.fingerprint, this.bytes, this.sample, this.barcode, this.source = 'camera'});
  final String fingerprint;

  /// camera 또는 gallery(앨범에서 고름: 검수 뒤 승인·리워드)
  final String source;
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
  track.event('photo_taken', {'kind': 'front', 'source': 'camera'});
  track.event('barcode_read', {'ok': barcode != null, 'method': 'photo'});
  return Shot(fingerprint: sha256.convert(bytes).toString(), bytes: bytes, barcode: barcode);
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
    nav.push(MaterialPageRoute(builder: (_) => const TrackScreen('scan', child: ScanPage())));
  }

  Future<void> _addBarcode({String? barcode, Shot? shot}) async {
    final s = shot ?? Shot(fingerprint: 'barcode-${DateTime.now().microsecondsSinceEpoch}');
    final r = await run(
      context,
      () => gateway.registrationAddPhotos(
        registrationId: reg!['registration_id'] as String,
        images: [PhotoInput(kind: 'barcode', fingerprint: s.fingerprint, bytes: s.bytes)],
        barcode: barcode,
        idempotencyKey: newIdempotencyKey(),
      ),
    );
    if (r != null && mounted) setState(() => reg = r['registration'] as Json);
  }

  /// 카메라로 바코드를 비추면 바로 읽음. 카메라를 못 쓰면 숫자로 적음
  Future<void> _shootBarcode() async {
    final gtin = await Navigator.of(
      context,
    ).push<String>(MaterialPageRoute(builder: (_) => BarcodeScanPage(manualEntry: () => const BarcodeNumberPage())));
    if (gtin != null)
      await _addBarcode(
        barcode: gtin,
        shot: Shot(fingerprint: 'scan-$gtin-${DateTime.now().microsecondsSinceEpoch}'),
      );
  }

  @override
  Widget build(BuildContext context) {
    final e = widget.error;
    if (e != null) {
      return StepPage(
        showBack: false,
        title: e.reason == 'ALREADY_REGISTERED' ? tr('이미 등록한 제품이에요') : tr('지금은 등록할 수 없어요'),
        primaryLabel: tr('확인'),
        onPrimary: _home,
        child: BigMessage(jelly: JellyPose.think, lines: [e.message]),
      );
    }
    final r = reg!;
    final title = (r['extracted']?['title'] as String?) ?? tr('이 제품');
    final first = gateway.rewardAmount('first_registration');
    final days = gateway.pendingDays;
    final sample = widget.shot.sample;
    switch (r['status']) {
      case 'approved' when r['is_first_registrant'] == true:
        return StepPage(
          showBack: false,
          title: tr('{0} 적립됐어요', [won(first)]),
          subtitle: tr('{0} · 처음 등록한 사람이에요', [title]),
          primaryLabel: tr('확인'),
          onPrimary: _home,
          secondaryLabel: tr('하나 더 등록'),
          onSecondary: _again,
          child: _RewardSteps(days: days),
        );
      case 'approved':
        return StepPage(
          showBack: false,
          title: tr('등록됐어요'),
          subtitle: title,
          primaryLabel: tr('확인'),
          onPrimary: _home,
          secondaryLabel: tr('하나 더 등록'),
          onSecondary: _again,
          child: BigMessage(jelly: JellyPose.nod, lines: [tr('다른 분이 먼저 등록한 제품이라 리워드는 없어요.'), tr('내 재구매 목록에는 들어갔어요.')]),
        );
      case 'pending_review':
        return StepPage(
          showBack: false,
          title: tr('확인 중이에요'),
          subtitle: title,
          primaryLabel: tr('확인'),
          onPrimary: _home,
          // 바코드가 없으면 사람이 사진으로 확인한다. 박스가 있으면 바코드를 더해 바로 확인받을 수 있다 (선택)
          secondaryLabel: r['extracted']?['gtin'] == null ? tr('바코드가 있으면 비추기') : null,
          onSecondary: r['extracted']?['gtin'] == null ? _shootBarcode : null,
          child: BigMessage(
            jelly: JellyPose.think,
            lines: [
              r['extracted']?['gtin'] == null ? tr('사진으로 어떤 제품인지 확인하고 있어요.') : tr('어떤 제품인지 한 번 더 보고 있어요.'),
              tr('처음 등록한 제품이면 확인될 때 {0}이 적립돼요. 결과는 알림으로 알려 드려요.', [won(first)]),
            ],
          ),
        );
      case 'needs_photo' when ((r['requested_photos'] as List?) ?? const []).contains('front'):
        return StepPage(
          showBack: false,
          title: tr('앞면 사진이 필요해요'),
          subtitle: tr('제품 이름이 보이게 앞면을 찍어 주세요.'),
          primaryLabel: tr('다시 찍기'),
          onPrimary: _again,
          secondaryLabel: tr('홈으로'),
          onSecondary: _home,
          child: BigMessage(jelly: JellyPose.hello, lines: [tr('앞면 사진으로 어떤 제품인지 확인해요.'), tr('바코드는 없어도 돼요.')]),
        );
      case 'needs_photo':
        return StepPage(
          showBack: false,
          title: tr('바코드도 찍어 주세요'),
          subtitle: tr('바코드는 보통 뒷면이나 바닥에 있어요.'),
          primaryLabel: tr('바코드 비추기'),
          onPrimary: _shootBarcode,
          secondaryLabel: sample?.barcodePhoto != null ? tr('샘플 바코드 사진 쓰기') : tr('나중에 할게요'),
          onSecondary: sample?.barcodePhoto != null ? () => _addBarcode(barcode: sample!.barcodePhoto) : _home,
          child: _BigTarget(icon: Icons.qr_code_scanner, onTap: _shootBarcode),
        );
      default: // rejected
        return StepPage(
          showBack: false,
          title: tr('등록하지 못했어요'),
          primaryLabel: tr('다시 찍기'),
          onPrimary: _again,
          secondaryLabel: tr('홈으로'),
          onSecondary: _home,
          child: BigMessage(
            jelly: JellyPose.oops,
            lines: [r['rejection_reason'] == 'duplicate_photo' ? tr('이미 등록에 쓰인 사진이에요. 직접 찍은 새 사진으로 해 주세요.') : tr('제품 사진이 맞는지 확인해 주세요.')],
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
      showError(context, RpcError('INVALID_REQUEST', tr('바코드 아래 숫자 8~14자리를 적어 주세요.')));
      return;
    }
    Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: tr('바코드 아래 숫자를 적어 주세요'),
      subtitle: tr('바코드 줄무늬 아래에 있는 숫자예요.'),
      primaryLabel: tr('확인'),
      onPrimary: _done,
      child: Column(
        children: [
          TextField(
            controller: _c,
            autofocus: true,
            keyboardType: TextInputType.number,
            style: const TextStyle(fontSize: 22, letterSpacing: 1),
            decoration: const InputDecoration(hintText: '8801234567893'),
            onSubmitted: (_) => _done(),
          ),
        ],
      ),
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
      ('first_registration', tr('지금 적립'), tr('{0}일 뒤 들어와요', [days])),
      ('claim_bonus', tr('판매자가 연결되면'), tr('이 제품을 파는 곳이 생기면')),
      ('first_order_bonus', tr('첫 거래가 생기면'), tr('누군가 이 제품을 사면')),
    ];
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        const Jelly(JellyPose.reward, size: 120),
        const SizedBox(height: 12),
        for (final (i, row) in rows.indexed)
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: Container(
              width: 36,
              height: 36,
              alignment: Alignment.center,
              color: i == 0 ? context.nod.ink : context.nod.fill,
              child: Text(
                '${i + 1}',
                style: TextStyle(color: i == 0 ? Theme.of(context).colorScheme.onPrimary : context.nod.ink, fontWeight: FontWeight.w600),
              ),
            ),
            title: Text(row.$2, style: const TextStyle(fontWeight: FontWeight.w600)),
            subtitle: Text(row.$3),
            trailing: Text(won(gateway.rewardAmount(row.$1)), style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w600)),
          ),
      ],
    );
  }
}
