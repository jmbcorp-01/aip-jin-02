import 'package:aip_user_app/api/aip_api.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/screens/register.dart';
import 'package:aip_user_app/screens/support.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/kit.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 공정 이용 (시안 "어뷰징 안내 · 공정 이용" 12/19): 콕 약속 카드, 찍은 직후 콕 안내, 공정 이용 안내,
/// 그리고 오른쪽 값·버튼이 오른쪽 끝에 붙는지 (12/19 레이아웃 틀어짐 수정)
Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  keepKoreanWords = false;
  Jelly.motion = false;
  IntroPage.seen = true;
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
    FairPromise.seen = true;
  });

  testWidgets('첫 등록 전 찍기를 열면 콕 약속 카드가 한 번만 나온다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    FairPromise.seen = false;
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    expect(find.byKey(const Key('fair-promise')), findsOneWidget);
    expect(find.text('콕과 약속 하나만 해요'), findsOneWidget);
    await t.tap(find.byKey(const Key('fair-promise-ok')));
    await settle(t);
    expect(find.byKey(const Key('fair-promise')), findsNothing);
    expect(FairPromise.seen, isTrue);
    expect((await SharedPreferences.getInstance()).getBool('nod.fair.promise_seen'), isTrue);
  });

  testWidgets('찍은 직후 콕 안내: 남의 사진·내 사진 재사용·반복·오래된 앨범 사진', (t) async {
    await t.pumpWidget(const AipApp());
    await settle(t);
    ShotItem item(Json reg) => ShotItem(Shot(fingerprint: 'x'), 'yes')
      ..reg = reg
      ..busy = false;
    final seen = shotView(item({'status': 'rejected', 'notice': 'photo_seen'}));
    expect(seen.title, '이 사진, 어디서 본 것 같아요');
    expect(seen.kicker, '다시 찍어 주세요');
    expect(seen.red, isTrue);
    final reused = shotView(item({'status': 'pending_review', 'notice': 'photo_reused'}));
    expect(reused.kicker, '확인 중');
    expect(reused.red, isFalse);
    final repeat = shotView(item({'status': 'pending_review', 'notice': 'repeat_warning'}));
    expect(repeat.title, '리워드가 잠시 멈출 수 있어요');
    final old = shotView(ShotItem(Shot(fingerprint: 'y'), 'yes')
      ..error = RpcError('PHOTO_NOT_RECENT', '찍은 지 5분이 넘은 사진은 쓸 수 없어요.')
      ..busy = false);
    expect(old.title, '방금 찍은 사진만 쓸 수 있어요');
    expect(old.sub, contains('5분'));
    // 안내가 없으면 지금과 같다
    expect(shotView(item({'status': 'pending_review'})).kicker, isNull);
  });

  testWidgets('리워드 이용 안내 › 공정 이용: 되는 것·안 되는 것·이의 신청', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(theme: buildTheme(Brightness.light), home: const RewardGuidePage()));
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('reward-guide-fair')), 300);
    await t.tap(find.byKey(const Key('reward-guide-fair')));
    await settle(t);
    expect(find.text('모두에게 공정하게'), findsOneWidget);
    expect(find.text('인터넷·쇼핑몰 사진, 스크린숏, 남이 보내 준 사진'), findsOneWidget);
    await t.scrollUntilVisible(find.byKey(const Key('fair-appeal')), 300);
    expect(find.byKey(const Key('fair-appeal')), findsOneWidget);
  });

  testWidgets('오른쪽 값·버튼은 오른쪽 끝에 붙는다 (가운데로 밀리지 않음)', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(MaterialApp(
      theme: buildTheme(Brightness.light),
      home: Scaffold(
        body: Column(children: [
          SectionTitle('곧 떨어져요', action: '전체 10', onAction: () {}, actionKey: const Key('act')),
          const ListGroup(children: [GroupRow(title: '11~20번째 등록', sub: '20개 넘으면 등록만 돼요', value: '개당 50원')]),
          const ListGroup(children: [GroupRow(title: '아무도 안 올린 제품', trailing: Text('+150원', key: Key('amt')))]),
        ]),
      ),
    ));
    await settle(t);
    expect(t.getTopRight(find.byKey(const Key('act'))).dx, greaterThan(370));
    expect(t.getTopRight(find.text('개당 50원')).dx, greaterThan(330));
    expect(t.getTopRight(find.byKey(const Key('amt'))).dx, greaterThan(330));
  });
}
