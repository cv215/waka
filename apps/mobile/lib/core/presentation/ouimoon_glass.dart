import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

/// What floats over the map: the search, the shortcuts, the tabs, the round buttons.
///
/// Founder, 5 December 2026 (« enlève le liquid glass, fais vraiment un truc quasi identique à la démo, identique à
/// Uber »): no glass any more. A plain opaque surface (white by day, dark at night, the theme's own surface colour),
/// lifted off the map by a soft shadow, as in the demo and as Uber does. Nothing of the map shows through: the text is
/// as readable on a busy street as on an empty one, and no phone pays for a blur.
///
/// At night, one step lighter than the black of the pages and of the map, so that it has an edge (review of 28 December
/// 2026: the words behind the tab bar looked cut in two).
///
/// The name stays for the screens that already use it; it no longer means glass.
class OuimoonGlass extends StatelessWidget {
  const OuimoonGlass({super.key, required this.child, this.radius = 28, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// The two shadows of a floating surface: a wide soft one that lifts it, a tight one that draws its edge on a light
  /// map. Stronger at night, where a dark surface on a dark map needs more to stand apart.
  static List<BoxShadow> shadows({required bool dark}) => [
    BoxShadow(color: Color(dark ? 0x66000000 : 0x24000000), blurRadius: 16, offset: const Offset(0, 4)),
    BoxShadow(color: Color(dark ? 0x4D000000 : 0x14000000), blurRadius: 3, offset: const Offset(0, 1)),
  ];

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final shape = BorderRadius.circular(radius);
    // In a browser the map is a page element under Flutter: the shield keeps a tap on the surface off the map.
    return MapShield(child: DecoratedBox(
      decoration: BoxDecoration(borderRadius: shape,
          color: theme.brightness == Brightness.dark ? theme.colorScheme.surfaceContainer : theme.colorScheme.surface,
          boxShadow: shadows(dark: theme.brightness == Brightness.dark)),
      child: ClipRRect(borderRadius: shape, child: Padding(padding: padding, child: child)),
    ));
  }
}

/// In a browser the map is a page element under Flutter, and would take the clicks meant for what is drawn over it: a
/// [PointerInterceptor] (an invisible page element) under [child] takes them instead. Built here rather than around
/// [child] so that this element, which Flutter treats as a platform view, never takes the keyboard focus nor shows to a
/// screen reader (simulation of 5 December 2026: the Tab key went back and forth between two such unnamed surfaces of
/// the tab bar and never reached the tabs). Only [child] and its buttons are reached with Tab.
///
/// On a phone app there is no page element: [child] alone, exactly as before.
class MapShield extends StatelessWidget {
  const MapShield({super.key, required this.child});
  final Widget child;

  /// Tests only: stands in for the browser's page element (focusable and readable, as a platform view is), so that a
  /// test outside a browser checks it is kept out of the focus and of what a screen reader reads.
  @visibleForTesting
  static Widget Function()? debugSurface;

  @override
  Widget build(BuildContext context) {
    final surface = debugSurface;
    if (!kIsWeb && surface == null) return child;
    // The same layout as PointerInterceptor in a browser: the element fills the space [child] takes.
    return Stack(alignment: Alignment.center, children: [
      Positioned.fill(child: ExcludeFocus(child: ExcludeSemantics(
          child: surface?.call() ?? PointerInterceptor(child: const SizedBox.expand())))),
      child,
    ]);
  }
}
