import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import 'ui/kit.dart';

/// 상품 바코드 종류 (GTIN: EAN-13, EAN-8, UPC-A, UPC-E)
const productFormats = [BarcodeFormat.ean13, BarcodeFormat.ean8, BarcodeFormat.upcA, BarcodeFormat.upcE];

/// GTIN-8/12/13/14 체크 숫자 검사. 잘못 읽힌 번호를 서버에 보내지 않으려고 씀
bool isValidGtin(String code) {
  if (!RegExp(r'^\d{8}$|^\d{12,14}$').hasMatch(code)) return false;
  final digits = code.split('').map(int.parse).toList();
  final check = digits.removeLast();
  var sum = 0;
  for (var i = 0; i < digits.length; i++) {
    // 오른쪽(체크 숫자 바로 앞)부터 3, 1, 3, 1 … 가중치
    final fromRight = digits.length - 1 - i;
    sum += digits[i] * (fromRight.isEven ? 3 : 1);
  }
  return (10 - sum % 10) % 10 == check;
}

/// 읽힌 값 중 첫 번째 유효한 GTIN
String? firstGtin(Iterable<Barcode> codes) {
  for (final c in codes) {
    final v = c.rawValue;
    if (v != null && isValidGtin(v)) return v;
  }
  return null;
}

/// 찍어 둔 사진 파일에서 바코드 읽기 (안드로이드·iOS). 웹은 지원하지 않아 null
Future<String?> readGtinFromImage(String path) async {
  if (kIsWeb) return null;
  final controller = MobileScannerController(formats: productFormats, autoStart: false);
  try {
    final capture = await controller.analyzeImage(path);
    return capture == null ? null : firstGtin(capture.barcodes);
  } catch (_) {
    return null; // 못 읽으면 서버가 바코드 사진을 다시 요청함
  } finally {
    await controller.dispose();
  }
}

/// 카메라로 바코드를 비추면 바로 읽고 닫히는 화면. 읽은 GTIN을 돌려줌
class BarcodeScanPage extends StatefulWidget {
  const BarcodeScanPage({super.key, this.manualEntry});

  /// "숫자로 적을게요"를 눌렀을 때 열 화면 (카메라를 못 쓸 때)
  final Widget Function()? manualEntry;
  @override
  State<BarcodeScanPage> createState() => _BarcodeScanPageState();
}

class _BarcodeScanPageState extends State<BarcodeScanPage> {
  final _controller = MobileScannerController(formats: productFormats, detectionSpeed: DetectionSpeed.noDuplicates);
  bool _done = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  void _onDetect(BarcodeCapture capture) {
    final gtin = firstGtin(capture.barcodes);
    if (gtin == null || _done) return;
    _done = true;
    Navigator.of(context).pop(gtin);
  }

  Future<void> _manual() async {
    final page = widget.manualEntry;
    if (page == null) return;
    final v = await Navigator.of(context).push<String>(MaterialPageRoute(builder: (_) => page()));
    if (v != null && mounted) Navigator.of(context).pop(v);
  }

  @override
  Widget build(BuildContext context) {
    return StepPage(
      title: tr('바코드를 비춰 주세요'),
      subtitle: tr('네모 안에 들어오면 저절로 읽혀요.'),
      secondaryLabel: widget.manualEntry != null ? tr('숫자로 적을게요') : null,
      onSecondary: _manual,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(4),
        child: Stack(fit: StackFit.expand, children: [
          MobileScanner(
            controller: _controller,
            onDetect: _onDetect,
            errorBuilder: (context, error) => Container(
              color: context.nod.fill,
              alignment: Alignment.center,
              padding: const EdgeInsets.all(24),
              child: Text(tr('카메라를 쓸 수 없어요.\n아래 "숫자로 적을게요"를 눌러 주세요.'), textAlign: TextAlign.center, style: TextStyle(color: context.nod.ink)),
            ),
          ),
          IgnorePointer(
            child: Center(
              child: Container(
                width: 260,
                height: 140,
                decoration: BoxDecoration(border: Border.all(color: Colors.white, width: 3)),
              ),
            ),
          ),
        ]),
      ),
    );
  }
}
