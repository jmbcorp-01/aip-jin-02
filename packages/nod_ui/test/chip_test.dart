import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:nod_ui/nod_ui.dart';

void main() {
  for (final b in Brightness.values) {
    testWidgets('고른 FilterChip 글자는 바탕과 다른 색 ($b)', (t) async {
      final theme = buildNodTheme(brightness: b);
      await t.pumpWidget(MaterialApp(
        theme: theme,
        home: Scaffold(
          body: Row(children: [
            FilterChip(label: const Text('생활용품'), selected: true, onSelected: (_) {}),
            FilterChip(label: const Text('뷰티'), selected: false, onSelected: (_) {}),
          ]),
        ),
      ));
      Color colorOf(String s) {
        final p = t.renderObject<RenderParagraph>(find.descendant(of: find.text(s), matching: find.byType(RichText)));
        return p.text.style!.color!;
      }
      expect(colorOf('생활용품'), isNot(theme.chipTheme.selectedColor));
      expect(colorOf('뷰티'), isNot(theme.chipTheme.backgroundColor));
    });
  }
}
