import 'package:aip_user_app/screens/rewards.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> e(String id, String type, int amount, {String? reg, String status = 'pending', String? pid}) => {
      'entry_id': id,
      'type': type,
      'amount': {'amount': amount, 'currency': 'KRW'},
      'status': status,
      'created_at': '2026-12-18T10:00:00+09:00',
      'available_at': '2026-12-25T10:00:00+09:00',
      'registration_id': ?reg,
      'product_id': ?pid,
    };

void main() {
  test('같은 등록의 처음 올린 제품 500원 + 추가 등록 50원은 한 줄 550원', () {
    final rows = mergeRewardRows([
      e('a', 'extra_registration', 50, reg: 'reg_1', pid: 'p1'),
      e('b', 'first_registration', 500, reg: 'reg_1', pid: 'p1'),
      e('c', 'extra_registration', 50, reg: 'reg_2', pid: 'p2'),
      e('d', 'starter_bonus', 5000, reg: 'reg_3', pid: 'p3'),
    ]);
    expect(rows.length, 3);
    expect(rows[0]['amount']['amount'], 550);
    expect(rewardKindLabel(rows[0]), '처음 올린 제품 500\u2060원 + 추가 등록 50\u2060원');
    expect(rows[1]['amount']['amount'], 50);
    expect(rewardKindLabel(rows[1]), '추가 등록');
    expect(rewardKindLabel(rows[2]), '첫 10개 등록');
  });

  test('상태가 다르면(하나는 취소) 합치지 않음', () {
    final rows = mergeRewardRows([
      e('a', 'extra_registration', 50, reg: 'reg_1'),
      e('b', 'first_registration', 500, reg: 'reg_1', status: 'revoked'),
    ]);
    expect(rows.length, 2);
  });
}
