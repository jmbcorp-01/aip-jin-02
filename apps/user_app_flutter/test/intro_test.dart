import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

Future<void> go(WidgetTester t, double sec) async {
  for (var i = 0; i < (sec * 10).round(); i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  keepKoreanWords = false;
  Jelly.motion = false;
  IntroPage.useVideo = false; // 시험엔 영상이 없다 → 시계만 돈다

  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gateway = MockGateway();
    IntroPage.seen = false;
  });

  testWidgets('처음 켜면 콕 소개가 나오고, 자막·금액이 시간에 맞춰 바뀐다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await go(t, 1.5);
    expect(find.text('우리 집에는'), findsOneWidget);
    expect(find.byKey(const Key('intro-skip')), findsOneWidget);
    await go(t, 3);
    expect(find.textContaining('콕이에요'), findsOneWidget);
    await go(t, 6.6); // 11.1초: 사진 10장 다 찍음
    expect(find.text('+5,000원'), findsOneWidget);
    await go(t, 1.5);
    expect(find.text('다 떨어질 때쯤엔,'), findsOneWidget);
    expect(find.text('AI 비서'), findsOneWidget);
  });

  testWidgets('건너뛰면 끝인사로 가고, 시작하기를 누르면 본 것으로 남기고 다음 화면으로', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await go(t, 1);
    await t.tap(find.byKey(const Key('intro-skip')));
    await go(t, 1.5);
    expect(find.text('우리 집에는'), findsNothing);
    await go(t, 2.4);
    expect(find.text('오늘도\n행복하세요!'), findsOneWidget);
    expect(find.byKey(const Key('intro-go')), findsOneWidget);
    expect(find.byKey(const Key('intro-skip')), findsNothing);
    await t.tap(find.byKey(const Key('intro-go')));
    await t.pumpAndSettle();
    expect(IntroPage.seen, isTrue);
    expect((await SharedPreferences.getInstance()).getBool(IntroPage.seenKey), isTrue);
    expect(find.text('확인'), findsWidgets); // 데모: 권한 안내 화면
  });

  testWidgets('움직임 줄이기면 영상 없이 끝인사와 시작하기만 보인다', (t) async {
    await t.pumpWidget(const MediaQuery(data: MediaQueryData(disableAnimations: true), child: MaterialApp(home: IntroPage())));
    await t.pump();
    expect(find.text('오늘도\n행복하세요!'), findsOneWidget);
    expect(find.byKey(const Key('intro-go')), findsOneWidget);
  });

  testWidgets('다시 보기는 끝 버튼이 닫기다', (t) async {
    await t.pumpWidget(const MediaQuery(data: MediaQueryData(disableAnimations: true), child: MaterialApp(home: IntroPage(replay: true))));
    await t.pump();
    expect(find.text('닫기'), findsOneWidget);
  });

  testWidgets('이미 본 휴대폰은 원래 시작 화면이 나온다', (t) async {
    IntroPage.seen = true;
    await t.pumpWidget(const AipApp());
    await t.pump();
    expect(find.text('시작하기'), findsOneWidget);
    expect(find.byKey(const Key('intro-skip')), findsNothing);
  });
}
