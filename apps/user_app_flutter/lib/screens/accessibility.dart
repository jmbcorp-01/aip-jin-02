import 'package:flutter/material.dart';
import 'package:nod_ui/nod_ui.dart';
import 'package:url_launcher/url_launcher.dart';

import '../a11y.dart';
import '../main.dart';
import '../ui/kit.dart';

/// 내 정보 › 접근성. 접근성과 관련된 설정을 한곳에 모은다 (이 휴대폰에만 저장).
class AccessibilityPage extends StatelessWidget {
  const AccessibilityPage({super.key});

  @override
  Widget build(BuildContext context) {
    final nod = context.nod;
    Widget sw(String k, ValueNotifier<bool> v, String title, String sub) => ValueListenableBuilder<bool>(
          valueListenable: v,
          builder: (context, on, _) => SwitchListTile(
            key: Key('a11y-$k'),
            contentPadding: const EdgeInsets.symmetric(horizontal: 16),
            title: Text(title, style: const TextStyle(fontSize: 16)),
            subtitle: Text(sub, style: TextStyle(fontSize: 13, color: nod.mute)),
            value: on,
            onChanged: (x) => A11ySettings.set(v, x),
          ),
        );
    final limit = gateway.assistDailyLimit;
    return Scaffold(
      appBar: AppBar(title: Text(tr('접근성'))),
      body: ListView(
        padding: const EdgeInsets.only(bottom: 24),
        children: [
          SectionTitle(tr('제품 찍기'), small: true),
          ListGroup(children: [
            sw('assist', A11ySettings.assist, tr('찍기 도움'),
                tr('카메라로 찍기 어려우면 앨범에서 사진을 골라 등록해요. 이 휴대폰 카메라로 {1}분 안에 찍은 사진만 돼요(가족이 찍어 줘도 돼요). 사람이 확인한 뒤 리워드가 들어와요. 하루 {0}장까지.', [limit, gateway.assistMaxAgeMinutes])),
            sw('voice', A11ySettings.voice, tr('찍기 음성 안내'), tr('화면낭독기를 켜면 찍은 결과를 소리로 읽어 줘요.')),
          ]),
          SectionTitle(tr('화면'), small: true),
          ListGroup(children: [
            sw('hold', A11ySettings.hold, tr('결과 오래 보여 주기'), tr('찍은 결과와 알림이 저절로 빨리 사라지지 않아요.')),
            sw('intro', A11ySettings.introAuto, tr('소개 영상 자동 재생'), tr('끄면 콕 소개를 글로 보여 줘요.')),
          ]),
          Padding(
            padding: const EdgeInsets.fromLTRB(24, 4, 24, 0),
            child: Text(
              tr('글자 크기·굵은 글씨·움직임 줄이기는 휴대폰 설정을 따라요. 도움이 필요하면 help@noddot.app으로 메일을 보내 주세요. 메일로도 등록을 도와 드려요.'),
              style: TextStyle(fontSize: 14, color: nod.mute, height: 1.5),
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Align(
              alignment: Alignment.centerLeft,
              child: TextButton(
                key: const Key('a11y-page'),
                style: TextButton.styleFrom(minimumSize: const Size(48, 48)),
                onPressed: () => launchUrl(Uri.parse('https://noddot.app/accessibility'), mode: LaunchMode.externalApplication),
                child: Text(tr('접근성 안내 보기')),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
