import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:nod_ui/nod_ui.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:url_launcher/url_launcher.dart';

import 'screens/support.dart' show siteUrl;
import 'track.dart';

/// 새 버전 안내: 앱 빌드 작업(.github/workflows/app-release.yml)이 스토어 테스트에 올린 뒤
/// noddot.app/app-latest.json 에 {"ios": 빌드 번호, "android": 빌드 번호}를 적는다.
/// 앱은 홈에 들어올 때 이 번호와 내 빌드 번호를 비교해, 낮으면 "새 버전이 나왔어요"를 한 번 띄운다
/// (같은 빌드로는 한 번만, 다음 새 빌드가 나오면 다시). 강제 업데이트는 서버 AIP_MIN_APP_VERSION (UpdateRequiredPage).
class UpdateCheck extends StatefulWidget {
  const UpdateCheck({super.key, required this.child});
  final Widget child;

  /// 시험용: 최신 번호 읽기·내 번호·스토어 열기를 바꾼다
  static Future<Map<String, dynamic>?> Function() fetchLatest = _fetch;
  static Future<int?> Function() myBuild = _myBuild;
  static Future<void> Function(Uri) openStore = (u) => launchUrl(u, mode: LaunchMode.externalApplication);
  static bool enabled = !kIsWeb;

  static const playUrl = 'https://play.google.com/store/apps/details?id=app.noddot.user';
  static const testFlightUrl = 'itms-beta://'; // TestFlight 앱 열기 (앱 스토어 출시 뒤엔 앱 스토어 주소로)
  static const _seenKey = 'update_seen_build';

  static Future<Map<String, dynamic>?> _fetch() async {
    try {
      final r = await http.get(Uri.parse('$siteUrl/app-latest.json')).timeout(const Duration(seconds: 4));
      if (r.statusCode != 200) return null;
      final v = jsonDecode(utf8.decode(r.bodyBytes));
      return v is Map<String, dynamic> ? v : null;
    } catch (_) {
      return null;
    }
  }

  static Future<int?> _myBuild() async => int.tryParse((await PackageInfo.fromPlatform()).buildNumber);

  /// 띄울 새 빌드 번호 (없으면 null)
  static Future<int?> newerBuild(TargetPlatform platform) async {
    final key = platform == TargetPlatform.iOS ? 'ios' : platform == TargetPlatform.android ? 'android' : null;
    if (key == null) return null;
    final latest = await fetchLatest();
    final want = latest?[key];
    final mine = await myBuild();
    if (want is! int || mine == null || mine >= want) return null;
    final prefs = await SharedPreferences.getInstance();
    if ((prefs.getInt(_seenKey) ?? 0) >= want) return null; // 이 빌드로는 이미 안내함
    return want;
  }

  @override
  State<UpdateCheck> createState() => _UpdateCheckState();
}

class _UpdateCheckState extends State<UpdateCheck> {
  @override
  void initState() {
    super.initState();
    if (UpdateCheck.enabled) WidgetsBinding.instance.addPostFrameCallback((_) => _check());
  }

  Future<void> _check() async {
    final platform = Theme.of(context).platform;
    final want = await UpdateCheck.newerBuild(platform);
    if (want == null || !mounted) return;
    (await SharedPreferences.getInstance()).setInt(UpdateCheck._seenKey, want);
    if (!mounted) return;
    track.event('update_notice', {'build': want});
    final ios = platform == TargetPlatform.iOS;
    final go = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        key: const Key('update-notice'),
        title: Text(tr('새 버전이 나왔어요')),
        content: Text(ios ? tr('TestFlight에서 업데이트를 눌러 주세요. 자동 업데이트를 켜 두면 다음부터는 알아서 받아요.') : tr('Play 스토어에서 업데이트를 눌러 주세요.')),
        actions: [
          TextButton(key: const Key('update-later'), onPressed: () => Navigator.pop(c, false), child: Text(tr('나중에'))),
          FilledButton(key: const Key('update-go'), onPressed: () => Navigator.pop(c, true), child: Text(tr('업데이트'))),
        ],
      ),
    );
    if (go == true) {
      track.event('update_go', {'build': want});
      await UpdateCheck.openStore(Uri.parse(ios ? UpdateCheck.testFlightUrl : UpdateCheck.playUrl));
    }
  }

  @override
  Widget build(BuildContext context) => widget.child;
}
