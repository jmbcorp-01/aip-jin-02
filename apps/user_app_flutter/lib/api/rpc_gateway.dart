import 'dart:convert';

import 'package:http/http.dart' as http;

import 'aip_api.dart';

/// 실제 서버의 JSON-RPC `POST /rpc` 를 부르는 구현.
/// 데모 서버: `cd demo/mcp-server && python -m aip_demo --transport rpc-http` (기본 http://127.0.0.1:8080/rpc)
class RpcGateway extends AipApi {
  RpcGateway(this.endpoint, {http.Client? client}) : _client = client ?? http.Client();

  final Uri endpoint;
  final http.Client _client;
  int _id = 0;

  @override
  final List<String> callLog = [];

  @override
  String get modeLabel => '서버 연결: $endpoint';

  @override
  Future<void> init() async {
    final r = await _rpc('demo.policy', {});
    policy = (r['policy'] as Json)['operational'] as Json;
  }

  Future<Json> _rpc(String method, Json params, {bool write = false}) async {
    final http.Response res;
    try {
      res = await _client.post(
        endpoint,
        headers: {'content-type': 'application/json'},
        body: jsonEncode({'jsonrpc': '2.0', 'id': ++_id, 'method': method, 'params': params}),
      );
    } catch (_) {
      callLog.insert(0, '$method ✗ NETWORK');
      throw RpcError('NETWORK', '서버에 연결할 수 없어요. 잠시 뒤 다시 해 주세요.', retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    final err = body['error'] as Json?;
    if (err != null) {
      final d = (err['data'] as Json?) ?? const {};
      final reason = (d['reason'] as String?) ?? (err['message'] as String? ?? 'INTERNAL');
      callLog.insert(0, '$method ✗ $reason');
      if (write) notifyListeners();
      throw RpcError(reason, (d['message'] as String?) ?? (err['message'] as String? ?? '오류가 났어요.'), retryable: d['retryable'] == true);
    }
    if (write) {
      callLog.insert(0, '$method ✓');
      notifyListeners();
    }
    return body['result'] as Json;
  }

  @override
  Future<Json> registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey}) =>
      _rpc('registration.create', {
        'images': [for (final i in images) i.toJson()],
        'barcode': ?barcode,
        'repurchase_intent': repurchaseIntent,
        'idempotency_key': idempotencyKey,
      }, write: true);

  @override
  Future<Json> registrationAddPhotos({required String registrationId, required List<PhotoInput> images, String? barcode, required String idempotencyKey}) =>
      _rpc('registration.addPhotos', {
        'registration_id': registrationId,
        'images': [for (final i in images) i.toJson()],
        'barcode': ?barcode,
        'idempotency_key': idempotencyKey,
      }, write: true);

  @override
  Future<Json> registrationList() => _rpc('registration.list', {});
  @override
  Future<Json> rewardLedger() => _rpc('reward.ledger', {});
  @override
  Future<Json> reorderList() => _rpc('reorder.list', {});

  @override
  Future<Json> reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays}) =>
      _rpc('reorder.setAuto', {'product_id': productId, 'auto_order': autoOrder, 'cycle_days': ?cycleDays}, write: true);

  @override
  Future<Json> mandateGet() => _rpc('mandate.get', {});

  @override
  Future<Json> mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey}) =>
      _rpc('mandate.update', {
        'per_order': ?perOrder,
        'monthly': ?monthly,
        'allowed_categories': ?allowedCategories,
        'first_purchase_from_seller_requires_confirmation': ?firstPurchaseFromSellerRequiresConfirmation,
        'idempotency_key': idempotencyKey,
      }, write: true);

  @override
  Future<Json> mandateRevoke() => _rpc('mandate.revoke', {}, write: true);
  @override
  Future<Json> confirmationList() => _rpc('confirmation.list', {});

  @override
  Future<Json> confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey}) =>
      _rpc('confirmation.respond', {'confirmation_id': confirmationId, 'approve': approve, 'idempotency_key': idempotencyKey}, write: true);

  // ---- 데모 도구 ----
  @override
  Future<String> demoReview() async {
    final r = await _rpc('demo.reviewRegistration', {}, write: true);
    return '${r['registration']['extracted']?['title'] ?? '등록'}: 검수 승인';
  }

  @override
  Future<String> demoSellerClaim() async {
    await _rpc('demo.sellerClaim', {}, write: true);
    return '판매자 연결 보너스 적립';
  }

  @override
  Future<String> demoFirstOrder() async {
    await _rpc('demo.firstOrder', {}, write: true);
    return '첫 거래 보너스 적립';
  }

  @override
  Future<String> demoAgentAsks() async {
    await _rpc('demo.agentAsksConfirmation', {}, write: true);
    return '비서가 구매 확인을 요청했어요';
  }

  @override
  Future<String> demoAdvanceDays(int days) async {
    await _rpc('demo.advanceTime', {'seconds': days * 86400}, write: true);
    return '$days일이 지났어요';
  }
}
