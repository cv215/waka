import 'package:flutter/cupertino.dart' show CupertinoPageTransitionsBuilder;
import 'package:flutter/material.dart';
import 'language_choice.dart';

/// The three looks chosen by the founder: light black and white (the default), dark, and the national colours.
enum WakaThemeChoice {
  light,
  dark,
  cameroon;

  String get label => switch (this) {
    WakaThemeChoice.light => tr('Clair'),
    WakaThemeChoice.dark => tr('Sombre'),
    WakaThemeChoice.cameroon => tr('Cameroun'),
  };
}

// Ouimoon's own tokens (founder, 4 December 2026: "les couleurs de l'app comme celles d'Uber"). The idea is borrowed,
// not the brand: pure black for every action, white ouimoonPaper, a neutral grey scale, and one rare accent (links, the
// client's route, the selected item). Colour never carries a meaning alone: a word or an icon goes with it.
const ouimoonInk = Color(0xFF000000), ouimoonPaper = Color(0xFFFFFFFF);
const _gray50 = Color(0xFFF6F6F6), _gray100 = Color(0xFFEEEEEE), _gray150 = Color(0xFFE8E8E8), _gray200 = Color(0xFFE2E2E2);
const _gray400 = Color(0xFF8E8E8E), _gray600 = Color(0xFF5E5E5E);
/// The rare accent: links and the client's route (5.5:1 on white).
const ouimoonAccent = Color(0xFF1D5FD6);
/// Positive amounts and confirmations (5.2:1 on white), always with a sign or a word.
const ouimoonSuccess = Color(0xFF0A7A3B);
/// Errors (5.0:1 on white).
const ouimoonError = Color(0xFFD0190F);
const _night = Color(0xFF000000), _night1 = Color(0xFF121212), _night2 = Color(0xFF1C1C1C), _night3 = Color(0xFF262626),
    _night4 = Color(0xFF303030);
const cameroonGreen = Color(0xFF007A5E), cameroonRed = Color(0xFFCE1126), cameroonYellow = Color(0xFFFCD116);

/// Corner radii: one small scale for the whole app (fields and buttons, cards, dialogs, the panels over the map).
abstract final class OuimoonRadius {
  static const small = 8.0, medium = 12.0, large = 16.0, sheet = 24.0;
}

/// Space between the screen edge and what floats over the map (search, tabs, round buttons).
const ouimoonEdge = 16.0;

/// Positive amounts: green on light themes, a lighter green on the dark one.
Color successColor(ColorScheme scheme) => scheme.brightness == Brightness.dark ? const Color(0xFF3CCB7F) : ouimoonSuccess;

ThemeData buildWakaTheme([WakaThemeChoice choice = WakaThemeChoice.light]) {
  final dark = choice == WakaThemeChoice.dark;
  final scheme = switch (choice) {
    WakaThemeChoice.light => ColorScheme.fromSeed(seedColor: ouimoonInk, brightness: Brightness.light).copyWith(
        primary: ouimoonInk, onPrimary: ouimoonPaper, primaryContainer: _gray100, onPrimaryContainer: ouimoonInk,
        secondary: _gray600, onSecondary: ouimoonPaper, secondaryContainer: _gray100, onSecondaryContainer: ouimoonInk,
        tertiary: ouimoonAccent, onTertiary: ouimoonPaper,
        surface: ouimoonPaper, onSurface: ouimoonInk, onSurfaceVariant: _gray600,
        surfaceContainerLowest: ouimoonPaper, surfaceContainerLow: _gray50, surfaceContainer: const Color(0xFFF3F3F3),
        surfaceContainerHigh: _gray100, surfaceContainerHighest: _gray150,
        outline: _gray400, outlineVariant: _gray200, error: ouimoonError, onError: ouimoonPaper,
        inverseSurface: ouimoonInk, onInverseSurface: ouimoonPaper),
    WakaThemeChoice.dark => ColorScheme.fromSeed(seedColor: ouimoonInk, brightness: Brightness.dark).copyWith(
        primary: ouimoonPaper, onPrimary: ouimoonInk, primaryContainer: _night3, onPrimaryContainer: ouimoonPaper,
        secondary: const Color(0xFFB3B3B3), onSecondary: ouimoonInk, secondaryContainer: _night3, onSecondaryContainer: ouimoonPaper,
        tertiary: const Color(0xFF7AA7FF), onTertiary: ouimoonInk,
        surface: _night, onSurface: ouimoonPaper, onSurfaceVariant: const Color(0xFFB3B3B3),
        surfaceContainerLowest: _night, surfaceContainerLow: _night1, surfaceContainer: _night2,
        surfaceContainerHigh: _night3, surfaceContainerHighest: _night4,
        outline: const Color(0xFF7A7A7A), outlineVariant: const Color(0xFF333333), error: const Color(0xFFFF8A80), onError: ouimoonInk,
        inverseSurface: ouimoonPaper, onInverseSurface: ouimoonInk),
    WakaThemeChoice.cameroon => ColorScheme.fromSeed(seedColor: cameroonGreen, brightness: Brightness.light).copyWith(
        primary: cameroonGreen, onPrimary: ouimoonPaper, secondary: cameroonYellow, onSecondary: ouimoonInk,
        secondaryContainer: const Color(0xFFFFF4C2), onSecondaryContainer: ouimoonInk, tertiary: cameroonRed, onTertiary: ouimoonPaper,
        surface: ouimoonPaper, onSurface: ouimoonInk, error: cameroonRed, onError: ouimoonPaper,
        surfaceContainerLow: _gray50, surfaceContainerHigh: _gray100),
  };
  // Manrope (founder, 4 December 2026: « le plus proche d'Uber »): the free geometric grotesque closest to Uber Move,
  // bundled in the app (assets/fonts, SIL Open Font License).
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: dark ? Brightness.dark : Brightness.light,
      fontFamily: 'Manrope');
  final small = BorderRadius.circular(OuimoonRadius.small);
  final buttonShape = RoundedRectangleBorder(borderRadius: small);
  // A button style replaces the theme's text style whole: the font is named again here.
  const buttonText = TextStyle(fontFamily: 'Manrope', fontSize: 16, fontWeight: FontWeight.w600);
  final text = base.textTheme.apply(bodyColor: scheme.onSurface, displayColor: scheme.onSurface);
  // Titles set firmly, like signs read on the move; body text stays regular.
  final firm = text.copyWith(
    headlineLarge: text.headlineLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.5),
    headlineMedium: text.headlineMedium?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.4),
    headlineSmall: text.headlineSmall?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.3),
    titleLarge: text.titleLarge?.copyWith(fontWeight: FontWeight.w700, letterSpacing: -0.2),
    titleMedium: text.titleMedium?.copyWith(fontWeight: FontWeight.w600),
    labelLarge: text.labelLarge?.copyWith(fontWeight: FontWeight.w600),
  );
  return base.copyWith(
    scaffoldBackgroundColor: scheme.surface,
    // Short and soft (founder, 4 December 2026: « fluide … mais pas gênant »); the iPhone keeps its swipe back.
    pageTransitionsTheme: const PageTransitionsTheme(builders: {
      TargetPlatform.android: OuimoonPageTransitions(),
      TargetPlatform.iOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.macOS: CupertinoPageTransitionsBuilder(),
      TargetPlatform.windows: OuimoonPageTransitions(),
      TargetPlatform.linux: OuimoonPageTransitions(),
      TargetPlatform.fuchsia: OuimoonPageTransitions(),
    }),
    appBarTheme: AppBarTheme(
      backgroundColor: scheme.surface,
      foregroundColor: scheme.onSurface,
      centerTitle: false,
      elevation: 0,
      scrolledUnderElevation: 0,
      titleTextStyle: firm.titleLarge,
    ),
    textTheme: firm,
    // Fields: a grey block whose name stays inside it; a firm line of the action colour underneath once selected.
    inputDecorationTheme: InputDecorationTheme(
      filled: true,
      fillColor: scheme.surfaceContainerHigh,
      floatingLabelStyle: TextStyle(color: scheme.onSurface),
      border: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide.none),
      enabledBorder: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide.none),
      focusedBorder: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide(color: scheme.primary, width: 2)),
      errorBorder: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide(color: scheme.error, width: 1.5)),
      focusedErrorBorder: UnderlineInputBorder(borderRadius: small, borderSide: BorderSide(color: scheme.error, width: 2)),
    ),
    cardTheme: CardThemeData(
      elevation: 0,
      color: scheme.surfaceContainerLow,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.medium)),
    ),
    filledButtonTheme: FilledButtonThemeData(
      style: FilledButton.styleFrom(
        minimumSize: const Size(48, 56),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        textStyle: buttonText,
        shape: buttonShape,
      ),
    ),
    // The second action: a grey block, the same size as the first one, no frame.
    outlinedButtonTheme: OutlinedButtonThemeData(
      style: OutlinedButton.styleFrom(
        minimumSize: const Size(48, 56),
        padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
        textStyle: buttonText,
        shape: buttonShape,
        foregroundColor: scheme.onSurface,
        backgroundColor: scheme.surfaceContainerHigh,
        side: BorderSide.none,
      ),
    ),
    textButtonTheme: TextButtonThemeData(style: TextButton.styleFrom(foregroundColor: scheme.onSurface, shape: buttonShape)),
    chipTheme: base.chipTheme.copyWith(shape: RoundedRectangleBorder(borderRadius: small), side: BorderSide.none,
        backgroundColor: scheme.surfaceContainerHigh, selectedColor: scheme.primary, checkmarkColor: scheme.onPrimary,
        secondaryLabelStyle: (base.chipTheme.secondaryLabelStyle ?? base.textTheme.labelLarge)?.copyWith(color: scheme.onPrimary)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: SegmentedButton.styleFrom(
        selectedBackgroundColor: scheme.primary, selectedForegroundColor: scheme.onPrimary,
        shape: buttonShape, side: BorderSide(color: scheme.outlineVariant))),
    navigationBarTheme: NavigationBarThemeData(
      backgroundColor: scheme.surface,
      indicatorColor: scheme.surfaceContainerHigh,
      indicatorShape: RoundedRectangleBorder(borderRadius: small),
      surfaceTintColor: Colors.transparent,
    ),
    // At night a black sheet on a dimmed black page had no edge: one step lighter.
    bottomSheetTheme: BottomSheetThemeData(
      backgroundColor: dark ? scheme.surfaceContainer : scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(OuimoonRadius.large))),
    ),
    dialogTheme: DialogThemeData(
      backgroundColor: dark ? scheme.surfaceContainer : scheme.surface,
      surfaceTintColor: Colors.transparent,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(OuimoonRadius.large)),
    ),
    snackBarTheme: SnackBarThemeData(behavior: SnackBarBehavior.floating, backgroundColor: scheme.inverseSurface,
        contentTextStyle: TextStyle(fontFamily: 'Manrope', color: scheme.onInverseSurface),
        actionTextColor: scheme.onInverseSurface,
        shape: RoundedRectangleBorder(borderRadius: small)),
    progressIndicatorTheme: ProgressIndicatorThemeData(color: scheme.primary),
  );
}

/// A new screen fades in while rising a few pixels, in about a fifth of a second; nothing moves when the phone asks
/// for less motion.
class OuimoonPageTransitions extends PageTransitionsBuilder {
  const OuimoonPageTransitions();

  @override
  Duration get transitionDuration => const Duration(milliseconds: 220);

  @override
  Duration get reverseTransitionDuration => const Duration(milliseconds: 180);

  @override
  Widget buildTransitions<T>(PageRoute<T> route, BuildContext context, Animation<double> animation,
      Animation<double> secondaryAnimation, Widget child) {
    if (MediaQuery.maybeDisableAnimationsOf(context) ?? false) return child;
    final curved = CurvedAnimation(parent: animation, curve: Curves.easeOutCubic, reverseCurve: Curves.easeInCubic);
    return FadeTransition(
      opacity: curved,
      child: SlideTransition(
        position: Tween(begin: const Offset(0, 0.025), end: Offset.zero).animate(curved),
        child: child,
      ),
    );
  }
}
