import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import 'ivory_palette.dart';

SystemUiOverlayStyle systemBars(ColorScheme colors) {
  final icons = colors.brightness == Brightness.dark
      ? Brightness.light
      : Brightness.dark;
  return SystemUiOverlayStyle(
    statusBarBrightness: colors.brightness,
    statusBarIconBrightness: icons,
    statusBarColor: colors.surface.withAlpha(0),
    systemNavigationBarIconBrightness: icons,
    systemNavigationBarColor: colors.surface,
    systemNavigationBarDividerColor: colors.surface,
  );
}

ThemeData ivoryTheme(Brightness brightness) {
  final dark = brightness == Brightness.dark;
  final canvas = Color(dark ? Ivory.night : Ivory.paper);
  final active = Color(dark ? Ivory.chalk : Ivory.ink);
  final inactive = Color(dark ? 0xff99998a : 0xff666657);
  final panel = Color(dark ? 0xff212119 : 0xfff3f3e4);
  final raised = Color(dark ? 0xff28281e : 0xffededde);
  final indicator = Color(dark ? 0xff303024 : 0xffe6e6d7);
  final soft = Color(dark ? 0xff474738 : 0xffcacabb);
  final line = soft.withValues(alpha: .4);
  final disabled = inactive.withValues(alpha: .55);
  const shadow = Color(Ivory.shadow);
  const scrim = Color(Ivory.scrim);
  final colors = ColorScheme(
    brightness: brightness,
    primary: active,
    onPrimary: canvas,
    primaryContainer: panel,
    onPrimaryContainer: active,
    secondary: active,
    onSecondary: canvas,
    secondaryContainer: indicator,
    onSecondaryContainer: active,
    tertiary: inactive,
    onTertiary: canvas,
    tertiaryContainer: raised,
    onTertiaryContainer: active,
    error: active,
    onError: canvas,
    errorContainer: panel,
    onErrorContainer: active,
    surface: canvas,
    onSurface: active,
    onSurfaceVariant: inactive,
    surfaceBright: dark ? indicator : canvas,
    surfaceDim: dark ? canvas : indicator,
    surfaceContainerLowest: dark ? scrim : canvas,
    surfaceContainerLow: panel,
    surfaceContainer: panel,
    surfaceContainerHigh: raised,
    surfaceContainerHighest: indicator,
    outline: inactive,
    outlineVariant: soft,
    inverseSurface: active,
    onInverseSurface: canvas,
    inversePrimary: canvas,
    shadow: shadow,
    scrim: scrim,
    surfaceTint: canvas.withAlpha(0),
  );
  WidgetStateProperty<Color?> overlay(
    Color color,
  ) => WidgetStateProperty.resolveWith((s) {
    if (s.contains(WidgetState.pressed)) return color.withValues(alpha: .12);
    if (s.contains(WidgetState.focused)) return color.withValues(alpha: .15);
    if (s.contains(WidgetState.hovered)) return color.withValues(alpha: .06);
    return null;
  });
  WidgetStateProperty<BorderSide?> focusEdge(
    Color ink, {
    BorderSide? resting,
  }) => WidgetStateProperty.resolveWith(
    (states) => states.contains(WidgetState.focused)
        ? BorderSide(color: ink, width: 2)
        : resting,
  );
  final action = ButtonStyle(
    side: focusEdge(active),
    minimumSize: const WidgetStatePropertyAll(Size(48, 48)),
    foregroundColor: WidgetStateProperty.resolveWith(
      (s) => s.contains(WidgetState.disabled) ? disabled : active,
    ),
    overlayColor: overlay(active),
    textStyle: const WidgetStatePropertyAll(
      TextStyle(fontSize: 15, fontWeight: FontWeight.w600),
    ),
  );
  OutlineInputBorder border(Color c, double width) => OutlineInputBorder(
    borderRadius: BorderRadius.circular(16),
    borderSide: BorderSide(color: c, width: width),
  );
  final base = ThemeData(
    brightness: brightness,
    colorScheme: colors,
    scaffoldBackgroundColor: canvas,
    canvasColor: canvas,
    cardColor: panel,
    shadowColor: shadow,
    disabledColor: disabled,
    hintColor: inactive,
    hoverColor: active.withValues(alpha: .06),
    highlightColor: active.withValues(alpha: .10),
    splashColor: active.withValues(alpha: .12),
    focusColor: active.withValues(alpha: .15),
    dividerColor: line,
    dividerTheme: DividerThemeData(color: line, thickness: 1, space: 1),
    iconTheme: IconThemeData(color: active),
    appBarTheme: AppBarThemeData(
      backgroundColor: canvas,
      foregroundColor: active,
      elevation: 0,
      scrolledUnderElevation: 0,
      systemOverlayStyle: systemBars(colors),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: raised,
      shadowColor: shadow,
      elevation: 0,
      barrierColor: scrim.withValues(alpha: .54),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
    ),
    tooltipTheme: TooltipThemeData(
      decoration: BoxDecoration(
        color: active,
        borderRadius: BorderRadius.circular(10),
      ),
      textStyle: TextStyle(color: canvas, fontSize: 14),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: active,
      contentTextStyle: TextStyle(color: canvas, fontSize: 15),
      actionTextColor: canvas,
      closeIconColor: canvas,
      elevation: 0,
    ),
    textButtonTheme: TextButtonThemeData(style: action),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: action.copyWith(
        side: focusEdge(active, resting: BorderSide(color: inactive)),
      ),
    ),
    iconButtonTheme: IconButtonThemeData(style: action),
    filledButtonTheme: FilledButtonThemeData(
      style: action.copyWith(
        side: focusEdge(canvas),
        minimumSize: const WidgetStatePropertyAll(Size(80, 54)),
        padding: const WidgetStatePropertyAll(
          EdgeInsets.symmetric(horizontal: 20, vertical: 14),
        ),
        foregroundColor: WidgetStatePropertyAll(canvas),
        iconColor: WidgetStatePropertyAll(canvas),
        backgroundColor: WidgetStateProperty.resolveWith(
          (s) => s.contains(WidgetState.disabled) ? disabled : active,
        ),
        overlayColor: overlay(canvas),
        shape: WidgetStatePropertyAll(
          RoundedRectangleBorder(borderRadius: BorderRadius.circular(18)),
        ),
        textStyle: const WidgetStatePropertyAll(
          TextStyle(fontSize: 17, fontWeight: FontWeight.w600),
        ),
      ),
    ),
    inputDecorationTheme: InputDecorationThemeData(
      filled: true,
      fillColor: panel,
      enabledBorder: border(inactive, 1),
      focusedBorder: border(active, 2),
      errorBorder: border(active, 1),
      focusedErrorBorder: border(active, 2),
      errorMaxLines: 3,
      hintStyle: TextStyle(color: inactive),
      errorStyle: TextStyle(color: active),
    ),
    textSelectionTheme: TextSelectionThemeData(
      cursorColor: active,
      selectionColor: active.withValues(alpha: .25),
      selectionHandleColor: active,
    ),
    listTileTheme: ListTileThemeData(
      textColor: active,
      iconColor: active,
      selectedColor: active,
      selectedTileColor: panel,
      minVerticalPadding: 12,
    ),
    checkboxTheme: CheckboxThemeData(
      checkColor: WidgetStatePropertyAll(canvas),
      fillColor: WidgetStateProperty.resolveWith(
        (s) => s.contains(WidgetState.selected) ? active : canvas.withAlpha(0),
      ),
      overlayColor: overlay(active),
      side: BorderSide(color: inactive, width: 1.6),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(5)),
    ),
    progressIndicatorTheme: ProgressIndicatorThemeData(
      color: active,
      linearTrackColor: indicator,
      circularTrackColor: indicator,
    ),
  );
  return base.copyWith(
    textTheme: base.textTheme.apply(bodyColor: active, displayColor: active),
    primaryTextTheme: base.primaryTextTheme.apply(
      bodyColor: canvas,
      displayColor: canvas,
    ),
  );
}
