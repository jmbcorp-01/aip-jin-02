import 'package:flutter/animation.dart';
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
  static const darkMute = Color(0xFF8A8A8A); // 흐린 글자 (어두운 바탕 4.9:1, 접근성 기준 4.5:1 이상)
  static const darkLine = Color(0xFF2A2A2A); // 선
  static const darkLineStrong = Color(0xFF3A3A3A); // 입력칸 테두리
  static const darkRedTint = Color(0xFF2A1515); // 오류·주의 바탕
  static const sidebar = Color(0xFF0A0A0A); // 콘솔 사이드바(낮)
  static const darkSidebar = Color(0xFF070707); // 콘솔 사이드바(밤)
}

/// 회색 10단계 (2026-12-18 사용자 앱 고도화). 숫자가 클수록 진하다.
/// 사용자 앱의 새 부품은 이 단계만 쓴다. 위 이름(gray100 등)은 콘솔과 예전 화면용으로 그대로 둔다.
abstract final class NodGray {
  static const g50 = Color(0xFFF6F6F7); // 앱 바닥
  static const g100 = Color(0xFFEEEEF0); // 들어간 면, 보조 버튼
  static const g200 = Color(0xFFE2E2E5); // 선, 비활성 버튼
  static const g300 = Color(0xFFCACACE); // 손잡이, 진한 선
  static const g400 = Color(0xFF9E9EA4); // 꺼진 아이콘
  static const g500 = Color(0xFF7C7C82); // 보조 글자 (흰 바탕 4.2:1, 큰 글자·설명에만)
  static const g600 = Color(0xFF5E5E64); // 설명 글자
  static const g700 = Color(0xFF44444A);
  static const g800 = Color(0xFF2B2B30); // 토스트 바탕
  static const g900 = Color(0xFF141416);
}

/// 움직임. 짧게, 끝에서 부드럽게 멈춘다. 기기에서 '동작 줄이기'를 켜면 바로 끝난 모습.
abstract final class NodMotion {
  static const press = Duration(milliseconds: 100); // 누를 때 작아짐
  static const quick = Duration(milliseconds: 200);
  static const page = Duration(milliseconds: 280); // 화면 넘김, 토스트
  static const count = Duration(milliseconds: 600); // 숫자 굴러감
  static const pressScale = 0.97;
  static const ease = Cubic(0.2, 0.8, 0.2, 1); // 끝에서 부드럽게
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
  static const pill = 999.0; // 선택 칩
  static const button = 16.0; // 사용자 앱 큰 버튼 (2026-12-18)
  static const smallButton = 10.0; // 사용자 앱 작은 버튼(찍기·보기)
  static const chip = 8.0; // 사용자 앱 작은 표시(비서·새 것)
  static const card = 20.0; // 사용자 앱 카드
  static const sheet = 28.0; // 아래에서 올라오는 창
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

/// 글자. Pretendard를 앱에 넣어 기종마다 같은 글자로 보인다 (2026-12-18, 그 전엔 기기 글꼴).
/// 굵기는 400·500·600·700. 로고만 예외(윤곽선 그림).
abstract final class NodType {
  static const family = 'packages/nod_ui/Pretendard';

  /// Pretendard에 없는 글자(한자·태국어·네팔어 등)를 그릴 글꼴. 휴대폰·브라우저는 시스템 글꼴로 알아서 채우므로
  /// 보통은 비워 두고, 시스템 글꼴이 없는 곳(화면 캡처 시험)에서만 정한다.
  static List<String>? fallback;
  static const bold = FontWeight.w700;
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
