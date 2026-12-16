import 'package:flutter/material.dart';

import 'device_memory_none.dart' if (dart.library.js_interop) 'device_memory_web.dart' as memory;

/// The administration's own tokens (founder, 4 December 2026: "comme celles d'Uber", then direction B « File de
/// travail »): black actions on white paper, three neutral greys, and three signal colours that always come with a
/// word (never the colour alone). Solid surfaces only: the liquid glass stays in the app, above its map.
abstract final class AdminColors {
  /// Founder, 10 December 2026: « le mode sombre en mode par défaut partout ». The whole app is rebuilt when it changes
  /// (see [adminDarkMode]), so every colour below is read again.
  static bool dark = true;
  static Color get ink => dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  static Color get paper => dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  static Color get wash => dark ? const Color(0xFF141414) : const Color(0xFFF6F6F6);
  static Color get line => dark ? const Color(0xFF2E2E2E) : const Color(0xFFE2E2E2);
  static Color get chip => dark ? const Color(0xFF242424) : const Color(0xFFEEEEEE);
  static Color get mute => dark ? const Color(0xFFA6A6A6) : const Color(0xFF5E5E5E);
  /// Between [ink] and [mute]: icons of the side menu that are not selected.
  static Color get soft => dark ? const Color(0xFFCCCCCC) : const Color(0xFF333333);
  static Color get red => dark ? const Color(0xFFFF7A70) : const Color(0xFFD0190F);
  static Color get redWash => dark ? const Color(0xFF3A1210) : const Color(0xFFFDE8E6);
  static Color get amber => dark ? const Color(0xFFFFB547) : const Color(0xFF9A5B00);
  static Color get amberWash => dark ? const Color(0xFF3A2808) : const Color(0xFFFFF2DC);
  static Color get green => dark ? const Color(0xFF4CD38A) : const Color(0xFF0E7A3D);
  static Color get greenWash => dark ? const Color(0xFF0E2E1C) : const Color(0xFFE6F4EA);
}

/// The theme in use, dark unless this browser chose the light one; [WakaAdminApp] rebuilds everything when it changes.
final ValueNotifier<bool> adminDarkMode = ValueNotifier(true);

/// Reads the choice this browser made, if any.
void loadAdminTheme() => adminDarkMode.value = memory.readThemeChoice() != 'light';

/// Switches between dark and light, and remembers it in this browser.
void toggleAdminTheme() {
  adminDarkMode.value = !adminDarkMode.value;
  memory.writeThemeChoice(adminDarkMode.value ? 'dark' : 'light');
}

/// Radii: 8 for controls, 12 for tiles and cards, 20 for sheets and dialogs.
abstract final class AdminRadii {
  static const control = BorderRadius.all(Radius.circular(8));
  static const tile = BorderRadius.all(Radius.circular(12));
  static const sheet = BorderRadius.all(Radius.circular(20));
}

ThemeData buildAdminTheme({bool dark = true}) {
  AdminColors.dark = dark;
  final ink = AdminColors.ink, paper = AdminColors.paper;
  final scheme = ColorScheme.fromSeed(seedColor: ink, brightness: dark ? Brightness.dark : Brightness.light).copyWith(
    primary: ink, onPrimary: paper, primaryContainer: AdminColors.chip, onPrimaryContainer: ink,
    secondary: AdminColors.mute, onSecondary: paper, secondaryContainer: AdminColors.chip, onSecondaryContainer: ink,
    tertiary: dark ? Color(0xFF7AA7FF) : Color(0xFF1D5FD6), onTertiary: paper,
    tertiaryContainer: AdminColors.amberWash, onTertiaryContainer: dark ? Color(0xFFFFD9A0) : Color(0xFF5C3700),
    surface: paper, onSurface: ink, onSurfaceVariant: AdminColors.mute,
    surfaceContainerLowest: paper, surfaceContainerLow: AdminColors.wash,
    surfaceContainer: dark ? const Color(0xFF1A1A1A) : const Color(0xFFF3F3F3),
    surfaceContainerHigh: AdminColors.chip, surfaceContainerHighest: dark ? Color(0xFF2C2C2C) : Color(0xFFE8E8E8),
    outline: dark ? Color(0xFF7A7A7A) : Color(0xFF8E8E8E), outlineVariant: AdminColors.line,
    error: AdminColors.red, onError: paper, errorContainer: AdminColors.redWash,
    onErrorContainer: dark ? const Color(0xFFFFDAD6) : const Color(0xFF7A0E08),
    inverseSurface: ink, onInverseSurface: paper,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: dark ? Brightness.dark : Brightness.light,
      fontFamily: 'Manrope');
  // Five sizes: 28 titles, 20 section titles, 16 reading, 15 rows and buttons, 13 secondary. Weight and colour carry the
  // rest of the hierarchy; large titles are tightened slightly, as printed headlines are.
  final t = base.textTheme;
  final text = t.copyWith(
    headlineMedium: t.headlineMedium?.copyWith(fontSize: 30, height: 1.12, fontWeight: FontWeight.w700, letterSpacing: -0.6),
    headlineSmall: t.headlineSmall?.copyWith(fontSize: 26, height: 1.15, fontWeight: FontWeight.w700, letterSpacing: -0.5),
    titleLarge: t.titleLarge?.copyWith(fontSize: 20, height: 1.25, fontWeight: FontWeight.w700, letterSpacing: -0.2),
    titleMedium: t.titleMedium?.copyWith(fontSize: 16, height: 1.3, fontWeight: FontWeight.w700),
    titleSmall: t.titleSmall?.copyWith(fontSize: 15, height: 1.3, fontWeight: FontWeight.w600),
    bodyLarge: t.bodyLarge?.copyWith(fontSize: 16, height: 1.45),
    bodyMedium: t.bodyMedium?.copyWith(fontSize: 15, height: 1.45),
    bodySmall: t.bodySmall?.copyWith(fontSize: 13, height: 1.4, color: AdminColors.mute),
    labelLarge: t.labelLarge?.copyWith(fontSize: 15, fontWeight: FontWeight.w600),
    labelMedium: t.labelMedium?.copyWith(fontSize: 13, fontWeight: FontWeight.w600),
  ).apply(bodyColor: ink, displayColor: ink);
  return base.copyWith(
    textTheme: text,
    // The same short page change everywhere, phone or computer (the admin is a web page: no iPhone swipe to keep).
    pageTransitionsTheme: PageTransitionsTheme(builders: {
      for (final platform in TargetPlatform.values) platform: const AdminPageTransitions(),
    }),
    scaffoldBackgroundColor: paper,
    appBarTheme: AppBarTheme(backgroundColor: paper, foregroundColor: ink, elevation: 0, scrolledUnderElevation: 0,
        centerTitle: false, titleTextStyle: text.titleLarge),
    dividerTheme: DividerThemeData(color: AdminColors.line, thickness: 1, space: 1),
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: AdminColors.chip,
      floatingLabelStyle: TextStyle(color: ink),
      border: const UnderlineInputBorder(borderRadius: AdminRadii.control, borderSide: BorderSide.none),
      enabledBorder: const UnderlineInputBorder(borderRadius: AdminRadii.control, borderSide: BorderSide.none),
      focusedBorder: UnderlineInputBorder(borderRadius: AdminRadii.control, borderSide: BorderSide(color: ink, width: 2)),
      errorBorder: UnderlineInputBorder(borderRadius: AdminRadii.control, borderSide: BorderSide(color: AdminColors.red, width: 2)),
      focusedErrorBorder: UnderlineInputBorder(borderRadius: AdminRadii.control, borderSide: BorderSide(color: AdminColors.red, width: 2)),
    ),
    cardTheme: CardThemeData(elevation: 0, color: AdminColors.wash, margin: EdgeInsets.symmetric(vertical: 6),
        shape: RoundedRectangleBorder(borderRadius: AdminRadii.tile)),
    listTileTheme: ListTileThemeData(titleTextStyle: text.titleSmall, subtitleTextStyle: text.bodySmall,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.tile)),
    chipTheme: ChipThemeData(backgroundColor: AdminColors.chip, selectedColor: ink, side: BorderSide.none,
        labelStyle: text.labelMedium, secondaryLabelStyle: text.labelMedium?.copyWith(color: paper), checkmarkColor: paper,
        shape: const StadiumBorder(), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: SegmentedButton.styleFrom(
        selectedBackgroundColor: ink, selectedForegroundColor: paper, side: BorderSide(color: AdminColors.line),
        minimumSize: const Size(0, 44), textStyle: text.labelMedium,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 20), shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control),
        textStyle: text.labelLarge)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48),
        foregroundColor: ink, backgroundColor: AdminColors.chip, side: BorderSide.none, textStyle: text.labelLarge,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control))),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: ink, minimumSize: Size(44, 44),
        textStyle: text.labelLarge, shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control))),
    iconButtonTheme: IconButtonThemeData(style: IconButton.styleFrom(minimumSize: const Size(44, 44))),
    checkboxTheme: CheckboxThemeData(shape: const RoundedRectangleBorder(borderRadius: BorderRadius.all(Radius.circular(4))),
        fillColor: WidgetStateProperty.resolveWith((states) => states.contains(WidgetState.selected) ? ink : null)),
    switchTheme: SwitchThemeData(trackColor: WidgetStateProperty.resolveWith(
        (states) => states.contains(WidgetState.selected) ? ink : null)),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: paper, surfaceTintColor: Colors.transparent, elevation: 0, height: 64,
      indicatorColor: AdminColors.chip, indicatorShape: RoundedRectangleBorder(borderRadius: AdminRadii.control),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => text.labelMedium?.copyWith(fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? ink : AdminColors.mute)),
      iconTheme: WidgetStateProperty.resolveWith((states) =>
          IconThemeData(size: 24, color: states.contains(WidgetState.selected) ? ink : AdminColors.mute)),
    ),
    dialogTheme: DialogThemeData(backgroundColor: paper, surfaceTintColor: Colors.transparent,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.sheet), titleTextStyle: text.titleLarge),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: paper, surfaceTintColor: Colors.transparent, showDragHandle: true,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(20)))),
    popupMenuTheme: PopupMenuThemeData(color: paper, surfaceTintColor: Colors.transparent, textStyle: text.bodyMedium,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.tile)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: ink, linearTrackColor: AdminColors.chip),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: ink, actionTextColor: paper, closeIconColor: paper,
        shape: RoundedRectangleBorder(borderRadius: AdminRadii.control)),
  );
}

/// A new page fades in while rising a few pixels, in about a fifth of a second; nothing moves when the device asks for
/// less motion.
class AdminPageTransitions extends PageTransitionsBuilder {
  const AdminPageTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(opacity: curved, child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.02), end: Offset.zero).animate(curved), child: child));
  }
}
