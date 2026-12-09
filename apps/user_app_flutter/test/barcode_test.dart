import 'package:aip_user_app/barcode.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('GTIN 체크 숫자', () {
    expect(isValidGtin('8801234567893'), isTrue); // EAN-13
    expect(isValidGtin('036000291452'), isTrue); // UPC-A
    expect(isValidGtin('96385074'), isTrue); // EAN-8
    expect(isValidGtin('8801234567894'), isFalse); // 체크 숫자 틀림
    expect(isValidGtin('12345'), isFalse); // 길이
    expect(isValidGtin('88012345678a3'), isFalse);
  });
}
