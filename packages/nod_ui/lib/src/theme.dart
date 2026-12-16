import 'package:flutter/material.dart';

import 'palette.dart';
import 'tokens.dart';

/// [NodDensity.app]: 사용자 앱(한 화면 한 동작, 큰 버튼).
/// [NodDensity.console]: 관제·판매자 콘솔(정보 밀도 높게, 작은 버튼, 표).
enum NodDensity { app, console }

ThemeData buildNodTheme({NodDensity density = NodDensity.app, Brightness brightness = Brightness.light}) {
  final dark = brightness == Brightness.dark;
  final app = density == NodDensity.app;
  final ink = dark ? NodColors.darkInk : NodColors.black;
  final surface = dark ? NodColors.darkSurface : NodColors.white;
  final line = dark ? NodColors.darkLine : NodColors.gray200;
  final strongLine = dark ? NodColors.darkLineStrong : const Color(0xFFC9C9C9);
  final mute = dark ? NodColors.darkInk2 : NodColors.gray600;
  final sunk = dark ? NodColors.darkSunk : NodColors.gray100;
  // 레드: 글자·점은 밤에 밝게, 결정 버튼 면은 낮과 같은 레드에 흰 글자.
  final red = dark ? NodColors.redOnDark : NodColors.red;
  final palette = NodPalette.of(brightness);
  final btnRadius = BorderRadius.circular(app ? NodRadius.pill : NodRadius.sm);
  final OutlinedBorder btnShape = app ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: btnRadius);
  // 사용자 앱은 회색 바닥 위에 흰 패널을 얹는다. 콘솔은 그대로 흰 바탕.
  final floor = app ? (dark ? NodColors.darkPage : NodColors.gray100) : surface;
  final fieldRadius = BorderRadius.circular(app ? NodRadius.field : NodRadius.sm);
  const strong = TextStyle(fontWeight: NodType.strong);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: ink,
    onPrimary: surface,
    secondary: dark ? NodColors.gray200 : NodColors.gray800,
    onSecondary: surface,
    tertiary: NodColors.red,
    onTertiary: NodColors.white,
    error: red,
    onError: NodColors.white,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: mute,
    surfaceContainerLowest: surface,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: sunk,
    surfaceContainerHighest: sunk,
    secondaryContainer: sunk,
    onSecondaryContainer: ink,
    primaryContainer: sunk,
    onPrimaryContainer: ink,
    errorContainer: dark ? NodColors.darkRedTint : NodColors.redTint,
    onErrorContainer: red,
    outline: line,
    outlineVariant: line,
    inverseSurface: ink,
    onInverseSurface: surface,
    shadow: Colors.transparent,
    surfaceTint: Colors.transparent,
  );

  final text = TextTheme(
    displaySmall: TextStyle(fontSize: 40, fontWeight: NodType.strong, height: 1.15, letterSpacing: -1.4, color: ink, fontFeatures: NodType.tabular),
    headlineMedium: TextStyle(fontSize: NodType.display, fontWeight: NodType.strong, height: 1.3, letterSpacing: app ? -0.7 : 0, color: ink),
    headlineSmall: TextStyle(fontSize: 24, fontWeight: NodType.strong, height: 1.3, color: ink),
    titleLarge: TextStyle(fontSize: NodType.title, fontWeight: NodType.strong, color: ink),
    titleMedium: TextStyle(fontSize: app ? 18 : NodType.heading, fontWeight: NodType.strong, color: ink),
    titleSmall: TextStyle(fontSize: 14, fontWeight: NodType.strong, color: ink),
    bodyLarge: TextStyle(fontSize: app ? 17 : NodType.body, height: 1.5, color: ink),
    bodyMedium: TextStyle(fontSize: app ? NodType.body : 14, height: 1.5, color: ink),
    bodySmall: TextStyle(fontSize: NodType.bodySmall, height: 1.45, color: mute),
    labelLarge: const TextStyle(fontSize: 15, fontWeight: NodType.strong),
    labelMedium: const TextStyle(fontSize: 13, fontWeight: NodType.medium),
    labelSmall: const TextStyle(fontSize: NodType.caption, fontWeight: NodType.medium),
  );

  final btnSize = app ? const Size.fromHeight(56) : const Size(64, 40);
  final btnText = TextStyle(fontSize: app ? 17 : 14, fontWeight: NodType.strong);

  return ThemeData(
    useMaterial3: true,
    brightness: brightness,
    extensions: [palette],
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: floor,
    canvasColor: surface,
    dividerColor: line,
    splashFactory: NoSplash.splashFactory,
    visualDensity: app ? VisualDensity.standard : VisualDensity.compact,
    appBarTheme: AppBarTheme(
      backgroundColor: floor,
      foregroundColor: ink,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: TextStyle(fontSize: app ? 17 : NodType.title, fontWeight: NodType.strong, color: ink),
      shape: app ? null : Border(bottom: BorderSide(color: line)),
    ),
    cardTheme: CardThemeData(
      color: surface,
      elevation: 0,
      margin: EdgeInsets.zero,
      shape: app
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.panel))
          : RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: line)),
    ),
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: ink,
        foregroundColor: surface,
        disabledBackgroundColor: line,
        disabledForegroundColor: mute,
        minimumSize: btnSize,
        shape: btnShape,
        textStyle: btnText,
        elevation: 0,
      ),
    ),
    elevatedButtonTheme: ElevatedButtonThemeData(
      style: ElevatedButton.styleFrom(minimumSize: btnSize, shape: btnShape, textStyle: btnText, elevation: 0),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: ink,
        minimumSize: btnSize,
        shape: btnShape,
        side: BorderSide(color: strongLine),
        textStyle: btnText.copyWith(fontWeight: NodType.medium),
      ),
    ),
    textButtonTheme: TextButtonThemeData(
      style: TextButton.styleFrom(
        foregroundColor: ink,
        minimumSize: app ? const Size.fromHeight(48) : const Size(48, 36),
        shape: btnShape,
        textStyle: TextStyle(fontSize: app ? 16 : 14, fontWeight: NodType.medium),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(
      style: IconButton.styleFrom(foregroundColor: ink, shape: btnShape),
    ),
    inputDecorationTheme: InputDecorationTheme(
      isDense: !app,
      filled: app,
      fillColor: surface,
      contentPadding: app
          ? const EdgeInsets.symmetric(horizontal: 16, vertical: 18)
          : const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: strongLine),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: ink, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: fieldRadius,
        borderSide: BorderSide(color: red),
      ),
      labelStyle: TextStyle(color: mute),
      hintStyle: TextStyle(color: dark ? NodColors.darkMute : NodColors.gray400),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: ink,
      secondarySelectedColor: ink,
      checkmarkColor: surface,
      side: BorderSide(color: line),
      shape: app ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
      // 고른 칩은 검정 바탕이라 글자를 흰색으로 (FilterChip은 이 색을 상태별로 읽는다)
      labelStyle: TextStyle(
          fontSize: 13,
          fontWeight: NodType.medium,
          color: WidgetStateColor.resolveWith((s) => s.contains(WidgetState.selected) ? surface : ink)),
      secondaryLabelStyle: TextStyle(fontSize: 13, fontWeight: NodType.medium, color: surface),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: sunk,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
      selectedIconTheme: IconThemeData(color: ink),
      unselectedIconTheme: IconThemeData(color: mute),
      selectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: NodType.strong, color: ink),
      unselectedLabelTextStyle: TextStyle(fontSize: 12, color: mute),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: app ? floor : sunk,
      indicatorShape: app ? const StadiumBorder() : RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
      elevation: 0,
      labelTextStyle: WidgetStateProperty.resolveWith(
        (s) => TextStyle(
          fontSize: 12,
          fontWeight: s.contains(WidgetState.selected) ? NodType.strong : NodType.regular,
          color: s.contains(WidgetState.selected) ? ink : mute,
        ),
      ),
    ),
    tabBarTheme: TabBarThemeData(
      labelColor: ink,
      unselectedLabelColor: mute,
      indicatorColor: ink,
      dividerColor: line,
      labelStyle: strong.copyWith(fontSize: 14),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: surface,
      elevation: 0,
      shape: app
          ? RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.panel))
          : RoundedRectangleBorder(borderRadius: BorderRadius.zero, side: BorderSide(color: line)),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: NodType.strong, color: ink),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: surface, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(app ? 16 : NodRadius.sm)),
      behavior: SnackBarBehavior.floating,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? surface : mute),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? ink : line),
      trackOutlineColor: WidgetStateProperty.all(Colors.transparent),
    ),
    checkboxTheme: CheckboxThemeData(
      fillColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? ink : Colors.transparent),
      checkColor: WidgetStateProperty.all(surface),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: ink, linearTrackColor: line),
    listTileTheme: ListTileThemeData(iconColor: ink, textColor: ink),
    dataTableTheme: DataTableThemeData(
      headingTextStyle: TextStyle(fontSize: 12, fontWeight: NodType.strong, color: mute),
      dataTextStyle: TextStyle(fontSize: 13, color: ink),
      dividerThickness: 1,
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(color: ink, borderRadius: BorderRadius.circular(NodRadius.sm)),
      textStyle: TextStyle(color: surface, fontSize: 12),
    ),
  );
}

/// 결제·승인처럼 되돌리기 어려운 '결정' 버튼. 화면에 하나만 둔다.
ButtonStyle nodDecisionButtonStyle(BuildContext context) =>
    FilledButton.styleFrom(backgroundColor: Theme.of(context).colorScheme.tertiary, foregroundColor: NodColors.white);
