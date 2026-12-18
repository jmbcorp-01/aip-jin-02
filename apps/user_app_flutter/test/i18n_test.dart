import 'dart:convert';
import 'dart:io';

import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/language.dart';
import 'package:aip_user_app/screens/rewards.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

/// 화면 코드의 tr('...') 원문 (따옴표 안 글자만. \n·\' 정도만 풀어 준다)
Set<String> sourceKeys() {
  final pat = RegExp(r"""\btr\(\s*'((?:[^'\\\n]|\\.)*)'""");
  final keys = <String>{};
  for (final dir in ['lib', '../../packages/nod_ui/lib']) {
    for (final f in Directory(dir).listSync(recursive: true).whereType<File>().where((f) => f.path.endsWith('.dart'))) {
      for (final m in pat.allMatches(f.readAsStringSync())) {
        final raw = m.group(1)!;
        if (raw.contains(r'\u') || raw.contains(r'$')) continue; // 특수 글자·끼워 넣기는 건너뜀
        keys.add(raw.replaceAll(r'\n', '\n').replaceAll(r"\'", "'"));
      }
    }
  }
  return keys..remove('원문');
}

List<String> holes(String s) => RegExp(r'\{\d+\}').allMatches(s).map((m) => m.group(0)!).toList()..sort();

void main() {
  final keys = sourceKeys();
  for (final l in nodLangs.where((l) => l.code != 'ko')) {
    test('${l.code}: 화면 글자가 모두 번역되어 있고 {0} 자리가 같다', () {
      final table = (jsonDecode(File('assets/i18n/${l.code}.json').readAsStringSync()) as Map).cast<String, String>();
      final missing = keys.where((k) => !table.containsKey(k)).toList();
      expect(missing, isEmpty, reason: '번역 빠짐');
      final broken = [for (final e in table.entries) if (holes(e.key).join() != holes(e.value).join()) e.key];
      expect(broken, isEmpty, reason: '{0} 자리 다름');
    });
  }

  testWidgets('언어 화면에서 고르면 앱 글자가 바로 그 언어로 바뀌고 저장된다', (t) async {
    gateway = MockGateway();
    String? saved = 'none';
    NodI18n.instance.saver = (c) async => saved = c;
    addTearDown(() async {
      NodI18n.instance.saver = null;
      await NodI18n.instance.use('ko');
    });
    await t.pumpWidget(const MaterialApp(home: LanguagePage()));
    expect(find.text('언어'), findsOneWidget);
    expect(find.text('English'), findsWidgets); // 시험 기기 언어도 영어
    await t.runAsync(() => NodI18n.instance.pick('en'));
    await t.pumpWidget(const MaterialApp(home: LanguagePage()));
    await t.pump();
    expect(NodI18n.instance.code, 'en');
    expect(saved, 'en');
    expect(find.text('Language'), findsOneWidget);
    expect(find.text('Use phone language'), findsOneWidget);
  });

  test('나라별 통화: 꺼져 있으면 원화, 켜고 베트남에 살면 ≈ 동(₫), 한국은 원화', () async {
    final g = MockGateway();
    gateway = g;
    expect(rewardLocal(12500), isNull);
    expect(rewardWon(12500), '12,500원');
    g.policy['fx'] = {
      'enabled': true,
      'margin': {'reward_pct': -1.0, 'sale_pct': 2.0},
      'countries': {
        'VN': {'currency': 'VND', 'digits': 0, 'round': 100, 'reward': true, 'sale': true, 'per_krw': 17.9},
        'US': {'currency': 'USD', 'digits': 2, 'reward': false, 'sale': true, 'per_krw': 0.00069},
      },
    };
    expect(rewardLocal(12500), isNull); // 한국에 사는 사람
    g.me = {'country': 'VN'};
    expect(rewardLocal(12500), '≈ 221,500\u00A0₫'); // 12,500 × 17.9 × 0.99 → 100동 단위
    await NodI18n.instance.use('vi');
    expect(rewardWon(12500), '≈ 221.500\u00A0₫');
    await NodI18n.instance.use('ko');
    g.me = {'country': 'US'};
    expect(rewardLocal(1000), isNull); // 미국은 리워드 꺼짐
  });
}
