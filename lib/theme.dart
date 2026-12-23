import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

/// Colour tokens. One accent, used sparingly; red only ever means danger.
abstract final class C {
  static const bg = Color(0xFF0E0F11);
  static const surface = Color(0xFF16171A);
  static const raised = Color(0xFF1E1F23);
  static const line = Color(0xFF292B30);
  static const lineStrong = Color(0xFF3B3E45);
  static const text = Color(0xFFECEDEE);
  static const dim = Color(0xFF9FA1A8);
  static const faint = Color(0xFF6C6F77);
  static const accent = Color(0xFFFF5B1A);
  static const accentInk = Color(0xFF190A02);
  static const danger = Color(0xFFE5484D);
  static const warn = Color(0xFFE0B040);
  static const ok = Color(0xFF4CAF6A);
}

/// Type styles. Barlow for reading, Barlow Condensed for instrument
/// numerals, Plex Mono for raw values.
abstract final class T {
  static const ui = 'Barlow';
  static const cond = 'BarlowCondensed';
  static const monoFamily = 'PlexMono';

  static const title = TextStyle(fontFamily: ui, fontSize: 24, fontWeight: FontWeight.w600, color: C.text, height: 1.15, letterSpacing: -0.2);
  static const heading = TextStyle(fontFamily: ui, fontSize: 17, fontWeight: FontWeight.w600, color: C.text, height: 1.25);
  static const body = TextStyle(fontFamily: ui, fontSize: 15, fontWeight: FontWeight.w400, color: C.text, height: 1.4);
  static const bodyDim = TextStyle(fontFamily: ui, fontSize: 15, fontWeight: FontWeight.w400, color: C.dim, height: 1.4);
  static const strong = TextStyle(fontFamily: ui, fontSize: 15, fontWeight: FontWeight.w600, color: C.text, height: 1.3);
  static const small = TextStyle(fontFamily: ui, fontSize: 13, fontWeight: FontWeight.w400, color: C.dim, height: 1.35);
  static const label = TextStyle(fontFamily: ui, fontSize: 11.5, fontWeight: FontWeight.w600, color: C.faint, height: 1.2, letterSpacing: 1.0);
  static const mono = TextStyle(fontFamily: monoFamily, fontSize: 13, fontWeight: FontWeight.w400, color: C.text, height: 1.3);

  static TextStyle num(double size, {Color color = C.text, FontWeight weight = FontWeight.w600}) => TextStyle(
        fontFamily: cond,
        fontSize: size,
        fontWeight: weight,
        color: color,
        height: 1.0,
        fontFeatures: const [FontFeature.tabularFigures()],
      );
}

ThemeData buildTheme() {
  const scheme = ColorScheme.dark(
    primary: C.accent,
    onPrimary: C.accentInk,
    secondary: C.accent,
    onSecondary: C.accentInk,
    surface: C.surface,
    onSurface: C.text,
    error: C.danger,
    onError: Colors.white,
    outline: C.line,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: C.bg,
    fontFamily: T.ui,
    splashFactory: NoSplash.splashFactory,
    highlightColor: Colors.transparent,
    dividerColor: C.line,
    textTheme: const TextTheme(bodyMedium: T.body, bodyLarge: T.body, titleMedium: T.heading, labelLarge: T.strong),
    appBarTheme: const AppBarTheme(
      backgroundColor: C.bg,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      titleTextStyle: T.heading,
      iconTheme: IconThemeData(color: C.text, size: 22),
      systemOverlayStyle: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        systemNavigationBarColor: C.bg,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
    ),
    sliderTheme: SliderThemeData(
      trackHeight: 3,
      activeTrackColor: C.accent,
      inactiveTrackColor: C.line,
      thumbColor: C.text,
      overlayColor: Colors.transparent,
      thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 9, elevation: 0, pressedElevation: 0),
      trackShape: const RectangularSliderTrackShape(),
      tickMarkShape: SliderTickMarkShape.noTickMark,
      showValueIndicator: ShowValueIndicator.never,
    ),
    switchTheme: SwitchThemeData(
      thumbColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? C.accentInk : C.dim),
      trackColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? C.accent : C.raised),
      trackOutlineColor: WidgetStateProperty.resolveWith((s) => s.contains(WidgetState.selected) ? C.accent : C.lineStrong),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: C.surface,
      isDense: true,
      contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 13),
      hintStyle: T.bodyDim.copyWith(color: C.faint),
      labelStyle: T.bodyDim,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: C.line)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: C.line)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(8), borderSide: const BorderSide(color: C.dim)),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: C.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12), side: const BorderSide(color: C.line)),
      titleTextStyle: T.heading,
      contentTextStyle: T.bodyDim,
    ),
    bottomSheetTheme: const BottomSheetThemeData(
      backgroundColor: C.raised,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(14))),
    ),
    snackBarTheme: SnackBarThemeData(
      backgroundColor: C.raised,
      contentTextStyle: T.body,
      behavior: SnackBarBehavior.floating,
      elevation: 0,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(8), side: const BorderSide(color: C.lineStrong)),
    ),
    textSelectionTheme: const TextSelectionThemeData(cursorColor: C.accent, selectionColor: Color(0x55FF5B1A), selectionHandleColor: C.accent),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: C.accent, linearTrackColor: C.line),
  );
}
