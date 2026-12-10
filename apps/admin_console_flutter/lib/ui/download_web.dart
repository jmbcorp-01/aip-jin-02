import 'dart:async';
import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart' as web;

bool saveTextFile(String name, String text, {String type = 'text/csv'}) {
  final blob = web.Blob([utf8.encode(text).toJS].toJS, web.BlobPropertyBag(type: '$type;charset=utf-8'));
  final url = web.URL.createObjectURL(blob);
  final a = web.HTMLAnchorElement()
    ..href = url
    ..download = name
    ..style.display = 'none';
  web.document.body!.append(a);
  a.click();
  // 바로 치우면 브라우저가 파일 이름을 잃는다.
  Timer(const Duration(seconds: 5), () {
    a.remove();
    web.URL.revokeObjectURL(url);
  });
  return true;
}
