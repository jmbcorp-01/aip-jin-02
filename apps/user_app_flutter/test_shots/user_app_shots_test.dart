import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/language.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

import 'shots.dart';

const langs = ['ko', 'en', 'zh', 'ja', 'vi', 'th', 'ru', 'mn', 'ne', 'id', 'fil'];

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  Jelly.motion = false;
  setUp(() {
    homeTab.value = 0;
    ApprovalCelebrate.enabled = false;
    KokCelebrate.shown = true;
    LegalRevisionNotice.checked = true;
  });

  for (final lang in langs) {
    testWidgets('$lang 화면', (t) async {
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await loadRealFonts(t);
      await t.runAsync(() => NodI18n.instance.use(lang));
      // 1 첫 화면 (언어 버튼)
      gateway = MockGateway();
      await t.pumpWidget(framed(const AipApp()));
      await settle(t);
      await shoot(t, 'user-$lang-1-welcome');
      // 2~4 가입한 사람: 홈, 리워드, 내 정보
      final g = MockGateway()..verifyAccount('01012345678');
      g.demoFillRegistrations(6, first: 3);
      gateway = g;
      await t.pumpWidget(const SizedBox());
      await t.pumpWidget(framed(const AipApp()));
      await settle(t);
      await shoot(t, 'user-$lang-2-home');
      homeTab.value = 2;
      await settle(t);
      await shoot(t, 'user-$lang-3-rewards');
      homeTab.value = 3;
      await settle(t);
      await shoot(t, 'user-$lang-4-me');
      // 5 언어 고르기
      await t.pumpWidget(framed(MaterialApp(theme: buildTheme(Brightness.light), locale: NodI18n.instance.lang.locale, home: const LanguagePage())));
      await settle(t);
      await shoot(t, 'user-$lang-5-language');
      homeTab.value = 0;
    });
  }

  testWidgets('나라별 통화 켜짐 · 베트남에 사는 회원', (t) async {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await loadRealFonts(t);
    await t.runAsync(() => NodI18n.instance.use('vi'));
    final g = MockGateway()..verifyAccount('01012345678');
    g.demoFillRegistrations(6, first: 3);
    g.policy['fx'] = {
      'enabled': true,
      'margin': {'reward_pct': -1.0, 'sale_pct': 2.0},
      'countries': {'VN': {'currency': 'VND', 'digits': 0, 'round': 100, 'reward': true, 'sale': true, 'per_krw': 17.9}},
    };
    g.me = {...?g.me, 'country': 'VN'};
    gateway = g;
    homeTab.value = 2;
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await shoot(t, 'user-vi-fx-rewards');
    await t.runAsync(() => NodI18n.instance.use('ko'));
  });
}
