import 'dart:convert';

import 'package:aip_user_app/a11y.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/screens/register.dart';
import 'package:aip_user_app/screens/support.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 접근성 (장차법·KS X 3253): 큰 글자, 찍기 음성 안내, 찍기 도움(앨범), 소개 영상 소리 끄기·글로 보기
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// 넘침이 있으면 어느 위젯인지까지 알려 주며 실패
void _noOverflow(WidgetTester t, String where) {
  final e = t.takeException();
  if (e == null) return;
  final msg = e is FlutterError ? e.toStringDeep().split('\n').where((l) => l.contains('creator') || l.contains('overflowed') || l.contains('file:///') || l.contains('←')).take(10).join('\n') : '$e';
  fail('$where: $msg');
}

final _png = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==');

void main() {
  keepKoreanWords = false;
  Jelly.motion = false;
  IntroPage.seen = true;
  FairPromise.seen = true;
  IntroPage.useVideo = false;
  ScanPage.liveCamera = false;

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gateway = MockGateway()..verifyAccount('01012345678');
    homeTab.value = 0;
    kokTodo.value = 0;
    kokBubbleSeen.value = 0;
    LegalRevisionNotice.checked = false;
    KokCelebrate.shown = true;
    ApprovalCelebrate.enabled = false;
    A11ySettings.reset();
    spoken.clear();
  });

  // 11개 언어 × 글자 3단계: 홈·내 정보에서 넘침(노란 줄) 없이 그려진다
  for (final lang in nodLangs) {
    for (final scale in [1.0, 1.5, 2.0]) {
      testWidgets('큰 글자 ${lang.code} ×$scale: 홈·리워드·내 정보가 넘치지 않는다', (t) async {
        t.view.physicalSize = const Size(390, 844);
        t.view.devicePixelRatio = 1;
        t.platformDispatcher.textScaleFactorTestValue = scale;
        addTearDown(() {
          t.view.reset();
          t.platformDispatcher.clearTextScaleFactorTestValue();
        });
        await t.runAsync(() => NodI18n.instance.use(lang.code));
        addTearDown(() async => NodI18n.instance.use('ko'));
        await t.pumpWidget(const AipApp());
        await settle(t);
        _noOverflow(t, '홈');
        for (final tab in [2, 3]) {
          homeTab.value = tab;
          await settle(t);
          _noOverflow(t, '탭 $tab');
        }
      });
    }
  }

  testWidgets('하단 메뉴 글자는 휴대폰 글자를 2배로 해도 1.5배까지만', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = 2.0;
    addTearDown(() {
      t.view.reset();
      t.platformDispatcher.clearTextScaleFactorTestValue();
    });
    await t.pumpWidget(const AipApp());
    await settle(t);
    final label = find.text('콕 찍기');
    expect(MediaQuery.textScalerOf(t.element(label)).scale(10), 15);
    // 홈 내용은 2배 그대로
    expect(MediaQuery.textScalerOf(t.element(find.text('모은 리워드'))).scale(10), 20);
  });

  testWidgets('내 정보 › 접근성: 설정이 휴대폰에 저장된다', (t) async {
    t.view.physicalSize = const Size(390, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);
    homeTab.value = 3;
    await settle(t);
    await t.tap(find.byKey(const Key('me-a11y')));
    await settle(t);
    expect(find.text('찍기 도움'), findsOneWidget);
    expect(find.textContaining('하루 20장까지'), findsOneWidget);
    await t.tap(find.byKey(const Key('a11y-assist')));
    await t.tap(find.byKey(const Key('a11y-hold')));
    await settle(t);
    expect(A11ySettings.assist.value, isTrue);
    expect(NodA11y.hold.value, isTrue);
    final p = await SharedPreferences.getInstance();
    expect(p.getBool('nod.a11y.assist'), isTrue);
    expect(p.getBool('nod.a11y.hold'), isTrue);
    A11ySettings.reset();
    await A11ySettings.load();
    expect(A11ySettings.assist.value, isTrue);
  });

  testWidgets('찍기 음성 안내: 찍은 뒤 할 일과 결과를 읽어 주고, 결과 오래 보여 주기면 카드가 남는다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF333333));
    ScanPage.debugShot = _png;
    addTearDown(() {
      ScanPage.debugCamera = null;
      ScanPage.debugShot = null;
    });
    NodA11y.hold.value = true;
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    await t.tap(find.byKey(const Key('scan-shutter')));
    await settle(t);
    expect(spoken.last, contains('바코드를 카메라에 비추면'));
    await t.tap(find.byKey(const Key('scan-nobarcode')));
    await settle(t);
    expect(spoken.last, contains('처음 보는 제품 같아요'));
    expect(spoken.last, contains('500원 예정'));
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    expect(find.byKey(const Key('scan-result-top')), findsOneWidget); // 저절로 사라지지 않는다
  });

  testWidgets('찍기 도움을 켜면 카메라 화면 셔터 옆에 "앨범에서"가 생긴다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF333333));
    addTearDown(() => ScanPage.debugCamera = null);
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    expect(find.byKey(const Key('scan-assist-album')), findsNothing);
    A11ySettings.assist.value = true;
    await settle(t);
    expect(find.byKey(const Key('scan-assist-album')), findsOneWidget);
    expect(find.bySemanticsLabel('앨범에서 사진 고르기'), findsOneWidget);
  });

  group('소개 영상', () {
    setUp(() => IntroPage.seen = false);

    testWidgets('소리 끄기·멈춤 버튼이 있고 48px 이상, 멈추면 자막도 멈춘다', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const MaterialApp(home: IntroPage()));
      await settle(t);
      for (final k in ['intro-mute', 'intro-pause']) {
        final s = t.getSize(find.byKey(Key(k)));
        expect(s.width >= 48 && s.height >= 48, isTrue, reason: k);
      }
      expect(find.bySemanticsLabel('소리 끄기'), findsOneWidget);
      await t.tap(find.byKey(const Key('intro-mute')));
      await t.pump();
      expect(find.bySemanticsLabel('소리 켜기'), findsOneWidget);
      await t.tap(find.byKey(const Key('intro-pause')));
      await t.pump();
      expect(find.text('우리 집에는'), findsOneWidget);
      for (var i = 0; i < 40; i++) {
        await t.pump(const Duration(milliseconds: 100));
      }
      expect(find.text('우리 집에는'), findsOneWidget); // 멈춰 있어서 다음 자막으로 안 넘어감
    });

    testWidgets('화면낭독기를 켠 사람은 영상 대신 글로, 원하면 영상으로', (t) async {
      await t.pumpWidget(const MediaQuery(data: MediaQueryData(accessibleNavigation: true), child: MaterialApp(home: IntroPage())));
      await t.pump();
      expect(find.byKey(const Key('intro-text')), findsOneWidget);
      expect(find.textContaining('놓치고 있던 돈이 있어요'), findsOneWidget);
      expect(find.textContaining('오늘도 행복하세요'), findsOneWidget);
      await t.tap(find.byKey(const Key('intro-watch')));
      await settle(t);
      expect(find.byKey(const Key('intro-text')), findsNothing);
      expect(find.byKey(const Key('intro-mute')), findsOneWidget);
    });

    testWidgets('소개 영상 자동 재생을 끄면 글로 보여 준다', (t) async {
      A11ySettings.introAuto.value = false;
      await t.pumpWidget(const MaterialApp(home: IntroPage()));
      await t.pump();
      expect(find.byKey(const Key('intro-text')), findsOneWidget);
    });
  });
}
