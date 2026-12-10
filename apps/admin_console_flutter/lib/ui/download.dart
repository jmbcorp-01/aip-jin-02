/// 브라우저에서 글 파일을 내려받게 한다. 웹이 아니면(테스트 등) 아무것도 하지 않고 false.
export 'download_stub.dart' if (dart.library.js_interop) 'download_web.dart';
