import 'dart:convert';
import 'dart:typed_data';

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

  /// 서버가 사진을 받는지 (`GET /`의 photos). 받으면 등록 전에 `POST /upload`로 사진을 올린다.
  bool photosEnabled = false;

  @override
  Future<void> init() async {
    try {
      final h = await _client.get(endpoint.replace(path: '/'));
      photosEnabled = (jsonDecode(utf8.decode(h.bodyBytes)) as Json)['photos'] == true;
    } catch (_) {
      photosEnabled = false;
    }
    final r = await _rpc('demo.policy', {});
    policy = (r['policy'] as Json)['operational'] as Json;
  }

  /// 사진 한 장 올리고 upload_ref 받기
  Future<String> _upload(Uint8List bytes) async {
    final http.Response res;
    try {
      res = await _client.post(endpoint.replace(path: '/upload'), headers: {'content-type': 'image/jpeg'}, body: bytes);
    } catch (_) {
      throw RpcError('NETWORK', '사진을 올리지 못했어요. 잠시 뒤 다시 해 주세요.', retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode != 200) {
      final e = (body['error'] as Json?) ?? const {};
      throw RpcError((e['reason'] as String?) ?? 'INVALID_REQUEST', (e['message'] as String?) ?? '사진을 올리지 못했어요.');
    }
    return body['upload_ref'] as String;
  }

  /// 보낼 사진 목록. 사진을 받는 서버면 올려서 받은 upload_ref로, 사진 없는 항목(바코드 번호만)은 뺀다.
  Future<List<Json>> _images(List<PhotoInput> images) async {
    if (!photosEnabled) return [for (final i in images) i.toJson()];
    return [
      for (final i in images)
        if (i.bytes != null) {'upload_ref': await _upload(i.bytes!), 'kind': i.kind},
    ];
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
  Future<Json> registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey}) async =>
      _rpc('registration.create', {
        'images': await _images(images),
        'barcode': ?barcode,
        'repurchase_intent': repurchaseIntent,
        'idempotency_key': idempotencyKey,
      }, write: true);

  @override
  Future<Json> registrationAddPhotos({required String registrationId, required List<PhotoInput> images, String? barcode, required String idempotencyKey}) async =>
      _rpc('registration.addPhotos', {
        'registration_id': registrationId,
        'images': await _images(images),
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
