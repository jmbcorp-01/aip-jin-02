import 'package:flutter/material.dart';

import 'tokens.dart';

/// [NodDensity.app]: 사용자 앱(한 화면 한 동작, 큰 버튼).
/// [NodDensity.console]: 관제·판매자 콘솔(정보 밀도 높게, 작은 버튼, 표).
enum NodDensity { app, console }

ThemeData buildNodTheme({NodDensity density = NodDensity.app, Brightness brightness = Brightness.light}) {
  final dark = brightness == Brightness.dark;
  final app = density == NodDensity.app;
  final ink = dark ? NodColors.white : NodColors.black;
  final surface = dark ? NodColors.darkSurface : NodColors.white;
  final line = dark ? NodColors.darkLine : NodColors.gray200;
  final mute = dark ? NodColors.gray400 : NodColors.gray600;
  final red = dark ? NodColors.redOnDark : NodColors.red;
  final btnRadius = BorderRadius.circular(app ? NodRadius.md : NodRadius.sm);
  final btnShape = RoundedRectangleBorder(borderRadius: btnRadius);
  const strong = TextStyle(fontWeight: NodType.strong);

  final scheme = ColorScheme(
    brightness: brightness,
    primary: ink,
    onPrimary: surface,
    secondary: dark ? NodColors.gray200 : NodColors.gray800,
    onSecondary: surface,
    tertiary: red,
    onTertiary: NodColors.white,
    error: red,
    onError: NodColors.white,
    surface: surface,
    onSurface: ink,
    onSurfaceVariant: mute,
    surfaceContainerLowest: surface,
    surfaceContainerLow: surface,
    surfaceContainer: surface,
    surfaceContainerHigh: dark ? const Color(0xFF1A1A1A) : NodColors.gray100,
    surfaceContainerHighest: dark ? const Color(0xFF222222) : NodColors.gray100,
    secondaryContainer: dark ? const Color(0xFF222222) : NodColors.gray100,
    onSecondaryContainer: ink,
    primaryContainer: dark ? const Color(0xFF222222) : NodColors.gray100,
    onPrimaryContainer: ink,
    errorContainer: dark ? const Color(0xFF3A1214) : NodColors.redTint,
    onErrorContainer: red,
    outline: line,
    outlineVariant: line,
    inverseSurface: ink,
    onInverseSurface: surface,
    shadow: Colors.transparent,
    surfaceTint: Colors.transparent,
  );

  final text = TextTheme(
    headlineMedium: TextStyle(fontSize: NodType.display, fontWeight: NodType.strong, height: 1.3, color: ink),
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
    colorScheme: scheme,
    textTheme: text,
    scaffoldBackgroundColor: surface,
    canvasColor: surface,
    dividerColor: line,
    splashFactory: NoSplash.splashFactory,
    visualDensity: app ? VisualDensity.standard : VisualDensity.compact,
    appBarTheme: AppBarTheme(
      backgroundColor: surface,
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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: line),
      ),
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
        side: BorderSide(color: dark ? NodColors.gray600 : const Color(0xFFC9C9C9)),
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
      filled: false,
      contentPadding: app ? const EdgeInsets.symmetric(horizontal: 16, vertical: 18) : const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      border: OutlineInputBorder(
        borderRadius: BorderRadius.circular(NodRadius.sm),
        borderSide: BorderSide(color: line),
      ),
      enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(NodRadius.sm),
        borderSide: BorderSide(color: dark ? NodColors.gray600 : const Color(0xFFC9C9C9)),
      ),
      focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(NodRadius.sm),
        borderSide: BorderSide(color: ink, width: 1.5),
      ),
      errorBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(NodRadius.sm),
        borderSide: BorderSide(color: red),
      ),
      labelStyle: TextStyle(color: mute),
      hintStyle: TextStyle(color: dark ? NodColors.gray600 : NodColors.gray400),
    ),
    chipTheme: ChipThemeData(
      backgroundColor: surface,
      selectedColor: ink,
      secondarySelectedColor: ink,
      checkmarkColor: surface,
      side: BorderSide(color: line),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
      labelStyle: TextStyle(fontSize: 13, fontWeight: NodType.medium, color: ink),
      secondaryLabelStyle: TextStyle(fontSize: 13, fontWeight: NodType.medium, color: surface),
    ),
    navigationRailTheme: NavigationRailThemeData(
      backgroundColor: surface,
      indicatorColor: dark ? const Color(0xFF222222) : NodColors.gray100,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
      selectedIconTheme: IconThemeData(color: ink),
      unselectedIconTheme: IconThemeData(color: mute),
      selectedLabelTextStyle: TextStyle(fontSize: 12, fontWeight: NodType.strong, color: ink),
      unselectedLabelTextStyle: TextStyle(fontSize: 12, color: mute),
    ),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: surface,
      indicatorColor: dark ? const Color(0xFF222222) : NodColors.gray100,
      indicatorShape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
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
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.zero,
        side: BorderSide(color: line),
      ),
      titleTextStyle: TextStyle(fontSize: 18, fontWeight: NodType.strong, color: ink),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: ink,
      contentTextStyle: TextStyle(color: surface, fontSize: 14),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(NodRadius.sm)),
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
