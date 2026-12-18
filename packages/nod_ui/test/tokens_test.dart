import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

String hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0').toUpperCase()}';

void main() {
  test('색 값이 docs/brand/tokens.json과 같다', () {
    final j = jsonDecode(File('../../docs/brand/tokens.json').readAsStringSync()) as Map<String, dynamic>;
    final c = (j['color'] as Map<String, dynamic>).map((k, v) => MapEntry(k, (v as Map)['value'] as String));
    expect(hex(NodColors.black), c['black']);
    expect(hex(NodColors.gray800), c['gray800']);
    expect(hex(NodColors.gray600), c['gray600']);
    expect(hex(NodColors.gray400), c['gray400']);
    expect(hex(NodColors.gray200), c['gray200']);
    expect(hex(NodColors.gray100), c['gray100']);
    expect(hex(NodColors.white), c['white']);
    expect(hex(NodColors.red), c['red']);
    expect(hex(NodColors.redOnDark), c['redOnDark']);
    expect(hex(NodColors.redTint), c['redTint']);
    expect(hex(NodColors.sidebar), c['sidebar']);
    final d = (j['colorDark'] as Map<String, dynamic>)..remove(r'$description');
    final n = d.map((k, v) => MapEntry(k, (v as Map)['value'] as String));
    expect(hex(NodColors.darkPage), n['page']);
    expect(hex(NodColors.darkSurface), n['surface']);
    expect(hex(NodColors.darkSunk), n['sunk']);
    expect(hex(NodColors.darkInk), n['ink']);
    expect(hex(NodColors.darkInk2), n['ink2']);
    expect(hex(NodColors.darkMute), n['mute']);
    expect(hex(NodColors.darkLine), n['line']);
    expect(hex(NodColors.darkLineStrong), n['lineStrong']);
    expect(hex(NodColors.redOnDark), n['red']);
    expect(hex(NodColors.darkRedTint), n['redTint']);
    expect(hex(NodColors.darkSidebar), n['sidebar']);
  });

  test('밤 글자 대비: 글자·보조·레드가 밤 바탕에서 4.5:1 이상, 결정 버튼 흰 글자도', () {
    double ratio(Color a, Color b) {
      final x = a.computeLuminance(), y = b.computeLuminance();
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    for (final bg in [NodColors.darkSurface, NodColors.darkSunk, NodColors.darkPage]) {
      for (final c in [NodColors.darkInk, NodColors.darkInk2, NodColors.redOnDark]) {
        expect(ratio(c, bg), greaterThanOrEqualTo(4.5), reason: '${hex(c)} on ${hex(bg)}');
      }
    }
    expect(ratio(NodColors.white, NodColors.red), greaterThanOrEqualTo(4.5));
  });

  test('밤 테마: 바탕·글자·결정 버튼 색', () {
    final t = buildNodTheme(brightness: Brightness.dark);
    expect(t.colorScheme.surface, NodColors.darkSurface);
    expect(t.colorScheme.onSurface, NodColors.darkInk);
    expect(t.colorScheme.tertiary, NodColors.red);
    expect(t.colorScheme.error, NodColors.redOnDark);
    expect(t.extension<NodPalette>(), NodPalette.night);
    expect(buildNodTheme().extension<NodPalette>(), NodPalette.light);
  });

  test('글자 대비: 본문·보조·레드가 흰 바탕에서 4.5:1 이상', () {
    double lum(Color c) => c.computeLuminance();
    double ratio(Color a, Color b) {
      final x = lum(a), y = lum(b);
      return (x > y ? x + 0.05 : y + 0.05) / (x > y ? y + 0.05 : x + 0.05);
    }

    for (final c in [NodColors.black, NodColors.gray800, NodColors.gray600, NodColors.red]) {
      expect(ratio(c, NodColors.white), greaterThanOrEqualTo(4.5), reason: hex(c));
    }
    expect(ratio(NodColors.redOnDark, NodColors.black), greaterThanOrEqualTo(4.5));
  });

  test('테마 글자 굵기: 콘솔은 600까지, 사용자 앱은 제목만 700까지 (2026-12-18)', () {
    for (final d in NodDensity.values) {
      final t = buildNodTheme(density: d).textTheme;
      final max = d == NodDensity.app ? 700 : 600;
      for (final s in [t.headlineMedium, t.titleLarge, t.titleMedium, t.bodyLarge, t.labelLarge]) {
        expect((s!.fontWeight ?? FontWeight.w400).value, lessThanOrEqualTo(max));
      }
      expect((t.bodyLarge!.fontWeight ?? FontWeight.w400).value, 400);
    }
  });

  test('사용자 앱은 Pretendard를 쓰고 글꼴 파일이 있다', () {
    final t = buildNodTheme(density: NodDensity.app);
    expect(t.textTheme.bodyLarge!.fontFamily, NodType.family);
    for (final w in ['Regular', 'Medium', 'SemiBold', 'Bold']) {
      expect(File('fonts/Pretendard-$w.otf').existsSync(), isTrue, reason: w);
    }
  });

  testWidgets('로고가 그려진다', (tester) async {
    await tester.pumpWidget(
      const Directionality(
        textDirection: TextDirection.ltr,
        child: Center(child: Column(children: [NodLogo(height: 40), NodMark(size: 64)])),
      ),
    );
    expect(find.byType(NodLogo), findsOneWidget);
    expect(tester.getSize(find.byType(NodLogo)).width, closeTo(40 * NodLogo.aspectRatio, 0.01));
  });

  testWidgets('로고는 밤 테마에서 밝게 그려진다', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        theme: buildNodTheme(brightness: Brightness.dark),
        home: const Scaffold(body: NodLogo(height: 40)),
      ),
    );
    expect(find.byType(NodLogo), findsOneWidget);
  });
}
