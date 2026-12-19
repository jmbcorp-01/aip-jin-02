/// 사용자 앱이 부르는 게이트웨이 API (스펙 v0.2 "사용자 앱 메서드").
///
/// 화면은 이 클래스만 씁니다. 구현은 두 가지입니다.
/// - [RpcGateway]: 실제 서버(데모 서버 `python -m aip_demo --transport rpc-http`)의 `POST /rpc`
/// - [MockGateway]: 서버 없이 앱 안에서 도는 가짜 게이트웨이
/// 모든 응답은 v0.2 응답 봉투(`{"spec_version": "0.2", <키>: ...}`) 모양의 Map입니다.
library;

import 'package:flutter/foundation.dart';
import 'package:nod_ui/nod_ui.dart' show formatWon, tr;

typedef Json = Map<String, dynamic>;

/// JSON-RPC 오류. [reason]은 schemas/v0.2/error.schema.json 의 이유 코드 (연결 실패는 NETWORK).
/// 휴대폰 앱의 로그인 복귀 주소. 서버(auth.allowed_redirect)와 Android 매니페스트에 같은 값이 있다.
const appLoginScheme = 'noddot';
const appLoginRedirect = '$appLoginScheme://auth';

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
  PhotoInput({required this.kind, required this.fingerprint, this.bytes, this.source});
  final String kind; // front, barcode, label
  final String? source; // camera, gallery, assist (앨범 사진은 서버가 검수로 보냄. assist = 찍기 도움)
  final String fingerprint; // 사진 지문 (데모 서버·앱 안 가짜 게이트웨이에서 upload_ref 대용)
  final Uint8List? bytes; // 찍은 사진 (JPEG)
  /// 사진을 받지 않는 데모 서버용 가짜 upload_ref
  Json toJson() => {'upload_ref': 'upl_${fingerprint.replaceAll(RegExp(r'[^A-Za-z0-9]'), '').padRight(12, '0').substring(0, 12)}', 'kind': kind, if (source != null) 'source': source};
}

/// fee-policy 의 operational 블록 기본값 (examples/v0.2/fee-policy--launch.json)
Json defaultPolicy() => {
      'reward': {
        'first_registration': {'amount': 500, 'currency': 'KRW'},
        'claim_bonus': {'amount': 0, 'currency': 'KRW'},
        'first_order_bonus': {'amount': 0, 'currency': 'KRW'},
        'daily_registration_limit': 20,
        'pending_days': 7,
        // 새 리워드 구성 (서버 aip_demo/referral.py, 모두 설정값)
        'starter_bonus': {'count': 10, 'amount': 5000, 'currency': 'KRW'},
        'extra_registration': {'from': 11, 'to': 20, 'amount': 50, 'currency': 'KRW'},
        'referral_bonus': {'amount': 2000, 'max_referrals': 5, 'entry_days': 7, 'currency': 'KRW'},
        'sale_share_bps': 50,
        'payout': {'bank_withdraw': false, 'in_app_spend': false, 'min_withdraw': 5000},
      },
      'category_auto_approve_confidence': 0.85,
    };

/// 비서 한도 선택지 (서버 agent_oauth.PER_ORDER_CHOICES·MONTHLY_CHOICES·CATEGORY_NAMES와 같음)
const agentPerOrderChoices = [10000, 30000, 50000, 100000];
const agentMonthlyChoices = [50000, 100000, 300000, 500000];
Map<String, String> get agentCategoryNames => {'household': tr('생활용품'), 'health': tr('건강'), 'beauty': tr('뷰티'), 'appliance': tr('가전')};

abstract class AipApi extends ChangeNotifier {
  /// 화면에 보여 줄 연결 방식
  String get modeLabel;

  /// 서버의 운영 정책(operational). 리워드 금액 문구 등에 씀
  Json policy = defaultPolicy();
  Future<void> init() async {}

  int rewardAmount(String type) => (((policy['reward'] as Map)[type] as Map?)?['amount'] as num? ?? 0).toInt();

  /// 리워드 구성의 한 항목 (예: reward('starter_bonus')['count']). 서버 정책에 없으면 기본값
  Map reward(String key) => ((policy['reward'] as Map)[key] as Map?) ?? (defaultPolicy()['reward'] as Map)[key] as Map;

  /// 초대 링크로 들어왔을 때 (https://app.noddot.app/i/CODE?m=parents) 가입 뒤 자동으로 넣을 추천인
  String? pendingInvite;
  String pendingInviteMode = 'reward_only';
  bool pendingInviteShare = true;
  int get pendingDays => ((policy['reward'] as Map)['pending_days'] as num).toInt();

  /// 찍기 도움(앨범) 등록 하루 한도 (관제 설정 > 리워드)
  int get assistMaxAgeMinutes => ((policy['reward'] as Map)['assist_max_age_minutes'] as num?)?.toInt() ?? 5;
  int get assistDailyLimit => ((policy['reward'] as Map)['assist_daily_limit'] as num?)?.toInt() ?? 20;

  // ---- 로그인: 서버가 login_required면 네이버·카카오·애플·구글 + 휴대폰 확인 (RpcGateway) ----
  /// 실제 로그인이 필요한 서버인지. 아니면 아래 데모 본인인증(번호 형식만 확인)을 쓴다.
  bool get loginRequired => false;

  /// 서버에 설정된 로그인 방법 [{id, name}]
  List<Json> loginProviders = const [];

  /// 로그인한 사용자 {user_id, display, providers, phone_verified, phone_last4}
  Json? me;

  /// 로그인에서 돌아왔을 때의 오류 문구
  String? loginError;

  void showLoginError(String message) {
    loginError = message;
    notifyListeners();
  }

  /// 로그인 시작 주소. [redirect]가 없으면 지금 웹 주소로 돌아온다 (휴대폰 앱은 [appLoginRedirect]).
  Uri loginUrl(String provider, {String? redirect}) => throw UnimplementedError();
  Future<void> completeLogin(String loginCode) async {}
  Future<void> phoneStart(String phone) async {}
  Future<void> phoneVerify(String code) async {}
  Future<void> logout() async {}

  /// 이 로그인으로 새로 만들어진 계정이라 가입 동의가 아직 없음 (로그인 뒤 가입 동의 화면)
  bool get consentNeeded => me?['consent_needed'] == true;

  /// 고른 화면 언어를 계정에 저장 (알림·메일도 이 언어로). null = 휴대폰 언어 따르기. 로그인 전이면 아무것도 안 한다.
  Future<void> languageSet(String? code) async {}

  /// 가입 동의를 서버에 남긴다 (auth.consent).
  Future<void> consent() async {}

  /// 회원 탈퇴 (로그인한 실서비스만). 끝나면 기기에서도 로그인 정보를 지운다.
  Future<void> withdraw() async => throw RpcError('INVALID_REQUEST', tr('데모에서는 탈퇴할 수 없어요.'));

  // ---- 앱 상태: 서버 점검·최소 버전 (GET / 의 app), 이용 제한 ----
  /// 점검 중이면 안내 문구 (서버 환경 AIP_MAINTENANCE)
  String? maintenance;

  /// 실서버에 연결하지 못함 (인터넷 끊김·서버 장애). 데모로 빠지지 않고 "다시 시도" 화면을 띄운다.
  bool serverUnreachable = false;

  /// "다시 시도": 서버 상태를 다시 읽는다.
  Future<void> retryConnect() async {
    serverUnreachable = false;
    try {
      await init();
    } catch (_) {
      serverUnreachable = true;
    }
    notifyListeners();
  }

  /// 이보다 낮은 앱 버전은 업데이트 화면 (서버 환경 AIP_MIN_APP_VERSION, 예: 1.2.0)
  String? minAppVersion;

  /// 설치된 앱이 minAppVersion보다 낮음 (웹은 늘 최신이라 검사 안 함)
  bool updateRequired = false;

  /// 이용 정지된 계정으로 로그인하면 서버 안내 문구 (ACCOUNT_SUSPENDED)
  String? suspendedMessage;
  void showSuspended(String message) {
    suspendedMessage = message;
    notifyListeners();
  }

  // ---- 1인 1계정 본인인증 (데모: 형식만 확인) ----
  bool accountVerified = false;
  void verifyAccount(String phone) {
    if (!RegExp(r'^01\d{8,9}$').hasMatch(phone)) throw RpcError('INVALID_REQUEST', tr('휴대폰 번호 형식이 아니에요.'));
    accountVerified = true;
    notifyListeners();
  }

  // ---- 스펙 v0.2 사용자 앱 메서드 ----
  Future<Json> registrationCreate({required List<PhotoInput> images, String? barcode, required String repurchaseIntent, required String idempotencyKey});

  /// `barcode`는 데모 서버 확장 (앱이 바코드 사진에서 읽은 번호)
  Future<Json> registrationAddPhotos({required String registrationId, required List<PhotoInput> images, String? barcode, required String idempotencyKey});
  /// 등록한 뒤 "다 쓰면 다시 살지" 바꾸기 (yes, no, unknown)
  Future<Json> registrationSetIntent({required String registrationId, required String repurchaseIntent, required String idempotencyKey});
  Future<Json> registrationList();
  Future<Json> rewardLedger();

  /// 미션·레벨과 등록 칸 {mission:{enabled, level, level_name, approved, used, slots, remaining, reviews_done,
  /// reviews_needed, reviews_pending, review_amount{amount}, slots_per_review, level3_slots, to_write[], to_write_count}}
  Future<Json> missionGet();
  /// 내 사용기 {items:[{review_id, product_id, product_title, status, reward, answers}], mission, tags{why, lacking}, min_chars}
  Future<Json> reviewList();
  /// 사용기 쓰기. answers {why_tags[], why, lacking_tags[], lacking, wish, rebuy(yes|no|unknown), cycle(2w|1m|3m|sometimes)}
  /// → {review, mission, message}. 품질이 낮으면 REVIEW_TOO_WEAK(다시 쓸 칸은 next_actions)
  Future<Json> reviewCreate({required String productId, required Json answers, required String idempotencyKey});
  Future<Json> reorderList();
  Future<Json> reorderSetAuto({required String productId, required bool autoOrder, int? cycleDays});
  Future<Json> mandateGet();
  Future<Json> mandateUpdate({int? perOrder, int? monthly, List<String>? allowedCategories, bool? firstPurchaseFromSellerRequiresConfirmation, required String idempotencyKey});
  Future<Json> mandateRevoke();
  Future<Json> confirmationList();
  Future<Json> confirmationRespond({required String confirmationId, required bool approve, required String idempotencyKey});

  // ---- 연결된 AI 비서 (Claude·ChatGPT 등이 "nod.로 로그인"해서 연결한 것) ----
  /// {items: [{grant_id, client_name, client_host, connected_at, last_used_at, limits{per_order, monthly, categories}, spent_this_month, orders}]}
  Future<Json> agentsList();
  Future<Json> agentsRevoke(String grantId);
  /// 비서에게 주는 정보 항목별 켜고 끄기. changes 예: {'reorder': true}
  Future<Json> agentsShare(String grantId, Json changes);
  /// 비서별 한도 바꾸기 (연결할 때 고른 값과 같은 선택지) → {agent: {...목록 한 줄}}
  Future<Json> agentsLimits(String grantId, {int? perOrder, int? monthly, List<String>? categories});

  // ---- 내 동네 (시·구, 선택). GPS는 쓰지 않고 사용자가 고른다 ----
  /// {region: {sido, sigungu} | null, sido_list: [...]}
  Future<Json> regionGet();
  Future<Json> regionSet({String? sido, String? sigungu});

  // ---- 데모 도구 (운영자·판매자·에이전트 동작 흉내). 결과 문장을 돌려줌 ----
  Future<String> demoReview();
  Future<String> demoSellerClaim();
  Future<String> demoFirstOrder();
  Future<String> demoAgentAsks();
  Future<String> demoAdvanceDays(int days);
  Future<String> demoRunNotifications();

  // ---- 재구매 알림 (서버 aip_demo/notify.py) ----
  /// {prefs{reorder_due, auto_order_heads_up, rewards, orders, marketing, marketing_agreed_at, hour}, hours, quiet{from, until}, push{devices, enabled}}
  Future<Json> notifyPrefs();
  Future<Json> notifyPrefsUpdate(Json changes);
  /// 이 휴대폰의 푸시 토큰 등록 (platform: ios, android) → {registered, devices}
  Future<Json> deviceRegister({required String token, required String platform});

  /// 밖에서 바뀐 것(푸시 도착 등)을 보고 있는 화면에 다시 그리게 한다
  void refresh() => notifyListeners();
  /// {items: [{notification_id, kind(reorder_due|auto_order_heads_up), product_id, due_at, title, body, created_at, read_at}], unread}
  Future<Json> inboxList();
  Future<Json> inboxRead([List<String>? ids]);

  /// 관제에서 고치는 안내 글: {faq:[{faq_id,q,a}], notices:[{notice_id,title,body,created_at,pinned}],
  /// company:[{key,label,value}], docs:{terms|privacy:{doc,title,version,effective_at,summary,url}}}
  Future<Json> contentGet();
  /// 가입 뒤 개정돼 아직 확인하지 않은 약관·방침 {items:[{doc,title,version,effective_at,summary,url}]}
  Future<Json> legalPending();
  Future<Json> legalAck(String doc, int version);
  /// 우리 집 3D 공간(서버 aip_demo/space.py): {space{preset, home{rooms, moves}, office{...}}, map, fallback}
  Future<Json> spaceGet();
  /// 3D 화면에서 바꾼 공간 저장 (preset·home·office 중 넘긴 것만)
  Future<Json> spaceSet(Json space);
  /// 승인 축하(서버 aip_demo/celebrate.py): 마지막으로 본 뒤 승인된 것 묶음.
  /// {show, kind(one|many|big), full, count, first_count, items[{registration_id, title, category, first, amount}], more,
  ///  total, referral, available_from, bonus{amount, count}, level_up{level, level_name, slots_per_review}, as_of}
  Future<Json> celebratePending();
  /// 축하를 봤다고 적는다 (as_of: pending이 준 시각, full: 전체 화면으로 보였는지)
  Future<Json> celebrateSeen(String? asOf, {bool full = true});
  /// 아직 남았어요(7일 미룸) · 이번엔 건너뛰기(다음 주기) · 이제 안 써요
  Future<Json> reorderSnooze(String productId, {int days = 7});
  Future<Json> reorderSkipNext(String productId);
  Future<Json> reorderStop(String productId);

  // ---- 가족·친구 초대 (서버 aip_demo/referral.py) ----
  /// {code, link, amount, starter_count, remaining, invited[{name, joined_at, approved, rewarded, blocked}], referred_by, entry_open, entry_until}
  Future<Json> inviteGet();
  /// 추천인 연결. mode: parents·household·reward_only, share: 초대한 사람에게 내 목록 보여주기
  Future<Json> inviteApply(String code, {String mode = 'reward_only', bool share = true});
  /// 로그인 전 초대 링크: {name, amount, starter_count}
  Future<Json> invitePeek(String code);
  /// {items: [{link_id, name, mode, i_invited, they_share, i_share, count}]}
  Future<Json> familyList();
  /// {link_id, name, items: [{product_id, title, cycle_days, due_at}]}
  Future<Json> familyItems(String linkId);
  Future<Json> familySetShare(String linkId, bool share);
  Future<Json> familyRemove(String linkId);
  Future<Json> familyNudge(String linkId, String productId);
  Future<String> demoInviteFamily();

  bool get canEditPolicy => false;
  void setPolicyNumber(String path, num value) {}
  List<String> get callLog;
}

/// 버전 비교 ("1.2.10" > "1.2.9"). 숫자가 아닌 조각은 0으로 본다.
bool versionBelow(String current, String minimum) {
  List<int> parts(String v) => [for (final p in v.split('+').first.split('.')) int.tryParse(p) ?? 0];
  final a = parts(current), b = parts(minimum);
  for (var i = 0; i < 3; i++) {
    final x = i < a.length ? a[i] : 0, y = i < b.length ? b[i] : 0;
    if (x != y) return x < y;
  }
  return false;
}

String newIdempotencyKey() => 'idem_${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}';

String won(num n) => formatWon(n);


Map<String, String> get _categoryTop => {'beauty': tr('화장품'), 'health': tr('건강식품'), 'household': tr('생활용품'), 'appliance': tr('소형가전'), 'electronics': tr('전자기기'), 'food': tr('식품')};

/// 내부 분류(예: health/supplement/probiotics)의 화면 표시
String categoryLabel(String? internal) {
  if (internal == null || internal.isEmpty) return tr('분류 대기');
  final parts = internal.split(RegExp(r'[/.]'));
  return _categoryTop[parts.first] ?? parts.first;
}
