import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// « Liquid glass » (founder, 4 December 2026): only what floats over the map is glass · the search, the shortcuts,
/// the tabs, the round buttons. Panels holding prices, the driver or the account stay solid, to stay readable.
///
/// The map is a platform view: on Android and in a browser Flutter may not be able to blur it, and a large blur is
/// costly on entry-level phones. There the glass is more opaque, so it stays readable whatever is under it.
class OuimoonGlass extends StatelessWidget {
  const OuimoonGlass({super.key, required this.child, this.radius = 28, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Real blur where it is cheap and works over the map (iPhone, macOS); elsewhere a frosted, more opaque glass.
  static bool get fullBlur => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final blur = fullBlur;
    final fill = dark
        // Opaque enough for the grey labels to stay at 4.5:1 over a light map at night or a black route by day.
        ? Color.fromRGBO(24, 24, 26, blur ? 0.80 : 0.88)
        : Color.fromRGBO(255, 255, 255, blur ? 0.80 : 0.90);
    final edge = dark ? const Color(0x24FFFFFF) : const Color(0xCCFFFFFF);
    final shape = BorderRadius.circular(radius);
    final surface = DecoratedBox(
      decoration: BoxDecoration(color: fill, borderRadius: shape, border: Border.all(color: edge)),
      child: Padding(padding: padding, child: child),
    );
    // The shadow outside the clip, or the clip would cut it away.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: const [BoxShadow(color: Color(0x24000000), blurRadius: 24, offset: Offset(0, 8))],
      ),
      child: ClipRRect(
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        child: blur ? BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20), child: surface) : surface,
      ),
    );
  }
}
