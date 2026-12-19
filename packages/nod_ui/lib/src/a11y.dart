import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/semantics.dart';
import 'package:flutter/widgets.dart';

/// 웹(판매자 센터·관제)에서 화면낭독기가 화면을 읽을 수 있게 한다.
/// Flutter 웹은 기본으로 화면 내용을 화면낭독기에 넘기지 않고, 숨은 "접근성 켜기" 버튼을 눌러야만 켜진다.
/// 앱(안드로이드·iOS)은 휴대폰이 화면낭독기를 켜면 알아서 켜지므로 아무것도 하지 않는다.
SemanticsHandle? _webSemantics;

void nodEnableWebSemantics() {
  if (!kIsWeb || _webSemantics != null) return;
  WidgetsFlutterBinding.ensureInitialized();
  _webSemantics = SemanticsBinding.instance.ensureSemantics();
}
