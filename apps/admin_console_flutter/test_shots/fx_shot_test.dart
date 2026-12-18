import 'dart:convert';
import 'dart:io';

import 'package:aip_admin_console/api/admin_api.dart';
import 'package:aip_admin_console/screens/settings.dart';
import 'package:aip_admin_console/ui/kit.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

import 'shots.dart';

void main() {
  testWidgets('관제 설정 > 나라별 통화', (t) async {
    t.view.physicalSize = const Size(1280, 1500);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    await loadRealFonts(t);
    final s = jsonDecode(File('assets/sample_responses.json').readAsStringSync()) as Json;
    final api = AdminApi(SampleBackend(s));
    await api.login();
    await t.pumpWidget(framed(MaterialApp(theme: buildTheme(), home: Scaffold(body: SettingsPage(api: api)))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-tab-1')));
    await t.pumpAndSettle();
    await shoot(t, 'admin-ko-fx');
  });
}
