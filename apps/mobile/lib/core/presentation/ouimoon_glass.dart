import 'package:flutter/material.dart';
import 'package:pointer_interceptor/pointer_interceptor.dart';

/// What floats over the map: the search, the shortcuts, the tabs, the round buttons.
///
/// Founder, 5 December 2026 (« enlève le liquid glass, fais vraiment un truc quasi identique à la démo, identique à
/// Uber »): no glass any more. A plain opaque surface (white by day, dark at night, the theme's own surface colour),
/// lifted off the map by a soft shadow, as in the demo and as Uber does. Nothing of the map shows through: the text is
/// as readable on a busy street as on an empty one, and no phone pays for a blur.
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
    // In a browser the map is a page element under Flutter: the interceptor keeps a tap on the surface off the map.
    return PointerInterceptor(child: DecoratedBox(
      decoration: BoxDecoration(color: theme.colorScheme.surface, borderRadius: shape,
          boxShadow: shadows(dark: theme.brightness == Brightness.dark)),
      child: ClipRRect(borderRadius: shape, child: Padding(padding: padding, child: child)),
    ));
  }
}
