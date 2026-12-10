import 'package:flutter/material.dart';

import 'tokens.dart';

/// 화면에서 바로 쓰는 색 묶음. 낮·밤에 따라 값이 바뀐다.
/// 상수 대신 `context.nod.mute`처럼 쓴다. 값: docs/brand/tokens.json
@immutable
class NodPalette extends ThemeExtension<NodPalette> {
  const NodPalette({
    required this.ink,
    required this.mute,
    required this.faint,
    required this.fill,
    required this.line,
    required this.page,
    required this.red,
    required this.redTint,
    required this.sidebar,
    required this.dark,
  });

  final Color ink; // 글자
  final Color mute; // 보조 글자
  final Color faint; // 흐린 글자(비활성)
  final Color fill; // 들어간 면, 선택된 행
  final Color line; // 선
  final Color page; // 콘솔 바닥
  final Color red; // 레드 글자·점·오류 (결정 버튼 면은 colorScheme.tertiary)
  final Color redTint; // 오류·주의 바탕
  final Color sidebar; // 콘솔 사이드바(낮에도 검정)
  final bool dark;

  static const light = NodPalette(
    ink: NodColors.black,
    mute: NodColors.gray600,
    faint: NodColors.gray400,
    fill: NodColors.gray100,
    line: NodColors.gray200,
    page: NodColors.gray100,
    red: NodColors.red,
    redTint: NodColors.redTint,
    sidebar: NodColors.sidebar,
    dark: false,
  );

  static const night = NodPalette(
    ink: NodColors.darkInk,
    mute: NodColors.darkInk2,
    faint: NodColors.darkMute,
    fill: NodColors.darkSunk,
    line: NodColors.darkLine,
    page: NodColors.darkPage,
    red: NodColors.redOnDark,
    redTint: NodColors.darkRedTint,
    sidebar: NodColors.darkSidebar,
    dark: true,
  );

  static NodPalette of(Brightness b) => b == Brightness.dark ? night : light;

  @override
  NodPalette copyWith() => this;

  @override
  NodPalette lerp(NodPalette? other, double t) => t < 0.5 || other == null ? this : other;
}

extension NodContext on BuildContext {
  /// 지금 테마(낮·밤)의 색.
  NodPalette get nod => Theme.of(this).extension<NodPalette>() ?? NodPalette.light;
}
