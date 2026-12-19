import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:webview_flutter/webview_flutter.dart';

import 'space_view.dart';

/// 폰: WebView. 페이지는 NodApp.postMessage 로 말하고, 앱은 window.nodLoad(...) 로 답한다.
Widget buildSpaceView({
  required Uri url,
  required SpaceMessage onMessage,
  required void Function(SpaceSend send) onReady,
  required VoidCallback onError,
}) =>
    _SpaceWebView(url: url, onMessage: onMessage, onReady: onReady, onError: onError);

class _SpaceWebView extends StatefulWidget {
  const _SpaceWebView({required this.url, required this.onMessage, required this.onReady, required this.onError});
  final Uri url;
  final SpaceMessage onMessage;
  final void Function(SpaceSend send) onReady;
  final VoidCallback onError;

  @override
  State<_SpaceWebView> createState() => _SpaceWebViewState();
}

class _SpaceWebViewState extends State<_SpaceWebView> {
  late final WebViewController _c;

  @override
  void initState() {
    super.initState();
    _c = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..setBackgroundColor(const Color(0xFFF4F4F2))
      ..addJavaScriptChannel('NodApp', onMessageReceived: (m) {
        try {
          final v = jsonDecode(m.message);
          if (v is Map<String, dynamic>) widget.onMessage(v);
        } catch (_) {}
      })
      ..setNavigationDelegate(NavigationDelegate(
        // 공간 페이지 밖으로는 나가지 않는다
        onNavigationRequest: (r) {
          final u = Uri.tryParse(r.url);
          return u != null && u.host == widget.url.host && u.path.startsWith('/space')
              ? NavigationDecision.navigate
              : NavigationDecision.prevent;
        },
        onWebResourceError: (e) {
          if (e.isForMainFrame ?? true) widget.onError();
        },
      ))
      ..loadRequest(widget.url);
    widget.onReady((data) => _c.runJavaScript('window.nodLoad(${jsonEncode(data)})'));
  }

  @override
  Widget build(BuildContext context) => WebViewWidget(controller: _c);
}
