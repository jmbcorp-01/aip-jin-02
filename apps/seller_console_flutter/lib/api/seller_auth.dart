/// 판매자 스스로 가입·로그인 (spec/v0.2/seller.md "가입과 로그인", 서버 aip_demo/seller_signup.py).
///
/// 비밀번호는 없습니다. 업무용 메일로 받은 링크(30분, 한 번) → 처음이면 사업자 정보 → 인증 앱 연결,
/// 이미 가입했으면 인증 앱 6자리(또는 복구 코드)로 들어갑니다. 결과는 세션 토큰(nod_ss_…, 12시간).
library;

import 'dart:convert';
import 'package:nod_ui/nod_ui.dart' show tr;

import 'package:http/http.dart' as http;

import 'seller_api.dart';

class SellerAuth {
  SellerAuth(this.rpc, {http.Client? client}) : _client = client ?? http.Client();

  /// 판매자 RPC 주소 (…/seller/rpc). 가입 주소는 같은 서버의 /auth/seller/*.
  final Uri rpc;
  final http.Client _client;

  Future<Json> _post(String path, Json body) async {
    final http.Response res;
    try {
      res = await _client.post(
        rpc.replace(path: '/auth/seller/$path', query: null),
        headers: {'content-type': 'application/json'},
        body: jsonEncode(body),
      );
    } catch (_) {
      throw RpcError('NETWORK', tr('서버에 연결할 수 없습니다. 잠시 뒤 다시 시도해 주세요.'), retryable: true);
    }
    Json out;
    try {
      out = jsonDecode(utf8.decode(res.bodyBytes)) as Json;
    } catch (_) {
      throw RpcError('INTERNAL', tr('서버 응답을 읽지 못했습니다.'));
    }
    final err = out['error'];
    if (res.statusCode != 200 || err != null) {
      final e = err is Json ? err : const <String, dynamic>{};
      throw RpcError('${e['reason'] ?? 'INTERNAL'}', '${e['message'] ?? tr('처리하지 못했습니다.')}');
    }
    return out;
  }

  /// 제안 링크 요약: 회사, 등록 가구 수, 제품별 가구 수. 개인 정보는 없다.
  Future<Json> invite(String token) => _post('invite', {'invite': token});

  /// 메일 링크 보내기. 가입이든 로그인이든 같은 답. 메일이 설정 안 된 데모 서버는 dev_link를 돌려준다.
  Future<Json> start(String email, {String? invite}) => _post('start', {'email': email, 'invite': ?invite});

  /// 메일 링크를 연 뒤: {stage: business|otp, ticket, email, invite?}
  Future<Json> verify(String mailToken) => _post('verify', {'token': mailToken});

  /// 사업자 정보 → {ticket, totp_secret, otpauth_uri, nts}
  Future<Json> business(String ticket, Json info) => _post('business', {...info, 'ticket': ticket});

  /// 인증 앱 6자리(가입 마무리·로그인) 또는 복구 코드 → {token, seller, recovery_codes?}
  Future<Json> otp(String ticket, String code) => _post('otp', {'ticket': ticket, 'code': code});
}
