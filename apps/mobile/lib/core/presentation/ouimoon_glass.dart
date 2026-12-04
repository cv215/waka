import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'glass_backdrop_none.dart' if (dart.library.js_interop) 'glass_backdrop_web.dart';

/// « Liquid glass » (founder, 4 December 2026): only what floats over the map is glass · the search, the shortcuts,
/// the tabs, the round buttons. Panels holding prices, the driver or the account stay solid, to stay readable.
///
/// The map is a platform view. On an iPhone Flutter blurs it itself; in a browser the browser blurs it (a page element
/// with `backdrop-filter` under the glass). On Android a large blur over the map is costly on entry-level phones and not
/// always possible: there the glass is more opaque, so it stays readable whatever is under it.
class OuimoonGlass extends StatelessWidget {
  const OuimoonGlass({super.key, required this.child, this.radius = 28, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Real blur by Flutter where it is cheap and works over the map (iPhone, macOS).
  static bool get fullBlur => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  /// Real blur by the browser, when it knows `backdrop-filter`.
  static bool get browserBlur => kIsWeb && glassBackdropBlurs;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final blur = fullBlur, browser = browserBlur;
    final fill = dark
        // Opaque enough for the grey labels to stay at 4.5:1 over a light map at night or a black route by day.
        ? Color.fromRGBO(24, 24, 26, blur || browser ? 0.72 : 0.88)
        : Color.fromRGBO(255, 255, 255, blur || browser ? 0.68 : 0.90);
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
        child: blur
            ? BackdropFilter(filter: ui.ImageFilter.blur(sigmaX: 20, sigmaY: 20), child: surface)
            // In a browser the blurred page element lies under the tint, and takes the taps away from the map
            // (the pointer interceptors kept around it also shield it in browsers too old for the blur).
            : kIsWeb ? Stack(children: [Positioned.fill(child: glassBackdrop(radius: radius)), surface]) : surface,
      ),
    );
  }
}
