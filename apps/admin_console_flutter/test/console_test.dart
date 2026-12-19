import 'dart:convert';
import 'dart:io';

import 'package:aip_admin_console/api/admin_api.dart';
import 'package:aip_admin_console/main.dart';
import 'package:aip_admin_console/screens/policy.dart';
import 'package:aip_admin_console/screens/content.dart';
import 'package:aip_admin_console/screens/settings.dart';
import 'package:aip_admin_console/screens/billing.dart';
import 'package:aip_admin_console/ui/kit.dart' show themeMode;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

Json samples() => jsonDecode(File('assets/sample_responses.json').readAsStringSync()) as Json;

Future<AdminApi> previewApi() async {
  final api = AdminApi(SampleBackend(samples()));
  await api.login();
  return api;
}

/// 미리보기 샘플에 쓰기 요청만 받아 적어 두는 백엔드 (정책 제안 화면 시험)
class _Recording extends SampleBackend {
  _Recording(super.responses);
  final writes = <(String, Json)>[];
  @override
  Future<Json> call(String method, Json params) async {
    if (params.containsKey('idempotency_key')) {
      writes.add((method, params));
      return {'spec_version': '0.2'};
    }
    return super.call(method, params);
  }
}

Future<void> pumpConsole(WidgetTester t, AdminApi api) async {
  t.view.physicalSize = const Size(1600, 1000);
  t.view.devicePixelRatio = 1;
  addTearDown(t.view.reset);
  await t.pumpWidget(AdminConsoleApp(initial: api));
  await t.pumpAndSettle();
}

Future<void> openTab(WidgetTester t, String label) async {
  await t.tap(find.descendant(of: find.byKey(const Key('sidebar')), matching: find.text(label)));
  await t.pumpAndSettle();
}

String fmtCount(int n) => n.toString().replaceAllMapped(RegExp(r'\B(?=(\d{3})+(?!\d))'), (_) => ',');

void main() {
  group('HttpBackend', () {
    test('운영자 토큰을 붙이고, 쓰기에는 idempotency_key를 넣는다', () async {
      final seen = <Json>[];
      final client = MockClient((req) async {
        expect(req.headers['authorization'], 'Bearer demo-op-alice');
        final body = jsonDecode(req.body) as Json;
        seen.add(body);
        final result = switch (body['method']) {
          'admin.me' => {
            'spec_version': '0.2',
            'operator': {
              'operator_id': 'opr_ALICE00001',
              'name': '운영자 A',
              'roles': ['reviewer'],
            },
          },
          _ => {'spec_version': '0.2', 'item': {}},
        };
        return http.Response(
          jsonEncode({'jsonrpc': '2.0', 'id': body['id'], 'result': result}),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      });
      final api = AdminApi(HttpBackend(Uri.parse('http://x/admin/rpc'), 'demo-op-alice', client: client));
      await api.login();
      expect(api.can('reviewer'), isTrue);
      expect(api.can('policy_admin'), isFalse);
      final rev = api.revision;
      await api.write('admin.claim.decide', {'claim_id': 'clm_X00000001', 'approve': true});
      expect((seen.last['params'] as Json)['idempotency_key'], startsWith('adm-'));
      expect(api.revision, rev + 1);
    });

    test('JSON-RPC 오류는 이유 코드로 바뀐다', () async {
      final client = MockClient(
        (req) async => http.Response(
          jsonEncode({
            'jsonrpc': '2.0',
            'id': 1,
            'error': {
              'code': -32000,
              'message': 'PERMISSION_DENIED',
              'data': {'reason': 'PERMISSION_DENIED', 'retryable': false, 'message': '제안한 사람은 승인할 수 없습니다.'},
            },
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        ),
      );
      final b = HttpBackend(Uri.parse('http://x/admin/rpc'), 't', client: client);
      expect(() => b.call('admin.policy.decide', {}), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'PERMISSION_DENIED')));
    });
  });

  group('화면 (샘플 데이터)', () {
    testWidgets('화면 모드 버튼: 기기 설정 → 낮 → 밤, 밤에도 화면이 그려진다', (t) async {
      addTearDown(() => themeMode.value = ThemeMode.system);
      await pumpConsole(t, await previewApi());
      Brightness now() => Theme.of(t.element(find.byKey(const Key('sidebar')))).brightness;
      await t.tap(find.byTooltip('화면: 기기 설정'));
      await t.pumpAndSettle();
      expect(now(), Brightness.light);
      await t.tap(find.byTooltip('화면: 낮'));
      await t.pumpAndSettle();
      expect(now(), Brightness.dark);
      expect(find.byTooltip('화면: 밤'), findsOneWidget);
      expect(t.takeException(), isNull);
    });

    testWidgets('대시보드에 처리할 일이 보이고, 카드를 누르면 그 화면으로 간다', (t) async {
      await pumpConsole(t, await previewApi());
      expect(find.text('등록 검수 대기'), findsOneWidget);
      expect(find.textContaining('운영자 A'), findsOneWidget);
      await t.tap(find.text('Claim 심사 대기'));
      await t.pumpAndSettle();
      expect(find.textContaining('새로 온 생활용품점'), findsWidgets);
      expect(find.textContaining('health_food_sales_permit'), findsOneWidget);
    });

    testWidgets('검수: 바코드 DB에 없는 상품과 다계정 신호', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '등록 검수');
      expect(find.textContaining('대기 2건'), findsOneWidget);
      expect(find.text('단시간 다계정'), findsOneWidget);
      // 미리보기에서는 저장하지 않는다
      await t.tap(find.widgetWithText(FilledButton, '승인'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
    });

    testWidgets('검수: 바코드 없는 등록에 비슷한 상품이 있으면 연결하거나 다른 제품이라고 확인한다', (t) async {
      final s = samples();
      final item = ((s['admin.review.list'] as Json)['items'] as List)[0] as Json;
      item['gtin'] = null;
      item['similar_products'] = [
        {'product_id': 'prd_SIMILAR00001', 'title': '치석케어 WHITE 120g', 'brand': '메디안', 'score': 0.83, 'mine': false},
      ];
      final backend = _Recording(s);
      final api = AdminApi(backend);
      await api.login();
      await pumpConsole(t, api);
      await openTab(t, '등록 검수');
      expect(find.text('이름이 비슷한 상품이 있어요'), findsOneWidget);
      // 다른 제품이 맞다고 확인하고 승인 → confirm_new
      await t.ensureVisible(find.byKey(const ValueKey('confirm-new')));
      await t.tap(find.byKey(const ValueKey('confirm-new')));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '승인'));
      await t.pumpAndSettle();
      final first = backend.writes.lastWhere((w) => w.$1 == 'admin.review.decide').$2;
      expect(first['confirm_new'], isTrue);
      expect(first.containsKey('product_id'), isFalse);
      // 같은 상품이면 연결 → product_id, confirm_new 없음
      await t.ensureVisible(find.text('이 상품과 같아요'));
      await t.tap(find.text('이 상품과 같아요'));
      await t.pumpAndSettle();
      expect(find.text('연결함'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, '승인'));
      await t.pumpAndSettle();
      final second = backend.writes.lastWhere((w) => w.$1 == 'admin.review.decide').$2;
      expect(second['product_id'], 'prd_SIMILAR00001');
      expect(second.containsKey('confirm_new'), isFalse);
    });

    testWidgets('검수: 등록자가 이미 올린 비슷한 상품이면 새 상품 확인 칸이 없다', (t) async {
      final s = samples();
      final item = ((s['admin.review.list'] as Json)['items'] as List)[0] as Json;
      item['gtin'] = null;
      item['similar_products'] = [
        {'product_id': 'prd_SIMILAR00001', 'title': '치석케어 WHITE 120g', 'brand': '메디안', 'score': 0.83, 'mine': true},
      ];
      final api = AdminApi(SampleBackend(s));
      await api.login();
      await pumpConsole(t, api);
      await openTab(t, '등록 검수');
      expect(find.text('등록자가 이미 등록'), findsOneWidget);
      expect(find.byKey(const ValueKey('confirm-new')), findsNothing);
    });

    testWidgets('검수: J·K로 옮기고 A로 승인한다 (입력 칸에서는 글자로 들어간다)', (t) async {
      final ids = [for (final i in (samples()['admin.review.list'] as Json)['items'] as List) (i as Json)['registration_id'] as String];
      await pumpConsole(t, await previewApi());
      await openTab(t, '등록 검수');
      expect(find.text('J·K 이동   A 승인   R 거절   E 어뷰징 사건으로'), findsOneWidget);
      expect(find.text('등록 ${ids[0]}'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await t.pumpAndSettle();
      expect(find.text('등록 ${ids[1]}'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.keyK);
      await t.pumpAndSettle();
      expect(find.text('등록 ${ids[0]}'), findsOneWidget);
      // 메모 칸에 쓰는 중에는 J가 이동이 아니다
      await t.tap(find.widgetWithText(TextField, '메모 (감사 로그)'));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ);
      await t.pumpAndSettle();
      expect(find.text('등록 ${ids[0]}'), findsOneWidget);
      // 목록 행을 누르면 단축키가 다시 듣는다
      await t.tap(find.byKey(Key('review-row-${ids[0]}')));
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyA);
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
    });

    testWidgets('상품 조회: 50개씩 넘기고, 검색·보기로 좁히고, 결과 전체를 고른다', (t) async {
      final all = (samples()['admin.catalog.search:all'] as Json)['items'] as List;
      await pumpConsole(t, await previewApi());
      await openTab(t, '상품 조회');
      expect(find.text('결과 ${fmtCount(all.length)}개'), findsOneWidget);
      expect(find.text('1–50 / ${fmtCount(all.length)}'), findsOneWidget);
      await t.tap(find.text('다음 50개'));
      await t.pumpAndSettle();
      expect(find.text('51–100 / ${fmtCount(all.length)}'), findsOneWidget);
      await t.tap(find.text('이전'));
      await t.pumpAndSettle();
      expect(find.text('1–50 / ${fmtCount(all.length)}'), findsOneWidget);

      final first = all.first as Json;
      await t.enterText(find.byType(TextField).first, first['gtin'] as String);
      await t.tap(find.text('찾기'));
      await t.pumpAndSettle();
      expect(find.text('결과 1개'), findsOneWidget);
      expect(find.text(first['title'] as String), findsOneWidget);

      await t.enterText(find.byType(TextField).first, '');
      await t.tap(find.text('보유 1,000+'));
      await t.pumpAndSettle();
      final big = all.where((r) => ((r as Json)['verified_owners'] as int) >= 1000).length;
      expect(find.text('결과 ${fmtCount(big)}개'), findsOneWidget);

      // 첫 행을 고르면 일괄 처리 막대가 뜨고, 필터에 걸린 전부를 고를 수 있다
      await t.tap(find.byType(Checkbox).at(1));
      await t.pumpAndSettle();
      expect(find.text('판매 중지'), findsOneWidget);
      await t.tap(find.text('결과 전체 ${fmtCount(big)}개 선택'));
      await t.pumpAndSettle();
      expect(find.textContaining('${fmtCount(big)}개 선택'), findsWidgets);
      // 작업 기록
      expect(find.textContaining('카테고리 변경'), findsWidgets);
      expect(t.takeException(), isNull);
    });

    testWidgets('검수: E로 어뷰징 사건 보내기 (사유를 묻는다)', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '등록 검수');
      expect(find.text('J·K 이동   A 승인   R 거절   E 어뷰징 사건으로'), findsOneWidget);
      await t.sendKeyEvent(LogicalKeyboardKey.keyJ); // 신호 없는 두 번째 등록
      await t.pumpAndSettle();
      await t.sendKeyEvent(LogicalKeyboardKey.keyE);
      await t.pumpAndSettle();
      expect(find.text('어뷰징 사건으로 보내기'), findsWidgets);
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '같은 사진을 다른 상품에 씀');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, '보내기'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
    });

    testWidgets('상품 조회: 결과를 CSV로 내보내고, 일괄 작업을 되돌린다', (t) async {
      final all = (samples()['admin.catalog.search:all'] as Json)['items'] as List;
      await pumpConsole(t, await previewApi());
      await openTab(t, '상품 조회');
      await t.tap(find.text('보유 1,000+'));
      await t.pumpAndSettle();
      final big = all.where((r) => ((r as Json)['verified_owners'] as int) >= 1000).length;
      await t.tap(find.text('내보내기'));
      await t.pumpAndSettle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '주간 수요 보고');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, '내보내기'));
      await t.pumpAndSettle();
      expect(find.text('${fmtCount(big)}행을 내보냈습니다'), findsOneWidget);
      // 샘플의 카테고리 변경 작업은 되돌릴 수 있다 (알림이 사라진 뒤)
      await t.pump(const Duration(seconds: 6));
      await t.pumpAndSettle();
      final undo = find.textContaining('되돌리기');
      expect(undo, findsOneWidget);
      await t.tap(undo);
      await t.pumpAndSettle();
      await t.enterText(find.descendant(of: find.byType(AlertDialog), matching: find.byType(TextField)), '잘못 바꿈');
      await t.pump();
      await t.tap(find.widgetWithText(FilledButton, '되돌리기'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
    });

    testWidgets('어뷰징: 한 기기 세 계정 사건과 대기 리워드', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '리워드 어뷰징');
      expect(find.textContaining('dev_SHAREDDEV01'), findsOneWidget);
      expect(find.text('대기 리워드 500원'), findsOneWidget);
      expect(find.text('한 기기에서 여러 계정'), findsOneWidget);
    });

    testWidgets('통계: 앱 사용(등록 단계·보관 기간) → 데이터 → 지역·제품(기준 미만 숨김)', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '통계');
      expect(find.text('등록 단계'), findsOneWidget);
      expect(find.text('촬영 시작'), findsOneWidget);
      await t.dragUntilVisible(find.textContaining('180일 뒤 자동 삭제'), find.byType(ListView).last, const Offset(0, -300));
      expect(find.textContaining('180일 뒤 자동 삭제'), findsOneWidget);
      await t.tap(find.text('데이터'));
      await t.pumpAndSettle();
      expect(find.text('가구별 등록 수'), findsOneWidget);
      expect(find.text('리워드'), findsWidgets);
      await t.tap(find.text('지역·제품'));
      await t.pumpAndSettle();
      expect(find.text('지역 × 카테고리'), findsOneWidget);
      expect(find.text('서울특별시'), findsWidgets);
      expect(find.textContaining('명 미만 칸'), findsOneWidget);
      expect(find.text('외부 제공용 CSV'), findsOneWidget);
    });

    testWidgets('분쟁, 정책, 차단, 감사 로그', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '분쟁');
      expect(find.textContaining('용기가 깨져서'), findsWidgets);
      await openTab(t, '정책 버전');
      expect(find.text('2026.12.r2'), findsOneWidget);
      expect(find.textContaining('operational.reward.first_registration.amount: 500 → 600'), findsOneWidget);
      expect(find.byKey(const Key('period-출시 첫 2주')), findsOneWidget);
      expect(find.text('첫 등록 묶음 7,000원 · 아무도 안 올린 제품 700원'), findsOneWidget);
      await openTab(t, '긴급 차단');
      expect(find.text('차단 중'), findsOneWidget);
      expect(find.text('해제됨'), findsOneWidget);
      await openTab(t, '감사 로그');
      expect(find.text('policy.propose'), findsOneWidget);
    });

    testWidgets('운영자 계정: OTP 운영자 목록 (판매자 키는 제조사 관리로 옮김)', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '운영자 계정');
      expect(find.text('검수 담당 C'), findsOneWidget);
      expect(find.text('판매자 API 키'), findsNothing);
    });

    testWidgets('제조사 관리: 판매자 회사를 열면 발급한 키가 보이고 새로 발급할 수 있다', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '제조사 관리');
      await t.tap(find.text('새로 온 생활용품점'));
      await t.pumpAndSettle();
      expect(find.textContaining('사무실 PC'), findsOneWidget);
      final issue = find.widgetWithText(TextButton, '키 발급');
      await t.ensureVisible(issue);
      await t.tap(issue);
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, '발급'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
    });

    testWidgets('회원 관리: 신호, 상세의 같은 기기 계정과 보류 표시', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '회원 관리');
      expect(find.text('같은 기기 다른 계정'), findsWidgets);
      await t.ensureVisible(find.text('…0005'));
      await t.pumpAndSettle();
      await t.tap(find.text('…0005'));
      await t.pumpAndSettle();
      expect(find.text('회원 …0005'), findsOneWidget);
      expect(find.textContaining('같은 기기에 다른 계정 1개'), findsOneWidget);
      expect(find.widgetWithText(OutlinedButton, '리워드 보류 풀기'), findsOneWidget);
      await t.tap(find.text('메모 1'));
      await t.pumpAndSettle();
      expect(find.textContaining('가족이 같은 폰'), findsOneWidget);
    });

    testWidgets('역주문: 구매 후보와 부담 한도, 판매처 실적', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '역주문');
      expect(find.textContaining('예시 비타민D 1000IU 90정 × 1'), findsOneWidget);
      expect(find.text('1,900원 남음'), findsOneWidget);
      expect(find.textContaining('다시 확인'), findsWidgets);
      expect(find.textContaining('3,000원까지 비싸게 사도 됨'), findsOneWidget);
      await t.tap(find.widgetWithText(FilledButton, '맡기'));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
      await t.tap(find.text('송장 입력'));
      await t.pumpAndSettle();
      expect(find.text('송장을 기다리는 주문이 없습니다.'), findsOneWidget);
      await t.tap(find.text('판매처 · 가입 권유'));
      await t.pumpAndSettle();
      expect(find.text('예시 건강마트 온라인'), findsOneWidget);
      expect(find.text('1건 · 18,800원'), findsOneWidget);
      expect(find.text('500원'), findsOneWidget);
    });

    testWidgets('제조사 후보: 기준 넘은 회사, 출처, 근거를 적어야 확정', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '제조사 후보');
      // 기준 넘음 탭: 확정 안 한 회사만 (예시생활은 확정하고 제안까지 보냄)
      expect(find.byKey(const Key('maker-row-company:예시식품')), findsOneWidget);
      expect(find.byKey(const Key('maker-row-company:예시생활')), findsNothing);
      expect(find.byKey(const Key('maker-row-company:해태제과식품')), findsNothing);
      expect(find.text('식약처 1 · 구글 검색 AI 3'), findsOneWidget);
      expect(find.text('확정 필요'), findsWidgets);
      // 처음 고른 회사의 상세: 많이 등록한 제품 3개 + 더 보기
      expect(find.text('제품 1개 더 보기'), findsOneWidget);
      expect(find.textContaining('yesifood.co.kr 외 1'), findsOneWidget);
      // 근거가 없으면 확정 버튼이 꺼져 있다
      expect(t.widget<FilledButton>(find.byKey(const Key('maker-confirm'))).onPressed, isNull);
      await t.enterText(find.byKey(const Key('maker-reason')), '라벨 판매원 표기와 일치');
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('maker-confirm'))).onPressed, isNotNull);
      await t.tap(find.byKey(const Key('maker-confirm')));
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
      // 샘플 서버에는 찾기 키가 없어 찾기 버튼은 꺼져 있다
      expect(t.widget<OutlinedButton>(find.byKey(const Key('maker-lookup-unknown'))).onPressed, isNull);
      // 회사 모름 탭: 사진 AI가 읽은 제조원을 실마리로 보여 주고 확정 칸에 미리 넣는다
      await t.tap(find.textContaining('회사 모름').first);
      await t.pumpAndSettle();
      await t.tap(find.byKey(const Key('maker-row-prefix:8800050')));
      await t.pumpAndSettle();
      expect(find.textContaining('사진 AI: (주)예시제과'), findsOneWidget);
      expect(find.byKey(const Key('maker-photo-label')), findsOneWidget);
      expect(t.widget<TextField>(find.byKey(const Key('maker-company'))).controller!.text, '(주)예시제과');
      // 확정됨 탭
      await t.tap(find.textContaining('확정됨'));
      await t.pumpAndSettle();
      expect(find.byKey(const Key('maker-row-company:해태제과식품')), findsOneWidget);
      await t.tap(find.byKey(const Key('maker-row-company:해태제과식품')));
      await t.pumpAndSettle();
      expect(find.textContaining('연락처: 080-000-0000'), findsOneWidget);
      // 확정한 회사는 제안서를 보고 보낸다: 이미 보낸 지 7일이 안 돼 막혀 있다
      await t.tap(find.byKey(const Key('maker-offer')));
      await t.pumpAndSettle();
      expect(find.textContaining('(광고) [nod.] 해태제과식품(주)'), findsOneWidget);
      expect(find.textContaining('개인 정보는 담지 않았습니다'), findsOneWidget);
      expect(find.textContaining('이미 링크를 열었습니다'), findsOneWidget);
      await t.tap(find.byKey(const Key('offer-checked')));
      await t.pump();
      expect(t.widget<FilledButton>(find.byKey(const Key('offer-send'))).onPressed, isNull);
    });

    testWidgets('보낸 제안: 열림·가입·판매를 따라가고, 메일 없는 회사는 전화+문자', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '제조사 후보');
      await t.tap(find.textContaining('보낸 제안'));
      await t.pumpAndSettle();
      final table = find.byKey(const Key('offer-table'));
      expect(find.descendant(of: table, matching: find.text('해태제과식품(주)')), findsOneWidget);
      expect(find.descendant(of: table, matching: find.text('가입 완료 · 관제 확인 대기')), findsOneWidget);
      expect(find.descendant(of: table, matching: find.text('예시생활(주)')), findsOneWidget);
      expect(find.descendant(of: table, matching: find.text('안 열림')), findsOneWidget);
      expect(find.textContaining('이번 달 보냄 '), findsOneWidget);
    });

    testWidgets('사용기 검수: AI 점수가 애매한 사용기를 보고 승인·반려, 현황', (t) async {
      await pumpConsole(t, await previewApi());
      await openTab(t, '사용기 검수');
      expect(find.text('미션·레벨 현황'), findsOneWidget);
      expect(find.textContaining('Lv.2 2'), findsOneWidget);
      expect(find.textContaining('AI 58점'), findsOneWidget);
      expect(find.text('고른 이유'), findsNWidgets(2));
      await t.tap(find.widgetWithText(FilledButton, '승인').first);
      await t.pumpAndSettle();
      expect(find.textContaining('미리보기라 저장되지 않습니다'), findsOneWidget);
      await t.tap(find.byKey(const Key('mission-tab-approved')));
      await t.pumpAndSettle();
      expect(find.textContaining('AI 75점'), findsWidgets);
    });

    testWidgets('제조사 관리: 가입 확인 대기 회사의 사업자 정보를 보고 확인한다', (t) async {
      await pumpConsole(t, await previewApi());
      final side = find.descendant(of: find.byKey(const Key('sidebar')), matching: find.text('1'));
      expect(side, findsWidgets);
      await openTab(t, '제조사 관리');
      expect(find.text('가입 확인 대기'), findsWidgets);
      await t.tap(find.text('해태제과식품(주)').first);
      await t.pumpAndSettle();
      expect(find.text('123-45-67800'), findsWidgets);
      expect(find.text('계속사업자'), findsOneWidget);
      expect(find.textContaining('전화로 입점 담당자 확인'), findsOneWidget);
      final ok = find.widgetWithText(FilledButton, '가입 확인');
      await t.ensureVisible(ok);
      await t.pumpAndSettle();
      await t.tap(ok);
      await t.pumpAndSettle();
      expect(find.text('해태제과식품(주) 판매 시작'), findsOneWidget);
    });

    testWidgets('조회 전용 운영자는 결정 버튼이 꺼진다', (t) async {
      final s = samples();
      s['admin.me'] = {
        'spec_version': '0.2',
        'operator': {'operator_id': 'opr_VIEWER0001', 'name': '조회 전용', 'roles': <String>[]},
      };
      final api = AdminApi(SampleBackend(s));
      await api.login();
      await pumpConsole(t, api);
      await openTab(t, '등록 검수');
      final b = t.widget<FilledButton>(find.widgetWithText(FilledButton, '승인'));
      expect(b.onPressed, isNull);
    });

    testWidgets('미리보기로 로그인', (t) async {
      t.view.physicalSize = const Size(1600, 1000);
      t.view.devicePixelRatio = 1;
      addTearDown(t.view.reset);
      await t.pumpWidget(const AdminConsoleApp());
      expect(find.text('관제 콘솔'), findsOneWidget);
      await t.runAsync(() async {
        await t.tap(find.text('서버 없이 샘플 데이터로 둘러보기'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      await t.pumpAndSettle();
      expect(find.text('대시보드'), findsWidgets);
    });
  });

  testWidgets('정책 제안: 리워드 기본 금액과 기간별 금액을 넣어 제안한다', (t) async {
    t.view.physicalSize = const Size(1600, 1400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: ProposePolicyPage(api: api, baseVersion: '2026.12.demo')));
    await t.pumpAndSettle();
    expect(find.byKey(const Key('reward-starter_bonus.amount')), findsOneWidget);
    await t.enterText(find.byKey(const Key('reward-starter_bonus.amount')), '5000');
    await t.ensureVisible(find.byKey(const Key('period-add')));
    await t.tap(find.byKey(const Key('period-add')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('period-0-starter_bonus')), '7000');
    await t.enterText(find.byKey(const Key('period-0-from')), '2027-01-01T00:00:00+09:00');
    await t.enterText(find.byKey(const Key('period-0-until')), '2027-01-15T00:00:00+09:00');
    await t.ensureVisible(find.text('제안하기'));
    await t.tap(find.text('제안하기'));
    await t.pumpAndSettle();
    expect(b.writes.single.$1, 'admin.policy.propose');
    final reward = ((b.writes.single.$2['policy'] as Json)['operational'] as Json)['reward'] as Json;
    expect(reward['starter_bonus'], containsPair('amount', 5000));
    expect(reward['periods'], [
      {'name': '출시 첫 2주', 'from': '2027-01-01T00:00:00+09:00', 'until': '2027-01-15T00:00:00+09:00', 'amounts': {'starter_bonus': 7000}},
    ]);
  });

  testWidgets('설정: 리워드 금액·확인 기간을 사유와 함께 바로 바꾼다', (t) async {
    t.view.physicalSize = const Size(1600, 2000);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SettingsPage(api: api))));
    await t.pumpAndSettle();
    expect(find.text('12건 · 8,400원'), findsOneWidget);
    await t.enterText(find.byKey(const Key('settings-first_registration.amount')), '300');
    await t.enterText(find.byKey(const Key('settings-pending_days')), '3');
    await t.enterText(find.byKey(const Key('settings-reason')), '오픈 이벤트');
    await t.ensureVisible(find.byKey(const Key('settings-apply')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-apply')));
    await t.tap(find.byKey(const Key('settings-save')));
    await t.pumpAndSettle();
    expect(b.writes.single.$1, 'admin.settings.update');
    expect(b.writes.single.$2['values'], {'first_registration.amount': 300, 'pending_days': 3});
    expect(b.writes.single.$2, containsPair('apply_to_pending', true));
    expect(b.writes.single.$2, containsPair('reason', '오픈 이벤트'));
    // 숫자가 아니면 보내지 않는다
    await t.enterText(find.byKey(const Key('settings-referral_bonus.amount')), '이천');
    await t.tap(find.byKey(const Key('settings-save')));
    await t.pumpAndSettle();
    expect(b.writes.length, 1);
  });

  testWidgets('설정 > 나라별 통화: 꺼진 상태에서 켜고, 베트남 리워드를 켜고 사유와 함께 저장', (t) async {
    t.view.physicalSize = const Size(1600, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SettingsPage(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-tab-1')));
    await t.pumpAndSettle();
    expect(find.text('꺼짐'), findsOneWidget);
    expect(find.text('베트남'), findsOneWidget);
    expect(find.text('국제 제재로 결제·송금 확인 필요'), findsOneWidget);
    // 러시아는 켤 수 없다
    expect(t.widget<Switch>(find.byKey(const Key('fx-RU-reward'))).onChanged, isNull);
    await t.tap(find.byKey(const Key('fx-enabled')));
    await t.pumpAndSettle();
    await t.ensureVisible(find.byKey(const Key('fx-VN-reward')));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('fx-VN-reward')));
    await t.pumpAndSettle();
    expect(find.text('켜짐'), findsOneWidget);
    await t.enterText(find.byKey(const Key('fx-reason')), '베트남 시범');
    await t.ensureVisible(find.byKey(const Key('fx-save')));
    await t.tap(find.byKey(const Key('fx-save')));
    await t.pumpAndSettle();
    expect(b.writes.single.$1, 'admin.fx.update');
    expect(b.writes.single.$2['changes'], {
      'enabled': true,
      'countries': {'VN': {'reward': true}},
    });
    expect(b.writes.single.$2, containsPair('reason', '베트남 시범'));
  });

  testWidgets('설정 > 3D 공간 표: 줄을 더해 반려용품을 베란다로, 사유와 함께 저장', (t) async {
    t.view.physicalSize = const Size(1600, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SettingsPage(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-tab-2')));
    await t.pumpAndSettle();
    expect(find.text('분류 → 방'), findsOneWidget);
    expect(find.text('기본 표'), findsOneWidget);
    final base = ((samples()['admin.space.get'] as Json)['map'] as Json)['home'] as Json;
    await t.tap(find.byKey(const Key('space-row-add')));
    await t.pumpAndSettle();
    final i = base.length;
    await t.enterText(find.byKey(Key('space-row-$i-key')), 'Pets');
    await t.tap(find.byKey(Key('space-row-$i-room')));
    await t.pumpAndSettle();
    await t.tap(find.text('베란다').last);
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('space-reason')), '반려용품 베란다');
    await t.tap(find.byKey(const Key('space-save')));
    await t.pumpAndSettle();
    expect(b.writes.single.$1, 'admin.space.update');
    expect(b.writes.single.$2['preset'], 'home');
    expect(b.writes.single.$2['map'], {...base, 'pets': 'veranda'});
    expect(b.writes.single.$2, containsPair('reason', '반려용품 베란다'));
    // 사무실 표로 바꾸면 사무실 방 이름이 보인다
    await t.tap(find.byKey(const Key('space-preset-office')));
    await t.pumpAndSettle();
    expect(find.text('탕비실'), findsWidgets);
  });

  testWidgets('설정 > 3D 공간 표: AI 추천(표에 없는 새 분류)을 표에 넣어 확정', (t) async {
    t.view.physicalSize = const Size(1600, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: SettingsPage(api: api))));
    await t.pumpAndSettle();
    await t.tap(find.byKey(const Key('settings-tab-2')));
    await t.pumpAndSettle();
    expect(find.text('AI 추천 1개 확인 필요'), findsOneWidget);
    expect(find.text('AI 추천'), findsOneWidget);
    await t.tap(find.byKey(const Key('space-ai-pets/dog/food')));
    await t.pumpAndSettle();
    expect(find.text('표에 넣음 (저장 전)'), findsOneWidget);
    expect(find.byKey(const Key('space-ai-all')), findsNothing);
    await t.tap(find.byKey(const Key('space-save')));
    await t.pumpAndSettle();
    final base = ((samples()['admin.space.get'] as Json)['map'] as Json)['home'] as Json;
    expect(b.writes.single.$2['map'], {...base, 'pets/dog/food': 'veranda'});
    expect(b.writes.single.$2, containsPair('reason', 'AI 추천 확인'));
  });

  testWidgets('비서 이용료: 이번 달 미리보기(무료) → 지난달 확정본 → 입금 확인, 무료 기간 끄기', (t) async {
    t.view.physicalSize = const Size(1800, 2200);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: BillingPage(api: api))));
    await t.pumpAndSettle();
    expect(find.text('무료 기간 · 측정만'), findsOneWidget);
    expect(find.text('에이아이챗 주식회사'), findsOneWidget);
    expect(find.text('assistant.newcomer.example'), findsOneWidget);
    // 이번 달은 확정 버튼이 없다
    expect(find.textContaining('청구서 확정'), findsNothing);
    // 지난달: 확정본과 입금 확인
    await t.tap(find.byKey(const Key('billing-month')));
    await t.pumpAndSettle();
    await t.tap(find.text('2026-11').last);
    await t.pumpAndSettle();
    expect(find.text('확정 · 미입금'), findsOneWidget);
    expect(find.text('652,300원'), findsWidgets);
    final cus = (samples()['admin.billing.overview:2026-11']['rows'] as List).first['customer']['customer_id'];
    await t.tap(find.byKey(Key('billing-paid-$cus')));
    await t.pumpAndSettle();
    await t.tap(find.widgetWithText(FilledButton, '입금 확인').last);
    await t.pumpAndSettle();
    expect(b.writes.last.$1, 'admin.billing.invoice.paid');
    // 무료 기간 끄기는 사유와 함께
    await t.tap(find.byKey(const Key('billing-free')));
    await t.enterText(find.byKey(const Key('billing-price_per_household')), '500');
    await t.enterText(find.byKey(const Key('billing-reason')), '유료 전환');
    await t.ensureVisible(find.byKey(const Key('billing-save')));
    await t.tap(find.byKey(const Key('billing-save')));
    await t.pumpAndSettle();
    expect(b.writes.last.$1, 'admin.billing.settings.update');
    expect(b.writes.last.$2['values'], {'price_per_household': 500, 'free_period': false});
  });

  testWidgets('안내 글: FAQ를 고치고, 약관을 새 버전으로 올리며 회원에게 알린다', (t) async {
    t.view.physicalSize = const Size(1600, 2400);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final b = _Recording(samples());
    final api = AdminApi(b);
    await api.login();
    await t.pumpWidget(MaterialApp(home: Scaffold(body: ContentPage(api: api))));
    await t.pumpAndSettle();
    expect(find.text('{pending_days} 리워드 확인 기간(일)'), findsOneWidget);
    await t.enterText(find.byKey(const Key('faq-q-0')), '리워드는 언제 들어와요?');
    await t.tap(find.byKey(const Key('faq-del-1')));
    await t.pumpAndSettle();
    await t.enterText(find.byKey(const Key('faq-reason')), '문구 정리');
    await t.tap(find.byKey(const Key('faq-save')));
    await t.pumpAndSettle();
    expect(b.writes.single.$1, 'admin.content.faq.save');
    final items = (b.writes.single.$2['items'] as List).cast<Json>();
    expect(items.first['q'], '리워드는 언제 들어와요?');
    expect(items.length, 5);

    await t.tap(find.byKey(const Key('content-tab-3')));
    await t.pumpAndSettle();
    expect(find.textContaining('지금 시행 v1'), findsOneWidget);
    await t.enterText(find.byKey(const Key('doc-summary')), '보관 기간 표 정리');
    await t.enterText(find.byKey(const Key('doc-effective')), '2026-12-24');
    await t.enterText(find.byKey(const Key('doc-reason')), '법률 검토 반영');
    await t.tap(find.byKey(const Key('doc-save')));
    await t.pumpAndSettle();
    expect(b.writes.last.$1, 'admin.content.doc.publish');
    expect(b.writes.last.$2, containsPair('doc', 'privacy'));
    expect(b.writes.last.$2, containsPair('effective_at', '2026-12-24T00:00:00+09:00'));
    expect(b.writes.last.$2, containsPair('notify', true));
    expect((b.writes.last.$2['body'] as String), contains('<h2>'));
  });
}
