/// 판매자 세션을 브라우저 탭에 잠깐 보관한다 (sessionStorage).
/// 새로고침해도 로그인이 유지되고, 탭이나 브라우저를 닫으면 지워진다. 서버 세션은 12시간 뒤 끝난다.
/// 웹이 아닌 곳(테스트)에서는 아무것도 저장하지 않는다.
export 'session_store_stub.dart' if (dart.library.js_interop) 'session_store_web.dart';
