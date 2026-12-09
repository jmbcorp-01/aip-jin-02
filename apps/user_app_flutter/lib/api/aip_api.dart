/// 사용자 앱이 부르는 게이트웨이 API (스펙 v0.2 "사용자 앱 메서드").
///
/// 화면은 이 인터페이스만 씁니다. 지금은 [MockGateway]가 구현하고,
/// 실제 서버가 생기면 JSON-RPC `POST /rpc` 클라이언트로 바꿉니다.
/// 모든 응답은 v0.2 응답 봉투(`{"spec_version": "0.2", <키>: ...}`) 모양의 Map입니다.
library;

typedef Json = Map<String, dynamic>;

/// JSON-RPC 오류. [reason]은 schemas/v0.2/error.schema.json 의 이유 코드.
class RpcError implements Exception {
  RpcError(this.reason, this.message, {this.retryable = false});
  final String reason;
  final String message;
  final bool retryable;
  @override
  String toString() => '$reason: $message';
}

/// 등록할 사진 한 장. 실제 앱은 업로드 후 받은 upload_ref를 보냅니다.
class PhotoInput {
  PhotoInput({required this.kind, required this.fingerprint, this.sampleId});
  final String kind; // front, barcode, label
  final String fingerprint; // 중복 사진 검사용 지문 (실제는 지각 해시)
  final String? sampleId; // 데모 샘플 사진이면 그 id
}

abstract class AipApi {
  Json registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey});
  Json registrationAddPhotos({required String registrationId, required List<PhotoInput> images, required String idempotencyKey});
  Json registrationList();
  Json rewardLedger();
  Json reorderList();
  Json reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays});
  Json mandateGet();
  Json mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey});
  Json mandateRevoke();
  Json confirmationList();
  Json confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey});
}

String newIdempotencyKey() => 'idem_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

String won(num n) {
  final s = n.round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(',');
    b.write(s[i]);
  }
  return '$b원';
}
