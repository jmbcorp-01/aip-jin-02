import 'package:web/web.dart' as web;

Map<String, String> pageQuery() => Uri.base.queryParameters;

/// 한 번 쓴 링크 토큰이 주소창·방문 기록에 남지 않게 지운다.
void clearPageQuery() {
  if (Uri.base.query.isEmpty) return;
  web.window.history.replaceState(null, '', Uri.base.replace(query: '').toString().replaceAll('?', ''));
}
