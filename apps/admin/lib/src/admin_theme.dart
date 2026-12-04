import 'package:flutter/material.dart';

/// The administration in the same black and white as the app (founder, 4 December 2026: "comme celles d'Uber"):
/// black actions, white paper, neutral greys, one blue for links, red for what is refused or dangerous.
ThemeData buildAdminTheme() {
  const ink = Color(0xFF000000), paper = Color(0xFFFFFFFF);
  final scheme = ColorScheme.fromSeed(seedColor: ink, brightness: Brightness.light).copyWith(
    primary: ink, onPrimary: paper, primaryContainer: const Color(0xFFEEEEEE), onPrimaryContainer: ink,
    secondary: const Color(0xFF5E5E5E), onSecondary: paper, secondaryContainer: const Color(0xFFEEEEEE), onSecondaryContainer: ink,
    tertiary: const Color(0xFF1D5FD6), onTertiary: paper,
    surface: paper, onSurface: ink, onSurfaceVariant: const Color(0xFF5E5E5E),
    surfaceContainerLowest: paper, surfaceContainerLow: const Color(0xFFF6F6F6), surfaceContainer: const Color(0xFFF3F3F3),
    surfaceContainerHigh: const Color(0xFFEEEEEE), surfaceContainerHighest: const Color(0xFFE8E8E8),
    outline: const Color(0xFF8E8E8E), outlineVariant: const Color(0xFFE2E2E2),
    error: const Color(0xFFD0190F), onError: paper, errorContainer: const Color(0xFFFDE8E6), onErrorContainer: const Color(0xFF7A0E08),
  );
  final small = BorderRadius.circular(8);
  final base = ThemeData(useMaterial3: true, colorScheme: scheme);
  return base.copyWith(
    scaffoldBackgroundColor: paper,
    appBarTheme: const AppBarTheme(backgroundColor: paper, foregroundColor: ink, elevation: 0, scrolledUnderElevation: 0),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      floatingLabelStyle: const TextStyle(color: ink),
      border: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide.none),
      enabledBorder: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide.none),
      focusedBorder: UnderlineInputBorder(borderRadius: small, borderSide: const BorderSide(color: ink, width: 2)),
    ),
    cardTheme: CardThemeData(elevation: 0, color: scheme.surfaceContainerLow,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 48),
        shape: RoundedRectangleBorder(borderRadius: small), textStyle: const TextStyle(fontWeight: FontWeight.w600))),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48),
        foregroundColor: ink, backgroundColor: scheme.surfaceContainerHigh, side: BorderSide.none,
        shape: RoundedRectangleBorder(borderRadius: small))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink)),
    navigationRailTheme: NavigationRailThemeData(backgroundColor: paper, indicatorColor: scheme.surfaceContainerHigh,
        indicatorShape: RoundedRectangleBorder(borderRadius: small)),
    navigationBarTheme: NavigationBarThemeData(backgroundColor: paper, indicatorColor: scheme.surfaceContainerHigh,
        indicatorShape: RoundedRectangleBorder(borderRadius: small)),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink,
        shape: RoundedRectangleBorder(borderRadius: small)),
  );
}
