import 'dart:convert';
import 'dart:io';

import 'package:aip_seller_console/api/bulk.dart';
import 'package:aip_seller_console/api/seller_api.dart';
import 'package:aip_seller_console/api/seller_auth.dart';
import 'package:aip_seller_console/screens/join.dart';
import 'package:aip_seller_console/main.dart';
import 'package:aip_seller_console/ui/kit.dart' show themeMode;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

Json samples() => jsonDecode(File('assets/sample_responses.json').readAsStringSync()) as Json;

Future<SellerApi> previewApi([Json? s]) async {
  final api = SellerApi(SampleBackend(s ?? samples()));
  await api.login();
  return api;
}

Future<void> pumpConsole(WidgetTester t, SellerApi api, {Size size = const Size(1400, 1000)}) async {
  t.view.physicalSize = size;
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(SellerConsoleApp(initial: api));
  await t.pumpAndSettle();
}

Future<void> open(WidgetTester t, String label) async {
  await t.tap(find.text(label).last);
  await t.pumpAndSettle();
}

void main() {
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('HttpBackend: 판매자 키를 붙이고 쓰기에는 idempotency_key', () async {
    Json? last;
    final client = MockClient((req) async {
      expect(req.headers['authorization'], 'Bearer demo-seller-newshop');
      last = jsonDecode(req.body) as Json;
      return http.Response(
        jsonEncode({
          'jsonrpc': '2.0',
          'id': last!['id'],
          'result': {'spec_version': '0.2'},
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    final api = SellerApi(HttpBackend(Uri.parse('http://x/seller/rpc'), 'demo-seller-newshop', client: client));
    await api.write('seller.offer.setStock', {'offer_id': 'off_X00000001', 'stock': 3});
    expect((last!['params'] as Json)['idempotency_key'], startsWith('slr-'));
  });

  testWidgets('바코드로 찾으면 실수요와 시장 상황, 심사 안내가 보인다', (t) async {
    await pumpConsole(t, await previewApi());
    await open(t, '상품 걸기');
    await t.enterText(find.byType(TextField).first, '8801111222233');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    expect(find.text('예시 비타민D 1000IU 90정'), findsOneWidget);
    expect(find.textContaining('실제로 가진 사람 57명'), findsOneWidget);
    expect(find.textContaining('게이트웨이가 다른 곳에서 대신 사 주고'), findsOneWidget);
    expect(find.textContaining('심사 중인 신청이 있습니다'), findsOneWidget);
  });

  testWidgets('카탈로그에 없는 바코드는 등록 요청', (t) async {
    await pumpConsole(t, await previewApi());
    await open(t, '상품 걸기');
    await t.enterText(find.byType(TextField).first, '8809999000013');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    expect(find.textContaining('카탈로그에 없는 상품'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '등록 요청'), findsOneWidget);
  });

  testWidgets('판매 조건 걸기는 미리보기에서 저장되지 않는다', (t) async {
    await pumpConsole(t, await previewApi());
    await open(t, '상품 걸기');
    await t.enterText(find.byType(TextField).first, '8802222333344');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    final fields = find.byType(TextField); // 0 바코드, 1 이름 검색, 2부터 판매 조건
    await t.enterText(fields.at(2), '55000');
    await t.enterText(fields.at(4), '5');
    await t.tap(find.widgetWithText(FilledButton, '이 조건으로 판매하기'));
    await t.pumpAndSettle();
    expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
  });

  testWidgets('나라별 통화를 켜면 판매가 아래에 해외 구매자 가격 미리보기 (원화 정산)', (t) async {
    final s = samples();
    s['seller.fx.view'] = {
      'enabled': true,
      'margin': {'reward_pct': -1.0, 'sale_pct': 2.0},
      'countries': {
        'US': {'currency': 'USD', 'digits': 2, 'reward': false, 'sale': true, 'per_krw': 0.0007},
        'VN': {'currency': 'VND', 'digits': 0, 'round': 100, 'reward': true, 'sale': true, 'per_krw': 18.0},
      },
    };
    await pumpConsole(t, await previewApi(s));
    await open(t, '상품 걸기');
    await t.enterText(find.byType(TextField).first, '8802222333344');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fx-preview')), findsOneWidget);
    await t.enterText(find.byType(TextField).at(2), '3900');
    await t.pump();
    expect(find.text(r'$2.78'), findsOneWidget); // 3,900 × 0.0007 × 1.02
    expect(find.text('≈ 71,600\u00A0₫'), findsOneWidget); // 3,900 × 18 × 1.02 → 100동 단위
  });

  testWidgets('나라별 통화가 꺼져 있으면 미리보기가 없다', (t) async {
    await pumpConsole(t, await previewApi());
    await open(t, '상품 걸기');
    await t.enterText(find.byType(TextField).first, '8802222333344');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('fx-preview')), findsNothing);
  });

  testWidgets('내 판매 조건, 주문, 반품, 정산', (t) async {
    await pumpConsole(t, await previewApi());
    await open(t, '내 판매 조건');
    expect(find.textContaining('비서가 잡아 둠 1'), findsOneWidget);
    await open(t, '주문·출고');
    expect(find.widgetWithText(FilledButton, '송장 등록'), findsOneWidget);
    await open(t, '반품');
    expect(find.textContaining('용기가 깨져서'), findsOneWidget);
    await open(t, '정산');
    expect(find.text('예시 약산성 샴푸 1L'), findsOneWidget);
    expect(find.text('플랫폼 수수료'), findsOneWidget);
    await open(t, '고객 목소리');
    expect(find.text('사용기 7개'), findsOneWidget);
    expect(find.textContaining('성분·원료 43%'), findsOneWidget);
    expect(find.textContaining('리필 파우치'), findsOneWidget);
    expect(find.text('모으는 중'), findsWidgets);
  });

  testWidgets('좁은 화면(휴대폰)에서는 아래 탭', (t) async {
    await pumpConsole(t, await previewApi(), size: const Size(400, 860));
    expect(find.byType(NavigationBar), findsOneWidget);
    expect(find.byType(NavigationRail), findsNothing);
  });

  testWidgets('판매가 중지된 판매자에게는 안내가 보이고 버튼이 꺼진다', (t) async {
    final s = samples();
    (s['seller.me'] as Json)['seller']['status'] = 'suspended';
    await pumpConsole(t, await previewApi(s));
    expect(find.textContaining('운영팀이 판매를 멈췄습니다'), findsOneWidget);
    await open(t, '주문·출고');
    expect(
      t.widget<FilledButton>(find.ancestor(of: find.text('송장 등록'), matching: find.byWidgetPredicate((w) => w is FilledButton))).onPressed,
      isNull,
    );
  });
  testWidgets('화면 모드 버튼: 기기 설정 → 낮 → 밤, 밤에도 화면이 그려진다', (t) async {
    addTearDown(() => themeMode.value = ThemeMode.system);
    await pumpConsole(t, await previewApi());
    Brightness now() => Theme.of(t.element(find.byKey(const Key('seller-header')))).brightness;
    await t.tap(find.byTooltip('화면: 기기 설정'));
    await t.pumpAndSettle();
    expect(now(), Brightness.light);
    await t.tap(find.byTooltip('화면: 낮'));
    await t.pumpAndSettle();
    expect(now(), Brightness.dark);
    expect(find.byTooltip('화면: 밤'), findsOneWidget);
    expect(t.takeException(), isNull);
  });

  group('대량 등록', () {
    test('CSV·붙여넣기 읽기와 열 짐작', () {
      expect(parseDelimited('바코드,상품명,판매가\n8801234567893,"크림, 50ml","12,900"\n\n'), [
        ['바코드', '상품명', '판매가'],
        ['8801234567893', '크림, 50ml', '12,900'],
      ]);
      expect(parseDelimited('GTIN\t가격\r\n1\t2\r\n'), [
        ['GTIN', '가격'],
        ['1', '2'],
      ]);
      expect(
        [
          for (final h in ['바코드', '상품명', '판매가', '수량', '배송비', '빠른 도착']) guessField(h),
        ],
        ['gtin', null, 'item_price', 'stock', 'shipping', 'ship_min'],
      );
    });

    test('미리보기 검사는 서버 검사와 같은 결과를 낸다 (샘플 파일)', () {
      final s = samples();
      final table = BulkTable('sample', parseDelimited(File('assets/sample_bulk.csv').readAsStringSync()));
      final mapping = <int, String>{};
      for (var i = 0; i < table.headers.length; i++) {
        final f = guessField(table.headers[i]);
        if (f != null) mapping[i] = f;
      }
      final mine = sampleBulkCheck(s['seller.bulk.check:catalog'] as Json, table.rows(mapping));
      final server = Map<String, dynamic>.from(s['seller.bulk.check:sample'] as Json)..remove('spec_version');
      mine.remove('spec_version');
      expect(jsonEncode(mine), jsonEncode(server));
    });

    test('고칠 행만 같은 열로 내려받고, 다시 올리면 같은 양식으로 알아본다', () {
      final s = samples();
      final table = BulkTable('sample', parseDelimited(File('assets/sample_bulk.csv').readAsStringSync()));
      final mapping = <int, String>{};
      for (var i = 0; i < table.headers.length; i++) {
        final f = guessField(table.headers[i]);
        if (f != null) mapping[i] = f;
      }
      final checked = sampleBulkCheck(s['seller.bulk.check:catalog'] as Json, table.rows(mapping));
      final rows = [for (final r in checked['rows'] as List) r as Json];
      final bad = rows.where((r) => (r['errors'] as List).isNotEmpty).length;
      final priceCol = mapping.entries.firstWhere((e) => e.value == 'item_price').key;
      final csv = fixRowsCsv(table, mapping, rows, edits: {37: {'item_price': '5,900'}}, skip: {52});
      expect(csv.startsWith('\uFEFF'), isTrue);
      final back = BulkTable('fix', parseDelimited(csv.substring(1)));
      expect(back.headers.last, fixColumn);
      expect(back.signature, table.signature); // 저장해 둔 열 매핑을 그대로 쓴다
      expect(guessField(fixColumn), isNull);
      expect(back.body.length, bad - 1); // 52행은 뺐다
      final row37 = back.body.firstWhere((r) => r[priceCol] == '5,900'); // 화면에서 고친 값이 들어간다
      expect(row37.last, isNotEmpty);
    });

    testWidgets('샘플 파일 → 열 맞추기 → 문제 행만 보고 칸을 고치고 행을 빼고 → 먼저 등록', (t) async {
      final server = (samples()['seller.bulk.check:sample'] as Json)['summary'] as Json;
      await pumpConsole(t, await previewApi(), size: const Size(1500, 1000));
      await open(t, '대량 등록');
      await t.tap(find.text('샘플 파일로 해 보기'));
      await t.pumpAndSettle();
      expect(find.text('열 맞추기'), findsOneWidget);
      expect(find.text('무시 (바코드로 찾음)'), findsOneWidget); // 상품명 열
      await t.tap(find.text('${server['rows']}행 확인하기'));
      await t.pumpAndSettle();
      Finder count(String label) => find.descendant(
        of: find.ancestor(of: find.text(label), matching: find.byType(Column)).first,
        matching: find.byType(Text),
      );
      expect(find.text('${server['errors']}'), findsWidgets);
      expect(count('수정 필요'), findsNWidgets(2));
      // 37행 가격이 비어 있음 → 칸을 눌러 고친다
      expect(find.byKey(const Key('problem-37')), findsOneWidget);
      await t.tap(find.byKey(const Key('cell-37-item_price')));
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).last, '5,900');
      await t.tap(find.text('고치기'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('problem-37')), findsNothing);
      // 52행(재고 '열개')은 이번에 뺀다
      await t.tap(find.descendant(of: find.byKey(const Key('problem-52')), matching: find.text('행 빼기')));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('problem-52')), findsNothing);
      final left = (server['errors'] as int) - 2;
      expect(find.text('문제 전체 $left'), findsOneWidget);
      final ok = (server['ready'] as int) + (server['review'] as int) + 1;
      await t.tap(find.text('$ok개 먼저 등록'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
      // 열 맞춤은 기억된다
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getKeys().any((k) => k.startsWith('bulk_mapping:바코드|상품명')), isTrue);
    });
  });

  testWidgets('홈: 오늘 할 일, 판매 현황, 수요가 있는 상품에서 바로 판매 시작', (t) async {
    final home = samples()['seller.home'] as Json;
    final top = ((home['demand'] as List).first as Json);
    await pumpConsole(t, await previewApi());
    expect(find.text('오늘 할 일'), findsOneWidget);
    expect(find.text('출고할 주문'), findsOneWidget);
    expect(find.text('반품 요청'), findsOneWidget);
    expect(find.textContaining('예시 약산성 샴푸 1L'), findsWidgets); // 재고 부족
    expect(find.text(top['title'] as String), findsWidgets);
    await t.tap(find.text('판매 시작').first);
    await t.pumpAndSettle();
    expect(find.text('바코드로 상품 찾기'), findsOneWidget);
    expect(find.textContaining('실제로 가진 사람 ${top['verified_owners']}명'), findsOneWidget);
    await open(t, '홈');
    await t.tap(find.text('반품 요청'));
    await t.pumpAndSettle();
    expect(find.textContaining('용기가 깨져서'), findsOneWidget);
  });

  group('가입·로그인 (메일 링크, 비밀번호 없음)', () {
    // 서버 /auth/seller/* 를 흉내 낸다. 받은 요청을 순서대로 남긴다.
    (SellerAuth, List<(String, Json)>) fakeAuth({String stage = 'business'}) {
      final seen = <(String, Json)>[];
      final client = MockClient((req) async {
        final body = jsonDecode(req.body) as Json;
        final path = req.url.path.split('/').last;
        seen.add((path, body));
        Json out = switch (path) {
          'invite' => {
            'company': '(주)예시화장품',
            'households': 1234,
            'products': [
              {'gtin': '8801234567893', 'title': '예시 수분크림 50ml', 'households': 1200, 'repurchase_households': 640},
            ],
            'expires_at': 0,
          },
          'start' => {'sent': true, 'expires_in': 1800, 'dev_link': 'https://seller.example/?mail=nod_ml_TEST'},
          'verify' => {'stage': stage, 'ticket': 'nod_tk_1', 'email': 'sales@yesi.example'},
          'business' => {
            'ticket': 'nod_tk_1',
            'totp_secret': 'JBSWY3DPEHPK3PXP',
            'otpauth_uri': 'otpauth://totp/nod.:sales@yesi.example?secret=JBSWY3DPEHPK3PXP',
            'nts': {'status': '계속사업자', 'code': '01'},
          },
          'otp' => {
            'token': 'nod_ss_SESSION',
            'expires_in': 43200,
            'seller': {'seller_id': 'slr_X', 'name': '(주)예시화장품', 'status': 'pending_review'},
            if (stage == 'business') 'recovery_codes': ['aaaa-0001', 'bbbb-0002'],
          },
          _ => {},
        };
        if (path == 'otp' && body['code'] == '000000') {
          return http.Response(
            jsonEncode({'error': {'reason': 'PERMISSION_DENIED', 'message': '코드가 맞지 않습니다.'}}),
            401,
            headers: {'content-type': 'application/json; charset=utf-8'},
          );
        }
        return http.Response(jsonEncode(out), 200, headers: {'content-type': 'application/json; charset=utf-8'});
      });
      return (SellerAuth(Uri.parse('http://x/seller/rpc'), client: client), seen);
    }

    Future<void> pumpFlow(WidgetTester t, Widget w) async {
      t.view.physicalSize = const Size(1200, 1600);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(MaterialApp(home: w));
      await t.pumpAndSettle();
    }

    testWidgets('제안 링크: 요약 → 메일 → 사업자 → 인증 앱 → 복구 코드 → 세션', (t) async {
      final (auth, seen) = fakeAuth();
      String? token;
      await pumpFlow(
        t,
        SignInFlow(auth: auth, query: const {'invite': 'nod_inv_X'}, onSession: (s) async => token = s),
      );
      expect(find.textContaining('1,234가구가 집에 두고 쓰고 있습니다'), findsOneWidget);
      expect(find.text('예시 수분크림 50ml'), findsOneWidget);
      expect(find.text('1 메일'), findsOneWidget);
      // 메일 형식이 아니면 버튼이 꺼져 있다
      await t.enterText(find.byKey(const Key('join-email')), 'sales');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('join-start'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('join-email')), 'sales@yesi.example');
      await t.pump();
      await t.tap(find.byKey(const Key('join-start')));
      await t.pumpAndSettle();
      expect(seen.last.$1, 'start');
      expect(seen.last.$2, {'email': 'sales@yesi.example', 'invite': 'nod_inv_X'});
      expect(find.text('메일을 보냈습니다'), findsOneWidget);
      await t.tap(find.byKey(const Key('join-dev-link')));
      await t.pumpAndSettle();
      expect(seen.last.$2['token'], 'nod_ml_TEST');
      // 사업자: 필수 칸·동의가 다 차야 다음
      await t.enterText(find.byKey(const Key('join-brn')), '123-45-67800');
      await t.enterText(find.byKey(const Key('join-company')), '(주)예시화장품');
      await t.enterText(find.byKey(const Key('join-ceo')), '홍길동');
      await t.enterText(find.byKey(const Key('join-phone')), '02-000-0000');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('join-business'))).onPressed, isNull);
      await t.tap(find.byKey(const Key('join-agree-terms')));
      await t.tap(find.byKey(const Key('join-agree-privacy')));
      await t.pump();
      await t.tap(find.byKey(const Key('join-business')));
      await t.pumpAndSettle();
      expect(seen.last.$1, 'business');
      expect(seen.last.$2['agree_terms'], isTrue);
      expect(find.text('JBSW Y3DP EHPK 3PXP'), findsOneWidget);
      expect(find.text('국세청 조회: 계속사업자'), findsOneWidget);
      // 틀린 코드는 이유를 보여 준다
      await t.enterText(find.byKey(const Key('join-code')), '000000');
      await t.pump();
      await t.tap(find.byKey(const Key('join-otp')));
      await t.pumpAndSettle();
      expect(find.text('코드가 맞지 않습니다.'), findsOneWidget);
      await t.enterText(find.byKey(const Key('join-code')), '123456');
      await t.pump();
      await t.tap(find.byKey(const Key('join-otp')));
      await t.pumpAndSettle();
      expect(find.text('aaaa-0001'), findsOneWidget);
      expect(token, isNull); // 복구 코드를 적어 두었다고 해야 넘어간다
      await t.tap(find.byKey(const Key('join-saved')));
      await t.pump();
      await t.tap(find.byKey(const Key('join-done')));
      await t.pumpAndSettle();
      expect(token, 'nod_ss_SESSION');
    });

    testWidgets('가입한 판매자: 메일 링크 → 인증 앱 6자리 또는 복구 코드로 로그인', (t) async {
      final (auth, seen) = fakeAuth(stage: 'otp');
      String? token;
      await pumpFlow(t, SignInFlow(auth: auth, query: const {'mail': 'nod_ml_X'}, onSession: (s) async => token = s));
      expect(find.text('로그인'), findsWidgets);
      expect(find.text('1 메일'), findsNothing);
      await t.enterText(find.byKey(const Key('join-code')), 'abcd-12');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('join-otp'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('join-code')), 'abcd-1234');
      await t.pump();
      await t.tap(find.byKey(const Key('join-otp')));
      await t.pumpAndSettle();
      expect(seen.last.$1, 'otp');
      expect(seen.last.$2, {'ticket': 'nod_tk_1', 'code': 'abcd-1234'});
      expect(token, 'nod_ss_SESSION');
    });

    testWidgets('확인 대기 판매자: 안내가 보이고, 제안받은 제품에서 바로 가격 넣기', (t) async {
      final s = samples();
      final me = (s['seller.me'] as Json)['seller'] as Json;
      final gtin = ((s['seller.home'] as Json)['demand'] as List).first['gtin'] as String;
      me['status'] = 'pending_review';
      me['invited_gtins'] = [gtin];
      me['invite_company'] = '(주)예시화장품';
      await pumpConsole(t, await previewApi(s));
      expect(find.byKey(const Key('pending-banner')), findsOneWidget);
      expect(find.byKey(const Key('home-invited')), findsOneWidget);
      await t.tap(find.descendant(of: find.byKey(const Key('home-invited')), matching: find.text('가격 넣기')));
      await t.pumpAndSettle();
      expect(find.text(gtin), findsWidgets);
    });

    test('세션 로그아웃은 서버에도 알린다', () async {
      final hits = <String>[];
      final client = MockClient((req) async {
        hits.add('${req.url.path} ${req.headers['authorization']}');
        return http.Response('{"ok":true}', 200);
      });
      await HttpBackend(Uri.parse('http://x/seller/rpc'), 'nod_ss_A', client: client).logout();
      await HttpBackend(Uri.parse('http://x/seller/rpc'), 'demo-seller-newshop', client: client).logout();
      expect(hits, ['/auth/seller/logout Bearer nod_ss_A']);
    });
  });
}
