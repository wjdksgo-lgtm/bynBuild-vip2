import 'package:flutter/material.dart';

// ألوان التطبيق — مطابقة للتصميم
const bgColor = Color(0xFF0A0E14);
const cardColor = Color(0xFF151C28);
const deepColor = Color(0xFF0F1724);
const borderColor = Color(0xFF2A3A5C);
const hairline = Color(0xFF1E2A44);
const accent = Color(0xFF4F8CFF);
const successColor = Color(0xFF4ADE80);
const dangerColor = Color(0xFFFF6B6B);
const mutedColor = Color(0xFF8A97AD);
const folderColor = Color(0xFFFFB020);

ThemeData appTheme() {
  const scheme = ColorScheme.dark(
    primary: accent,
    onPrimary: Colors.white,
    secondary: accent,
    onSecondary: Colors.white,
    surface: bgColor,
    onSurface: Colors.white,
    error: dangerColor,
    onError: Colors.white,
  );
  return ThemeData(
    useMaterial3: true,
    brightness: Brightness.dark,
    colorScheme: scheme,
    scaffoldBackgroundColor: bgColor,
    canvasColor: bgColor,
    dividerColor: hairline,
    splashFactory: InkRipple.splashFactory,
    appBarTheme: const AppBarTheme(
      backgroundColor: bgColor,
      surfaceTintColor: Colors.transparent,
      elevation: 0,
      scrolledUnderElevation: 0,
      centerTitle: false,
      iconTheme: IconThemeData(color: Colors.white),
      titleTextStyle: TextStyle(
          color: Colors.white, fontSize: 21, fontWeight: FontWeight.w800),
    ),
    textTheme: const TextTheme(
      bodyMedium: TextStyle(color: Colors.white, fontSize: 15),
      bodySmall: TextStyle(color: mutedColor, fontSize: 12.5),
      titleMedium:
          TextStyle(color: Colors.white, fontSize: 16, fontWeight: FontWeight.w700),
      titleSmall:
          TextStyle(color: Colors.white, fontSize: 15, fontWeight: FontWeight.w700),
    ),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: bgColor,
      hintStyle: const TextStyle(color: mutedColor, fontSize: 14),
      contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 17),
      border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: borderColor)),
      enabledBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: borderColor)),
      focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
          borderSide: const BorderSide(color: accent)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        backgroundColor: accent,
        foregroundColor: Colors.white,
        disabledBackgroundColor: const Color(0xFF2A3A5C),
        disabledForegroundColor: const Color(0xFF7C8AA5),
        minimumSize: const Size.fromHeight(56),
        textStyle: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      ),
    ),
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        foregroundColor: accent,
        side: const BorderSide(color: accent),
        minimumSize: const Size.fromHeight(52),
        textStyle: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700),
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      ),
    ),
    textButtonTheme:
        TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: accent)),
    snackBarTheme: const SnackBarThemeData(
        backgroundColor: cardColor,
        contentTextStyle: TextStyle(color: Colors.white)),
    dialogTheme: DialogTheme(
      backgroundColor: cardColor,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
      titleTextStyle: const TextStyle(
          color: Colors.white, fontSize: 18, fontWeight: FontWeight.w800),
      contentTextStyle: const TextStyle(color: Colors.white, fontSize: 14.5),
    ),
    bottomSheetTheme: const BottomSheetThemeData(
        backgroundColor: cardColor, surfaceTintColor: Colors.transparent),
    popupMenuTheme: PopupMenuThemeData(
      color: cardColor,
      shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: borderColor)),
    ),
    progressIndicatorTheme: const ProgressIndicatorThemeData(color: accent),
  );
}
