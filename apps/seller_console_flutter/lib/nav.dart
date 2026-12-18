import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart' show tr;

/// 판매자 콘솔 화면. 넓은 화면은 위쪽 메뉴, 좁은 화면(휴대폰)은 아래 탭.
enum Area { home, list, bulk, offers, orders, returns, settlement, voice }

Map<Area, (String, IconData)> get areaMeta => {
  Area.home: (tr('홈'), Icons.home_outlined),
  Area.list: (tr('상품 걸기'), Icons.qr_code_scanner),
  Area.bulk: (tr('대량 등록'), Icons.upload_file_outlined),
  Area.offers: (tr('내 판매 조건'), Icons.sell_outlined),
  Area.orders: (tr('주문·출고'), Icons.local_shipping_outlined),
  Area.returns: (tr('반품'), Icons.assignment_return_outlined),
  Area.settlement: (tr('정산'), Icons.account_balance_wallet_outlined),
  Area.voice: (tr('고객 목소리'), Icons.forum_outlined),
};

/// 휴대폰 아래 탭. 대량 등록은 PC 전용, 반품은 홈의 할 일에서 들어간다.
const phoneAreas = [Area.home, Area.list, Area.orders, Area.offers, Area.settlement];

/// 다른 화면으로 보내기. 상품 걸기로 갈 때는 바코드를 채워 보낼 수 있다.
typedef GoTo = void Function(Area area, {String? gtin, String? productId});
