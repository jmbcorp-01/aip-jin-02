import 'dart:convert';
import 'package:nod_ui/nod_ui.dart' show tr, NodI18n;
import 'dart:math';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../track.dart';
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
  String get modeLabel => tr('서버 연결: {0}', [endpoint]);

  /// 서버가 사진을 받는지 (`GET /`의 photos). 받으면 등록 전에 `POST /upload`로 사진을 올린다.
  bool photosEnabled = false;

  bool _loginRequired = false;
  @override
  bool get loginRequired => _loginRequired;

  String? _token;
  static const _tokenKey = 'nod.session';
  static const _deviceKey = 'nod.device';

  Map<String, String> get _auth => {if (_token != null) 'authorization': 'Bearer $_token'};

  /// 사용 기록 묶음 보내기 (`POST /events`). 로그인했으면 토큰을 붙여 서버가 가명 키로 바꾼다.
  Future<void> sendEvents(Map<String, dynamic> body) async {
    await _client.post(endpoint.replace(path: '/events'), headers: {'content-type': 'application/json', ..._auth}, body: jsonEncode(body));
  }

  @override
  Future<void> init() async {
    track.sink = sendEvents;
    try {
      final h = jsonDecode(utf8.decode((await _client.get(endpoint.replace(path: '/'))).bodyBytes)) as Json;
      photosEnabled = h['photos'] == true;
      _loginRequired = h['login_required'] == true;
      final app = (h['app'] as Json?) ?? const {};
      maintenance = app['maintenance'] as String?;
      minAppVersion = app['min_version'] as String?;
    } catch (_) {
      // 서버에 닿지 않음: 로그인이 필요한지도 모르니 데모처럼 굴지 말고 "다시 시도" 화면으로
      photosEnabled = false;
      serverUnreachable = true;
      return;
    }
    serverUnreachable = false;
    if (_loginRequired) {
      try {
        final p = jsonDecode(utf8.decode((await _client.get(endpoint.replace(path: '/auth/providers'))).bodyBytes)) as Json;
        loginProviders = [for (final x in p['providers'] as List) x as Json];
      } catch (_) {}
      _token = (await SharedPreferences.getInstance()).getString(_tokenKey);
      if (_token != null) {
        try {
          _setMe((await _rpc('auth.me', {}))['user'] as Json);
        } on RpcError {
          // 만료된 토큰은 _rpc가 지운다
        }
      }
    }
    try {
      final r = jsonDecode(utf8.decode((await _client.get(endpoint.replace(path: '/policy'))).bodyBytes)) as Json;
      policy = r['operational'] as Json;
    } catch (_) {
      final r = await _rpc('demo.policy', {});
      policy = (r['policy'] as Json)['operational'] as Json;
    }
  }

  void _setMe(Json? u) {
    me = u;
    accountVerified = u != null && u['phone_verified'] == true;
    // 로그인 전에 고른 언어를 계정에도 남긴다 (알림·메일 언어)
    final chosen = NodI18n.instance.chosen;
    if (u != null && chosen != null && u['lang'] != chosen) languageSet(chosen);
    notifyListeners();
  }

  @override
  Future<void> languageSet(String? code) async {
    if (me == null) return;
    try {
      await _rpc('profile.language.set', {'lang': code});
      me = {...?me, 'lang': code};
    } catch (_) {
      // 저장 실패해도 화면 언어는 이미 바뀌었다. 다음 로그인 때 다시 남긴다.
    }
  }

  Future<void> _forget() async {
    _token = null;
    (await SharedPreferences.getInstance()).remove(_tokenKey);
    _setMe(null);
  }

  Future<String> _deviceId() async {
    final prefs = await SharedPreferences.getInstance();
    var id = prefs.getString(_deviceKey);
    if (id == null) {
      final r = Random.secure();
      id = 'dev_${List.generate(16, (_) => 'ABCDEFGHJKMNPQRSTVWXYZ0123456789'[r.nextInt(32)]).join()}';
      await prefs.setString(_deviceKey, id);
    }
    return id;
  }

  /// 로그인 시작 주소. 로그인이 끝나면 서버가 지금 앱 주소로 `?login_code=`를 붙여 돌려보낸다.
  @override
  Uri loginUrl(String provider, {String? redirect}) => endpoint.replace(
        path: '/auth/$provider/start',
        queryParameters: {'redirect': redirect ?? Uri.base.replace(query: '', fragment: '').toString().replaceAll(RegExp(r'[?#]+$'), '')},
      );

  @override
  Future<void> completeLogin(String loginCode) async {
    final http.Response res;
    try {
      res = await _client.post(endpoint.replace(path: '/auth/exchange'),
          headers: {'content-type': 'application/json', 'x-device-id': await _deviceId()},
          body: jsonEncode({'login_code': loginCode}));
    } catch (_) {
      throw RpcError('NETWORK', tr('서버에 연결할 수 없어요. 잠시 뒤 다시 해 주세요.'), retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode != 200) {
      final e = (body['error'] as Json?) ?? const {};
      throw RpcError((e['reason'] as String?) ?? 'INVALID_REQUEST', (e['message'] as String?) ?? tr('로그인하지 못했어요.'));
    }
    _token = body['token'] as String;
    await (await SharedPreferences.getInstance()).setString(_tokenKey, _token!);
    _setMe(body['user'] as Json);
  }

  @override
  Future<void> consent() async => _setMe((await _rpc('auth.consent', {}))['user'] as Json);

  @override
  Future<void> phoneStart(String phone) => _rpc('auth.phone.start', {'phone': phone});

  @override
  Future<void> phoneVerify(String code) async => _setMe((await _rpc('auth.phone.verify', {'code': code}))['user'] as Json);

  @override
  Future<void> logout() async {
    try {
      await _rpc('auth.logout', {});
    } on RpcError {
      // 이미 만료돼도 기기에서는 지운다
    }
    await _forget();
  }

  @override
  Future<void> withdraw() async {
    await _rpc('auth.withdraw', {'confirm': true});
    await _forget();
  }

  /// 사진 한 장 올리고 upload_ref 받기
  Future<String> _upload(Uint8List bytes) async {
    final http.Response res;
    try {
      res = await _client.post(endpoint.replace(path: '/upload'), headers: {'content-type': 'image/jpeg', 'x-tz-offset': '${DateTime.now().timeZoneOffset.inMinutes}', ..._auth}, body: bytes);
    } catch (_) {
      throw RpcError('NETWORK', tr('사진을 올리지 못했어요. 잠시 뒤 다시 해 주세요.'), retryable: true);
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode != 200) {
      final e = (body['error'] as Json?) ?? const {};
      throw RpcError((e['reason'] as String?) ?? 'INVALID_REQUEST', (e['message'] as String?) ?? tr('사진을 올리지 못했어요.'));
    }
    return body['upload_ref'] as String;
  }

  /// 보낼 사진 목록. 사진을 받는 서버면 올려서 받은 upload_ref로, 사진 없는 항목(바코드 번호만)은 뺀다.
  Future<List<Json>> _images(List<PhotoInput> images) async {
    if (!photosEnabled) return [for (final i in images) i.toJson()];
    return [
      for (final i in images)
        if (i.bytes != null) {'upload_ref': await _upload(i.bytes!), 'kind': i.kind, if (i.source != null) 'source': i.source},
    ];
  }

  final _rnd = Random();

  /// 서버 응답 시간·오류 기록: 실패와 느린 호출(1.5초 넘음)은 모두, 나머지는 10개 중 하나만
  void _timed(String method, Stopwatch sw, {String? reason}) {
    final ms = sw.elapsedMilliseconds;
    if (reason == null && ms < 1500 && _rnd.nextInt(10) != 0) return;
    track.event('api_call', {'method': method, 'ms': ms, 'ok': reason == null, 'reason': ?reason});
  }

  Future<Json> _rpc(String method, Json params, {bool write = false}) async {
    final sw = Stopwatch()..start();
    try {
      final r = await _rpcRaw(method, params, write: write);
      _timed(method, sw);
      return r;
    } on RpcError catch (e) {
      _timed(method, sw, reason: e.reason);
      rethrow;
    }
  }

  Future<Json> _rpcRaw(String method, Json params, {bool write = false}) async {
    final http.Response res;
    try {
      res = await _client.post(
        endpoint,
        headers: {'content-type': 'application/json', ..._auth},
        body: jsonEncode({'jsonrpc': '2.0', 'id': ++_id, 'method': method, 'params': params}),
      );
    } catch (_) {
      callLog.insert(0, '$method ✗ NETWORK');
      throw RpcError('NETWORK', tr('서버에 연결할 수 없어요. 잠시 뒤 다시 해 주세요.'), retryable: true);
    }
    if (res.statusCode == 401) {
      callLog.insert(0, tr('{0} ✗ 로그인 필요', [method]));
      await _forget();
      throw RpcError('PERMISSION_DENIED', tr('다시 로그인해 주세요.'));
    }
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    final err = body['error'] as Json?;
    if (err != null) {
      final d = (err['data'] as Json?) ?? const {};
      final reason = (d['reason'] as String?) ?? (err['message'] as String? ?? 'INTERNAL');
      callLog.insert(0, '$method ✗ $reason');
      if (write) notifyListeners();
      throw RpcError(reason, (d['message'] as String?) ?? (err['message'] as String? ?? tr('오류가 났어요.')), retryable: d['retryable'] == true);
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
  Future<Json> registrationSetIntent({required String registrationId, required String repurchaseIntent, required String idempotencyKey}) =>
      _rpc('registration.setIntent', {
        'registration_id': registrationId,
        'repurchase_intent': repurchaseIntent,
        'idempotency_key': idempotencyKey,
      }, write: true);

  @override
  Future<Json> registrationList() => _rpc('registration.list', {});
  @override
  Future<Json> rewardLedger() => _rpc('reward.ledger', {});
  @override
  Future<Json> missionGet() => _rpc('mission.get', {});
  @override
  Future<Json> reviewList() => _rpc('review.list', {});
  @override
  Future<Json> reviewCreate({required String productId, required Json answers, required String idempotencyKey}) =>
      _rpc('review.create', {'product_id': productId, 'answers': answers, 'idempotency_key': idempotencyKey}, write: true);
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

  @override
  Future<Json> notifyPrefs() => _rpc('notify.prefs.get', {});
  @override
  Future<Json> notifyPrefsUpdate(Json changes) => _rpc('notify.prefs.update', {'changes': changes}, write: true);

  @override
  Future<Json> deviceRegister({required String token, required String platform}) =>
      _rpc('notify.device.register', {'token': token, 'platform': platform}, write: true);
  @override
  Future<Json> inboxList() => _rpc('notify.inbox.list', {});
  @override
  Future<Json> inboxRead([List<String>? ids]) => _rpc('notify.inbox.read', {if (ids != null) 'ids': ids}, write: true);
  @override
  Future<Json> contentGet() => _rpc('content.get', {'lang': NodI18n.instance.code});
  @override
  Future<Json> legalPending() => _rpc('legal.pending', {});
  @override
  Future<Json> legalAck(String doc, int version) => _rpc('legal.ack', {'doc': doc, 'version': version}, write: true);
  @override
  Future<Json> spaceGet() => _rpc('space.get', {});
  @override
  Future<Json> spaceSet(Json space) => _rpc('space.set', {'space': space});
  @override
  Future<Json> celebratePending() => _rpc('celebrate.pending', {});
  @override
  Future<Json> celebrateSeen(String? asOf, {bool full = true}) =>
      _rpc('celebrate.seen', {if (asOf != null) 'as_of': asOf, 'full': full}, write: true);
  @override
  Future<Json> reorderSnooze(String productId, {int days = 7}) => _rpc('reorder.snooze', {'product_id': productId, 'days': days}, write: true);
  @override
  Future<Json> reorderSkipNext(String productId) => _rpc('reorder.skipNext', {'product_id': productId}, write: true);
  @override
  Future<Json> reorderStop(String productId) => _rpc('reorder.stop', {'product_id': productId}, write: true);
  @override
  Future<Json> inviteGet() => _rpc('invite.get', {});
  @override
  Future<Json> inviteApply(String code, {String mode = 'reward_only', bool share = true}) =>
      _rpc('invite.apply', {'code': code, 'mode': mode, 'share': share}, write: true);
  @override
  Future<Json> invitePeek(String code) async {
    final res = await _client.get(endpoint.replace(path: '/invite/${Uri.encodeComponent(code)}'));
    final body = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    if (res.statusCode != 200) throw RpcError('NOT_FOUND', (body['error'] as String?) ?? tr('초대 번호를 찾을 수 없어요.'));
    return body;
  }
  @override
  Future<Json> familyList() => _rpc('family.list', {});
  @override
  Future<Json> familyItems(String linkId) => _rpc('family.items', {'link_id': linkId});
  @override
  Future<Json> familySetShare(String linkId, bool share) => _rpc('family.setShare', {'link_id': linkId, 'share': share}, write: true);
  @override
  Future<Json> familyRemove(String linkId) => _rpc('family.remove', {'link_id': linkId}, write: true);
  @override
  Future<Json> familyNudge(String linkId, String productId) =>
      _rpc('family.nudge', {'link_id': linkId, 'product_id': productId}, write: true);
  @override
  Future<String> demoInviteFamily() async {
    await _rpc('demo.inviteFamily', {}, write: true);
    return tr('엄마가 초대로 가입했어요');
  }

  @override
  Future<String> demoRunNotifications() async {
    final r = await _rpc('demo.runNotifications', {}, write: true);
    return r['notifications'] == 0 ? tr('새로 보낼 알림이 없어요') : tr('알림 {0}개를 보냈어요', [r['notifications']]);
  }

  @override
  Future<Json> agentsList() => _rpc('auth.agents.list', {});
  @override
  Future<Json> agentsRevoke(String grantId) => _rpc('auth.agents.revoke', {'grant_id': grantId}, write: true);
  @override
  Future<Json> agentsShare(String grantId, Json changes) => _rpc('auth.agents.share', {'grant_id': grantId, 'changes': changes}, write: true);

  @override
  Future<Json> agentsLimits(String grantId, {int? perOrder, int? monthly, List<String>? categories}) => _rpc(
        'auth.agents.limits',
        {'grant_id': grantId, if (perOrder != null) 'per_order': perOrder, if (monthly != null) 'monthly': monthly, if (categories != null) 'categories': categories},
        write: true,
      );

  @override
  Future<Json> regionGet() => _rpc('profile.region.get', {});
  @override
  Future<Json> regionSet({String? sido, String? sigungu}) => _rpc('profile.region.set', {'sido': ?sido, 'sigungu': ?sigungu}, write: true);

  // ---- 데모 도구 ----
  @override
  Future<String> demoReview() async {
    final r = await _rpc('demo.reviewRegistration', {}, write: true);
    return tr('{0}: 검수 승인', [r['registration']['extracted']?['title'] ?? tr('등록')]);
  }

  @override
  Future<String> demoSellerClaim() async {
    await _rpc('demo.sellerClaim', {}, write: true);
    return tr('판매자 연결 보너스 적립');
  }

  @override
  Future<String> demoFirstOrder() async {
    await _rpc('demo.firstOrder', {}, write: true);
    return tr('첫 거래 보너스 적립');
  }

  @override
  Future<String> demoAgentAsks() async {
    await _rpc('demo.agentAsksConfirmation', {}, write: true);
    return tr('비서가 구매 확인을 요청했어요');
  }

  @override
  Future<String> demoAdvanceDays(int days) async {
    await _rpc('demo.advanceTime', {'seconds': days * 86400}, write: true);
    return tr('{0}일이 지났어요', [days]);
  }
}
