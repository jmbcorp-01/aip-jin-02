// 콕 소개 예고편 화면 캡처: 영상 대신 같은 시각의 영상 장면(INTRO_FRAMES 폴더의 f0000.jpg…)을 깔고 글자를 얹는다.
// 실행: INTRO_FRAMES=<장면 폴더> SHOTS_DIR=<저장 폴더> flutter test test_shots/intro_shots_test.dart
import 'dart:io';

import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:aip_user_app/screens/intro.dart';
import 'package:aip_user_app/ui/jelly.dart';
import 'package:aip_user_app/ui/kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

import 'shots.dart';

final frames = Platform.environment['INTRO_FRAMES'] ?? '';
const langs = ['ko', 'en', 'ru', 'vi', 'fil'];
const times = [1.8, 4.6, 6.6, 10.95, 12.5, 14.2, 17.0, 18.6, 21.9];

void main() {
  Jelly.motion = false;
  IntroPage.useVideo = false;
  for (final lang in langs) {
    testWidgets('$lang 콕 소개', (t) async {
      if (frames.isEmpty) return;
      t.view.physicalSize = const Size(390, 844);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await loadRealFonts(t);
      await t.runAsync(() => NodI18n.instance.use(lang));
      gateway = MockGateway();
      for (final at in times) {
        final file = '$frames/f${(at * 30).round().toString().padLeft(4, '0')}.jpg';
        final img = MemoryImage(File(file).readAsBytesSync());
        IntroPage.startAt = at;
        IntroPage.backdrop = (_) => Image(image: img, fit: BoxFit.cover, gaplessPlayback: true);
        await t.pumpWidget(const SizedBox());
        await t.pumpWidget(framed(MaterialApp(debugShowCheckedModeBanner: false, theme: buildTheme(Brightness.light), home: const IntroPage())));
        await t.runAsync(() => precacheImage(img, shotKey.currentContext!));
        await t.pump();
        await t.pump(const Duration(milliseconds: 16));
        await shoot(t, 'intro-$lang-${at.toStringAsFixed(1)}');
      }
    });
  }
}
