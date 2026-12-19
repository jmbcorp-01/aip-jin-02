import 'dart:convert';
import 'dart:typed_data';

import 'package:aip_user_app/api/aip_api.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/api/rpc_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

PhotoInput photo(String fp, {String kind = 'front'}) => PhotoInput(kind: kind, fingerprint: fp);

void main() {
  keepKoreanWords = false; // 화면 글자를 그대로 찾는다
  Jelly.motion = false; // 젤리 도트가 계속 움직이면 화면이 멈추지 않는다
  IntroPage.seen = true; // 콕 소개 예고편은 intro_test에서
  IntroPage.useVideo = false;
  group('MockGateway (데모 서버와 같은 판정)', () {
    late MockGateway g;
    var n = 0;
    setUp(() {
      g = MockGateway()..verifyAccount('01012345678');
    });

    Future<Json> create(String? barcode, {String intent = 'yes'}) async =>
        (await g.registrationCreate(images: [photo('fp${n++}')], barcode: barcode, repurchaseIntent: intent, idempotencyKey: newIdempotencyKey()))['registration'] as Json;

    test('등록한 뒤 다시 살지 바꾸기', () async {
      final r = await create('8804444555566', intent: 'no');
      final out = (await g.registrationSetIntent(
        registrationId: r['registration_id'] as String,
        repurchaseIntent: 'yes',
        idempotencyKey: newIdempotencyKey(),
      ))['registration'] as Json;
      expect(out['repurchase_intent'], 'yes');
      await expectLater(
        g.registrationSetIntent(registrationId: 'reg_NOPE', repurchaseIntent: 'no', idempotencyKey: newIdempotencyKey()),
        throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'NOT_FOUND')),
      );
    });

    test('새 상품은 승인, 최초 등록 리워드 대기', () async {
      final r = await create('8804444555566');
      expect(r['status'], 'approved');
      expect(r['is_first_registrant'], true);
      expect(r['reward'], {'status': 'pending', 'amount': {'amount': 500, 'currency': 'KRW'}});
      final l = await g.rewardLedger();
      expect(l['spec_version'], '0.2');
      expect(l['pending']['amount'], 500);
      expect(((await g.reorderList())['items'] as List).first['cycle_days'], 45);
    });

    test('바코드가 없으면 사진으로 검수, 나중에 바코드를 더하면 바로 승인', () async {
      final r = await create(null, intent: 'no');
      expect(r['status'], 'pending_review');
      expect(r['requested_photos'], isNull);
      final r2 = (await g.registrationAddPhotos(registrationId: r['registration_id'] as String, images: [photo('bc', kind: 'barcode')], barcode: '8805555666677', idempotencyKey: newIdempotencyKey()))['registration'] as Json;
      expect(r2['status'], 'approved');
    });

    test('신뢰도 미달은 검수, 기준을 낮추면 자동 승인', () async {
      expect((await create('8806666777788'))['status'], 'pending_review');
      expect(await g.demoReview(), contains('검수 승인'));
      final g2 = MockGateway()..verifyAccount('01012345678');
      g2.setPolicyNumber('category_auto_approve_confidence', 0.6);
      final r = (await g2.registrationCreate(images: [photo('x')], barcode: '8806666777788', repurchaseIntent: 'yes', idempotencyKey: 'k1'))['registration'] as Json;
      expect(r['status'], 'approved');
    });

    test('이미 있는 상품은 리워드 없음, 같은 상품 재등록은 오류', () async {
      final r = await create('8802222333344');
      expect(r['status'], 'approved');
      expect(r['is_first_registrant'], false);
      expect(r['reward'], {'status': 'none'});
      await expectLater(create('8802222333344'), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'ALREADY_REGISTERED')));
    });

    test('같은 사진은 duplicate_photo로 거절', () async {
      await g.registrationCreate(images: [photo('same')], barcode: '8801111111111', repurchaseIntent: 'no', idempotencyKey: 'a');
      final r = (await g.registrationCreate(images: [photo('same')], barcode: '8802222222222', repurchaseIntent: 'no', idempotencyKey: 'b'))['registration'] as Json;
      expect(r['status'], 'rejected');
      expect(r['rejection_reason'], 'duplicate_photo');
    });

    test('하루 한도를 넘으면 REGISTRATION_LIMIT_EXCEEDED', () async {
      g.setPolicyNumber('reward.daily_registration_limit', 1);
      await create('8804444555566');
      await expectLater(create('8802222333344'), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'REGISTRATION_LIMIT_EXCEEDED')));
    });

    test('분할 지급: 대기 기간이 지나면 granted', () async {
      await create('8804444555566');
      await g.demoSellerClaim();
      await g.demoFirstOrder();
      await g.demoAdvanceDays(7);
      final l = await g.rewardLedger();
      expect(l['balance']['amount'], 500);
      expect(l['pending']['amount'], 0);
    });

    test('같은 멱등 키는 같은 응답', () async {
      final a = await g.registrationCreate(images: [photo('k')], barcode: '8804444555566', repurchaseIntent: 'yes', idempotencyKey: 'same-key');
      final b = await g.registrationCreate(images: [photo('k')], barcode: '8804444555566', repurchaseIntent: 'yes', idempotencyKey: 'same-key');
      expect(b, a);
    });

    test('비서 확인 요청과 한도 변경', () async {
      await g.demoAgentAsks();
      final c = ((await g.confirmationList())['confirmations'] as List).single as Json;
      final res = await g.confirmationRespond(confirmationId: c['confirmation_id'] as String, approve: false, idempotencyKey: 'c1');
      expect(res['confirmation']['status'], 'rejected');
      expect((await g.confirmationList())['confirmations'], isEmpty);
      final m = (await g.mandateUpdate(perOrder: 70000, idempotencyKey: 'm1'))['mandate'] as Json;
      expect(m['per_order'], {'amount': 70000, 'currency': 'KRW'});
      expect((await g.mandateRevoke())['mandate']['status'], 'revoked');
    });
  });

  group('미션·레벨과 사용기 (데모 게이트웨이)', () {
    Json answers(String w) => {
          'why_tags': ['가격'], 'why': '$w 향이 순해서 아이랑 같이 써요', 'lacking_tags': ['양'],
          'lacking': '$w 한 통이 금방 떨어져서 자주 사요', 'wish': '$w 리필 파우치가 크게 나오면 좋겠어요', 'rebuy': 'yes', 'cycle': '1m',
        };

    test('20개를 채우면 등록이 막히고, 사용기 1개에 500원과 5칸', () async {
      final g = MockGateway()..verifyAccount('01012345678');
      g.demoFillRegistrations(20);
      var m = (await g.missionGet())['mission'] as Json;
      expect([m['level'], m['slots'], m['remaining'], m['to_write_count']], [2, 20, 0, 20]);
      await expectLater(
        g.registrationCreate(images: [photo('fp-full')], barcode: '8804444555566', repurchaseIntent: 'yes', idempotencyKey: newIdempotencyKey()),
        throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'REGISTRATION_SLOTS_FULL')),
      );
      final pid = (m['to_write'] as List).first as String;
      final r = await g.reviewCreate(productId: pid, answers: answers('라벤더'), idempotencyKey: newIdempotencyKey());
      expect((r['mission'] as Json)['slots'], 25);
      expect((r['review'] as Json)['slots_opened'], 5);
      final l = await g.rewardLedger();
      expect((l['entries'] as List).any((e) => e['type'] == 'research_thanks' && e['amount']['amount'] == 500), isTrue);
      await expectLater(g.reviewCreate(productId: pid, answers: answers('다시'), idempotencyKey: newIdempotencyKey()),
          throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'ALREADY_REVIEWED')));
      m = (await g.missionGet())['mission'] as Json;
      expect(m['remaining'], 5);
    });
  });

  group('RpcGateway (JSON-RPC POST /rpc)', () {
    test('요청 모양과 응답 봉투, 오류 변환', () async {
      final seen = <Json>[];
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Json;
        seen.add(body);
        final Json reply = switch (body['method']) {
          'registration.create' => {'result': {'spec_version': '0.2', 'registration': {'registration_id': 'reg_X', 'status': 'approved'}}},
          'demo.policy' => {'result': {'policy': {'operational': defaultPolicy()}}},
          _ => {'error': {'code': -32000, 'message': 'ALREADY_REGISTERED', 'data': {'reason': 'ALREADY_REGISTERED', 'retryable': false, 'message': '이미 등록한 상품입니다.'}}},
        };
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': body['id'], ...reply}), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      final g = RpcGateway(Uri.parse('http://test/rpc'), client: client);
      await g.init();
      expect(g.rewardAmount('first_registration'), 500);
      final r = await g.registrationCreate(images: [photo('abc')], barcode: '8804444555566', repurchaseIntent: 'yes', idempotencyKey: 'key-0001');
      expect(r['registration']['status'], 'approved');
      final sent = seen.last;
      expect(sent['jsonrpc'], '2.0');
      expect(sent['method'], 'registration.create');
      expect(sent['params']['barcode'], '8804444555566');
      expect(sent['params']['images'][0]['kind'], 'front');
      expect(sent['params']['idempotency_key'], 'key-0001');
      await expectLater(g.rewardLedger(), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'ALREADY_REGISTERED')));
    });

    test('사진을 받는 서버면 먼저 /upload로 올리고 받은 upload_ref를 보낸다', () async {
      final seen = <Json>[];
      var uploads = 0;
      final client = MockClient((req) async {
        if (req.method == 'GET') return http.Response(jsonEncode({'ok': true, 'photos': true}), 200);
        if (req.url.path == '/upload') {
          expect(req.headers['content-type'], startsWith('image/jpeg'));
          expect(req.bodyBytes, [1, 2, 3]);
          uploads++;
          return http.Response(jsonEncode({'upload_ref': 'upl_REAL$uploads', 'width': 1, 'height': 1}), 200);
        }
        final body = jsonDecode(req.body) as Json;
        seen.add(body);
        final Json result = body['method'] == 'demo.policy'
            ? {'policy': {'operational': defaultPolicy()}}
            : {'spec_version': '0.2', 'registration': {'registration_id': 'reg_X', 'status': 'needs_photo'}};
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result}), 200);
      });
      final g = RpcGateway(Uri.parse('http://test/rpc'), client: client);
      await g.init();
      expect(g.photosEnabled, isTrue);
      await g.registrationCreate(
          images: [PhotoInput(kind: 'front', fingerprint: 'f', bytes: Uint8List.fromList([1, 2, 3]))],
          repurchaseIntent: 'yes', idempotencyKey: 'key-0002');
      expect(seen.last['params']['images'], [{'upload_ref': 'upl_REAL1', 'kind': 'front'}]);
      // 카메라로 바코드 번호만 읽은 경우: 사진 없이 번호만
      await g.registrationAddPhotos(registrationId: 'reg_X', images: [photo('scan-1', kind: 'barcode')], barcode: '8804444555566', idempotencyKey: 'key-0003');
      expect(seen.last['params']['images'], isEmpty);
      expect(uploads, 1);
    });

    test('로그인 서버: 제공자 목록, 코드 교환, 토큰 저장, 휴대폰 확인, 401이면 로그아웃', () async {
      SharedPreferences.setMockInitialValues({});
      final seen = <http.Request>[];
      var phoneVerified = false;
      var expired = false;
      final client = MockClient((req) async {
        seen.add(req);
        Json j(Object o) => o as Json;
        switch (req.url.path) {
          case '/':
            return http.Response(jsonEncode({'ok': true, 'photos': false, 'login_required': true}), 200);
          case '/auth/providers':
            return http.Response.bytes(utf8.encode(jsonEncode({'providers': [{'id': 'kakao', 'name': '카카오'}, {'id': 'google', 'name': '구글'}]})), 200);
          case '/policy':
            return http.Response(jsonEncode({'operational': defaultPolicy()}), 200);
          case '/auth/exchange':
            expect(req.headers['x-device-id'], startsWith('dev_'));
            expect(j(jsonDecode(req.body))['login_code'], 'CODE1');
            return http.Response(jsonEncode({'token': 'TOK', 'user': {'user_id': 'usr_A', 'phone_verified': false}}), 200);
        }
        if (expired) return http.Response('{}', 401);
        expect(req.headers['authorization'], 'Bearer TOK');
        final body = j(jsonDecode(req.body));
        final Json result = switch (body['method']) {
          'auth.phone.start' => {'sent': true},
          'auth.phone.verify' => {'user': {'user_id': 'usr_A', 'phone_verified': phoneVerified = true}},
          'auth.withdraw' => {'ok': (body['params'] as Json)['confirm'] == true},
          _ => {'registrations': []},
        };
        return http.Response(jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result}), 200);
      });
      final g = RpcGateway(Uri.parse('https://api.test/rpc'), client: client);
      await g.init();
      expect(g.loginRequired, isTrue);
      expect([for (final p in g.loginProviders) p['id']], ['kakao', 'google']);
      expect(g.loginUrl('kakao').path, '/auth/kakao/start');
      expect(g.loginUrl('kakao').queryParameters['redirect'], isNotEmpty);
      await g.completeLogin('CODE1');
      expect(g.me?['user_id'], 'usr_A');
      expect(g.accountVerified, isFalse); // 구글: 휴대폰 확인 전
      expect((await SharedPreferences.getInstance()).getString('nod.session'), 'TOK');
      await g.phoneStart('01012345678');
      await g.phoneVerify('123456');
      expect(phoneVerified, isTrue);
      expect(g.accountVerified, isTrue);
      await g.withdraw(); // 탈퇴하면 기기에서도 로그인 정보를 지운다
      expect(g.me, isNull);
      expect((await SharedPreferences.getInstance()).getString('nod.session'), isNull);
      await g.completeLogin('CODE1');
      expired = true;
      await expectLater(g.registrationList(), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'PERMISSION_DENIED')));
      expect(g.me, isNull);
      expect(g.accountVerified, isFalse);
      expect((await SharedPreferences.getInstance()).getString('nod.session'), isNull);
    });

    test('서버에 못 붙으면 NETWORK', () async {
      final g = RpcGateway(Uri.parse('http://test/rpc'), client: MockClient((_) async => throw Exception('down')));
      await expectLater(g.reorderList(), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'NETWORK')));
    });
  });

  testWidgets('시작 → 인증 → 홈', (tester) async {
    gateway = MockGateway();
    await tester.pumpWidget(const AipApp());
    expect(find.text('시작하기'), findsOneWidget);
    await tester.tap(find.text('시작하기'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('확인'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('agree-all')));
    await tester.pump();
    await tester.tap(find.text('동의하고 가입하기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '01012345678');
    await tester.tap(find.text('인증하기'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('shoot')), findsOneWidget);
    expect(find.byType(NodTabBar), findsOneWidget);
  });

  testWidgets('서버에 닿지 않으면 데모로 빠지지 않고 "다시 시도" 화면 → 연결되면 첫 화면', (tester) async {
    var up = false;
    final g = RpcGateway(Uri.parse('http://test/rpc'), client: MockClient((r) async {
      if (!up) throw Exception('down');
      if (r.url.path == '/') return http.Response('{"login_required": true}', 200);
      if (r.url.path == '/auth/providers') return http.Response('{"providers": [{"id": "kakao", "name": "카카오"}]}', 200);
      if (r.url.path == '/policy') return http.Response('{"operational": {"reward": {}}}', 200);
      return http.Response('{}', 200);
    }));
    await g.init();
    expect(g.serverUnreachable, isTrue);
    expect(g.loginRequired, isFalse);
    gateway = g;
    await tester.pumpWidget(const AipApp());
    await tester.pump();
    expect(find.text('연결할 수 없어요'), findsOneWidget);
    expect(find.text('시작하기'), findsNothing);
    up = true;
    await tester.tap(find.text('다시 시도'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 100));
    expect(g.serverUnreachable, isFalse);
    expect(g.loginRequired, isTrue);
  });
}
