/// 앱 사용 기록 (서버 aip_demo/analytics.py 의 허용 목록과 같은 이벤트만).
///
/// - 사람을 알아볼 수 있는 값은 보내지 않습니다: 회원 번호·전화번호·기기 고유번호·광고 ID·위치·사진·입력한 글자 없음.
///   서버가 로그인 토큰으로 가명 키를 붙이고, 로그인 전에는 앱을 켤 때마다 바뀌는 임시 번호(session)만 씁니다.
/// - 모아서 보냅니다: 20개가 차거나 15초마다, 앱이 뒤로 갈 때. 보내기에 실패하면 버립니다(최대 200개만 들고 있음).
/// - 서버 없이 도는 데모에서는 보내지 않고 [recent]에만 남깁니다 (데모 도구 화면에서 볼 수 있음).
library;

import 'dart:async';
import 'dart:math';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

typedef EventSink = Future<void> Function(Map<String, dynamic> body);

const appVersion = String.fromEnvironment('APP_VERSION', defaultValue: '1.0.0');

class Track {
  Track();

  /// 서버로 보내는 함수. 없으면(데모) 보내지 않는다.
  EventSink? sink;

  final List<Map<String, dynamic>> _queue = [];

  /// 최근 기록 (데모 도구 화면용). 이름과 속성만.
  final List<String> recent = [];

  final String session = 's_${List.generate(16, (_) => 'abcdefghijkmnpqrstuvwxyz23456789'[Random.secure().nextInt(32)]).join()}';
  final DateTime _started = DateTime.now();
  Timer? _timer;

  // 화면: 지금 보이는 화면 이름 쌓기와 들어온 시각
  final List<String> _screens = [];
  DateTime _screenAt = DateTime.now();

  Map<String, dynamic> get context {
    final view = PlatformDispatcher.instance.implicitView;
    final size = view == null ? Size.zero : view.physicalSize / view.devicePixelRatio;
    final loc = PlatformDispatcher.instance.locale;
    final os = kIsWeb
        ? 'web'
        : switch (defaultTargetPlatform) {
            TargetPlatform.iOS => 'ios',
            TargetPlatform.android => 'android',
            _ => 'other',
          };
    return {
      'os': os,
      'app_version': appVersion,
      'screen_w': size.width.round(),
      'screen_h': size.height.round(),
      'locale': loc.countryCode == null ? loc.languageCode : '${loc.languageCode}-${loc.countryCode}',
      'session': session,
    };
  }

  void event(String name, [Map<String, dynamic> props = const {}]) {
    _queue.add({'name': name, 'props': props});
    recent.insert(0, props.isEmpty ? name : '$name ${props.entries.map((e) => '${e.key}=${e.value}').join(' ')}');
    if (recent.length > 50) recent.removeLast();
    if (_queue.length > 200) _queue.removeRange(0, _queue.length - 200);
    if (_queue.length >= 20) flush();
    if (sink != null) _timer ??= Timer.periodic(const Duration(seconds: 15), (_) => flush());
  }

  Future<void> flush() async {
    final send = sink;
    if (_queue.isEmpty) return;
    if (send == null) {
      _queue.clear();
      return;
    }
    final batch = List<Map<String, dynamic>>.of(_queue.take(50));
    _queue.removeRange(0, batch.length);
    try {
      await send({'context': context, 'events': batch});
    } catch (_) {
      // 사용 기록은 덤이다: 실패하면 버린다
    }
  }

  int get _secondsOnScreen => DateTime.now().difference(_screenAt).inSeconds.clamp(0, 86400);

  void _view(String screen) {
    final prev = _screens.length > 1 ? _screens[_screens.length - 2] : null;
    event('screen_view', {
      'screen': screen,
      if (prev != null) 'prev_screen': prev,
      if (prev != null) 'prev_seconds': _secondsOnScreen,
    });
    _screenAt = DateTime.now();
  }

  /// 아래 탭: 맨 아래 화면을 바꾼다. 위에 다른 화면이 열려 있으면 기록만 바꾸고 보기는 세지 않는다.
  void setBase(String screen) {
    if (_screens.isNotEmpty && _screens.first == screen) return;
    if (_screens.isEmpty) {
      _screens.add(screen);
      event('screen_view', {'screen': screen});
      _screenAt = DateTime.now();
      return;
    }
    final prev = _screens.first;
    _screens[0] = screen;
    if (_screens.length == 1) {
      event('screen_view', {'screen': screen, 'prev_screen': prev, 'prev_seconds': _secondsOnScreen});
      _screenAt = DateTime.now();
    }
  }

  void pushScreen(String screen) {
    _screens.add(screen);
    _view(screen);
  }

  /// 화면을 닫으면 아래 화면을 다시 본 것으로 센다
  void popScreen(String screen) {
    final i = _screens.lastIndexOf(screen);
    if (i < 0) return;
    final wasTop = i == _screens.length - 1;
    final secs = _secondsOnScreen;
    _screens.removeAt(i);
    if (wasTop && _screens.isNotEmpty) {
      event('screen_view', {'screen': _screens.last, 'prev_screen': screen, 'prev_seconds': secs});
      _screenAt = DateTime.now();
    }
  }

  String get currentScreen => _screens.isEmpty ? 'other' : _screens.last;

  void appOpened() => event('app_open', {'cold': true});

  void appBackground() {
    event('app_background', {'session_seconds': DateTime.now().difference(_started).inSeconds.clamp(0, 86400)});
    flush();
  }

  /// 오류는 종류와 이름(예: FormatException)만. 메시지 글자는 개인정보가 섞일 수 있어 보내지 않는다.
  void error(String kind, Object e) {
    final type = e.runtimeType.toString().replaceAll(RegExp(r'[^A-Za-z_]'), '');
    event('app_error', {'kind': kind, 'screen': currentScreen, if (type.isNotEmpty) 'type': type.length > 60 ? type.substring(0, 60) : type});
  }
}

final track = Track();

/// 이 화면이 보이는 동안 사용 기록의 "지금 화면"이 된다.
class TrackScreen extends StatefulWidget {
  const TrackScreen(this.name, {super.key, required this.child});
  final String name;
  final Widget child;
  @override
  State<TrackScreen> createState() => _TrackScreenState();
}

class _TrackScreenState extends State<TrackScreen> {
  @override
  void initState() {
    super.initState();
    track.pushScreen(widget.name);
  }

  @override
  void dispose() {
    track.popScreen(widget.name);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
