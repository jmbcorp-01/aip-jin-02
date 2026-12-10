import 'dart:convert';
import 'dart:io';

import 'package:aip_seller_console/api/seller_api.dart';
import 'package:aip_seller_console/main.dart';
import 'package:aip_seller_console/ui/kit.dart' show themeMode;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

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
    await t.enterText(find.byType(TextField).first, '8809999000013');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    expect(find.textContaining('카탈로그에 없는 상품'), findsOneWidget);
    expect(find.widgetWithText(FilledButton, '등록 요청'), findsOneWidget);
  });

  testWidgets('판매 조건 걸기는 미리보기에서 저장되지 않는다', (t) async {
    await pumpConsole(t, await previewApi());
    await t.enterText(find.byType(TextField).first, '8802222333344');
    await t.tap(find.widgetWithText(FilledButton, '찾기'));
    await t.pumpAndSettle();
    final fields = find.byType(TextField);
    await t.enterText(fields.at(1), '55000');
    await t.enterText(fields.at(3), '5');
    await t.tap(find.widgetWithText(FilledButton, '이 조건으로 판매하기'));
    await t.pumpAndSettle();
    expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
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
    Brightness now() => Theme.of(t.element(find.byType(AppBar).first)).brightness;
    await t.tap(find.byTooltip('화면: 기기 설정'));
    await t.pumpAndSettle();
    expect(now(), Brightness.light);
    await t.tap(find.byTooltip('화면: 낮'));
    await t.pumpAndSettle();
    expect(now(), Brightness.dark);
    expect(find.byTooltip('화면: 밤'), findsOneWidget);
    expect(t.takeException(), isNull);
  });
}
