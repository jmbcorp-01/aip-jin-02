import 'package:flutter/foundation.dart' show kIsWeb, ValueNotifier;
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

/// 앱 접근성 설정 중 여러 화면이 같이 쓰는 값.
class NodA11y {
  NodA11y._();

  /// "결과 오래 보여 주기": 알림 한 줄·찍기 결과가 저절로 빨리 사라지지 않게 한다.
  /// 화면낭독기를 켠 사람은 이 값과 상관없이 오래 보여 준다.
  static final hold = ValueNotifier<bool>(false);

  /// 알림 한 줄을 오래 둘 때의 시간 (눌러서 바로 닫을 수 있다)
  static const holdToast = Duration(seconds: 10);

  /// 지금 화면낭독기(VoiceOver·TalkBack)를 쓰는지
  static bool get screenReader => WidgetsBinding.instance.platformDispatcher.accessibilityFeatures.accessibleNavigation;

  /// 결과를 오래 보여 줘야 하는지
  static bool get holding => hold.value || screenReader;
}
