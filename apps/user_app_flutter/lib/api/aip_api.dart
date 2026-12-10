/// 사용자 앱이 부르는 게이트웨이 API (스펙 v0.2 "사용자 앱 메서드").
///
/// 화면은 이 클래스만 씁니다. 구현은 두 가지입니다.
/// - [RpcGateway]: 실제 서버(데모 서버 `python -m aip_demo --transport rpc-http`)의 `POST /rpc`
/// - [MockGateway]: 서버 없이 앱 안에서 도는 가짜 게이트웨이
/// 모든 응답은 v0.2 응답 봉투(`{"spec_version": "0.2", <키>: ...}`) 모양의 Map입니다.
library;

import 'package:flutter/foundation.dart';

typedef Json = Map<String, dynamic>;

/// JSON-RPC 오류. [reason]은 schemas/v0.2/error.schema.json 의 이유 코드 (연결 실패는 NETWORK).
class RpcError implements Exception {
  RpcError(this.reason, this.message, {this.retryable = false});
  final String reason;
  final String message;
  final bool retryable;
  @override
  String toString() => '$reason: $message';
}

/// 등록할 사진 한 장. 사진을 받는 서버([RpcGateway.photosEnabled])에는 [bytes]를 먼저 올리고
/// 받은 upload_ref를 보냅니다. 사진이 없는 경우(카메라로 바코드 번호만 읽음)는 번호만 보냅니다.
class PhotoInput {
  PhotoInput({required this.kind, required this.fingerprint, this.bytes});
  final String kind; // front, barcode, label
  final String fingerprint; // 사진 지문 (데모 서버·앱 안 가짜 게이트웨이에서 upload_ref 대용)
  final Uint8List? bytes; // 찍은 사진 (JPEG)
  /// 사진을 받지 않는 데모 서버용 가짜 upload_ref
  Json toJson() => {'upload_ref': 'upl_${fingerprint.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').padRight(12, '0').substring(0, 12)}', 'kind': kind};
}

/// fee-policy 의 operational 블록 기본값 (examples/v0.2/fee-policy--launch.json)
Json defaultPolicy() => {
      'reward': {
        'first_registration': {'amount': 150, 'currency': 'KRW'},
        'claim_bonus': {'amount': 300, 'currency': 'KRW'},
        'first_order_bonus': {'amount': 500, 'currency': 'KRW'},
        'daily_registration_limit': 20,
        'pending_days': 7,
      },
      'category_auto_approve_confidence': 0.85,
    };

abstract class AipApi extends ChangeNotifier {
  /// 화면에 보여 줄 연결 방식
  String get modeLabel;

  /// 서버의 운영 정책(operational). 리워드 금액 문구 등에 씀
  Json policy = defaultPolicy();
  Future<void> init() async {}

  int rewardAmount(String type) => ((policy['reward'] as Map)[type]['amount'] as num).toInt();
  int get pendingDays => ((policy['reward'] as Map)['pending_days'] as num).toInt();

  // ---- 1인 1계정 본인인증 (app_only: v0.2 범위 밖, 본인확인기관 연동 예정) ----
  bool accountVerified = false;
  void verifyAccount(String phone) {
    if (!RegExp(r'^01\d{8,9}$').hasMatch(phone)) throw RpcError('INVALID_REQUEST', '휴대폰 번호 형식이 아니에요.');
    accountVerified = true;
    notifyListeners();
  }

  // ---- 스펙 v0.2 사용자 앱 메서드 ----
  Future<Json> registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey});

  /// `barcode`는 데모 서버 확장 (앱이 바코드 사진에서 읽은 번호)
  Future<Json> registrationAddPhotos({required String registrationId, required List<PhotoInput> images, String? barcode, required String idempotencyKey});
  Future<Json> registrationList();
  Future<Json> rewardLedger();
  Future<Json> reorderList();
  Future<Json> reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays});
  Future<Json> mandateGet();
  Future<Json> mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey});
  Future<Json> mandateRevoke();
  Future<Json> confirmationList();
  Future<Json> confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey});

  // ---- 데모 도구 (운영자·판매자·에이전트 동작 흉내). 결과 문장을 돌려줌 ----
  Future<String> demoReview();
  Future<String> demoSellerClaim();
  Future<String> demoFirstOrder();
  Future<String> demoAgentAsks();
  Future<String> demoAdvanceDays(int days);
  bool get canEditPolicy => false;
  void setPolicyNumber(String path, num value) {}
  List<String> get callLog;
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

const _categoryTop = {'beauty': '화장품', 'health': '건강식품', 'household': '생활용품', 'appliance': '소형가전', 'electronics': '전자기기', 'food': '식품'};

/// 내부 분류(예: health/supplement/probiotics)의 화면 표시
String categoryLabel(String? internal) {
  if (internal == null || internal.isEmpty) return '분류 대기';
  final parts = internal.split(RegExp(r'[/.]'));
  return _categoryTop[parts.first] ?? parts.first;
}
