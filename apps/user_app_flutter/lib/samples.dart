/// 데모 샘플 사진. 데모 서버(seed.BARCODE_DB, seed.PRODUCTS)의 바코드와 맞춰 두었습니다.
/// 실제 앱에서는 카메라로 찍은 사진에서 바코드를 바로 읽습니다(온디바이스).
class Sample {
  const Sample(this.id, this.name, this.hint, {this.frontBarcode, this.barcodePhoto});
  final String id;
  final String name;
  final String hint;

  /// 앞면 사진에서 읽힌 바코드 (없으면 서버가 바코드 사진을 더 요청)
  final String? frontBarcode;

  /// 바코드 사진을 따로 찍었을 때 읽히는 번호
  final String? barcodePhoto;
}

const samples = [
  Sample('handcream', '핸드크림', '새 상품, 바로 승인', frontBarcode: '8804444555566'),
  Sample('detergent', '주방세제', '바코드 사진이 더 필요', barcodePhoto: '8805555666677'),
  Sample('probiotic', '유산균', '분류가 애매해 검수', frontBarcode: '8806666777788'),
  Sample('humidifier', '미니 가습기', '다른 사람이 먼저 등록', frontBarcode: '8802222333344'),
];

Sample? sampleById(String? id) {
  for (final s in samples) {
    if (s.id == id) return s;
  }
  return null;
}
