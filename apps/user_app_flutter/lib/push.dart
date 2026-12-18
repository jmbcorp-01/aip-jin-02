import 'dart:async';

import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';

import 'main.dart';
import 'screens/celebrate.dart';

/// 휴대폰 푸시 (Firebase Cloud Messaging). 서버는 notify.device.register로 받은 토큰에 보낸다 (aip_demo/notify.py).
///
/// Firebase 값은 빌드할 때 --dart-define으로 넣는다 (.github/workflows/app-release.yml이 GitHub 비밀에서 꺼냄).
/// 값이 없으면(웹, 테스트, Firebase 준비 전 빌드) 아무것도 하지 않고 "꺼짐"으로 둔다. 앱 안 알림함은 그대로 쓴다.
class Push {
  static const _projectId = String.fromEnvironment('FCM_PROJECT_ID');
  static const _senderId = String.fromEnvironment('FCM_SENDER_ID');
  static const _androidAppId = String.fromEnvironment('FCM_ANDROID_APP_ID');
  static const _androidApiKey = String.fromEnvironment('FCM_ANDROID_API_KEY');
  static const _iosAppId = String.fromEnvironment('FCM_IOS_APP_ID');
  static const _iosApiKey = String.fromEnvironment('FCM_IOS_API_KEY');

  /// 마지막 시도 결과: null(아직), 'on', 'denied'(사용자가 알림 거부), 'unavailable'(이 빌드엔 푸시 없음), 'error'
  static final state = ValueNotifier<String?>(null);
  static bool _started = false;

  static String? get _platform => kIsWeb
      ? null
      : switch (defaultTargetPlatform) {
          TargetPlatform.android => 'android',
          TargetPlatform.iOS => 'ios',
          _ => null,
        };

  static FirebaseOptions? get _options {
    final p = _platform;
    if (p == null || _projectId.isEmpty || _senderId.isEmpty) return null;
    final (appId, apiKey) = p == 'ios' ? (_iosAppId, _iosApiKey) : (_androidAppId, _androidApiKey);
    if (appId.isEmpty || apiKey.isEmpty) return null;
    return FirebaseOptions(
      apiKey: apiKey,
      appId: appId,
      messagingSenderId: _senderId,
      projectId: _projectId,
      iosBundleId: p == 'ios' ? 'app.noddot.user' : null,
    );
  }

  static bool get available => _options != null;

  /// 로그인한 뒤 한 번 부른다 (홈). 알림 허용을 묻고, 토큰을 서버에 등록한다. 실패해도 앱은 그대로.
  static Future<void> start({bool force = false}) async {
    if (_started && !force) return;
    _started = true;
    final options = _options;
    if (options == null) {
      state.value = 'unavailable';
      return;
    }
    try {
      if (Firebase.apps.isEmpty) await Firebase.initializeApp(options: options);
      final m = FirebaseMessaging.instance;
      final s = await m.requestPermission();
      if (s.authorizationStatus == AuthorizationStatus.denied) {
        state.value = 'denied';
        return;
      }
      final token = await m.getToken();
      if (token == null) {
        state.value = 'error';
        return;
      }
      await gateway.deviceRegister(token: token, platform: _platform!);
      if (!force) {
        m.onTokenRefresh.listen((t) => gateway.deviceRegister(token: t, platform: _platform!).catchError((_) => <String, dynamic>{}));
        // 앱을 보고 있을 때 온 알림: 알림함 숫자를 새로 그린다
        FirebaseMessaging.onMessage.listen((_) => gateway.refresh());
        // 알림을 눌러 앱으로 들어옴: 승인 축하가 있으면 보여 준다 (꺼진 상태에서 눌렀으면 홈이 처음 뜰 때 확인)
        FirebaseMessaging.onMessageOpenedApp.listen((_) => ApprovalCelebrate.recheck.value++);
      }
      state.value = 'on';
    } catch (e) {
      debugPrint('push: $e');
      state.value = 'error';
    }
  }
}
