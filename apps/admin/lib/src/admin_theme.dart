import 'package:flutter/material.dart';

import 'device_memory_none.dart' if (dart.library.js_interop) 'device_memory_web.dart' as memory;

part 'admin_sections.dart';

/// The colours of the Ouimoon app itself (founder, 26 December 2026: « respecte le nouveau design de Ouimoon »): pure black
/// or white grounds, neutral greys without a tint, black and white actions. Same values as `waka_theme.dart` in the app;
/// three status colours, always paired with words.
abstract final class AdminColors {
  /// Founder, 10 December 2026: « le mode sombre en mode par défaut partout ». The whole app is rebuilt when it changes
  /// (see [adminDarkMode]), so every colour below is read again.
  static bool dark = true;
  static Color get ink => dark ? const Color(0xFFFFFFFF) : const Color(0xFF000000);
  static Color get paper => dark ? const Color(0xFF000000) : const Color(0xFFFFFFFF);
  static Color get wash => dark ? const Color(0xFF121212) : const Color(0xFFF6F6F6);
  static Color get line => dark ? const Color(0xFF333333) : const Color(0xFFE2E2E2);
  static Color get chip => dark ? const Color(0xFF262626) : const Color(0xFFEEEEEE);
  static Color get mute => dark ? const Color(0xFFB3B3B3) : const Color(0xFF5E5E5E);
  static Color get accent => ink;
  static Color get accentWash => chip;
  /// Between [ink] and [mute]: navigation icons outside the active tab.
  static Color get soft => dark ? const Color(0xFFD6D6D6) : const Color(0xFF333333);
  static Color get red => dark ? const Color(0xFFFF8A80) : const Color(0xFFD0190F);
  static Color get redWash => dark ? const Color(0xFF382425) : const Color(0xFFFDECEB);
  static Color get amber => dark ? const Color(0xFFEDC487) : const Color(0xFF875714);
  static Color get amberWash => dark ? const Color(0xFF322B22) : const Color(0xFFFFF5E3);
  static Color get green => dark ? const Color(0xFF3CCB7F) : const Color(0xFF0A7A3B);
  static Color get greenWash => dark ? const Color(0xFF0E2E1C) : const Color(0xFFE6F4EA);
}

/// Only optional explanations go here. Warnings, decisions, amounts and controls
/// stay in their page's normal layout even when the explanation is closed.
class AdminHelp extends StatefulWidget {
  const AdminHelp({super.key, required this.title, required this.child, this.icon = Icons.help_outline_rounded});
  final String title;
  final IconData icon;
  final Widget child;

  @override
  State<AdminHelp> createState() => _AdminHelpState();
}

class _AdminHelpState extends State<AdminHelp> {
  bool _open = false;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.stretch, children: [
      Semantics(button: true, expanded: _open, child: Material(
        color: AdminColors.chip,
        borderRadius: AdminRadii.control,
        child: InkWell(borderRadius: AdminRadii.control, onTap: () => setState(() => _open = !_open),
          child: ConstrainedBox(constraints: const BoxConstraints(minHeight: 48), child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            child: Row(children: [
              Icon(widget.icon, size: 18, color: AdminColors.accent),
              const SizedBox(width: 8),
              Expanded(child: Text(widget.title, style: text.labelMedium?.copyWith(color: AdminColors.accent))),
              const SizedBox(width: 6),
              Icon(_open ? Icons.expand_less : Icons.expand_more, color: AdminColors.accent, size: 20),
            ]),
          )),
        ),
      )),
      if (_open) Container(
        decoration: BoxDecoration(border: Border(left: BorderSide(color: AdminColors.accent, width: 2))),
        margin: const EdgeInsets.only(left: 8, top: 8, bottom: 12),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 4),
        child: DefaultTextStyle.merge(style: text.bodyMedium?.copyWith(color: AdminColors.soft), child: widget.child),
      ),
    ]);
  }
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

/// The corners of the app: 8 for buttons and fields, 12 for cards, 16 for dialogs.
abstract final class AdminRadii {
  static const control = BorderRadius.all(Radius.circular(8));
  static const tile = BorderRadius.all(Radius.circular(12));
  static const sheet = BorderRadius.all(Radius.circular(16));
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
    surfaceContainer: AdminColors.wash,
    surfaceContainerHigh: AdminColors.chip, surfaceContainerHighest: AdminColors.line,
    outline: dark ? Color(0xFF7A7A7A) : Color(0xFF8E8E8E), outlineVariant: AdminColors.line,
    error: AdminColors.red, onError: paper, errorContainer: AdminColors.redWash,
    onErrorContainer: dark ? const Color(0xFFFFDAD6) : const Color(0xFF7A0E08),
    inverseSurface: ink, onInverseSurface: paper,
  );
  final base = ThemeData(useMaterial3: true, colorScheme: scheme, brightness: dark ? Brightness.dark : Brightness.light,
      fontFamily: 'Manrope');
  // Keep the reading size consistent between the queue, forms and secondary pages.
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
  );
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
    // As in the app: a card is a plain block, without a frame.
    cardTheme: CardThemeData(elevation: 0, color: AdminColors.wash, margin: const EdgeInsets.symmetric(vertical: 6),
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.tile)),
    listTileTheme: ListTileThemeData(titleTextStyle: text.titleSmall, subtitleTextStyle: text.bodySmall,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.tile)),
    chipTheme: ChipThemeData(backgroundColor: AdminColors.chip, selectedColor: ink, side: BorderSide.none,
        labelStyle: text.labelMedium, secondaryLabelStyle: text.labelMedium?.copyWith(color: paper), checkmarkColor: paper,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6)),
    segmentedButtonTheme: SegmentedButtonThemeData(style: SegmentedButton.styleFrom(
        backgroundColor: AdminColors.chip, selectedBackgroundColor: ink, selectedForegroundColor: paper, side: BorderSide.none,
        minimumSize: const Size(0, 44), textStyle: text.labelMedium,
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control))),
    filledButtonTheme: FilledButtonThemeData(style: FilledButton.styleFrom(minimumSize: const Size(48, 52),
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10), shape: const RoundedRectangleBorder(borderRadius: AdminRadii.control),
        textStyle: text.labelLarge)),
    outlinedButtonTheme: OutlinedButtonThemeData(style: OutlinedButton.styleFrom(minimumSize: const Size(48, 48),
        foregroundColor: ink, backgroundColor: AdminColors.chip, side: BorderSide.none,
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10), textStyle: text.labelLarge,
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
      indicatorColor: AdminColors.accentWash, indicatorShape: RoundedRectangleBorder(borderRadius: AdminRadii.control),
      labelTextStyle: WidgetStateProperty.resolveWith((states) => text.labelMedium?.copyWith(fontSize: 12,
          fontWeight: states.contains(WidgetState.selected) ? FontWeight.w700 : FontWeight.w500,
          color: states.contains(WidgetState.selected) ? AdminColors.accent : AdminColors.mute)),
      iconTheme: WidgetStateProperty.resolveWith((states) =>
          IconThemeData(size: 23, color: states.contains(WidgetState.selected) ? AdminColors.accent : AdminColors.mute)),
    ),
    // A question never stretches over the whole screen of a computer: a longer text goes to the next line.
    dialogTheme: DialogThemeData(backgroundColor: paper, surfaceTintColor: Colors.transparent,
        constraints: const BoxConstraints(minWidth: 280, maxWidth: 528),
        shape: const RoundedRectangleBorder(borderRadius: AdminRadii.sheet), titleTextStyle: text.titleLarge),
    bottomSheetTheme: BottomSheetThemeData(backgroundColor: paper, surfaceTintColor: Colors.transparent, showDragHandle: true,
        shape: const RoundedRectangleBorder(borderRadius: BorderRadius.vertical(top: Radius.circular(16)))),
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
