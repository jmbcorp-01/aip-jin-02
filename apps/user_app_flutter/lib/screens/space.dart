import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:nod_ui/nod_ui.dart';

import '../api/aip_api.dart';
import '../main.dart';
import '../track.dart';
import '../ui/kit.dart';
import 'home.dart';
import 'reorder.dart';
import 'space/space_view.dart';
import 'space/space_view_io.dart' if (dart.library.js_interop) 'space/space_view_web.dart' as platform;
import 'support.dart' show siteUrl;

/// 3D 공간 페이지 주소. 시험 서버로 바꿀 때: --dart-define=AIP_SPACE_URL=http://127.0.0.1:8899/space/
const _spaceUrl = String.fromEnvironment('AIP_SPACE_URL', defaultValue: '$siteUrl/space/');

/// 재구매 제품을 '우리 집'(또는 사무실) 3D 미니어처에 놓고 보는 화면.
/// 페이지는 서버(noddot.app/space)에 있고 누를 때만 연다: 앱 크기·속도엔 영향이 없다.
/// 방 파일은 한 번 받으면 하루 동안 캐시, 저사양·움직임 줄이기는 페이지가 고정 각도로, 큰 글자는 목록으로 연다.
class SpacePage extends StatefulWidget {
  const SpacePage({super.key});

  /// 테스트에서 WebView 대신 쓰는 칸
  static SpaceViewBuilder? viewOverride;

  static Future<void> open(BuildContext context) {
    track.event('space_open');
    return Navigator.of(context).push(MaterialPageRoute(builder: (_) => const SpacePage()));
  }

  /// 페이지로 넘길 데이터: 제품(이름·분류·남은 날), 저장된 공간, 분류→방 표
  static Json payload({required Json reorder, required Json space, bool bigText = false, DateTime? today}) => {
        'products': [
          for (final it in (reorder['items'] as List).cast<Json>())
            {
              'id': it['product_id'],
              'name': it['title'],
              'cat': it['category'] ?? '',
              'd': it['due_at'] is String ? daysLeft(it['due_at'] as String, today: today) : null,
            },
        ],
        'space': space['space'],
        'map': space['map'],
        'fallback': space['fallback'],
        'bigText': bigText,
      };

  @override
  State<SpacePage> createState() => _SpacePageState();
}

class _SpacePageState extends State<SpacePage> {
  SpaceSend? _send;
  Json? _data;
  bool _ready = false;
  bool _failed = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final r = await Future.wait([gateway.reorderList(), gateway.spaceGet()]);
      if (!mounted) return;
      _data = SpacePage.payload(reorder: r[0], space: r[1], bigText: bigText(context));
      _push();
    } catch (e) {
      if (mounted) setState(() => _failed = true);
    }
  }

  /// 페이지가 준비됐고 데이터도 왔으면 넘긴다 (어느 쪽이 먼저 와도)
  void _push() {
    if (_ready && _data != null) _send?.call(_data!);
  }

  void _onMessage(Map<String, dynamic> m) {
    switch (m['type']) {
      case 'ready':
        _ready = true;
        _push();
      case 'save':
        final s = m['space'];
        if (s is Map<String, dynamic>) unawaited(gateway.spaceSet(s).catchError((Object _) => <String, dynamic>{}));
      case 'open':
        final id = m['product_id'];
        if (id is String) {
          Navigator.of(context).push(MaterialPageRoute(builder: (_) => ReorderDetailPage(productId: id)));
        }
      case 'back':
        Navigator.of(context).maybePop();
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_failed) {
      final nod = context.nod;
      return Scaffold(
        appBar: AppBar(),
        body: Padding(
          key: const Key('space-failed'),
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            Text(tr('우리 집을 못 불러왔어요'), style: Theme.of(context).textTheme.headlineMedium),
            const SizedBox(height: 8),
            Text(tr('인터넷 연결을 확인해 주세요. 목록으로는 지금 볼 수 있어요.'), style: TextStyle(fontSize: 15, color: nod.mute, height: 1.4)),
            const SizedBox(height: 24),
            FilledButton(
              onPressed: () {
                homeTab.value = 1;
                Navigator.of(context).popUntil((r) => r.isFirst);
              },
              child: Text(tr('목록으로 보기')),
            ),
            const SizedBox(height: 8),
            OutlinedButton(
              onPressed: () => setState(() {
                _failed = false;
                _ready = false;
                _load();
              }),
              child: Text(tr('다시 시도')),
            ),
          ]),
        ),
      );
    }
    final view = SpacePage.viewOverride ?? platform.buildSpaceView;
    // 3D 페이지는 늘 밝은 바탕이다: 위쪽 시계·배터리 줄도 같은 색 바탕에 어두운 글자로 맞춘다
    // (기기가 다크 모드면 흰 글자가 밝은 바탕 위에서 흐린 회색처럼 보이던 것)
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.dark.copyWith(
        statusBarColor: spacePageColor,
        statusBarIconBrightness: Brightness.dark, // 안드로이드
        statusBarBrightness: Brightness.light, // iOS
      ),
      child: Scaffold(
        backgroundColor: spacePageColor,
        body: SafeArea(
          bottom: false,
          child: view(
            url: Uri.parse(_spaceUrl).replace(queryParameters: {'app': '1', 'lang': NodI18n.instance.code}),
            onMessage: _onMessage,
            onReady: (send) => _send = send,
            onError: () {
              if (mounted) setState(() => _failed = true);
            },
          ),
        ),
      ),
    );
  }
}
