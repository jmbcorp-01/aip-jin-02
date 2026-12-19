import 'package:aip_user_app/update_check.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  Uri? opened;
  setUp(() {
    SharedPreferences.setMockInitialValues({});
    opened = null;
    UpdateCheck.enabled = true;
    UpdateCheck.openStore = (u) async => opened = u;
  });
  tearDown(() => UpdateCheck.enabled = false);

  Future<void> show(WidgetTester t, TargetPlatform platform) async {
    await t.pumpWidget(MaterialApp(
      theme: ThemeData(platform: platform),
      home: const UpdateCheck(child: Scaffold(body: Text('홈'))),
    ));
    await t.pumpAndSettle();
  }

  testWidgets('내 빌드가 낮으면 한 번 안내하고, 업데이트를 누르면 TestFlight', (t) async {
    UpdateCheck.fetchLatest = () async => {'ios': 26, 'android': 25};
    UpdateCheck.myBuild = () async => 24;
    await show(t, TargetPlatform.iOS);
    expect(find.byKey(const Key('update-notice')), findsOneWidget);
    await t.tap(find.byKey(const Key('update-go')));
    await t.pumpAndSettle();
    expect(opened.toString(), UpdateCheck.testFlightUrl);
    // 같은 빌드로는 다시 안 띄움
    await t.pumpWidget(const SizedBox());
    await show(t, TargetPlatform.iOS);
    expect(find.byKey(const Key('update-notice')), findsNothing);
    // 더 새 빌드가 나오면 다시
    UpdateCheck.fetchLatest = () async => {'ios': 27};
    await t.pumpWidget(const SizedBox());
    await show(t, TargetPlatform.iOS);
    expect(find.byKey(const Key('update-notice')), findsOneWidget);
  });

  testWidgets('안드로이드는 Play 스토어, 나중에를 누르면 닫힘', (t) async {
    UpdateCheck.fetchLatest = () async => {'android': 25};
    UpdateCheck.myBuild = () async => 24;
    await show(t, TargetPlatform.android);
    expect(find.byKey(const Key('update-notice')), findsOneWidget);
    await t.tap(find.byKey(const Key('update-later')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('update-notice')), findsNothing);
    expect(opened, isNull);
    expect(await UpdateCheck.newerBuild(TargetPlatform.android), isNull); // 이미 안내함
  });

  testWidgets('최신이거나 번호를 못 읽으면 조용히', (t) async {
    UpdateCheck.myBuild = () async => 25;
    UpdateCheck.fetchLatest = () async => {'ios': 25, 'android': 25};
    await show(t, TargetPlatform.iOS);
    expect(find.byKey(const Key('update-notice')), findsNothing);
    UpdateCheck.fetchLatest = () async => null;
    await t.pumpWidget(const SizedBox());
    await show(t, TargetPlatform.android);
    expect(find.byKey(const Key('update-notice')), findsNothing);
    expect(find.text('홈'), findsOneWidget);
  });
}
