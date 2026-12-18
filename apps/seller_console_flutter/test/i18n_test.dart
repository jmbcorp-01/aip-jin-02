import 'dart:convert';
import 'dart:io';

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
}
