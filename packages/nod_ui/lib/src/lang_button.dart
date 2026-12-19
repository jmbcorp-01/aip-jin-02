import 'package:flutter/material.dart';

import 'i18n.dart';

/// 언어 고르기 버튼: 지구 모양 + 지금 언어 이름. 누르면 11개 언어 목록.
/// 목록은 그 나라 글자로, 옆에 한국어 이름.
class NodLanguageButton extends StatelessWidget {
  const NodLanguageButton({super.key, this.showName = true});

  /// 지구 옆에 지금 언어 이름을 쓸지 (좁은 곳은 아이콘만)
  final bool showName;

  @override
  Widget build(BuildContext context) {
    final i18n = NodI18n.instance;
    return ListenableBuilder(
      listenable: i18n,
      builder: (context, _) => PopupMenuButton<String>(
        key: const Key('language-button'),
        tooltip: tr('언어'),
        onSelected: (v) => i18n.pick(v == 'device' ? null : v),
        itemBuilder: (context) => [
          CheckedPopupMenuItem(value: 'device', checked: i18n.chosen == null, child: Text(tr('기기 언어 따르기'))),
          const PopupMenuDivider(),
          for (final l in nodLangs)
            CheckedPopupMenuItem(
              value: l.code,
              checked: i18n.chosen == l.code,
              child: Text.rich(TextSpan(children: [
                TextSpan(text: l.native),
                TextSpan(text: '  ${l.korean}', style: TextStyle(fontSize: 12, color: Theme.of(context).colorScheme.onSurfaceVariant)),
              ])),
            ),
        ],
        // 누르는 곳은 48×48 이상 (접근성 지침: 손가락으로 누르기 쉬운 크기)
        child: ConstrainedBox(
          constraints: const BoxConstraints(minWidth: 48, minHeight: 48),
          child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const Icon(Icons.language, size: 20),
            if (showName) ...[const SizedBox(width: 6), Text(i18n.lang.native, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600))],
          ]),
          ),
        ),
      ),
    );
  }
}
