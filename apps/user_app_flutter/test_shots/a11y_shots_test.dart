// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';

import 'package:aip_user_app/a11y.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/screens/register.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/parts.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'shots.dart';

Future<void> settle(WidgetTester t) async {
  for (var i = 0; i < 20; i++) {
    await t.pump(const Duration(milliseconds: 100));
  }
}

void main() {
  keepKoreanWords = true;
  Jelly.motion = false;
  IntroPage.seen = true;
  IntroPage.useVideo = false;
  ScanPage.liveCamera = false;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    gateway = MockGateway()..verifyAccount('01012345678');
    homeTab.value = 0;
    KokCelebrate.shown = true;
    A11ySettings.reset();
  });
  void size(WidgetTester t, {double scale = 1}) {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    t.platformDispatcher.textScaleFactorTestValue = scale;
    addTearDown(() {
      t.view.reset();
      t.platformDispatcher.clearTextScaleFactorTestValue();
    });
  }

  for (final (lang, scale) in [('ko', 2.0), ('ru', 2.0), ('mn', 1.5)]) {
    testWidgets('home $lang $scale', (t) async {
      size(t, scale: scale);
      await loadRealFonts(t);
      await t.runAsync(() => NodI18n.instance.use(lang));
      addTearDown(() async => NodI18n.instance.use('ko'));
      await t.pumpWidget(framed(const AipApp()));
      await settle(t);
      await shoot(t, 'a1-home-$lang-${(scale * 100).round()}');
      homeTab.value = 2;
      await settle(t);
      await shoot(t, 'a2-rewards-$lang-${(scale * 100).round()}');
    });
  }

  testWidgets('settings', (t) async {
    size(t);
    await loadRealFonts(t);
    A11ySettings.assist.value = true;
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    homeTab.value = 3;
    await settle(t);
    await shoot(t, 'a3-me');
    await t.tap(find.byKey(const Key('me-a11y')));
    await settle(t);
    await shoot(t, 'a3-settings');
  });

  testWidgets('scan assist + result', (t) async {
    size(t);
    await loadRealFonts(t);
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF3A3A3A));
    ScanPage.debugShot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==');
    addTearDown(() {
      ScanPage.debugCamera = null;
      ScanPage.debugShot = null;
    });
    A11ySettings.assist.value = true;
    NodA11y.hold.value = true;
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    await shoot(t, 'a4-scan-assist');
    await t.tap(find.byKey(const Key('scan-shutter')));
    await settle(t);
    await t.tap(find.byKey(const Key('scan-nobarcode')));
    await settle(t);
    await t.pump(const Duration(seconds: 6));
    await settle(t);
    await shoot(t, 'a5-scan-result-held');
  });

  testWidgets('intro controls', (t) async {
    size(t);
    await loadRealFonts(t);
    IntroPage.backdrop = (s) => ColoredBox(color: s < 2.9 ? const Color(0xFF0B0B0C) : Colors.white);
    addTearDown(() => IntroPage.backdrop = null);
    IntroPage.seen = false;
    gateway = MockGateway();
    await t.pumpWidget(framed(const AipApp()));
    for (var i = 0; i < 45; i++) {
      await t.pump(const Duration(milliseconds: 100));
    }
    await shoot(t, 'a6-intro-controls');
  });

  testWidgets('intro text', (t) async {
    size(t);
    await loadRealFonts(t);
    IntroPage.seen = false;
    gateway = MockGateway();
    A11ySettings.introAuto.value = false; // 화면낭독기를 켠 것과 같은 글 화면
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await shoot(t, 'a7-intro-text');
  });
}
