import 'package:flutter/widgets.dart';

/// 3D 공간 페이지(noddot.app/space)를 앱 안에 띄우는 칸의 공통 모양.
/// 폰(Android·iOS)은 WebView, 웹 앱은 iframe 으로 같은 페이지를 연다.
typedef SpaceMessage = void Function(Map<String, dynamic> message);

/// 페이지로 데이터를 넘기는 함수 (window.nodLoad(data))
typedef SpaceSend = void Function(Map<String, dynamic> data);

typedef SpaceViewBuilder = Widget Function({
  required Uri url,
  required SpaceMessage onMessage,
  required void Function(SpaceSend send) onReady,
  required VoidCallback onError,
});

/// 3D 페이지 바탕색 (deploy/site/space/index.html 의 body background와 같게)
const spacePageColor = Color(0xFFECECEE);
