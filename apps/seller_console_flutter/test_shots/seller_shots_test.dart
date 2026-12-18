import 'dart:convert';
import 'dart:io';

import 'package:aip_seller_console/api/seller_api.dart';
import 'package:aip_seller_console/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

import 'shots.dart';

const langs = ['ko', 'en', 'zh', 'ja', 'vi', 'th', 'ru', 'mn', 'ne', 'id', 'fil'];

void main() {
  for (final lang in langs) {
    testWidgets('$lang 판매자 센터', (t) async {
      t.view.physicalSize = const Size(1280, 860);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await loadRealFonts(t);
      await t.runAsync(() => NodI18n.instance.use(lang));
      final s = jsonDecode(File('assets/sample_responses.json').readAsStringSync()) as Json;
      s['seller.fx.view'] = {
        'enabled': true,
        'margin': {'reward_pct': -1.0, 'sale_pct': 2.0},
        'countries': {
          'US': {'currency': 'USD', 'digits': 2, 'reward': false, 'sale': true, 'per_krw': 0.00069},
          'VN': {'currency': 'VND', 'digits': 0, 'round': 100, 'reward': true, 'sale': true, 'per_krw': 17.9},
          'JP': {'currency': 'JPY', 'digits': 0, 'reward': false, 'sale': true, 'per_krw': 0.105},
          'ID': {'currency': 'IDR', 'digits': 0, 'round': 100, 'reward': false, 'sale': true, 'per_krw': 11.3},
        },
      };
      final api = SellerApi(SampleBackend(s));
      await api.login();
      await t.pumpWidget(framed(SellerConsoleApp(initial: api)));
      await t.pumpAndSettle();
      await shoot(t, 'seller-$lang-1-home');
      await t.tap(find.text(tr('상품 걸기')).last);
      await t.pumpAndSettle();
      await t.enterText(find.byType(TextField).first, '8802222333344');
      await t.tap(find.widgetWithText(FilledButton, tr('찾기')).first);
      await t.pumpAndSettle();
      if (find.byType(TextField).evaluate().length > 2) {
        await t.enterText(find.byType(TextField).at(2), '3900');
        await t.pump();
      }
      await shoot(t, 'seller-$lang-2-offer');
    });
  }
}
