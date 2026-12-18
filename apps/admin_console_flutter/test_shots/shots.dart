// 화면 캡처 공용: 실제 글꼴(Pretendard + 시스템에 없는 글자는 Noto)을 읽고 RepaintBoundary를 PNG로 저장.
// 일반 시험(flutter test)에는 들어가지 않는다. 실행: flutter test test_shots/
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

final outDir = Platform.environment['SHOTS_DIR'] ?? '/tmp/nod-shots';

Future<void> _font(String family, List<String> paths) async {
  final l = FontLoader(family);
  for (final p in paths) {
    if (File(p).existsSync()) l.addFont(Future.value(ByteData.sublistView(File(p).readAsBytesSync())));
  }
  await l.load();
}

Future<void> loadRealFonts(WidgetTester t) async {
  await t.runAsync(() async {
    const pre = '../../packages/nod_ui/fonts';
    await _font(NodType.family, ['$pre/Pretendard-Regular.otf', '$pre/Pretendard-Medium.otf', '$pre/Pretendard-SemiBold.otf', '$pre/Pretendard-Bold.otf']);
    await _font('MaterialIcons', ['/opt/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf']);
    await _font('Roboto', ['/opt/flutter/bin/cache/artifacts/material_fonts/Roboto-Regular.ttf', '/opt/flutter/bin/cache/artifacts/material_fonts/Roboto-Bold.ttf']);
    await _font('Noto Sans CJK', ['/usr/share/fonts/opentype/noto/NotoSansCJK-Regular.ttc', '/usr/share/fonts/opentype/noto/NotoSansCJK-Bold.ttc']);
    await _font('Noto Sans Thai', ['/usr/share/fonts/truetype/noto/NotoSansThai-Regular.ttf', '/usr/share/fonts/truetype/noto/NotoSansThai-Bold.ttf']);
    await _font('Noto Sans Devanagari', ['/usr/share/fonts/truetype/noto/NotoSansDevanagari-Regular.ttf', '/usr/share/fonts/truetype/noto/NotoSansDevanagari-Bold.ttf']);
  });
  NodType.fallback = const ['Noto Sans CJK', 'Noto Sans Thai', 'Noto Sans Devanagari'];
}

final shotKey = GlobalKey();

/// 캡처할 화면은 이것으로 감싼다
Widget framed(Widget w) => RepaintBoundary(key: shotKey, child: w);

/// 화면 전체를 PNG로 (기기 픽셀 2배)
Future<void> shoot(WidgetTester t, String name) async {
  await t.pump();
  final ro = shotKey.currentContext!.findRenderObject()! as RenderRepaintBoundary;
  await t.runAsync(() async {
    final img = await ro.toImage(pixelRatio: 2);
    final png = await img.toByteData(format: ui.ImageByteFormat.png);
    Directory(outDir).createSync(recursive: true);
    File('$outDir/$name.png').writeAsBytesSync(png!.buffer.asUint8List());
  });
}
