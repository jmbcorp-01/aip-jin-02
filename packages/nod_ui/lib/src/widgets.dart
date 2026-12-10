import 'package:flutter/material.dart';

import 'tokens.dart';

/// 상태 표시. 색 대신 글자와 테두리로 구분하고, 레드는 문제 상태에만.
enum NodTagTone { neutral, done, waiting, problem }

class NodTag extends StatelessWidget {
  const NodTag(this.text, {super.key, this.tone = NodTagTone.neutral});
  final String text;
  final NodTagTone tone;

  @override
  Widget build(BuildContext context) {
    final (bg, fg, border) = switch (tone) {
      NodTagTone.neutral => (NodColors.white, NodColors.gray600, NodColors.gray200),
      NodTagTone.done => (NodColors.white, NodColors.black, NodColors.black),
      NodTagTone.waiting => (NodColors.gray100, NodColors.black, NodColors.gray100),
      NodTagTone.problem => (NodColors.redTint, NodColors.red, NodColors.redTint),
    };
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: bg,
        border: Border.all(color: border),
        borderRadius: BorderRadius.circular(NodRadius.sm),
      ),
      child: Text(
        text,
        style: TextStyle(fontSize: NodType.caption, fontWeight: NodType.medium, color: fg, height: 1.4),
      ),
    );
  }
}
