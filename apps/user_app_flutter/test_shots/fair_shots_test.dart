// ignore_for_file: invalid_use_of_visible_for_testing_member
import 'dart:convert';

import 'package:aip_user_app/api/aip_api.dart';
import 'package:nod_ui/nod_ui.dart';

import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/celebrate.dart';
import 'package:aip_user_app/screens/home.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/screens/register.dart';
import 'package:aip_user_app/screens/support.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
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
    FairPromise.seen = true;
    ApprovalCelebrate.enabled = false;
  });
  void size(WidgetTester t) {
    t.view.physicalSize = const Size(390, 844);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('home + rewards layout', (t) async {
    size(t);
    await loadRealFonts(t);
    final g = gateway as MockGateway;
    await t.runAsync(() async {
      for (final (i, code) in ['8804444555566', '8802222333344'].indexed) {
        await g.registrationCreate(images: [PhotoInput(kind: 'front', fingerprint: 'fp$i')], barcode: code, repurchaseIntent: 'yes', idempotencyKey: 'n$i-0000000');
      }
      final items = ((await g.reorderList())['items'] as List).cast<Json>();
      for (final it in items) {
        await g.reorderSetAuto(productId: it['product_id'] as String, autoOrder: false, cycleDays: 3);
      }
    });
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await shoot(t, 'f1-home');
    homeTab.value = 2;
    await settle(t);
    await shoot(t, 'f2-rewards');
  });

  testWidgets('promise card', (t) async {
    size(t);
    await loadRealFonts(t);
    FairPromise.seen = false;
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF3A3A3A));
    addTearDown(() => ScanPage.debugCamera = null);
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    await shoot(t, 'f3-promise');
  });

  testWidgets('kok notice after reused photo', (t) async {
    size(t);
    await loadRealFonts(t);
    ScanPage.debugCamera = const ColoredBox(color: Color(0xFF3A3A3A));
    ScanPage.debugShot = base64Decode('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAAAAAA6fptVAAAACklEQVR4nGNoAAAAggCBd81ytgAAAABJRU5ErkJggg==');
    addTearDown(() {
      ScanPage.debugCamera = null;
      ScanPage.debugShot = null;
    });
    NodA11y.hold.value = true;
    addTearDown(() => NodA11y.hold.value = false);
    await t.pumpWidget(framed(const AipApp()));
    await settle(t);
    await t.tap(find.byKey(const Key('shoot')));
    await settle(t);
    for (var i = 0; i < 2; i++) {
      await t.tap(find.byKey(const Key('scan-shutter')));
      await settle(t);
      if (find.byKey(const Key('scan-nobarcode')).evaluate().isNotEmpty) {
        await t.tap(find.byKey(const Key('scan-nobarcode')));
        await settle(t);
      }
      await t.pump(const Duration(seconds: 6));
      await settle(t);
      await shoot(t, 'f4-kok-notice-$i');
      if (i == 1 && find.byKey(const Key('scan-result-top')).evaluate().isNotEmpty) {
        await t.tap(find.byKey(const Key('scan-result-top')));
        await settle(t);
        await shoot(t, 'f4-kok-notice-sheet');
      }
      final close = find.byKey(const Key('scan-again'));
      if (close.evaluate().isNotEmpty) {
        await t.tap(close.first);
        await settle(t);
      } else {
        await t.tapAt(const Offset(200, 100));
        await settle(t);
      }
    }
  });

  testWidgets('fair use page', (t) async {
    size(t);
    await loadRealFonts(t);
    await t.pumpWidget(framed(MaterialApp(theme: buildTheme(Brightness.light), home: const RewardGuidePage())));
    await settle(t);
    await t.scrollUntilVisible(find.byKey(const Key('reward-guide-fair')), 300);
    await shoot(t, 'f5-reward-guide');
    await t.tap(find.byKey(const Key('reward-guide-fair')));
    await settle(t);
    await shoot(t, 'f6-fair-page');
    await t.scrollUntilVisible(find.byKey(const Key('fair-appeal')), 300);
    await settle(t);
    await shoot(t, 'f7-fair-page-bottom');
  });
}
