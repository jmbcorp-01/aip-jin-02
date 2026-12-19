import 'package:aip_user_app/api/aip_api.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:aip_user_app/screens/my_regs.dart';
import 'package:aip_user_app/screens/space.dart';
import 'package:aip_user_app/screens/space/space_view.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

Future<void> addRegs(MockGateway g) async {
  // 바코드 있는 것 둘(바로 확인), 사진만 하나(확인 중)
  for (final (i, code) in ['8804444555566', '8802222333344', null].indexed) {
    await g.registrationCreate(
      images: [PhotoInput(kind: 'front', fingerprint: 'fp$i')],
      barcode: code,
      repurchaseIntent: 'yes',
      idempotencyKey: 'k$i-0000000',
    );
  }
}

void main() {
  keepKoreanWords = false;
  Jelly.motion = false;
  IntroPage.seen = true;
  IntroPage.useVideo = false;
  setUp(() {
    gateway = MockGateway()..verifyAccount('01012345678');
    homeTab.value = 0;
    kokTodo.value = 0;
    kokBubbleSeen.value = 0;
    LegalRevisionNotice.checked = false;
    KokCelebrate.shown = false;
    ApprovalCelebrate.enabled = false;
    ApprovalCelebrate.reset();
  });

  test('페이지로 넘길 데이터: 제품 이름·분류·남은 날, 공간과 분류표', () {
    final p = SpacePage.payload(
      reorder: {
        'items': [
          {'product_id': 'p1', 'title': '샴푸', 'category': 'beauty/hair/shampoo', 'due_at': '2026-12-25'},
          {'product_id': 'p2', 'title': '휴지', 'category': null, 'due_at': null},
        ],
      },
      space: {'space': {'preset': 'home'}, 'map': {'home': {'beauty': 'bath'}}, 'fallback': {'home': 'living'}},
      bigText: true,
      today: DateTime(2026, 12, 19),
    );
    expect(p['products'], [
      {'id': 'p1', 'name': '샴푸', 'cat': 'beauty/hair/shampoo', 'd': 6},
      {'id': 'p2', 'name': '휴지', 'cat': '', 'd': null},
    ]);
    expect(p['space'], {'preset': 'home'});
    expect(p['fallback'], {'home': 'living'});
    expect(p['bigText'], true);
  });

  testWidgets('3D 화면: 페이지가 준비되면 데이터를 넘기고, 바꾼 공간은 저장, 제품을 누르면 상세', (t) async {
    final g = gateway as MockGateway;
    await addRegs(g);
    Map<String, dynamic>? sent;
    late SpaceMessage talk;
    Uri? opened;
    SpacePage.viewOverride = ({required url, required onMessage, required onReady, required onError}) {
      opened = url;
      talk = onMessage;
      onReady((d) => sent = d);
      return const SizedBox.expand(key: Key('fake-space'));
    };
    addTearDown(() => SpacePage.viewOverride = null);

    await t.pumpWidget(MaterialApp(home: Builder(builder: (c) => TextButton(onPressed: () => SpacePage.open(c), child: const Text('열기')))));
    await t.tap(find.text('열기'));
    await settle(t);
    expect(find.byKey(const Key('fake-space')), findsOneWidget);
    expect(opened!.path, '/space/');
    expect(opened!.queryParameters['app'], '1');
    expect(opened!.queryParameters['lang'], 'ko');
    expect(sent, isNull); // 페이지가 준비되기 전엔 안 보낸다
    // 위쪽 시계·배터리 줄: 밝은 페이지 바탕과 같은 색, 어두운 글자 (기기 다크 모드여도)
    final bar = t.widget<AnnotatedRegion<SystemUiOverlayStyle>>(find.byType(AnnotatedRegion<SystemUiOverlayStyle>).last).value;
    expect(bar.statusBarColor, spacePageColor);
    expect(bar.statusBarIconBrightness, Brightness.dark);
    expect(bar.statusBarBrightness, Brightness.light);

    talk({'type': 'ready'});
    await settle(t);
    final products = (sent!['products'] as List).cast<Map>();
    final items = ((await g.reorderList())['items'] as List).cast<Json>();
    expect(products.length, items.length);
    expect(products.first['cat'], isNotEmpty);
    expect((sent!['map'] as Map)['home'], isA<Map>());

    final space = Map<String, dynamic>.from(sent!['space'] as Map);
    space['preset'] = 'office';
    talk({'type': 'save', 'space': space});
    await settle(t);
    expect(((await g.spaceGet())['space'] as Map)['preset'], 'office');

    talk({'type': 'open', 'product_id': products.first['id']});
    await settle(t);
    expect(find.text(products.first['name'] as String), findsWidgets);

    await t.pageBack();
    await settle(t);
    talk({'type': 'back'});
    await settle(t);
    expect(find.text('열기'), findsOneWidget);
  });

  testWidgets('3D 화면을 못 열면 목록으로 보기 안내', (t) async {
    SpacePage.viewOverride = ({required url, required onMessage, required onReady, required onError}) {
      Future.microtask(onError);
      return const SizedBox.expand();
    };
    addTearDown(() => SpacePage.viewOverride = null);
    await t.pumpWidget(const MaterialApp(home: SpacePage()));
    await settle(t);
    expect(find.byKey(const Key('space-failed')), findsOneWidget);
    expect(find.text('목록으로 보기'), findsOneWidget);
  });

  testWidgets('내 등록: 상태 4칸 숫자, 칸을 누르면 그 상태만, 카드에 단계', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = gateway as MockGateway;
    await addRegs(g);
    final regs = ((await g.registrationList())['registrations'] as List).cast<Json>();
    int count(String grp) => regs.where((r) => MyRegsPage.group(r['status'] as String) == grp).length;

    await t.pumpWidget(const MaterialApp(home: MyRegsPage()));
    await settle(t);
    for (final grp in ['reviewing', 'needs_photo', 'approved', 'rejected']) {
      expect(find.descendant(of: find.byKey(Key('regs-tile-$grp')), matching: find.text('${count(grp)}')), findsOneWidget);
    }
    expect(find.text('찍음'), findsWidgets); // 단계 표시

    await t.tap(find.byKey(const Key('regs-tile-approved')));
    await settle(t);
    for (final r in regs) {
      final shown = find.byKey(Key('reg-${r['registration_id']}')).evaluate().isNotEmpty;
      expect(shown, MyRegsPage.group(r['status'] as String) == 'approved');
    }
    await t.tap(find.byKey(const Key('regs-tile-rejected')));
    await settle(t);
    if (count('rejected') == 0) expect(find.byKey(const Key('regs-empty')), findsOneWidget);
  });

  testWidgets('홈: 확인 중인 등록을 누르면 내 등록, 곧 떨어져요 아래 "우리 집에서 모두 보기"', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await addRegs(gateway as MockGateway);
    SpacePage.viewOverride = ({required url, required onMessage, required onReady, required onError}) =>
        const SizedBox.expand(key: Key('fake-space'));
    addTearDown(() => SpacePage.viewOverride = null);
    homeTab.value = 0;
    await t.pumpWidget(const AipApp());
    await settle(t);

    await t.scrollUntilVisible(find.byKey(const Key('home-reviewing')), 200, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const Key('home-reviewing')));
    await settle(t);
    expect(find.text('내 등록'), findsOneWidget);
    expect(find.byKey(const Key('regs-tile-reviewing')), findsOneWidget);
    Navigator.of(t.element(find.byType(MyRegsPage))).pop();
    await settle(t);

    await t.scrollUntilVisible(find.byKey(const Key('home-space')), 200, scrollable: find.byType(Scrollable).first);
    await t.tap(find.byKey(const Key('home-space')));
    await settle(t);
    expect(find.byKey(const Key('fake-space')), findsOneWidget);
  });
}
