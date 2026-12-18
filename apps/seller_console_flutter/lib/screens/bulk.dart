import 'dart:convert';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../api/bulk.dart';
import '../api/seller_api.dart';
import '../ui/download.dart';
import '../ui/kit.dart';

/// 대량 등록 (PC): 1 파일 올리기 → 2 확인·수정 → 3 등록.
/// 문제 있는 행만 보여 주고 그 칸을 바로 고치게 한다. 문제없는 행은 먼저 걸고, 빠진 행은 이어서 고친다.
class BulkPage extends StatefulWidget {
  const BulkPage({super.key, required this.api});
  final SellerApi api;

  @override
  State<BulkPage> createState() => _BulkPageState();
}

const _required = ['gtin', 'item_price', 'shipping', 'stock'];
const _filterNames = {'gtin': '바코드', 'item_price': '가격', 'stock': '재고', 'shipping': '배송비', 'ship_min': '도착일'};

class _BulkPageState extends State<BulkPage> {
  BulkTable? table;
  Map<int, String> mapping = {};
  bool remembered = false;
  Json? checked;
  Json? job;
  final Set<int> excluded = {}; // 판매자가 뺀 행
  final Set<int> applied = {}; // 이미 등록한 행
  final Map<int, Map<String, String>> edits = {};
  String? filter;
  String? error;
  bool busy = false;
  final paste = TextEditingController();

  int get step => job != null ? 3 : (checked != null ? 2 : 1);

  // ---------------------------------------------------------------- 1. 파일

  Future<void> _load(String name, List<List<String>> all) async {
    if (all.length < 2) {
      setState(() => error = '열 이름 줄과 상품 행이 한 줄 이상 있어야 합니다.');
      return;
    }
    if (all.length - 1 > bulkMaxRows) {
      setState(() => error = '한 파일 최대 ${fmt(bulkMaxRows)}행입니다. 이 파일은 ${fmt(all.length - 1)}행이라 나눠 올려 주세요.');
      return;
    }
    final t = BulkTable(name, all);
    var m = <int, String>{};
    var mem = false;
    try {
      final saved = (await SharedPreferences.getInstance()).getString('bulk_mapping:${t.signature}');
      if (saved != null) {
        m = {for (final e in (jsonDecode(saved) as Map).entries) int.parse(e.key as String): e.value as String};
        mem = true;
      }
    } catch (_) {
      // 기억해 둔 설정을 못 읽으면 열 이름으로 다시 짐작한다.
    }
    if (m.isEmpty) {
      for (var i = 0; i < t.headers.length; i++) {
        final f = guessField(t.headers[i]);
        if (f != null && !m.containsValue(f)) m[i] = f;
      }
    }
    setState(() {
      table = t;
      mapping = m;
      remembered = mem;
      checked = null;
      job = null;
      excluded.clear();
      applied.clear();
      edits.clear();
      filter = null;
      error = null;
    });
  }

  Future<void> _pick() async {
    final files = await FilePicker.pickFiles(type: FileType.custom, allowedExtensions: ['xlsx', 'csv', 'tsv', 'txt']);
    if (files.isEmpty) return;
    final f = files.first;
    try {
      final bytes = await f.xFile.readAsBytes();
      final rows = f.name.toLowerCase().endsWith('.xlsx') ? parseXlsx(bytes) : parseDelimited(utf8.decode(bytes, allowMalformed: true));
      await _load(f.name, rows);
    } catch (e) {
      setState(() => error = '파일을 읽지 못했습니다. 엑셀(.xlsx)이나 CSV로 저장해 다시 올려 주세요.');
    }
  }

  Future<void> _sample() async => _load('샘플_상품목록.csv', parseDelimited(await rootBundle.loadString('assets/sample_bulk.csv')));

  // ---------------------------------------------------------------- 2. 검사

  List<Json> _rows() {
    final all = table!.rows(mapping);
    return [
      for (final r in all)
        if (!excluded.contains(r['row']) && !applied.contains(r['row'])) {...r, ...?edits[r['row']]},
    ];
  }

  Future<void> _check() async {
    final missing = [
      for (final f in _required)
        if (!mapping.containsValue(f)) bulkFields[f]!,
    ];
    if (missing.isNotEmpty) {
      setState(() => error = '${missing.join(', ')} 열을 골라 주세요.');
      return;
    }
    setState(() {
      busy = true;
      error = null;
    });
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString('bulk_mapping:${table!.signature}', jsonEncode({for (final e in mapping.entries) '${e.key}': e.value}));
    } catch (_) {
      // 설정을 못 남겨도 검사는 한다.
    }
    try {
      final rows = _rows();
      final r = rows.isEmpty ? null : await widget.api.read('seller.bulk.check', {'rows': rows});
      setState(() => checked = r ?? {'summary': {}, 'rows': []});
    } on RpcError catch (e) {
      setState(() => error = e.message);
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _edit(Json row, String field) async {
    final original = (table!.rows(mapping).firstWhere((r) => r['row'] == row['row']))[field] as String? ?? '';
    final suggested = [for (final x in (row['suggestions'] as List?) ?? const []) if ((x as Json)['field'] == field) '${(x['values'] as List).first}'].firstOrNull;
    final c = TextEditingController(text: edits[row['row']]?[field] ?? (original.isEmpty ? suggested ?? '' : original));
    final v = await showDialog<String>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text('${row['row']}행 ${bulkFields[field]}'),
        content: SizedBox(
          width: 360,
          child: TextField(
            controller: c,
            autofocus: true,
            decoration: InputDecoration(
              helperText: field == 'shipping'
                  ? '무료면 0'
                  : [for (final x in (row['suggestions'] as List?) ?? const []) if ((x as Json)['field'] == field) '제안: ${(x['values'] as List).join(', ')}'].firstOrNull,
            ),
            onSubmitted: (s) => Navigator.pop(context, s),
          ),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context), child: const Text('취소')),
          FilledButton(onPressed: () => Navigator.pop(context, c.text), child: const Text('고치기')),
        ],
      ),
    );
    if (v == null) return;
    edits.putIfAbsent(row['row'] as int, () => {})[field] = v.trim();
    await _check();
  }

  Future<void> _exclude(int row) async {
    excluded.add(row);
    await _check();
  }

  // ---------------------------------------------------------------- 3. 등록

  List<Json> get _okRows {
    final good = {
      for (final c in (checked?['rows'] as List? ?? const []))
        if (((c as Json)['errors'] as List).isEmpty) c['row'] as int,
    };
    return [
      for (final r in _rows())
        if (good.contains(r['row'])) r,
    ];
  }

  Future<void> _apply() async {
    final ok = _okRows;
    setState(() => busy = true);
    await runAction(context, () async {
      final r = await widget.api.write('seller.bulk.apply', {'rows': ok, 'file_name': table!.name});
      setState(() {
        job = r['job'] as Json;
        applied.addAll(ok.map((r) => r['row'] as int)); // 걸린 행은 빼고, 남은 행만 이어서 고친다
      });
    });
    if (mounted) setState(() => busy = false);
  }

  /// 문제 있는 행만 올린 파일과 같은 열로 내려받는다. 엑셀에서 고쳐 다시 올리면 된다.
  void _downloadFix() {
    final rows = [for (final c in (checked?['rows'] as List? ?? const [])) c as Json];
    final name = table!.name.replaceAll(RegExp(r'\.(xlsx|csv|txt)$', caseSensitive: false), '');
    final csv = fixRowsCsv(table!, mapping, rows, edits: edits, skip: {...excluded, ...applied});
    final saved = saveTextFile('${name}_고칠행.csv', csv);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(saved ? '고칠 행을 내려받았어요. 엑셀에서 고친 뒤 이 화면에 다시 올리세요.' : '이 화면에서는 내려받을 수 없어요.')),
    );
  }

  Future<void> _continue() async {
    setState(() => job = null);
    await _check();
  }

  void _reset() => setState(() {
    table = null;
    checked = null;
    job = null;
    excluded.clear();
    applied.clear();
    edits.clear();
    error = null;
  });

  // ---------------------------------------------------------------- 화면

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final wide = MediaQuery.sizeOf(context).width >= 1000;
    final main = switch (step) {
      1 => _stepFile(p),
      2 => _stepCheck(p),
      _ => _stepDone(p),
    };
    final side = _side(p);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _Steps(step: step, file: table?.name, rows: table?.body.length),
        if (error != null)
          Container(
            color: p.redTint,
            padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 10),
            child: Text(error!, style: TextStyle(color: p.red)),
          ),
        Expanded(
          child: wide
              ? Row(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: main),
                    Container(
                      width: 320,
                      decoration: BoxDecoration(
                        border: Border(left: BorderSide(color: p.line)),
                      ),
                      child: side,
                    ),
                  ],
                )
              : Column(
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    Expanded(child: main),
                    SizedBox(height: 260, child: side),
                  ],
                ),
        ),
      ],
    );
  }

  Widget _stepFile(NodPalette p) {
    final t = table;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '엑셀로 한꺼번에 등록',
          style: TextStyle(fontSize: NodType.heading, fontWeight: NodType.strong, color: p.ink),
        ),
        const SizedBox(height: 4),
        Text('PC 화면용입니다. 휴대폰에서는 상품 걸기에서 바코드를 한 개씩 거세요. 한 파일 최대 ${fmt(bulkMaxRows)}행.', style: TextStyle(color: p.mute, fontSize: 13)),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            FilledButton.icon(
              onPressed: busy ? null : _pick,
              icon: const Icon(Icons.upload_file_outlined),
              label: const Text('파일 고르기 (.xlsx · .csv)'),
            ),
            OutlinedButton(onPressed: busy ? null : _sample, child: const Text('샘플 파일로 해 보기')),
          ],
        ),
        const SizedBox(height: 16),
        TextField(
          controller: paste,
          minLines: 3,
          maxLines: 6,
          decoration: const InputDecoration(labelText: '또는 엑셀에서 열 이름 줄까지 복사해 붙여넣기'),
        ),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerLeft,
          child: OutlinedButton(onPressed: busy ? null : () => _load('붙여넣기', parseDelimited(paste.text)), child: const Text('붙여넣은 표 읽기')),
        ),
        if (t != null) ...[
          const SizedBox(height: 24),
          Text(
            '열 맞추기',
            style: TextStyle(fontSize: NodType.heading, fontWeight: NodType.strong, color: p.ink),
          ),
          const SizedBox(height: 4),
          Text(
            remembered ? '지난번에 맞춘 설정을 불러왔습니다.' : '열 이름으로 짐작했습니다. 틀린 곳만 고치세요. 다음 파일부터 이 설정을 기억합니다.',
            style: TextStyle(color: p.mute, fontSize: 13),
          ),
          const SizedBox(height: 8),
          for (var i = 0; i < t.headers.length; i++)
            Container(
              height: 44,
              decoration: BoxDecoration(
                border: Border(bottom: BorderSide(color: p.line)),
              ),
              child: Row(
                children: [
                  SizedBox(
                    width: 28,
                    child: Text(String.fromCharCode(65 + i % 26), style: TextStyle(color: p.mute, fontSize: 12)),
                  ),
                  SizedBox(width: 160, child: Text(t.headers[i], overflow: TextOverflow.ellipsis)),
                  Expanded(
                    child: Text(
                      t.body.isEmpty || i >= t.body.first.length ? '' : '예: ${t.body.first[i]}',
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(color: p.mute, fontSize: 12),
                    ),
                  ),
                  Icon(Icons.arrow_forward, size: 16, color: p.mute),
                  const SizedBox(width: 8),
                  SizedBox(
                    width: 180,
                    child: DropdownButton<String?>(
                      key: Key('map-$i'),
                      isExpanded: true,
                      value: mapping[i],
                      underline: const SizedBox.shrink(),
                      style: TextStyle(fontSize: 14, color: p.ink),
                      items: [
                        const DropdownMenuItem(value: null, child: Text('무시 (바코드로 찾음)')),
                        for (final e in bulkFields.entries) DropdownMenuItem(value: e.key, child: Text(e.value)),
                      ],
                      onChanged: (v) => setState(() {
                        mapping.removeWhere((k, f) => f == v);
                        if (v == null) {
                          mapping.remove(i);
                        } else {
                          mapping[i] = v;
                        }
                      }),
                    ),
                  ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(onPressed: busy ? null : _check, child: Text('${fmt(t.body.length)}행 확인하기')),
          ),
        ],
      ],
    );
  }

  Widget _stepCheck(NodPalette p) {
    final s = (checked!['summary'] as Json?) ?? {};
    bool isOpt(Object? f) => '$f'.startsWith('option');
    List<Json> issues(Json r) => [for (final e in [...r['errors'] as List, ...r['warnings'] as List]) e as Json];
    // 옵션 확인(상품명에서 못 읽은 필수 항목 등)은 '옵션' 탭에서 따로 본다. 막는 오류는 어디서든 보인다.
    final problems = <Json>[
      for (final r in checked!['rows'] as List)
        if (filter == 'option'
            ? issues(r as Json).any((e) => isOpt(e['field'])) || r['notes'] != null
            : (r as Json)['errors'].isNotEmpty || issues(r).any((e) => !isOpt(e['field'])))
          if (filter == null || filter == 'option' || issues(r).any((e) => e['field'] == filter)) r,
    ];
    final byField = (s['by_field'] as Json?) ?? {};
    final rowsAll = [for (final r in checked!['rows'] as List) r as Json];
    final warnCount = rowsAll.where((r) => (r['warnings'] as List).any((w) => !isOpt((w as Json)['field']))).length;
    final optCount = rowsAll.where((r) => issues(r).any((e) => isOpt(e['field'])) || r['notes'] != null).length;
    final optErr = [for (final e in byField.entries) if (isOpt(e.key)) e.value as int].fold(0, (a, b) => a + b);
    final head = TextStyle(color: p.mute, fontSize: 12);
    final raws = table!.rows(mapping);

    Widget count(String label, Object? n, {bool red = false}) => Padding(
      padding: const EdgeInsets.only(right: 28),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(label, style: TextStyle(color: p.mute, fontSize: 12)),
          Text(
            fmt((n as int?) ?? 0),
            style: TextStyle(fontSize: 22, fontWeight: FontWeight.w600, color: red ? p.red : p.ink),
          ),
        ],
      ),
    );

    Widget tab(String? f, String label) => InkWell(
      onTap: () => setState(() => filter = f),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
        decoration: BoxDecoration(
          border: Border(bottom: BorderSide(color: filter == f ? p.ink : Colors.transparent, width: 2)),
        ),
        child: Text(label, style: TextStyle(fontSize: 13, color: filter == f ? p.ink : p.mute)),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 20, 8),
          child: Wrap(
            children: [
              count('전체', s['rows']),
              count('바로 등록 가능', s['ready']),
              count('수정 필요', s['errors'], red: (s['errors'] as int? ?? 0) > 0),
              count('심사 필요 (건강식품)', s['review']),
            ],
          ),
        ),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12),
          child: Row(
            children: [
              tab(null, '문제 전체 ${(s['errors'] as int? ?? 0) + warnCount}'),
              for (final e in _filterNames.entries)
                if ((byField[e.key] as int? ?? 0) > 0 || (e.key == 'item_price' && warnCount > 0))
                  tab(e.key, '${e.value} ${(byField[e.key] as int? ?? 0) + (e.key == 'item_price' ? warnCount : 0)}'),
              if (optCount > 0) tab('option', '옵션 확인 $optCount${optErr > 0 ? ' (오류 $optErr)' : ''}'),
              const Spacer(),
              Text('칸을 눌러 바로 고치거나', style: head),
              TextButton.icon(
                key: const Key('download-fix'),
                onPressed: (s['errors'] as int? ?? 0) > 0 ? _downloadFix : null,
                icon: const Icon(Icons.download_outlined, size: 16),
                label: const Text('고칠 행 내려받기'),
              ),
            ],
          ),
        ),
        Container(
          height: 32,
          padding: const EdgeInsets.symmetric(horizontal: 20),
          decoration: BoxDecoration(
            color: p.fill,
            border: Border.symmetric(horizontal: BorderSide(color: p.line)),
          ),
          child: Row(
            children: [
              SizedBox(width: 56, child: Text('행', style: head)),
              SizedBox(width: 140, child: Text('바코드', style: head)),
              Expanded(flex: 3, child: Text('상품명 (카탈로그)', style: head)),
              SizedBox(width: 130, child: Text('판매 단위', style: head)),
              SizedBox(
                width: 80,
                child: Text('가격', style: head, textAlign: TextAlign.right),
              ),
              SizedBox(
                width: 64,
                child: Text('재고', style: head, textAlign: TextAlign.right),
              ),
              SizedBox(
                width: 72,
                child: Text('배송비', style: head, textAlign: TextAlign.right),
              ),
              const SizedBox(width: 16),
              Expanded(flex: 4, child: Text('문제', style: head)),
              const SizedBox(width: 72),
            ],
          ),
        ),
        Expanded(
          child: problems.isEmpty
              ? EmptyState(filter == null ? '고칠 행이 없습니다. 오른쪽에서 등록하세요.' : filter == 'option' ? '옵션에서 확인할 행이 없습니다.' : '이 칸에 문제가 있는 행이 없습니다.')
              : ListView.builder(
                  itemCount: problems.length,
                  itemExtent: 44,
                  itemBuilder: (context, n) => _ProblemRow(
                    key: Key('problem-${problems[n]['row']}'),
                    row: problems[n],
                    raw: {...raws[(problems[n]['row'] as int) - 2], ...?edits[problems[n]['row']]},
                    onEdit: (f) => _edit(problems[n], f),
                    onExclude: () => _exclude(problems[n]['row'] as int),
                  ),
                ),
        ),
      ],
    );
  }

  Widget _stepDone(NodPalette p) {
    final j = job!;
    final failed = j['failed'] as List;
    final left = (checked?['summary'] as Json?)?['errors'] as int? ?? 0;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Text(
          '등록했습니다',
          style: TextStyle(fontSize: NodType.heading, fontWeight: NodType.strong, color: p.ink),
        ),
        const SizedBox(height: 12),
        KV('바로 판매 시작', '${fmt(j['live'] as int)}개'),
        KV('조건 변경', '${fmt(j['updated'] as int)}개'),
        KV('심사 후 시작', '${fmt(j['pending_review'] as int)}개 (운영팀 심사, 보통 하루 안에)'),
        if (failed.isNotEmpty) KV('실패', '${failed.length}개'),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8,
          children: [
            if (left > 0) FilledButton(onPressed: _continue, child: Text('빠진 $left개 이어서 고치기')),
            if (left > 0) OutlinedButton(key: const Key('download-fix-done'), onPressed: _downloadFix, child: Text('빠진 $left개 내려받기')),
            OutlinedButton(onPressed: _reset, child: const Text('새 파일 올리기')),
          ],
        ),
      ],
    );
  }

  Widget _side(NodPalette p) {
    final s = (checked?['summary'] as Json?) ?? {};
    final ready = s['ready'] as int? ?? 0, review = s['review'] as int? ?? 0, update = s['update'] as int? ?? 0;
    final skip = (s['errors'] as int? ?? 0) + excluded.length;
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        if (step == 2) ...[
          Text(
            '등록',
            style: TextStyle(fontSize: NodType.heading, fontWeight: NodType.strong, color: p.ink),
          ),
          const SizedBox(height: 8),
          KV('바로 판매 시작', fmt(ready - update)),
          KV('조건 변경', fmt(update)),
          KV('심사 후 시작', fmt(review)),
          KV('이번에 빼기', fmt(skip)),
          const SizedBox(height: 12),
          FilledButton(
            onPressed: busy || ready + review == 0 || widget.api.suspended ? null : _apply,
            child: Text('${fmt(ready + review)}개 먼저 등록'),
          ),
          const SizedBox(height: 8),
          Text('실서비스에서는 창을 닫아도 계속 처리하고 끝나면 알림을 보냅니다. 빠진 행은 나중에 이어서 고칠 수 있어요.', style: TextStyle(color: p.mute, fontSize: 12)),
          const SizedBox(height: 8),
          TextButton(onPressed: () => setState(() => checked = null), child: const Text('열 다시 맞추기')),
          const SizedBox(height: 16),
        ],
        Text(
          '지난 일괄 작업',
          style: TextStyle(fontSize: 13, fontWeight: NodType.strong, color: p.ink),
        ),
        const SizedBox(height: 6),
        _Jobs(api: widget.api),
      ],
    );
  }
}

String fmt(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

class _Steps extends StatelessWidget {
  const _Steps({required this.step, this.file, this.rows});
  final int step;
  final String? file;
  final int? rows;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    Widget s(int n, String label) => Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Container(
          width: 20,
          height: 20,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: n == step ? p.ink : null,
            border: Border.all(color: n <= step ? p.ink : p.line),
          ),
          child: Text('$n', style: TextStyle(fontSize: 11, color: n == step ? p.page : (n < step ? p.ink : p.mute))),
        ),
        const SizedBox(width: 6),
        Text(label, style: TextStyle(fontSize: 13, color: n <= step ? p.ink : p.mute)),
      ],
    );
    Widget dash() => Padding(
      padding: const EdgeInsets.symmetric(horizontal: 10),
      child: Container(width: 24, height: 1, color: p.line),
    );
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          s(1, '파일 올리기'),
          dash(),
          s(2, '확인·수정'),
          dash(),
          s(3, '등록'),
          const Spacer(),
          if (file != null) Text('$file · ${fmt(rows ?? 0)}행', style: TextStyle(color: p.mute, fontSize: 12)),
        ],
      ),
    );
  }
}

class _ProblemRow extends StatelessWidget {
  const _ProblemRow({super.key, required this.row, required this.raw, required this.onEdit, required this.onExclude});
  final Json row;
  final Json raw;
  final void Function(String field) onEdit;
  final VoidCallback onExclude;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    final errs = [for (final e in row['errors'] as List) e as Json];
    final warns = [for (final e in row['warnings'] as List) e as Json];
    final bad = {for (final e in errs) e['field']};

    Widget cell(String field, double width, {TextAlign align = TextAlign.right}) {
      final v = '${raw[field] ?? ''}';
      final isBad = bad.contains(field);
      return InkWell(
        key: Key('cell-${row['row']}-$field'),
        onTap: () => onEdit(field),
        child: Container(
          width: width,
          height: 30,
          alignment: align == TextAlign.right ? Alignment.centerRight : Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 4),
          decoration: BoxDecoration(border: Border.all(color: isBad ? p.red : Colors.transparent)),
          child: Text(
            v.isEmpty ? (isBad ? '비어 있음' : '') : v,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(fontSize: 13, color: isBad ? p.red : p.ink, fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
      );
    }

    final optBad = errs.where((e) => '${e['field']}'.startsWith('option')).map((e) => '${e['field']}').firstOrNull;
    final notes = [for (final n in (row['notes'] as List?) ?? const []) '$n'];
    final msg = [...errs.map((e) => e['message']), ...warns.map((e) => e['message']), ...notes].join(' · ');
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 20),
      decoration: BoxDecoration(
        border: Border(bottom: BorderSide(color: p.line)),
      ),
      child: Row(
        children: [
          SizedBox(
            width: 56,
            child: Text('${row['row']}', style: TextStyle(color: p.mute, fontSize: 12)),
          ),
          cell('gtin', 130, align: TextAlign.left),
          const SizedBox(width: 10),
          Expanded(
            flex: 3,
            child: Text('${row['product_title'] ?? '-'}', overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 13)),
          ),
          _unitCell(context, optBad),
          cell('item_price', 80),
          cell('stock', 64),
          cell('shipping', 72),
          const SizedBox(width: 16),
          Expanded(
            flex: 4,
            child: Text(
              msg,
              overflow: TextOverflow.ellipsis,
              maxLines: 1,
              style: TextStyle(fontSize: 12, color: errs.isEmpty ? p.mute : p.red),
            ),
          ),
          SizedBox(
            width: 72,
            child: TextButton(
              onPressed: onExclude,
              child: const Text('행 빼기', style: TextStyle(fontSize: 12)),
            ),
          ),
        ],
      ),
    );
  }
}

extension on _ProblemRow {
  /// 판매 단위(옵션) 칸. 옵션 오류가 있으면 눌러서 그 칸을 고친다. 서버가 제안한 값(사진·상품명에서 읽은 값)을 함께 보여 준다.
  Widget _unitCell(BuildContext context, String? badField) {
    final p = context.nod;
    final v = row['variant'] as Json?;
    final sug = [for (final x in (row['suggestions'] as List?) ?? const []) x as Json];
    final label = badField != null
        ? (sug.isEmpty ? '옵션 고치기' : '${(sug.first['values'] as List).first}?')
        : v == null
        ? '-'
        : '${v['label']}${v['gtin'] == null ? '' : ' ·바코드'}';
    final text = Text(
      label,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(fontSize: 12, color: badField != null ? p.red : (v == null ? p.mute : p.ink)),
    );
    return SizedBox(
      width: 130,
      child: badField == null
          ? text
          : InkWell(
              key: Key('cell-${row['row']}-$badField'),
              onTap: () => onEdit(badField),
              child: Container(
                height: 30,
                alignment: Alignment.centerLeft,
                padding: const EdgeInsets.symmetric(horizontal: 4),
                decoration: BoxDecoration(border: Border.all(color: p.red)),
                child: text,
              ),
            ),
    );
  }
}

class _Jobs extends StatelessWidget {
  const _Jobs({required this.api});
  final SellerApi api;

  @override
  Widget build(BuildContext context) {
    final p = context.nod;
    return Loaded(
      api: api,
      load: () => api.read('seller.job.list', {'limit': 5}),
      builder: (context, d) {
        final items = [for (final j in d['items'] as List) j as Json];
        if (items.isEmpty) return Text('아직 없습니다.', style: TextStyle(color: p.mute, fontSize: 12));
        return Column(
          children: [
            for (final j in items)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        '${when(j['created_at'])} ${(j['file_name'] as String).isEmpty ? '일괄 등록' : j['file_name']}',
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    Text(
                      '${(j['live'] as int) + (j['updated'] as int) + (j['pending_review'] as int)} / ${j['requested']}',
                      style: TextStyle(fontSize: 12, color: p.mute),
                    ),
                  ],
                ),
              ),
          ],
        );
      },
    );
  }
}
