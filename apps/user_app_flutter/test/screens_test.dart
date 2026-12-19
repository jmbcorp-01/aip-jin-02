import 'dart:convert';

import 'package:aip_user_app/api/aip_api.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:aip_user_app/screens/agent.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/register.dart';
import 'package:aip_user_app/track.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

/// 샘플 사진으로 한 장 찍고, 결과 시트에서 [again]이 false면 "다시 살 거예요"를 끈 뒤 다음 제품으로
Future<void> sample(WidgetTester t, String name, {bool again = true, bool next = true}) async {
  await t.tap(find.byKey(const Key('scan-sample')));
  await settle(t);
  await t.tap(find.text(name).last);
  await settle(t);
  expect(find.byKey(const Key('scan-result')), findsOneWidget);
  if (!again) {
    await t.tap(find.byKey(const Key('scan-again')));
    await settle(t);
  }
  if (next) {
    await t.tap(find.byKey(const Key('scan-next')));
    await settle(t);
  }
}

void main() {
  keepKoreanWords = false; // 화면 글자를 그대로 찾는다
  test('한글 낱말은 띄어쓰기에서만 줄이 바뀐다', () {
    keepKoreanWords = true;
    expect(kw('바코드 사진'), '바\u2060코\u2060드 사\u2060진');
    expect(kw('A4 용지 10개'), 'A4 용\u2060지 10개');
    keepKoreanWords = false;
  });
  Jelly.motion = false; // 젤리 도트가 계속 움직이면 화면이 멈추지 않는다
  IntroPage.seen = true; // 콕 소개 예고편은 intro_test에서
  IntroPage.useVideo = false;
  ScanPage.liveCamera = false; // 테스트엔 카메라가 없다 → 찍는 법 화면
  setUp(() {
    gateway = MockGateway()..verifyAccount('01012345678');
    homeTab.value = 0;
    kokTodo.value = 0;
    kokBubbleSeen.value = 0;
    LegalRevisionNotice.checked = false;
    KokCelebrate.shown = false;
    ApprovalCelebrate.enabled = false; // 승인 축하는 아래 전용 테스트에서
    ApprovalCelebrate.reset();
  });

  testWidgets('할 일이 있으면 콕이 말풍선으로 말하고, 누르면 홈으로 가며 접힌다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await (gateway as MockGateway).demoAgentAsks();
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.text('할 일 1개, 같이 볼까요?'), findsOneWidget);

    homeTab.value = 2; // 다른 탭에서도 보인다
    await settle(t);
    expect(find.byKey(const Key('kok-bubble')), findsOneWidget);
    await t.tap(find.byKey(const Key('kok-bubble')));
    await settle(t);
    expect(homeTab.value, 0);
    expect(find.byKey(const Key('kok-bubble')), findsNothing);
  });

  testWidgets('이어서 찍기 → 정리 → 바코드 더하기 → 홈 할 일·곧 떨어져요', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.byKey(const Key('home-first-scan')), findsOneWidget); // 처음 온 사람: 할 일 = 첫 제품 찍기
    expect(find.text('할 일 없음'), findsNothing);
    expect(find.byKey(const Key('home-pending')), findsNothing); // 확인 중인 리워드가 없으면 안 보인다

    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    expect(find.text('카메라 열기'), findsOneWidget); // 카메라를 못 띄우면 찍는 법 화면
    await sample(t, '핸드크림', next: false);
    // 서버가 바로 판단: 바코드로 처음 올린 제품이어도 리워드는 확인 기간 뒤라 "예정"으로만
    expect(find.text('처음 올린 제품이에요'), findsOneWidget);
    expect(t.widget<Text>(find.byKey(const Key('scan-result-reward'))).data, '500원 예정');
    await t.tap(find.byKey(const Key('scan-next')));
    await settle(t);
    expect(find.text('방금 1개'), findsOneWidget);
    expect(find.text('다음 제품 찍기'), findsOneWidget);

    await sample(t, '주방세제', next: false);
    // 바코드 없이 사진만: 아직 확정은 아니지만 같은 이름이 없으면 "처음 보는 제품 같아요"와 받을 금액
    expect(find.text('처음 보는 제품 같아요'), findsOneWidget);
    expect(find.text('확인되면 500원을 받을 수 있어요'), findsOneWidget);
    await t.tap(find.byKey(const Key('scan-next')));
    await settle(t);
    await sample(t, '유산균', again: false); // 유산균은 다시 안 삼
    expect(find.text('방금 3개'), findsOneWidget);

    await t.tap(find.byKey(const Key('scan-done')));
    await settle(t);
    expect(find.text('3개 찍었어요'), findsOneWidget);
    expect(find.text('500원 예정 · 확인 중 2'), findsOneWidget); // 바코드 없는 주방세제도 사진으로 확인 (선택으로 바코드 더하기)
    expect(find.text('예'), findsOneWidget);
    expect(find.text('아니요'), findsOneWidget);

    await t.tap(find.byKey(const Key('batch-barcode-1')));
    await settle(t);
    expect(find.text('1,000원 예정 · 확인 중 1'), findsOneWidget);

    // 정리 화면에서 "다시 살 것"을 바꾼다 (유산균: 아니요 → 예)
    final label = find.descendant(of: find.byKey(const Key('batch-intent-2')), matching: find.byType(Text));
    expect((t.widget(label) as Text).data, '아니요');
    await t.tap(find.byKey(const Key('batch-intent-2')));
    await settle(t);
    expect((t.widget(label) as Text).data, '예');

    await t.tap(find.byKey(const Key('batch-ok')));
    await settle(t);
    expect(find.text('할 일'), findsOneWidget);
    expect(find.byType(CountBadge), findsNothing); // 확인 중은 할 일 개수에 안 셈
    expect(find.text('확인 중인 등록 1건'), findsOneWidget);
    // 승인됐지만 확인 기간 중인 리워드는 홈 리워드 카드에 따로 보인다 (큰 숫자는 확정 금액)
    final pending = t.widget<Text>(find.byKey(const Key('home-pending'))).data!;
    expect(pending, startsWith('들어올 리워드 1,000원 · '));
    expect(pending, endsWith('일부터'));
    expect(find.text('곧 떨어져요'), findsOneWidget);
    expect(find.text('예시 핸드크림 50ml'), findsOneWidget);
    expect(find.text('45일 뒤'), findsOneWidget);
  });

  testWidgets('카메라 화면: 앞면 → 바코드 없이 올리기 → 위에 결과 카드 "처음 보는 제품 같아요", 멈추지 않고 다음 제품', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF333333));
    // 1x1 회색 PNG
    ScanPage.debugShot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==');
    addTearDown(() {
      ScanPage.debugCamera = null;
      ScanPage.debugShot = null;
    });
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    expect(find.text('제품 이름이 보이게\n앞면을 담아 주세요'), findsOneWidget);
    expect(find.text('바코드는 없어도 괜찮아요'), findsOneWidget);
    expect(find.byKey(const Key('scan-done')), findsNothing); // 아직 찍은 게 없으면 끝내기 없음

    await t.tap(find.byKey(const Key('scan-shutter')));
    await settle(t);
    expect(find.text('바코드가 있으면 비춰 주세요'), findsOneWidget); // ② 바코드는 있으면
    expect(find.byKey(const Key('scan-retake')), findsOneWidget);
    await t.tap(find.byKey(const Key('scan-nobarcode')));
    await t.pump(const Duration(milliseconds: 400));
    expect(find.byKey(const Key('scan-result-top')), findsOneWidget); // 시트로 멈추지 않는다
    expect(find.text('처음 보는 제품 같아요'), findsOneWidget);
    expect(find.text('500원 예정'), findsOneWidget);
    expect(find.byKey(const Key('scan-stack')), findsOneWidget);
    expect(find.text('제품 이름이 보이게\n앞면을 담아 주세요'), findsOneWidget); // 바로 다음 제품
    await t.pump(const Duration(seconds: 4));
    await settle(t);
    expect(find.text('처음 보는 제품 같아요'), findsNothing); // 잠시 뒤 접힌다
    await t.tap(find.byKey(const Key('scan-done')));
    await settle(t);
    expect(find.text('1개 찍었어요'), findsOneWidget);
  });

  testWidgets('내 정보 > 연결된 AI 비서: 목록 → 연결 끊기 → 빈 목록', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.text('내 정보').last);
    await settle(t);
    await t.tap(find.byKey(const Key('me-agents')));
    await settle(t);
    expect(find.text('Claude'), findsOneWidget);
    expect(find.text('claude.ai'), findsOneWidget);
    expect(find.text('3만원'), findsOneWidget);
    expect(find.text('생활용품, 건강식품'), findsOneWidget);
    await t.tap(find.byKey(const Key('agent-revoke-agr_DEMOCLAUDE1')));
    await settle(t);
    await t.tap(find.byKey(const Key('agent-revoke-confirm')));
    await settle(t);
    expect(find.text('Claude'), findsNothing);
    expect(find.textContaining('연결된 비서가 없어요.'), findsOneWidget);
    expect(gateway.callLog.first, 'auth.agents.revoke ✓');
  });

  testWidgets('연결된 비서 한도를 앱에서 바꾼다 (다시 연결하지 않아도 됨)', (t) async {
    t.view.physicalSize = const Size(390, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.text('내 정보').last);
    await settle(t);
    await t.tap(find.byKey(const Key('me-agents')));
    await settle(t);
    await t.tap(find.byKey(const Key('agent-limits-agr_DEMOCLAUDE1')));
    await settle(t);
    await t.tap(find.text('5만원').first); // 한 번에 5만원
    await settle(t);
    await t.tap(find.byKey(const Key('agent-limits-save')));
    await settle(t);
    expect(gateway.callLog.first, 'auth.agents.limits ✓');
    expect(((await gateway.agentsList())['items'] as List).first['limits']['per_order'], 50000);
    expect(find.text('한도를 바꿨어요. 바로 적용돼요.'), findsOneWidget);
  });

  testWidgets('비서에게 주는 정보 켜기, 내 동네 고르기, 사용 기록에 개인 정보 없음', (t) async {
    t.view.physicalSize = const Size(390, 1200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    track.recent.clear();
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.text('내 정보').last);
    await settle(t);
    await t.tap(find.byKey(const Key('me-agents')));
    await settle(t);
    expect(find.text('내 집 제품과 재구매 주기 주기'), findsOneWidget);
    await t.tap(find.byKey(const Key('agent-share-agr_DEMOCLAUDE1')));
    await settle(t);
    expect(gateway.callLog.first, 'auth.agents.share ✓');
    expect(((await gateway.agentsList())['items'] as List).first['share']['reorder'], true);
    await t.tap(find.byType(BackButton).last);
    await settle(t);

    await t.tap(find.byKey(const Key('me-region')));
    await settle(t);
    await t.tap(find.byKey(const Key('region-sido')));
    await settle(t);
    await t.tap(find.text('경기도').last);
    await settle(t);
    await t.enterText(find.byKey(const Key('region-gu')), '고양시 일산동구');
    await t.tap(find.byKey(const Key('region-save')));
    await settle(t);
    expect((await gateway.regionGet())['region'], {'sido': '경기도', 'sigungu': '고양시 일산동구'});

    final log = track.recent.join('\n');
    expect(log, contains('screen_view screen=agents'));
    expect(log, contains('region_set level=sigungu'));
    expect(log, isNot(contains('일산'))); // 고른 동네 이름은 사용 기록에 들어가지 않는다
  });

  test('몇 분 전 표시', () {
    final now = DateTime(2026, 12, 14, 12);
    int ago(Duration d) => now.subtract(d).millisecondsSinceEpoch ~/ 1000;
    expect(AgentsPage.ago(ago(const Duration(seconds: 10)), now: now), '방금');
    expect(AgentsPage.ago(ago(const Duration(hours: 2)), now: now), '2시간 전');
    expect(AgentsPage.ago(ago(const Duration(days: 12)), now: now), '12일 전');
    expect(AgentsPage.manwon(30000), '3만원');
  });

  testWidgets('재구매 검색·필터, 리워드 탭', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = gateway as MockGateway;
    for (final (i, code) in ['8804444555566', '8802222333344'].indexed) {
      await g.registrationCreate(
        images: [PhotoInput(kind: 'front', fingerprint: 'fp$i')],
        barcode: code,
        repurchaseIntent: 'yes',
        idempotencyKey: 'k$i-0000000',
      );
    }
    await t.pumpWidget(const AipApp());
    await settle(t);

    await t.tap(find.text('재구매'));
    await settle(t);
    expect(find.descendant(of: find.byKey(const Key('seg-0')), matching: find.text('2')), findsOneWidget);
    expect(find.text('전체 제품'), findsOneWidget);
    expect(find.text('이번 주'), findsNothing);
    await t.enterText(find.byKey(const Key('reorder-search')), '가습기');
    await settle(t);
    expect(find.text('예시 미니 가습기 2L'), findsOneWidget);
    expect(find.text('예시 핸드크림 50ml'), findsNothing);
    await t.enterText(find.byKey(const Key('reorder-search')), '');
    await t.tap(find.byKey(const Key('seg-1')));
    await settle(t);
    expect(find.text('맞는 제품이 없어요.'), findsOneWidget);

    await t.tap(find.text('리워드').last);
    await settle(t);
    expect(find.byKey(const Key('starter-card')), findsOneWidget);
    expect(find.text('아무도 안 올린 제품'), findsOneWidget);
    expect(find.text('+500원'), findsOneWidget);
    expect(find.byKey(const Key('reward-withdraw')), findsNothing);
    await t.drag(find.byKey(const Key('rewards-list')), const Offset(0, -600));
    await settle(t);
    expect(find.text('모은 리워드를 받는 방법은 곧 열려요. 쌓인 리워드는 그대로 남아요.'), findsOneWidget);
    expect(find.textContaining('아무도 안 올린 제품 · '), findsOneWidget);
    await t.tap(find.byKey(const Key('seg-2')));
    await settle(t);
    expect(find.text('해당하는 내역이 없어요.'), findsOneWidget);
  });

  testWidgets('로그인 서버: 시작 → 로그인 방법(설정된 것만) / 휴대폰 확인 → 홈', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = _LoginGateway()..loginProviders = [{'id': 'google', 'name': '구글'}, {'id': 'kakao', 'name': '카카오'}];
    gateway = g;
    await t.pumpWidget(const AipApp());
    await t.tap(find.text('시작하기'));
    await settle(t);
    // 로그인 먼저: 권한 안내·가입 동의는 새 계정일 때 로그인 뒤에
    expect(find.text('앱 접근 권한 안내'), findsNothing);
    expect(find.byKey(const Key('login-kakao')), findsOneWidget);
    expect(find.byKey(const Key('login-google')), findsOneWidget);
    expect(find.byKey(const Key('login-naver')), findsNothing);
    // 구글로 돌아왔다고 치고: 로그인은 됐지만 휴대폰 확인 전
    g.me = {'user_id': 'usr_A', 'phone_verified': false};
    await t.pumpWidget(const SizedBox()); // 로그인은 페이지를 새로 여는 것과 같다
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.text('휴대폰 번호를 확인할게요'), findsOneWidget);
    await t.enterText(find.byKey(const Key('sms-phone')), '010-1234-5678');
    await t.tap(find.text('인증번호 받기'));
    await settle(t);
    expect(g.sentTo, '01012345678');
    await t.enterText(find.byKey(const Key('sms-code')), '123456');
    await t.tap(find.text('확인'));
    await settle(t);
    expect(find.byType(HomeShell), findsOneWidget);
  });

  testWidgets('시작하기: 로그인 먼저(권한 안내·동의 없음) / 처음인 사람만 로그인 뒤 동의', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = _LoginGateway()..loginProviders = [{'id': 'kakao', 'name': '카카오'}];
    gateway = g;
    await t.pumpWidget(const AipApp());
    expect(find.text('이미 회원이에요 · 로그인'), findsNothing);
    await t.tap(find.text('시작하기'));
    await settle(t);
    expect(find.text('로그인하고 시작해요'), findsOneWidget);
    expect(find.text('회원가입'), findsNothing);
    expect(find.byKey(const Key('login-kakao')), findsOneWidget);
    // 로그인해 보니 새 계정: 가입 동의 → 권한 안내 → 동의 기록
    g.me = {'user_id': 'usr_N', 'phone_verified': true, 'consent_needed': true};
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.text('회원가입'), findsOneWidget);
    expect(find.text('처음 오셨네요. 가입에 필요한 동의를 받을게요.'), findsOneWidget);
    expect(find.byKey(const Key('privacy-table')), findsOneWidget);
    expect(find.textContaining('카카오·애플·구글: 직접 입력 후 문자 인증'), findsOneWidget);
    await t.tap(find.text('동의하고 가입하기')); // 필수를 다 고르기 전엔 못 간다
    await settle(t);
    expect(find.text('앱 접근 권한 안내'), findsNothing);
    await t.tap(find.byKey(const Key('agree-all')));
    await t.pump();
    await t.tap(find.text('동의하고 가입하기'));
    await settle(t);
    expect(find.text('앱 접근 권한 안내'), findsOneWidget);
    await t.tap(find.text('확인'));
    await settle(t);
    expect(g.consents, 1);
    // 가입하지 않을게요 → 로그아웃
    g.me = {'user_id': 'usr_M', 'phone_verified': true, 'consent_needed': true};
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.text('가입하지 않을게요'));
    await settle(t);
    expect(g.me, isNull);
    expect(find.text('시작하기'), findsOneWidget);
  });

  testWidgets('문자 인증: 번호 바꾸기', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = _LoginGateway()..me = {'user_id': 'usr_A', 'phone_verified': false};
    gateway = g;
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.enterText(find.byKey(const Key('sms-phone')), '010-1111-2222');
    await t.tap(find.text('인증번호 받기'));
    await settle(t);
    expect(find.textContaining('010-****-2222'), findsOneWidget);
    await t.tap(find.byKey(const Key('sms-change')));
    await settle(t);
    expect(find.text('휴대폰 번호를 확인할게요'), findsOneWidget);
    await t.enterText(find.byKey(const Key('sms-phone')), '010-3333-4444');
    await t.tap(find.text('인증번호 받기'));
    await settle(t);
    expect(g.sentTo, '01033334444');
  });

  testWidgets('재구매 알림: 홈 종 → 알림함 → 곧 떨어져요(아직 남았어요) / 비서 주문 전(건너뛰기) / 설정', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = gateway as MockGateway;
    for (final (i, code) in ['8804444555566', '8802222333344'].indexed) {
      await g.registrationCreate(
        images: [PhotoInput(kind: 'front', fingerprint: 'fp$i')],
        barcode: code,
        repurchaseIntent: 'yes',
        idempotencyKey: 'n$i-0000000',
      );
    }
    final items = ((await g.reorderList())['items'] as List).cast<Json>();
    final cream = items.firstWhere((i) => (i['title'] as String).contains('핸드크림'))['product_id'] as String;
    final humid = items.firstWhere((i) => (i['title'] as String).contains('가습기'))['product_id'] as String;
    await g.reorderSetAuto(productId: cream, autoOrder: false, cycleDays: 2); // 2일 뒤 떨어짐
    await g.reorderSetAuto(productId: humid, autoOrder: true, cycleDays: 1); // 내일 비서 주문
    expect(await g.demoRunNotifications(), '알림 2개를 보냈어요');
    expect(await g.demoRunNotifications(), '새로 보낼 알림이 없어요'); // 같은 알림은 한 번만

    await t.pumpWidget(const AipApp());
    await settle(t);
    // 종에는 숫자 대신 빨간 점 (읽어 주기에는 개수)
    expect(find.byWidgetPredicate((w) => w is Semantics && w.properties.label == '안 읽은 알림 2개'), findsOneWidget);

    await t.tap(find.byKey(const Key('inbox')));
    await settle(t);
    expect(find.text('곧 떨어져요 · 예시 핸드크림 50ml'), findsOneWidget);
    expect(find.text('내일 비서가 주문해요 · 예시 미니 가습기 2L'), findsOneWidget);
    expect(((await g.inboxList())['unread']), 0); // 열면 모두 읽음

    await t.tap(find.byKey(Key('ntf-$cream')));
    await settle(t);
    expect(find.text('비서에게 맡기기'), findsOneWidget);
    expect(find.textContaining('한도(1회 50,000원)'), findsOneWidget);
    await t.tap(find.byKey(const Key('ask-snooze')));
    await settle(t);
    expect(find.text('7일 뒤 다시 알려 드려요'), findsOneWidget);
    expect(g.callLog.first, 'reorder.snooze ✓');

    await t.tap(find.byKey(Key('ntf-$humid')));
    await settle(t);
    expect(find.text('내일 비서가 주문해요'), findsOneWidget);
    final before = (await g.reorderList())['items'].firstWhere((i) => i['product_id'] == humid)['due_at'] as String;
    await t.tap(find.byKey(const Key('auto-skip')));
    await settle(t);
    final after = (await g.reorderList())['items'].firstWhere((i) => i['product_id'] == humid)['due_at'] as String;
    expect(DateTime.parse(after).difference(DateTime.parse(before)).inDays, 1); // 한 주기 뒤로

    await t.tap(find.byKey(const Key('inbox-settings')));
    await settle(t);
    // 테스트 빌드엔 Firebase 값이 없다: 푸시가 왜 안 오는지 알려 주고, 알림함은 그대로라고 말한다
    expect(find.byKey(const Key('push-status')), findsOneWidget);
    expect(find.text('이 버전은 휴대폰 알림을 아직 못 받아요'), findsOneWidget);
    final night = find.text('밤 9시부터 아침 8시까지는 보내지 않아요.\n휴대폰 설정에서 nod. 알림이 꺼져 있으면 아무것도 오지 않아요.');
    await t.scrollUntilVisible(night, 200);
    expect(night, findsOneWidget);
    await t.ensureVisible(find.byKey(const Key('pref-marketing')));
    await settle(t);
    await t.tap(find.byKey(const Key('pref-marketing')));
    await settle(t);
    final p = (await g.notifyPrefs())['prefs'] as Json;
    expect(p['marketing'], true);
    expect(p['marketing_agreed_at'], isNotNull);
    expect(find.textContaining('에 받기로 했어요'), findsOneWidget);
    expect(find.textContaining('광고성 정보 수신에 동의했어요'), findsOneWidget); // 동의 결과 알림
  });
  testWidgets('가족·친구 초대: 내 정보 → 초대 → 추천인 번호 / 엄마네 목록 → 알려 주기, 찍기 개수', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);

    // 찍기 화면: 첫 10개 진행
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    expect(find.byKey(const Key('scan-count')), findsOneWidget);
    expect(find.text('첫 10개 0/10', findRichText: true), findsOneWidget);
    await sample(t, '핸드크림');
    expect(find.text('첫 10개 1/10', findRichText: true), findsOneWidget);
    expect(find.text('9개 더 찍으면 +5,000원'), findsOneWidget);
    await t.tap(find.byKey(const Key('scan-done')));
    await settle(t);
    await t.tap(find.byType(BackButton).last);
    await settle(t);

    await t.tap(find.text('내 정보'));
    await settle(t);
    expect(find.text('둘 다 2,000원 · 추천인 번호'), findsOneWidget);
    await t.tap(find.byKey(const Key('me-invite')));
    await settle(t);
    expect(find.text('추천인 번호 NOD7K2 · 같은 휴대폰·같은 번호로 만든 계정은 초대로 세지 않아요 · 남은 초대 5명'), findsOneWidget);
    await t.tap(find.byKey(const Key('invite-mode-parents')));
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('invite-enter-code')), 200);
    await t.tap(find.byKey(const Key('invite-enter-code')));
    await settle(t);
    await t.enterText(find.byKey(const Key('invite-code')), 'NOD7K2');
    await t.tap(find.text('넣기'));
    await settle(t);
    expect(find.text('내 번호는 넣을 수 없어요.'), findsOneWidget);
    ScaffoldMessenger.of(t.element(find.byKey(const Key('invite-code')))).removeCurrentSnackBar();
    await settle(t);
    await t.enterText(find.byKey(const Key('invite-code')), 'ABC234');
    await t.tap(find.text('넣기'));
    await settle(t);
    expect(find.text('진호 님과 연결했어요'), findsOneWidget);
    expect(find.byKey(const Key('invite-enter-code')), findsNothing); // 한 번 넣으면 끝
    await t.tap(find.byType(BackButton).last);
    await settle(t);

    // 엄마가 초대로 가입했다고 치고 → 재구매 탭에 엄마네 목록
    await gateway.demoInviteFamily();
    await t.tap(find.text('재구매'));
    await settle(t);
    expect(find.byKey(const Key('house-1')), findsOneWidget);
    await t.tap(find.byKey(const Key('house-1')));
    await settle(t);
    expect(find.text('유한락스 레귤러 2L'), findsOneWidget);
    await t.tap(find.byKey(const Key('family-item-prd_MOMBLEACH01')));
    await settle(t);
    await t.tap(find.byKey(const Key('family-nudge')));
    await settle(t);
    expect(find.text('엄마 님에게 알렸어요'), findsOneWidget);

    // 내 정보 → 초대: 연결된 가족에서 내 목록 보여주기(처음엔 꺼짐) 켜고, 연결 끊기
    Navigator.of(t.element(find.byType(Scaffold).last)).popUntil((r) => r.isFirst);
    await settle(t);
    homeTab.value = 3;
    await settle(t);
    await t.tap(find.byKey(const Key('me-invite')));
    await settle(t);
    final share = find.text('엄마 님에게 내 목록 보여주기');
    await t.scrollUntilVisible(share, 200);
    await t.ensureVisible(share);
    await settle(t);
    expect(t.widget<SwitchListTile>(find.ancestor(of: share, matching: find.byType(SwitchListTile))).value, isFalse);
    await t.tap(share);
    await settle(t);
    expect(t.widget<SwitchListTile>(find.ancestor(of: share, matching: find.byType(SwitchListTile))).value, isTrue);
    await t.tap(find.text('연결 끊기'));
    await settle(t);
    await t.tap(find.byKey(const Key('family-remove-confirm')));
    await settle(t);
    expect(share, findsNothing);
  });

  testWidgets('리워드 탭 → 이용 안내 (정책 금액)', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.text('리워드').last);
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('reward-guide')), 200, scrollable: find.byType(Scrollable).last);
    await t.tap(find.byKey(const Key('reward-guide')));
    await settle(t);
    expect(find.text('리워드 이용 안내'), findsOneWidget);
    expect(find.text('5,000원'), findsOneWidget);
    expect(find.text('곧 알려 드려요'), findsOneWidget); // 비율이 정해지기 전엔 숫자를 숨김
    // 미션·레벨이 켜져 있으면 등록 칸과 사용기 안내가 함께 나온다 (관제 설정값)
    await t.scrollUntilVisible(find.text('Lv.2 연구 파트너'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.text('사용기 1개 = 칸 +5'), findsOneWidget);
    expect(find.text('등록 120칸'), findsOneWidget);
    await t.scrollUntilVisible(find.textContaining('5명 이상'), 200, scrollable: find.byType(Scrollable).last);
    await t.scrollUntilVisible(find.textContaining('유효기간'), 200, scrollable: find.byType(Scrollable).last);
    expect(find.textContaining('유효기간'), findsOneWidget);
  });

  testWidgets('점검 중 → 점검 화면, 정지 계정 → 이용 제한 화면', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    gateway = MockGateway()..maintenance = '12월 20일 새벽 2시~4시';
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.text('지금은 점검 중이에요'), findsOneWidget);
    expect(find.text('12월 20일 새벽 2시~4시'), findsOneWidget);

    gateway = MockGateway()..suspendedMessage = '이용이 정지된 계정입니다. 고객센터에 문의하세요.';
    await t.pumpWidget(const SizedBox());
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.text('이용이 제한된 계정이에요'), findsOneWidget);
    await t.tap(find.text('처음 화면으로'));
    await settle(t);
    expect(find.text('시작하기'), findsOneWidget);
  });

  test('버전 비교', () {
    expect(versionBelow('1.0.0', '1.2.0'), true);
    expect(versionBelow('1.2.10', '1.2.9'), false);
    expect(versionBelow('1.2.0+5', '1.2.0'), false);
    expect(versionBelow('1.2', '1.2.1'), true);
  });

  testWidgets('알림함: 등록 결과 알림을 누르면 전체 글과 다음 할 일 버튼이 나온다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = gateway as MockGateway;
    g.demoRegistrationNotice(approved: true);
    g.demoRegistrationNotice(approved: false, title: '예시 주방세제');
    await t.pumpWidget(const AipApp());
    await settle(t);
    await t.tap(find.byKey(const Key('inbox')));
    await settle(t);
    await t.tap(find.text('확인됐어요 · 예시 섬유유연제'));
    await settle(t);
    expect(find.byKey(const Key('notice-detail')), findsOneWidget);
    expect(find.textContaining('원이 쌓였어요'), findsOneWidget);
    await t.tap(find.text('리워드 보기'));
    await settle(t);
    expect(homeTab.value, 2);

    homeTab.value = 0;
    await settle(t);
    await t.tap(find.byKey(const Key('inbox')));
    await settle(t);
    await t.tap(find.text('등록하지 못했어요 · 예시 주방세제'));
    await settle(t);
    expect(find.text('다시 찍기'), findsOneWidget);
  });

  testWidgets('리워드를 받을 수 있으면 앱을 열 때 콕이 알려 주고 3초 춤춘 뒤 사라진다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    KokCelebrate.shown = false;
    final g = gateway as MockGateway;
    ((g.policy['reward'] as Map)['payout'] as Map)['bank_withdraw'] = true;
    g.demoGrant(6000);
    await t.pumpWidget(const AipApp());
    await t.pump(const Duration(milliseconds: 500));
    expect(find.byKey(const Key('kok-celebrate')), findsOneWidget);
    expect(find.textContaining('6,000원', findRichText: true), findsWidgets);
    await t.pump(const Duration(seconds: 4));
    await t.pump();
    expect(find.byKey(const Key('kok-celebrate')), findsNothing);
  });

  testWidgets('약관이 개정되면 앱을 열 때 팝업으로 한 번 알리고, 확인하면 다시 안 뜬다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final g = gateway as MockGateway;
    g.demoLegalRevision(summary: '수집 항목 표를 다시 정리');
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.byKey(const Key('legal-privacy')), findsOneWidget);
    expect(find.text('개인정보처리방침이 바뀌어요'), findsOneWidget);
    expect(find.text('수집 항목 표를 다시 정리'), findsOneWidget);
    await t.tap(find.byKey(const Key('legal-ok')));
    await settle(t);
    expect(find.byKey(const Key('legal-privacy')), findsNothing);
    expect(((await g.legalPending())['items'] as List), isEmpty);
  });

  testWidgets('공지사항·자주 묻는 질문·사업자 정보는 서버 안내 글을 보여 준다', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    (gateway as MockGateway).demoLegalRevision();
    LegalRevisionNotice.checked = true; // 팝업은 위 테스트에서
    await t.pumpWidget(const AipApp());
    await settle(t);
    homeTab.value = 3;
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('me-notice')), 200, scrollable: find.byType(Scrollable).last);
    // 아래 탭 막대에 가리지 않게 화면 가운데로
    await Scrollable.ensureVisible(t.element(find.byKey(const Key('me-notice'))), alignment: 0.5);
    await settle(t);
    await t.tap(find.byKey(const Key('me-notice')));
    await settle(t);
    expect(find.text('개인정보처리방침 개정 안내'), findsOneWidget);
    expect(find.textContaining('중요 · '), findsOneWidget);
    await t.tap(find.byType(BackButton).last);
    await settle(t);
    await t.tap(find.byKey(const Key('me-faq')));
    await settle(t);
    expect(find.text('리워드는 언제 들어오나요?'), findsOneWidget);
    await t.tap(find.byType(BackButton).last);
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('me-company')), 200, scrollable: find.byType(Scrollable).last);
    await Scrollable.ensureVisible(t.element(find.byKey(const Key('me-company'))), alignment: 0.5);
    await settle(t);
    await t.tap(find.byKey(const Key('me-company')));
    await settle(t);
    expect(find.text('109-87-02378'), findsOneWidget);
  });

  group('승인 축하', () {
    setUp(() => ApprovalCelebrate.enabled = true);
    tearDown(() => ApprovalCelebrate.enabled = false);
    Future<void> open(WidgetTester t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const AipApp());
      await t.pump(const Duration(milliseconds: 300));
      await t.pump(const Duration(milliseconds: 300));
    }

    testWidgets('한 개: 콕과 들어올 리워드, 4초 뒤 닫히고 다시 안 뜬다', (t) async {
      final g = gateway as MockGateway;
      g.demoFillRegistrations(1, first: 1);
      await open(t);
      expect(find.byKey(const Key('celebrate-one')), findsOneWidget);
      expect(find.text('확인됐어요!'), findsOneWidget);
      expect(find.text('처음 올린 제품이에요'), findsOneWidget);
      expect(find.textContaining('+500', findRichText: true), findsOneWidget);
      expect(find.textContaining('쓸 수 있어요'), findsOneWidget);
      await t.pump(const Duration(seconds: 5));
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('celebrate-one')), findsNothing);
      expect((await g.celebratePending())['show'], false);
    });

    testWidgets('여러 개: 한 화면에 묶고 처음 올린 제품을 나눠 보여 준다', (t) async {
      final g = gateway as MockGateway;
      g.demoFillRegistrations(4, first: 2);
      await open(t);
      expect(find.byKey(const Key('celebrate-many')), findsOneWidget);
      expect(find.textContaining('확인됐어요 4개', findRichText: true), findsOneWidget);
      expect(find.text('처음 올린 제품 2개'), findsOneWidget);
      expect(find.text('다른 제품 2개'), findsOneWidget);
      await t.tap(find.byKey(const Key('celebrate-history')));
      await t.pump(const Duration(milliseconds: 500));
      expect(homeTab.value, 2);
    });

    testWidgets('처음 등록 보너스: 검은 특별판에 관제 설정 금액·개수', (t) async {
      final g = gateway as MockGateway;
      final st = g.reward('starter_bonus');
      g.demoFillRegistrations((st['count'] as num).toInt());
      await open(t);
      expect(find.byKey(const Key('celebrate-big')), findsOneWidget);
      expect(find.text('${st['count']}개를 다 채웠어요!'), findsOneWidget);
      expect(find.textContaining(won(st['amount'] as num).replaceAll('원', ''), findRichText: true), findsWidgets);
      await t.tap(find.byKey(const Key('celebrate-close')));
      await t.pump();
      await t.pump(const Duration(milliseconds: 500));
      expect(find.byKey(const Key('celebrate-big')), findsNothing);
    });

    testWidgets('오늘 이미 전체 화면을 봤으면 토스트 한 줄로', (t) async {
      final g = gateway as MockGateway;
      g.demoCelebrateFullUsed();
      g.demoFillRegistrations(2, first: 1);
      await open(t);
      expect(find.byKey(const Key('celebrate-many')), findsNothing);
      expect(find.byKey(const Key('celebrate-toast')), findsOneWidget);
      await t.pump(const Duration(seconds: 3));
    });
  });

  testWidgets('받기가 아직 안 열렸으면 콕 축하는 나오지 않는다', (t) async {
    KokCelebrate.shown = false;
    (gateway as MockGateway).demoGrant(6000);
    await t.pumpWidget(const AipApp());
    await settle(t);
    expect(find.byKey(const Key('kok-celebrate')), findsNothing);
  });

}

/// 로그인이 필요한 서버를 흉내 (애플·구글 가입자는 휴대폰 확인 화면부터)
class _LoginGateway extends MockGateway {
  @override
  bool get loginRequired => true;
  String? sentTo;
  int consents = 0;
  @override
  Future<void> consent() async {
    consents++;
    me = {...?me, 'consent_needed': false};
    notifyListeners();
  }
  @override
  Future<void> logout() async {
    me = null;
    accountVerified = false;
    notifyListeners();
  }
  @override
  Future<void> phoneStart(String phone) async => sentTo = phone;
  @override
  Future<void> phoneVerify(String code) async {
    if (code != '123456') throw RpcError('INVALID_REQUEST', '인증번호가 맞지 않아요.');
    me = {...?me, 'phone_verified': true};
    accountVerified = true;
    notifyListeners();
  }
}
