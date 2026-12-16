import 'package:web/web.dart' as web;

const _url = 'nod_seller_url', _token = 'nod_seller_token';

({String url, String token})? loadSession() {
  final s = web.window.sessionStorage;
  final url = s.getItem(_url), token = s.getItem(_token);
  return url == null || token == null || token.isEmpty ? null : (url: url, token: token);
}

void saveSession(String url, String token) {
  web.window.sessionStorage
    ..setItem(_url, url)
    ..setItem(_token, token);
}

void clearSession() {
  web.window.sessionStorage
    ..removeItem(_url)
    ..removeItem(_token);
}
