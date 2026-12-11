import 'package:flutter/painting.dart';

/// 색. 화면의 대부분은 흑백과 그레이, 레드는 '결정' 한 곳에만.
/// 값은 docs/brand/tokens.json과 같아야 한다(test/tokens_test.dart가 확인).
abstract final class NodColors {
  static const black = Color(0xFF0A0A0A); // 글자, 기본 버튼
  static const gray800 = Color(0xFF3A3A3A); // 본문
  static const gray600 = Color(0xFF5C5C5C); // 보조 글자 (흰 바탕 대비 6.7:1)
  static const gray400 = Color(0xFF9A9A9A); // 비활성, 자리 표시 글자에만
  static const gray200 = Color(0xFFE3E3E3); // 선
  static const gray100 = Color(0xFFF2F2F2); // 면 (강조 바탕, 선택된 행)
  static const white = Color(0xFFFFFFFF);
  static const red = Color(0xFFD7191F); // 승인·결제 버튼, 오류, 로고 점 (흰 바탕 대비 5.2:1)
  static const redOnDark = Color(0xFFFF3B3B); // 검정 바탕 위 레드
  static const redTint = Color(0xFFFDF0F0); // 오류·주의 바탕

  // 밤(다크 모드). 순검정·순백 대신 짙은 회색과 밝은 회색으로 눈부심을 줄인다.
  static const darkPage = Color(0xFF0B0B0B); // 콘솔 바닥
  static const darkSurface = Color(0xFF151515); // 바탕
  static const darkSunk = Color(0xFF1B1B1B); // 들어간 면, 선택된 행
  static const darkInk = Color(0xFFEDEDED); // 글자, 기본 버튼(반전)
  static const darkInk2 = Color(0xFFA8A8A8); // 보조 글자
  static const darkMute = Color(0xFF7A7A7A); // 흐린 글자
  static const darkLine = Color(0xFF2A2A2A); // 선
  static const darkLineStrong = Color(0xFF3A3A3A); // 입력칸 테두리
  static const darkRedTint = Color(0xFF2A1515); // 오류·주의 바탕
  static const sidebar = Color(0xFF0A0A0A); // 콘솔 사이드바(낮)
  static const darkSidebar = Color(0xFF070707); // 콘솔 사이드바(밤)
}

/// 모서리. 둥근 카드 대신 거의 직각.
abstract final class NodRadius {
  static const none = 0.0; // 카드, 표, 구역
  static const sm = 2.0; // 입력칸, 콘솔 버튼, 상태 표시
  static const md = 4.0; // (예전 사용자 앱 버튼)

  // 사용자 앱(2026-12 스타일 가이드): 회색 바닥 위 흰 패널, 알약 버튼.
  static const field = 12.0; // 입력칸
  static const inner = 20.0; // 패널 안의 칸
  static const panel = 24.0; // 흰 패널
  static const pill = 999.0; // 버튼, 선택 칩
}

/// 간격. 4의 배수만 쓴다.
abstract final class NodSpace {
  static const xs = 4.0;
  static const sm = 8.0;
  static const md = 12.0;
  static const lg = 16.0;
  static const xl = 24.0;
  static const xxl = 32.0;
}

/// 글자. 웹폰트를 받지 않고 기기 기본 글꼴(Apple SD Gothic Neo, 맑은 고딕, Roboto 등)을 쓴다.
/// 굵기는 400·500·600 세 가지만. 로고만 예외(윤곽선 그림).
abstract final class NodType {
  static const regular = FontWeight.w400;
  static const medium = FontWeight.w500;
  static const strong = FontWeight.w600;

  static const display = 28.0; // 사용자 앱 단계 제목
  static const title = 20.0; // 콘솔 화면 제목
  static const heading = 16.0; // 구역 제목
  static const body = 15.0;
  static const bodySmall = 13.0; // 콘솔 표, 보조
  static const caption = 12.0;

  /// 숫자 칸을 세로로 맞추는 고정폭 숫자
  static const tabular = [FontFeature.tabularFigures()];
}
