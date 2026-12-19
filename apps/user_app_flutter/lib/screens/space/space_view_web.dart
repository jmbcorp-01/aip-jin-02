import 'dart:convert';
import 'dart:js_interop';
import 'dart:ui_web' as ui_web;

import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

import 'space_view.dart';

/// 웹 앱: iframe. 페이지는 parent.postMessage 로 말하고, 앱은 {type:'nod-load', data} 로 답한다.
Widget buildSpaceView({
  required Uri url,
  required SpaceMessage onMessage,
  required void Function(SpaceSend send) onReady,
  required VoidCallback onError,
}) =>
    _SpaceFrame(url: url, onMessage: onMessage, onReady: onReady, onError: onError);

int _seq = 0;

class _SpaceFrame extends StatefulWidget {
  const _SpaceFrame({required this.url, required this.onMessage, required this.onReady, required this.onError});
  final Uri url;
  final SpaceMessage onMessage;
  final void Function(SpaceSend send) onReady;
  final VoidCallback onError;

  @override
  State<_SpaceFrame> createState() => _SpaceFrameState();
}

class _SpaceFrameState extends State<_SpaceFrame> {
  late final String _type = 'nod-space-${_seq++}';
  late final web.HTMLIFrameElement _frame;
  late final JSFunction _listener;

  String get _origin => widget.url.origin;

  @override
  void initState() {
    super.initState();
    _frame = web.HTMLIFrameElement()
      ..src = widget.url.toString()
      ..style.border = '0'
      ..style.width = '100%'
      ..style.height = '100%'
      ..allow = 'fullscreen';
    _frame.onError.listen((_) => widget.onError());
    ui_web.platformViewRegistry.registerViewFactory(_type, (int _) => _frame);
    _listener = ((web.MessageEvent e) {
      // 우리 iframe 이 보낸 것만
      if (e.origin != _origin || e.source != _frame.contentWindow) return;
      final d = e.data;
      if (!d.isA<JSString>()) return;
      try {
        final v = jsonDecode((d as JSString).toDart);
        if (v is Map<String, dynamic>) widget.onMessage(v);
      } catch (_) {}
    }).toJS;
    web.window.addEventListener('message', _listener);
    widget.onReady((data) => _frame.contentWindow?.postMessage(jsonEncode({'type': 'nod-load', 'data': data}).toJS, _origin.toJS));
  }

  @override
  void dispose() {
    web.window.removeEventListener('message', _listener);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => HtmlElementView(viewType: _type);
}
