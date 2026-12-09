import 'package:aip_user_app/api/aip_api.dart';
import 'package:aip_user_app/api/mock_gateway.dart';
import 'package:aip_user_app/main.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

PhotoInput sample(String id, {String kind = 'front'}) => PhotoInput(kind: kind, fingerprint: 'fp-$kind-$id', sampleId: id);

void main() {
  late MockGateway g;
  setUp(() {
    g = MockGateway()..verifyAccount('01012345678');
  });

  Json create(String id, {String intent = 'yes'}) =>
      g.registrationCreate(images: [sample(id)], repurchaseIntent: intent, idempotencyKey: newIdempotencyKey())['registration'] as Json;

  test('새 상품은 승인되고 최초 등록 리워드가 대기로 쌓인다', () {
    final r = create('cream');
    expect(r['status'], 'approved');
    expect(r['is_first_registrant'], true);
    expect(r['reward'], {'status': 'pending', 'amount': {'amount': 150, 'currency': 'KRW'}});
    final l = g.rewardLedger();
    expect(l['spec_version'], '0.2');
    expect(l['pending']['amount'], 150);
    expect((g.reorderList()['items'] as List).first['cycle_days'], 60);
  });

  test('바코드가 없으면 needs_photo, 바코드 사진을 더하면 승인', () {
    final r = create('vacuum', intent: 'no');
    expect(r['status'], 'needs_photo');
    expect(r['requested_photos'], ['barcode']);
    final r2 = g.registrationAddPhotos(registrationId: r['registration_id'] as String, images: [sample('vacuum', kind: 'barcode')], idempotencyKey: newIdempotencyKey())['registration'] as Json;
    expect(r2['status'], 'approved');
  });

  test('신뢰도 미달은 검수, 기준을 낮추면 자동 승인', () {
    expect(create('probiotic')['status'], 'pending_review');
    expect(g.approveReview(), '유산균 60캡슐');
    final g2 = MockGateway()..verifyAccount('01012345678');
    g2.setPolicyNumber('category_auto_approve_confidence', 0.6);
    expect((g2.registrationCreate(images: [sample('probiotic')], repurchaseIntent: 'yes', idempotencyKey: 'k1')['registration'] as Json)['status'], 'approved');
  });

  test('이미 있는 상품은 리워드 없음, 같은 상품 재등록은 오류', () {
    final r = create('dish');
    expect(r['status'], 'approved');
    expect(r['is_first_registrant'], false);
    expect(r['reward'], {'status': 'none'});
    expect(() => create('dish'), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'ALREADY_REGISTERED')));
  });

  test('같은 사진은 duplicate_photo로 거절', () {
    final a = PhotoInput(kind: 'front', fingerprint: 'same');
    g.registrationCreate(images: [a], barcode: '8801111111111', repurchaseIntent: 'no', idempotencyKey: 'a');
    final r = g.registrationCreate(images: [a], barcode: '8802222222222', repurchaseIntent: 'no', idempotencyKey: 'b')['registration'] as Json;
    expect(r['status'], 'rejected');
    expect(r['rejection_reason'], 'duplicate_photo');
  });

  test('하루 한도를 넘으면 REGISTRATION_LIMIT_EXCEEDED', () {
    g.setPolicyNumber('reward.daily_registration_limit', 1);
    create('cream');
    expect(() => create('dish'), throwsA(isA<RpcError>().having((e) => e.reason, 'reason', 'REGISTRATION_LIMIT_EXCEEDED')));
  });

  test('분할 지급: 대기 기간이 지나면 granted, 보너스는 이벤트마다', () {
    create('cream');
    g.productEvent('claim_bonus');
    g.productEvent('first_order_bonus');
    g.advanceDays(7);
    final l = g.rewardLedger();
    expect(l['balance']['amount'], 950);
    expect(l['pending']['amount'], 0);
  });

  test('같은 멱등 키는 같은 응답', () {
    final a = g.registrationCreate(images: [sample('cream')], repurchaseIntent: 'yes', idempotencyKey: 'same-key');
    final b = g.registrationCreate(images: [sample('cream')], repurchaseIntent: 'yes', idempotencyKey: 'same-key');
    expect(b, a);
  });

  test('비서 한도 변경과 권한 끊기', () {
    final m = g.mandateUpdate(perOrder: 70000, idempotencyKey: 'm1')['mandate'] as Json;
    expect(m['per_order'], {'amount': 70000, 'currency': 'KRW'});
    g.mandateRevoke();
    expect(() => g.mandateUpdate(perOrder: 1, idempotencyKey: 'm2'), throwsA(isA<RpcError>()));
  });

  testWidgets('처음 화면에서 시작하기가 보인다', (tester) async {
    await tester.pumpWidget(const AipApp());
    expect(find.text('시작하기'), findsOneWidget);
    await tester.tap(find.text('시작하기'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byType(TextField), '01012345678');
    await tester.tap(find.text('인증하기'));
    await tester.pumpAndSettle();
    expect(find.textContaining('제품 찍고'), findsOneWidget);
    expect(find.byType(NavigationBar), findsOneWidget);
  });
}
