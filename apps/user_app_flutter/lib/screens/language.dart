import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';

import '../track.dart';

/// 언어: 휴대폰 언어 따르기 + 11개 언어. 이름은 그 나라 글자로, 아래에 지금 언어 이름.
/// 고르면 앱 전체가 바로 바뀌고, 휴대폰과 계정에 저장된다 (알림·메일도 이 언어로).
class LanguagePage extends StatelessWidget {
  const LanguagePage({super.key});

  Future<void> _pick(BuildContext context, String? code) async {
    track.event('language_set', {'lang': code ?? 'device'});
    await NodI18n.instance.pick(code);
  }

  @override
  Widget build(BuildContext context) {
    final i18n = NodI18n.instance;
    final mute = context.nod.mute;
    Widget row({required Key key, required String title, String? sub, required bool on, required VoidCallback onTap}) => InkWell(
          key: key,
          onTap: onTap,
          child: ConstrainedBox(
            constraints: const BoxConstraints(minHeight: 60),
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 10, 20, 10),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                    Text(title, style: const TextStyle(fontSize: 16, fontWeight: NodType.strong)),
                    if (sub != null) Text(sub, style: TextStyle(fontSize: 13, color: mute)),
                  ]),
                ),
                if (on) const Icon(Icons.check, color: NodColors.red, size: 22),
              ]),
            ),
          ),
        );
    return Scaffold(
      appBar: AppBar(title: Text(tr('언어'))),
      body: ListView(padding: const EdgeInsets.only(bottom: 32), children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 4, 24, 12),
          child: Text(tr('앱 화면과 알림·메일이 이 언어로 나와요. 약관은 한국어 원문이 기준이에요.'), style: TextStyle(fontSize: 14, color: mute)),
        ),
        row(
          key: const Key('lang-device'),
          title: tr('휴대폰 언어 따르기'),
          sub: nodLang(NodI18n.deviceCode()).native,
          on: i18n.chosen == null,
          onTap: () => _pick(context, null),
        ),
        const Divider(height: 1),
        for (final l in nodLangs)
          row(
            key: Key('lang-${l.code}'),
            title: l.native,
            sub: isKorean ? l.korean : null,
            on: i18n.chosen == l.code,
            onTap: () => _pick(context, l.code),
          ),
      ]),
    );
  }
}
