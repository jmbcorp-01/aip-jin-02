/// 판매자 콘솔이 부르는 API (spec/v0.2/seller.md, `POST /seller/rpc`).
///
/// 화면은 [SellerApi]만 씁니다. 백엔드는 두 가지입니다.
/// - [HttpBackend]: 데모 서버 `python -m aip_demo --transport rpc-http` 의 `/seller/rpc` (판매자 API 키 필요)
/// - [SampleBackend]: 서버 없이 둘러보는 미리보기. 서버에서 뽑은 응답(assets/sample_responses.json)을 보여 주고 저장은 안 됩니다.
library;

import 'dart:convert';
import 'package:nod_ui/nod_ui.dart' show tr;
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import 'bulk.dart';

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

abstract class SellerBackend {
  String get label;
  Future<Json> call(String method, Json params);

  /// 로그아웃: 메일·인증 앱으로 들어온 세션이면 서버에서도 끊는다.
  Future<void> logout() async {}
}

class HttpBackend extends SellerBackend {
  HttpBackend(this.endpoint, this.token, {http.Client? client}) : _client = client ?? http.Client();
  final Uri endpoint;
  final String token;
  final http.Client _client;
  int _id = 0;

  @override
  String get label => tr('서버: {0}', [endpoint]);

  @override
  Future<void> logout() async {
    if (!token.startsWith('nod_ss_')) return;
    try {
      await _client.post(endpoint.replace(path: '/auth/seller/logout'), headers: {'authorization': 'Bearer $token'});
    } catch (_) {
      // 서버에 못 닿아도 화면에서는 나간다. 세션은 12시간 뒤 끝난다.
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
      throw RpcError('NETWORK', tr('서버에 연결할 수 없습니다. 주소와 서버 실행 여부를 확인하세요.'), retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    final err = body['error'] as Json?;
    if (err != null) {
      final d = (err['data'] as Json?) ?? const {};
      throw RpcError(
        (d['reason'] as String?) ?? (err['message'] as String? ?? 'INTERNAL'),
        (d['message'] as String?) ?? (err['message'] as String? ?? tr('오류가 났습니다.')),
        retryable: d['retryable'] == true,
      );
    }
    return body['result'] as Json;
  }
}

/// 미리보기: 조회는 저장된 응답, 쓰기는 PREVIEW 오류.
class SampleBackend extends SellerBackend {
  SampleBackend(this.responses);
  final Json responses;

  @override
  String get label => tr('미리보기 (샘플 데이터, 저장 안 됨)');

  @override
  Future<Json> call(String method, Json params) async {
    if (params.containsKey('idempotency_key')) {
      throw RpcError('PREVIEW', tr('미리보기라 저장되지 않습니다. 데모 서버에 연결하면 실제로 처리됩니다.'));
    }
    final catalog = responses['seller.bulk.check:catalog'];
    if (method == 'seller.bulk.check' && catalog is Json) {
      return sampleBulkCheck(catalog, [for (final r in params['rows'] as List) r as Json]);
    }
    final key = switch (method) {
      'seller.catalog.lookup' => '$method:${params['gtin'] ?? params['product_id']}',
      'seller.catalog.search' => method,
      'seller.order.list' when params['status'] != null => '$method:${params['status']}',
      _ => method,
    };
    final r = responses[key];
    if (r == null) throw RpcError('NOT_FOUND', tr('샘플에 없는 응답입니다: {0}', [key]));
    return jsonDecode(jsonEncode(r)) as Json;
  }
}

String newIdempotencyKey() {
  final r = Random.secure();
  return 'slr-${List.generate(16, (_) => r.nextInt(36).toRadixString(36)).join()}';
}

/// 판매자 세션. 쓰기가 성공하면 [revision]을 올려 화면이 다시 읽게 합니다.
class SellerApi extends ChangeNotifier {
  SellerApi(this.backend);
  final SellerBackend backend;
  Json? seller;
  int revision = 0;

  bool get suspended => seller?['status'] == 'suspended';

  /// 스스로 가입하고 운영팀 확인을 기다리는 중: 판매 조건은 걸 수 있지만 아직 주문되지 않는다.
  bool get pendingReview => seller?['status'] == 'pending_review';

  Future<void> login() async {
    seller = (await backend.call('seller.me', {}))['seller'] as Json;
    notifyListeners();
  }

  Future<Json> read(String method, [Json params = const {}]) => backend.call(method, params);

  Future<Json> write(String method, Json params, {String? idempotencyKey}) async {
    final r = await backend.call(method, {...params, 'idempotency_key': idempotencyKey ?? newIdempotencyKey()});
    revision++;
    notifyListeners();
    return r;
  }
}
