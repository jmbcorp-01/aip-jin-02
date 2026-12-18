import 'dart:convert';
import 'dart:ui' show PlatformDispatcher;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart' show rootBundle;
import 'package:flutter/widgets.dart';

/// 화면 글자 언어팩.
///
/// 코드에는 한국어 원문을 그대로 쓰고 `tr('원문')`으로 감싼다. 원문이 곧 열쇠다.
/// 번역은 앱의 `assets/i18n/<언어>.json` ({"원문": "번역"}) 에 있다.
/// 숫자·이름처럼 바뀌는 값은 `{0}`, `{1}` 자리로 넣는다: `tr('첫 {0}개 등록', [count])`.
/// 번역이 없으면 영어, 영어도 없으면 한국어 원문을 보여 준다.
///
/// 언어 정하기: 사용자가 고른 언어 → 휴대폰 언어(11개 안) → 영어.
class NodLang {
  const NodLang(this.code, this.native, this.korean);

  /// 언어 코드 (ko, en, zh, vi, th, ru, mn, ne, id, fil, ja)
  final String code;

  /// 그 나라 글자로 쓴 이름 (언어 고르기 목록)
  final String native;

  /// 한국어 이름 (운영팀이 알아보는 이름)
  final String korean;

  Locale get locale => switch (code) {
    'zh' => const Locale.fromSubtags(languageCode: 'zh', scriptCode: 'Hans'),
    _ => Locale(code),
  };
}

const nodLangs = <NodLang>[
  NodLang('ko', '한국어', '한국어'),
  NodLang('en', 'English', '영어'),
  NodLang('zh', '简体中文', '중국어 간체'),
  NodLang('vi', 'Tiếng Việt', '베트남어'),
  NodLang('th', 'ไทย', '태국어'),
  NodLang('ru', 'Русский', '러시아어'),
  NodLang('mn', 'Монгол', '몽골어'),
  NodLang('ne', 'नेपाली', '네팔어'),
  NodLang('id', 'Bahasa Indonesia', '인도네시아어'),
  NodLang('fil', 'Filipino', '필리핀어'),
  NodLang('ja', '日本語', '일본어'),
];

NodLang nodLang(String code) => nodLangs.firstWhere((l) => l.code == code, orElse: () => nodLangs.first);

class NodI18n extends ChangeNotifier {
  NodI18n._();

  static final instance = NodI18n._();

  /// 지금 화면 언어
  String code = 'ko';

  /// 사용자가 직접 고른 언어. null 이면 휴대폰 언어를 따른다.
  String? chosen;

  /// 번역 파일 위치 (앱마다 assets/i18n)
  String assetDir = 'assets/i18n';

  final Map<String, Map<String, String>> _tables = {};

  NodLang get lang => nodLang(code);

  /// 휴대폰 언어 가운데 지원하는 첫 언어. 없으면 영어.
  static String deviceCode([List<Locale>? locales]) {
    for (final l in locales ?? PlatformDispatcher.instance.locales) {
      final c = switch (l.languageCode) {
        'tl' => 'fil',
        'nb' || 'no' => 'en',
        final x => x,
      };
      if (nodLangs.any((n) => n.code == c)) return c;
    }
    return 'en';
  }

  /// 언어를 정하고 그 번역 파일을 읽는다. [pick]이 null 이면 휴대폰 언어.
  Future<void> use(String? pick, {List<Locale>? deviceLocales}) async {
    chosen = (pick != null && nodLangs.any((n) => n.code == pick)) ? pick : null;
    final next = chosen ?? deviceCode(deviceLocales);
    await _load(next);
    if (next != 'en') await _load('en');
    code = next;
    notifyListeners();
  }

  /// 고른 언어를 저장하는 곳 (앱이 정한다: 휴대폰 저장소, 서버 계정)
  Future<void> Function(String? code)? saver;

  /// 사용자가 언어를 고름 (null = 휴대폰 언어 따르기). 화면이 바로 바뀌고 [saver]로 저장한다.
  Future<void> pick(String? code) async {
    await use(code);
    await saver?.call(chosen);
  }

  /// 시험용: 번역 표를 직접 넣는다.
  @visibleForTesting
  void debugSet(String lang, Map<String, String> table) {
    _tables[lang] = table;
    code = lang;
    notifyListeners();
  }

  Future<void> _load(String c) async {
    if (c == 'ko' || _tables.containsKey(c)) return;
    try {
      final raw = await rootBundle.loadString('$assetDir/$c.json');
      _tables[c] = (jsonDecode(raw) as Map).map((k, v) => MapEntry('$k', '$v'));
    } catch (_) {
      _tables[c] = const {};
    }
  }

  /// 원문 [ko]를 지금 언어로. [args]는 {0}, {1} 자리에 들어간다.
  String t(String ko, [List<Object?>? args]) {
    var s = code == 'ko' ? ko : (_tables[code]?[ko] ?? _tables['en']?[ko] ?? ko);
    if (args != null) {
      for (var i = 0; i < args.length; i++) {
        s = s.replaceAll('{$i}', '${args[i] ?? ''}');
      }
    }
    return s;
  }

  /// 번역이 빠진 원문 (시험·점검용)
  Iterable<String> missing(String lang, Iterable<String> sources) => sources.where((s) => !(_tables[lang]?.containsKey(s) ?? false));
}

/// 화면 글자 번역. 원문은 한국어. 자세한 규칙은 [NodI18n].
String tr(String ko, [List<Object?>? args]) => NodI18n.instance.t(ko, args);

/// 지금 언어가 한국어인지 (한국어 전용 줄바꿈 처리 등)
bool get isKorean => NodI18n.instance.code == 'ko';

String _group(num n, String sep) {
  final neg = n < 0;
  final s = n.abs().round().toString();
  final b = StringBuffer();
  for (var i = 0; i < s.length; i++) {
    if (i > 0 && (s.length - i) % 3 == 0) b.write(sep);
    b.write(s[i]);
  }
  return '${neg ? '-' : ''}$b';
}

/// 원화 금액 표시. 한국어 "12,500원", 그 밖은 ₩ 기호와 그 언어의 천 단위 구분
/// (베트남어 "12.500 ₩", 러시아어 "12 500 ₩", 인도네시아어 "₩12.500", 나머지 "₩12,500").
String formatWon(num n, {String? lang}) {
  switch (lang ?? NodI18n.instance.code) {
    case 'ko':
      return '${_group(n, ',')}원';
    case 'vi':
      return '${_group(n, '.')} ₩';
    case 'ru':
      return '${_group(n, '\u00A0')}\u00A0₩';
    case 'id':
      return '₩${_group(n, '.')}';
    default:
      return '₩${_group(n, ',')}';
  }
}

/// 큰 금액을 숫자와 단위로 나눠 그릴 때: (숫자, 단위, 단위가 앞인지).
/// 한국어 ("12,500", "원", false), 영어 ("12,500", "₩", true), 베트남어 ("12.500", "₩", false).
(String, String, bool) formatWonParts(num n, {String? lang}) {
  final l = lang ?? NodI18n.instance.code;
  return switch (l) {
    'ko' => (_group(n, ','), '원', false),
    'vi' => (_group(n, '.'), '₩', false),
    'ru' => (_group(n, '\u00A0'), '₩', false),
    'id' => (_group(n, '.'), '₩', true),
    _ => (_group(n, ','), '₩', true),
  };
}

const _moneySymbols = {
  'USD': r'$', 'CNY': '¥', 'VND': '₫', 'THB': '฿', 'RUB': '₽', 'MNT': '₮', 'NPR': 'रू', 'IDR': 'Rp', 'PHP': '₱', 'JPY': '¥', 'KRW': '₩',
};

/// 나라 통화 금액 (나라별 통화를 켰을 때). 천 단위 구분은 화면 언어를 따르고,
/// 동(₫)은 숫자 뒤, 나머지는 앞에 기호. 예: "$2.79", "221.500 ₫", "Rp45.500".
String formatMoney(num v, String currency, {int digits = 0, String? lang}) {
  if (currency == 'KRW') return formatWon(v, lang: lang);
  final l = lang ?? NodI18n.instance.code;
  final (sep, dot) = switch (l) {
    'vi' || 'id' => ('.', ','),
    'ru' => ('\u00A0', ','),
    _ => (',', '.'),
  };
  final neg = v < 0;
  final fixed = v.abs().toStringAsFixed(digits);
  final parts = fixed.split('.');
  final whole = _group(int.parse(parts[0]), sep);
  final n = '${neg ? '-' : ''}$whole${parts.length > 1 ? '$dot${parts[1]}' : ''}';
  final sym = _moneySymbols[currency] ?? currency;
  return currency == 'VND' || l == 'ru' ? '$n\u00A0$sym' : '$sym$n';
}
