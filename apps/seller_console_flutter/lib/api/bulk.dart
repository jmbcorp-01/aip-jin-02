/// 대량 등록: 파일 읽기, 열 맞추기, 미리보기용 검사.
///
/// 서버(seller.bulk.check)는 이미 열이 맞춰진 행만 받는다. 이 파일은 엑셀·CSV·붙여넣기를 표로 읽고,
/// 어느 열이 바코드·가격인지 맞추고, 그 매핑을 다음 파일을 위해 기억한다.
library;

import 'dart:typed_data';

import 'package:excel/excel.dart';

import 'seller_api.dart';

const bulkMaxRows = 10000;

/// 서버가 받는 칸 → 화면 이름.
const bulkFields = {
  'gtin': '바코드',
  'item_price': '가격',
  'shipping': '배송비',
  'stock': '재고',
  'ship_min': '빠른 도착(일)',
  'ship_max': '늦은 도착(일)',
  'option1_name': '옵션1 이름',
  'option1_value': '옵션1 값',
  'option2_name': '옵션2 이름',
  'option2_value': '옵션2 값',
  'option_gtin': '옵션 바코드',
};

/// 옵션 칸 (이름 칸, 값 칸). 서버 aip_demo/seller_bulk.py OPT_SLOTS와 같다.
const optionSlots = [('option1_name', 'option1_value'), ('option2_name', 'option2_value')];

/// 열 이름으로 칸을 짐작한다. 모르면 null(무시).
String? guessField(String header) {
  final h = header.replaceAll(' ', '').toLowerCase();
  if (h.contains('옵션') || h.contains('option')) {
    if (h.contains('바코드') || h.contains('gtin') || h.contains('barcode')) return 'option_gtin';
    final two = h.contains('2');
    if (h.contains('이름') || h.contains('명') || h.contains('name') || h.contains('항목')) return two ? 'option2_name' : 'option1_name';
    return two ? 'option2_value' : 'option1_value';
  }
  if (h.contains('바코드') || h.contains('gtin') || h.contains('ean') || h.contains('barcode')) return 'gtin';
  if (h.contains('배송비') || h.contains('shipping') || h.contains('택배비')) return 'shipping';
  if (h.contains('빠른') || h.contains('최소도착') || h.contains('shipmin')) return 'ship_min';
  if (h.contains('늦은') || h.contains('최대도착') || h.contains('shipmax')) return 'ship_max';
  if (h.contains('판매가') || h.contains('가격') || h.contains('price') || h == '단가') return 'item_price';
  if (h.contains('재고') || h.contains('수량') || h.contains('stock') || h.contains('qty')) return 'stock';
  return null;
}

/// CSV 또는 엑셀에서 복사한 탭 구분 글. 첫 줄은 열 이름.
List<List<String>> parseDelimited(String text) {
  final src = text.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
  final firstLine = src.split('\n').first;
  final sep = firstLine.contains('\t') ? '\t' : ',';
  final rows = <List<String>>[];
  var row = <String>[];
  final cell = StringBuffer();
  var quoted = false;
  for (var i = 0; i < src.length; i++) {
    final c = src[i];
    if (quoted) {
      if (c == '"') {
        if (i + 1 < src.length && src[i + 1] == '"') {
          cell.write('"');
          i++;
        } else {
          quoted = false;
        }
      } else {
        cell.write(c);
      }
    } else if (c == '"' && cell.isEmpty) {
      quoted = true;
    } else if (c == sep) {
      row.add(cell.toString());
      cell.clear();
    } else if (c == '\n') {
      row.add(cell.toString());
      cell.clear();
      rows.add(row);
      row = <String>[];
    } else {
      cell.write(c);
    }
  }
  if (cell.isNotEmpty || row.isNotEmpty) {
    row.add(cell.toString());
    rows.add(row);
  }
  return rows.where((r) => r.any((c) => c.trim().isNotEmpty)).toList();
}

/// .xlsx 첫 시트.
List<List<String>> parseXlsx(Uint8List bytes) {
  final book = Excel.decodeBytes(bytes);
  if (book.tables.isEmpty) return [];
  final sheet = book.tables[book.tables.keys.first]!;
  String text(Data? d) {
    final v = d?.value;
    return switch (v) {
      null => '',
      IntCellValue(:final value) => '$value',
      DoubleCellValue(:final value) => value == value.roundToDouble() ? '${value.toInt()}' : '$value',
      TextCellValue() => v.value.toString(),
      _ => v.toString(),
    };
  }

  return [
    for (final r in sheet.rows)
      if (r.any((d) => text(d).trim().isNotEmpty)) [for (final d in r) text(d)],
  ];
}

/// 파일 하나를 읽은 결과.
class BulkTable {
  BulkTable(this.name, List<List<String>> all) : headers = all.isEmpty ? [] : all.first, body = all.length < 2 ? [] : all.sublist(1);
  final String name;
  final List<String> headers;
  final List<List<String>> body;

  /// 같은 양식인지 알아보는 열쇠 (열 이름을 이어 붙임). 내려받은 고칠 행 파일의 "문제" 열은 빼고 본다.
  String get signature => headers.map((h) => h.trim()).where((h) => h != fixColumn).join('|');

  /// 열 번호 → 칸. 매핑을 따라 서버에 보낼 행을 만든다. 행 번호는 엑셀과 같게 (열 이름 줄이 1행).
  List<Json> rows(Map<int, String> mapping) => [
    for (var i = 0; i < body.length; i++)
      {'row': i + 2, for (final e in mapping.entries) e.value: e.key < body[i].length ? body[i][e.key].trim() : ''},
  ];
}

// ---------------------------------------------------------------- 고칠 행 내려받기

/// 고칠 행 파일에 덧붙이는 열. 다시 올리면 무시된다(열 이름으로 짐작되지 않고, 양식 열쇠에서도 빠짐).
const fixColumn = '문제';

String _csvCell(String v) => RegExp(r'[",\n\r]').hasMatch(v) ? '"${v.replaceAll('"', '""')}"' : v;

/// 검사에서 문제가 나온 행만, 올린 파일과 같은 열 그대로 CSV로. 화면에서 고친 값은 반영하고 끝에 "문제" 열을 붙인다.
/// 엑셀에서 열어 고친 뒤 그대로 다시 올리면 된다 (엑셀이 한글을 읽도록 BOM을 붙임).
String fixRowsCsv(BulkTable t, Map<int, String> mapping, List<Json> checkedRows, {Map<int, Map<String, String>> edits = const {}, Set<int> skip = const {}}) {
  final keep = [
    for (var i = 0; i < t.headers.length; i++)
      if (t.headers[i].trim() != fixColumn) i,
  ];
  final lines = <String>[
    [for (final i in keep) t.headers[i], fixColumn].map(_csvCell).join(','),
  ];
  for (final c in checkedRows) {
    final row = c['row'] as int;
    final errs = (c['errors'] as List?) ?? const [];
    if (errs.isEmpty || skip.contains(row) || row - 2 >= t.body.length) continue;
    final src = t.body[row - 2];
    final fixed = edits[row] ?? const {};
    String value(int i) {
      final f = mapping[i];
      if (f != null && fixed.containsKey(f)) return fixed[f]!;
      return i < src.length ? src[i] : '';
    }

    final msg = [for (final e in errs) (e as Json)['message'], for (final w in (c['warnings'] as List?) ?? const []) (w as Json)['message']].join(' / ');
    lines.add([for (final i in keep) value(i), msg].map((v) => _csvCell('$v')).join(','));
  }
  return '\uFEFF${lines.join('\r\n')}\r\n';
}

// ---------------------------------------------------------------- 미리보기 검사

int? _asInt(Object? v) {
  if (v is int) return v;
  if (v is! String) return null;
  var s = v.trim().replaceAll(',', '').replaceAll('원', '');
  if (s == '무료' || s == 'free') return 0;
  if (s.endsWith('.0')) s = s.substring(0, s.length - 2);
  final digits = s.startsWith('-') ? s.substring(1) : s;
  if (digits.isEmpty || digits.split('').any((c) => c.codeUnitAt(0) < 48 || c.codeUnitAt(0) > 57)) return null;
  return int.parse(s);
}

bool _checksumOk(String g) {
  final d = g.split('').map(int.parse).toList();
  var sum = 0;
  final body = d.sublist(0, d.length - 1).reversed.toList();
  for (var i = 0; i < body.length; i++) {
    sum += body[i] * (i % 2 == 0 ? 3 : 1);
  }
  return (10 - sum % 10) % 10 == d.last;
}

bool _blank(Object? v) => v == null || (v is String && v.trim().isEmpty);

/// 서버 없이 seller.bulk.check를 흉내 낸다. [catalog]는 카탈로그 상품마다 서버가 판단한 결과
/// (tool/make_samples.py의 seller.bulk.check:catalog). 형식 검사 규칙은 서버(aip_demo/seller_bulk.py)와 같다.
/// 비서가 잡아 둔 수량 검사와 최저가 경고는 서버에서만 한다.
Json sampleBulkCheck(Json catalog, List<Json> rows) {
  final known = <String, Json>{for (final r in catalog['rows'] as List) (r as Json)['gtin'] as String: r};
  List<(String, String)> rawOpts(Json r) => [
    for (final (nf, vf) in optionSlots)
      if ('${r[nf] ?? ''}'.trim().isNotEmpty || '${r[vf] ?? ''}'.trim().isNotEmpty) ('${r[nf] ?? ''}'.trim(), '${r[vf] ?? ''}'.trim()),
  ];
  String dupKey(Json r) => '${'${r['gtin'] ?? ''}'.trim()}#${[for (final (n, v) in rawOpts(r)) '$n=${v.toLowerCase().replaceAll(' ', '')}'].join('|')}';
  final seen = <String, List<int>>{};
  for (final r in rows) {
    seen.putIfAbsent(dupKey(r), () => []).add(r['row'] as int);
  }
  final out = <Json>[];
  for (final r in rows) {
    final errs = <Json>[];
    void err(String f, String m) => errs.add({'field': f, 'message': m});
    final g = '${r['gtin'] ?? ''}'.trim();
    Json? cat;
    if (g.isEmpty) {
      err('gtin', '바코드가 비어 있음');
    } else if (g.split('').any((c) => c.codeUnitAt(0) < 48 || c.codeUnitAt(0) > 57)) {
      err('gtin', '바코드는 숫자만');
    } else if (![8, 12, 13, 14].contains(g.length)) {
      err('gtin', '바코드 자릿수 ${g.length}자리 (8·12·13·14자리)');
    } else {
      cat = known[g];
      if (cat == null) err('gtin', _checksumOk(g) ? '카탈로그에 없음 · 상품 걸기에서 등록 요청' : '바코드 체크 숫자가 맞지 않음');
    }
    final ro = rawOpts(r);
    final dk = dupKey(r);
    if (g.isNotEmpty && (seen[dk]?.length ?? 0) > 1) {
      final others = seen[dk]!.where((x) => x != r['row']).take(3).join(', ');
      err('gtin', ro.isEmpty ? '같은 바코드가 $others행에도 있음' : '같은 바코드·옵션이 $others행에도 있음');
    }
    final vals = <String, Object>{};
    for (final (f, empty, nan, neg, low) in [
      ('item_price', '가격이 비어 있음', '가격은 숫자로', '가격은 0원보다 커야 함', 1),
      ('shipping', '배송비가 비어 있음 (무료면 0)', '배송비는 숫자로', '배송비가 0보다 작음', 0),
      ('stock', '재고가 비어 있음', '재고는 숫자로', '재고가 0보다 작음', 0),
    ]) {
      if (_blank(r[f])) {
        err(f, empty);
        continue;
      }
      final v = _asInt(r[f]);
      if (v == null) {
        err(f, nan);
      } else if (v < low) {
        err(f, neg);
      } else {
        vals[f] = v;
      }
    }
    final d0 = _blank(r['ship_min']) ? 2 : _asInt(r['ship_min']);
    final d1 = _blank(r['ship_max']) ? ((d0 ?? 0) > 3 ? d0 : 3) : _asInt(r['ship_max']);
    if (d0 == null || d1 == null || !(0 <= d0 && d0 <= d1 && d1 <= 30)) {
      err('ship_min', '도착일은 0~30일, 빠른 날 ≤ 늦은 날');
    } else {
      vals['ship_days'] = [d0, d1];
    }
    String? action;
    final warns = <Json>[];
    Json? variant;
    List<String>? notes;
    final og = '${r['option_gtin'] ?? ''}'.trim();
    if (og.isNotEmpty && (!RegExp(r'^\d+$').hasMatch(og) || ![8, 12, 13, 14].contains(og.length))) {
      err('option_gtin', '옵션 바코드는 숫자 8·12·13·14자리');
    }
    if (cat != null) {
      final catErrs = cat['errors'] as List;
      // 카탈로그 결과의 옵션 판단(상품명에서 읽은 값)은 옵션 열이 없는 행에만 맞다
      errs.addAll([
        for (final e in catErrs)
          if (ro.isEmpty || !'${(e as Json)['field']}'.startsWith('option')) Map<String, dynamic>.from(e as Map),
      ]);
      action = cat['action'] as String?;
      if (ro.isEmpty) {
        warns.addAll([
          for (final w in (cat['warnings'] as List?) ?? const [])
            if ('${(w as Json)['field']}'.startsWith('option')) Map<String, dynamic>.from(w),
        ]);
        variant = cat['variant'] as Json?;
        notes = [for (final n in (cat['notes'] as List?) ?? const []) '$n'];
      } else {
        // 값 맞추기(0.5L → 500ml 등)와 분류별 필수 항목 검사는 서버에서 한다. 미리보기는 적힌 그대로 보여 준다.
        final opts = <Json>[];
        for (final (i, (n, v)) in ro.indexed) {
          final slot = optionSlots[i];
          if (n.isEmpty) {
            err(slot.$1, '옵션 이름이 비어 있음');
          } else if (v.isEmpty) {
            err(slot.$2, "'$n' 값이 비어 있음");
          } else {
            opts.add({'name': n, 'value': v});
          }
        }
        variant = {'label': opts.isEmpty ? '단일' : opts.map((o) => o['value']).join(' · '), 'options': opts, if (og.isNotEmpty) 'gtin': og};
      }
    }
    out.add({
      'row': r['row'],
      'gtin': g,
      'product_id': cat?['product_id'],
      'product_title': cat?['product_title'],
      'action': errs.isEmpty ? action : null,
      'values': vals,
      'errors': errs,
      'warnings': warns,
      if (variant != null) 'variant': variant,
      if (notes != null && notes.isNotEmpty) 'notes': notes,
    });
  }
  final byField = <String, int>{};
  var ready = 0, review = 0, update = 0, bad = 0;
  for (final c in out) {
    final e = c['errors'] as List;
    if (e.isNotEmpty) {
      bad++;
      for (final f in {for (final x in e) (x as Json)['field'] as String}) {
        byField[f] = (byField[f] ?? 0) + 1;
      }
    } else if (c['action'] == 'review') {
      review++;
    } else {
      ready++;
      if (c['action'] == 'update') update++;
    }
  }
  return {
    'spec_version': '0.2',
    'summary': {
      'rows': out.length,
      'ready': ready,
      'review': review,
      'update': update,
      'errors': bad,
      'by_field': byField,
      'products': {for (final c in out) if ((c['errors'] as List).isEmpty) c['product_id']}.length,
      'units': out.where((c) => (c['errors'] as List).isEmpty).length,
    },
    'rows': out,
  };
}
