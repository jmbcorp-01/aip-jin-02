/// 관제 콘솔이 부르는 API (spec/v0.2/admin.md, `POST /admin/rpc`).
///
/// 화면은 [AdminApi]만 씁니다. 백엔드는 두 가지입니다.
/// - [HttpBackend]: 데모 서버 `python -m aip_demo --transport rpc-http` 의 `/admin/rpc` (운영자 토큰 필요)
/// - [SampleBackend]: 서버 없이 둘러보는 미리보기. 서버에서 뽑은 응답(assets/sample_responses.json)을 보여 주고 저장은 안 됩니다.
library;

import 'dart:convert';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

typedef Json = Map<String, dynamic>;

/// JSON-RPC 오류. [reason]은 schemas/v0.2/error.schema.json 의 이유 코드 (연결 실패는 NETWORK, 미리보기 저장은 PREVIEW).
class RpcError implements Exception {
  RpcError(this.reason, this.message, {this.retryable = false});
  final String reason;
  final String message;
  final bool retryable;
  @override
  String toString() => '$reason: $message';
}

abstract class AdminBackend {
  String get label;
  Future<Json> call(String method, Json params);

  /// 검수용 사진 원본(JPEG). 사진 저장소가 없는 서버·미리보기는 null.
  Future<Uint8List?> photo(String uploadRef) async => null;

  /// 로그아웃: OTP 로그인 세션이면 서버에서도 끊는다.
  Future<void> logout() async {}
}

class HttpBackend extends AdminBackend {
  HttpBackend(this.endpoint, this.token, {http.Client? client}) : _client = client ?? http.Client();
  final Uri endpoint;
  final String token;
  final http.Client _client;
  int _id = 0;

  @override
  String get label => '서버: $endpoint';

  @override
  Future<void> logout() async {
    if (!token.startsWith('nod_op_')) return;
    try {
      await _client.post(endpoint.replace(path: '/auth/operator/logout'), headers: {'authorization': 'Bearer $token'});
    } catch (_) {
      // 서버에 못 닿아도 화면에서는 나간다. 세션은 12시간 뒤 끝난다.
    }
  }

  @override
  Future<Uint8List?> photo(String uploadRef) async {
    try {
      final res = await _client.get(
        endpoint.replace(path: '/admin/photo/${Uri.encodeComponent(uploadRef)}'),
        headers: {'authorization': 'Bearer $token'},
      );
      return res.statusCode == 200 ? res.bodyBytes : null;
    } catch (_) {
      return null;
    }
  }

  @override
  Future<Json> call(String method, Json params) async {
    final http.Response res;
    try {
      res = await _client.post(
        endpoint,
        headers: {'content-type': 'application/json', 'authorization': 'Bearer $token'},
        body: jsonEncode({'jsonrpc': '2.0', 'id': ++_id, 'method': method, 'params': params}),
      );
    } catch (_) {
      throw RpcError('NETWORK', '서버에 연결할 수 없습니다. 주소와 서버 실행 여부를 확인하세요.', retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    final err = body['error'] as Json?;
    if (err != null) {
      final d = (err['data'] as Json?) ?? const {};
      throw RpcError(
        (d['reason'] as String?) ?? (err['message'] as String? ?? 'INTERNAL'),
        (d['message'] as String?) ?? (err['message'] as String? ?? '오류가 났습니다.'),
        retryable: d['retryable'] == true,
      );
    }
    return body['result'] as Json;
  }
}

/// 미리보기: 조회는 저장된 응답, 쓰기는 PREVIEW 오류.
class SampleBackend extends AdminBackend {
  SampleBackend(this.responses);
  final Json responses;

  @override
  String get label => '미리보기 (샘플 데이터, 저장 안 됨)';

  @override
  Future<Json> call(String method, Json params) async {
    final allRows = (responses['admin.catalog.search:all'] as Json?)?['items'];
    if (method == 'admin.catalog.export' && allRows is List) {
      // 내보내기는 아무것도 바꾸지 않으니 미리보기에서도 샘플로 파일을 만든다.
      return sampleCatalogExport([for (final r in allRows) r as Json], params);
    }
    if (params.containsKey('idempotency_key')) {
      throw RpcError('PREVIEW', '미리보기라 저장되지 않습니다. 데모 서버에 연결하면 실제로 처리됩니다.');
    }
    if (method == 'admin.catalog.search' && allRows is List) {
      return sampleCatalogSearch([for (final r in allRows) r as Json], params);
    }
    final key = switch (method) {
      'admin.policy.get' => '$method:${params['version']}',
      'admin.maker.offer.preview' => '$method:${params['group_key']}',
      'admin.member.get' => '$method:${params['user_id']}',
      'admin.company.get' => '$method:${params['key']}',
      'admin.company.list' when params['stage'] != null => '$method:${params['stage']}',
      'admin.billing.overview' when params['month'] != null => '$method:${params['month']}',
      'admin.proxy.queue' || 'admin.seller.list' || 'admin.mission.review.list' when params['status'] != null => '$method:${params['status']}',
      _ => method,
    };
    final r = responses[key] ?? responses[method];
    if (r == null) throw RpcError('NOT_FOUND', '샘플에 없는 응답입니다: $key');
    return jsonDecode(jsonEncode(r)) as Json;
  }
}

/// 미리보기용 상품 조회: 데모 서버 admin.catalog.search 와 같은 규칙으로 샘플 행을 거르고 정렬해 나눈다.
Json sampleCatalogSearch(List<Json> all, Json params) {
  final terms = '${params['query'] ?? ''}'.split(',').map((t) => t.trim().toLowerCase()).where((t) => t.isNotEmpty).toList();
  final category = params['category'] as String?;
  final status = params['status'] as String?;
  final sellerMax = params['seller_count_max'] as int?;
  final minOwners = params['min_owners'] as int?;
  final rows = [
    for (final r in all)
      if ((category == null || (r['category'] as String).startsWith(category)) &&
          (status == null || r['catalog_status'] == status) &&
          (sellerMax == null || (r['seller_count'] as int) <= sellerMax) &&
          (minOwners == null || (r['verified_owners'] as int) >= minOwners) &&
          (terms.isEmpty || terms.any('${r['title']} ${r['brand']} ${r['gtin']} ${r['product_id']}'.toLowerCase().contains)))
        r,
  ];
  int byId(Json a, Json b) => (a['product_id'] as String).compareTo(b['product_id'] as String);
  final sort = params['sort'] as String? ?? 'owners_desc';
  rows.sort(
    (a, b) => switch (sort) {
      'price_asc' => () {
        final x = a['best_total'] as int?, y = b['best_total'] as int?;
        if (x == null || y == null) return x == y ? byId(a, b) : (x == null ? 1 : -1);
        return x != y ? x.compareTo(y) : byId(a, b);
      }(),
      'title' => () {
        final c = (a['title'] as String).compareTo(b['title'] as String);
        return c != 0 ? c : byId(a, b);
      }(),
      'recent' => () {
        final c = '${b['updated_at'] ?? ''}'.compareTo('${a['updated_at'] ?? ''}');
        return c != 0 ? c : byId(b, a);
      }(),
      _ => () {
        final c = (b['verified_owners'] as int).compareTo(a['verified_owners'] as int);
        return c != 0 ? c : byId(a, b);
      }(),
    },
  );
  final cats = <String, int>{};
  for (final r in rows) {
    final top = (r['category'] as String).split('/').first;
    cats[top] = (cats[top] ?? 0) + 1;
  }
  final start = int.tryParse('${params['cursor'] ?? 0}') ?? 0;
  final limit = params['limit'] as int? ?? 50;
  final end = min(start + limit, rows.length);
  return {
    'spec_version': '0.2',
    'total': rows.length,
    'items': rows.sublist(min(start, rows.length), end),
    'next_cursor': end < rows.length ? '$end' : null,
    'categories': [
      for (final k in cats.keys.toList()..sort()) {'category': k, 'count': cats[k]},
    ],
  };
}

/// 미리보기 내보내기: 서버 admin.catalog.export와 같은 열로 CSV를 만든다.
Json sampleCatalogExport(List<Json> all, Json params) {
  final filter = (params['filter'] as Json?) ?? const {};
  final rows = sampleCatalogSearch(all, {...filter, 'sort': params['sort'], 'limit': all.length})['items'] as List;
  const cols = [
    ('gtin', '바코드'),
    ('title', '상품명'),
    ('brand', '브랜드'),
    ('category', '분류'),
    ('catalog_status', '상태'),
    ('seller_count', '판매자 수'),
    ('best_total', '최저가'),
    ('verified_owners', '보유 사용자'),
    ('product_id', '상품 ID'),
  ];
  String cell(Object? v) {
    final t = v == null ? '' : '$v';
    return t.contains(',') || t.contains('"') ? '"${t.replaceAll('"', '""')}"' : t;
  }

  final csv = StringBuffer('\ufeff${cols.map((c) => c.$2).join(',')}\n');
  for (final r in rows) {
    csv.writeln(cols.map((c) => cell((r as Json)[c.$1])).join(','));
  }
  return {
    'spec_version': '0.2',
    'job': {
      'job_id': 'job_PREVIEW00000001',
      'action': 'export',
      'requested': rows.length,
      'done': rows.length,
      'skipped': 0,
      'failed': <Json>[],
      'reason': params['reason'],
      'category': null,
      'by_filter': true,
      'created_by': 'preview',
      'created_at': DateTime.now().toIso8601String(),
      'status': 'done',
      'undoable': false,
      'undone_at': null,
      'undone_by': null,
    },
    'file_name': '상품목록_미리보기.csv',
    'csv': csv.toString(),
  };
}

String newIdempotencyKey() {
  final r = Random.secure();
  return 'adm-${List.generate(16, (_) => r.nextInt(36).toRadixString(36)).join()}';
}

/// 운영자 세션. 쓰기가 성공하면 [revision]을 올려 화면이 다시 읽게 합니다.
class AdminApi extends ChangeNotifier {
  AdminApi(this.backend);
  final AdminBackend backend;
  Json? operator;
  int revision = 0;

  List<String> get roles => [for (final r in (operator?['roles'] as List? ?? const [])) r as String];
  bool can(String role) => roles.contains(role);

  Future<void> login() async {
    operator = (await backend.call('admin.me', {}))['operator'] as Json;
    notifyListeners();
  }

  void logout() {
    operator = null;
    notifyListeners();
  }

  Future<Json> read(String method, [Json params = const {}]) => backend.call(method, params);

  /// 쓰기. 같은 요청을 다시 보낼 때 쓰도록 키를 받을 수 있습니다 (실패 후 재시도).
  Future<Json> write(String method, Json params, {String? idempotencyKey}) async {
    final r = await backend.call(method, {...params, 'idempotency_key': idempotencyKey ?? newIdempotencyKey()});
    revision++;
    notifyListeners();
    return r;
  }
}
