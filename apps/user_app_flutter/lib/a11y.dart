import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/semantics.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// 내 정보 › 접근성 설정 (이 휴대폰에만 저장).
///
/// - 찍기 도움: 카메라로 찍기 어려운 사람이 앨범 사진으로 등록 (관제 검수 뒤 리워드, 하루 한도)
/// - 찍기 음성 안내: 화면낭독기(VoiceOver·TalkBack)를 쓸 때 찍은 결과를 소리로 읽어 줌
/// - 결과 오래 보여 주기: 알림·찍기 결과가 빨리 사라지지 않게 (nod_ui NodA11y.hold)
/// - 소개 영상 자동 재생: 끄면 소개를 글로 본다
class A11ySettings {
  A11ySettings._();

  static final assist = ValueNotifier<bool>(false);
  static final voice = ValueNotifier<bool>(true);
  static final introAuto = ValueNotifier<bool>(true);
  static ValueNotifier<bool> get hold => NodA11y.hold;

  static const _keys = {'assist': 'nod.a11y.assist', 'voice': 'nod.a11y.voice', 'hold': 'nod.a11y.hold', 'intro': 'nod.a11y.intro_auto'};

  static Map<String, ValueNotifier<bool>> get _all => {'assist': assist, 'voice': voice, 'hold': hold, 'intro': introAuto};

  static Future<void> load() async {
    final p = await SharedPreferences.getInstance();
    for (final e in _all.entries) {
      final v = p.getBool(_keys[e.key]!);
      if (v != null) e.value.value = v;
    }
  }

  static Future<void> set(ValueNotifier<bool> which, bool v) async {
    which.value = v;
    final key = _all.entries.firstWhere((e) => identical(e.value, which)).key;
    await (await SharedPreferences.getInstance()).setBool(_keys[key]!, v);
  }

  /// 시험에서 되돌림
  @visibleForTesting
  static void reset() {
    assist.value = false;
    voice.value = true;
    hold.value = false;
    introAuto.value = true;
  }
}

/// 화면낭독기에게 한 문장을 읽어 달라고 한다 (화면낭독기를 안 쓰면 아무 소리도 나지 않는다).
/// "찍기 음성 안내"를 끄면 읽지 않는다.
void speak(BuildContext context, String message) {
  if (!A11ySettings.voice.value) return;
  spoken.add(message);
  if (spoken.length > 20) spoken.removeAt(0);
  // ignore: deprecated_member_use
  SemanticsService.announce(message, Directionality.maybeOf(context) ?? TextDirection.ltr);
}

/// 최근에 읽어 달라고 한 문장 (시험용)
@visibleForTesting
final spoken = <String>[];
