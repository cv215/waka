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
///
/// Founder, 4 December 2026 (« je ne vois toujours pas de liquid glass vraiment présent »): a flat white tint read as a
/// white card. The glass is now made of what makes glass visible: the map clearly showing through, blurred · light caught
/// along the top and the left edge · a bright rim, stronger at the top · a soft shadow that lifts it off the map.
class OuimoonGlass extends StatelessWidget {
  const OuimoonGlass({super.key, required this.child, this.radius = 28, this.padding = EdgeInsets.zero});
  final Widget child;
  final double radius;
  final EdgeInsetsGeometry padding;

  /// Real blur by Flutter where it is cheap and works over the map (iPhone, macOS).
  static bool get fullBlur => !kIsWeb && (defaultTargetPlatform == TargetPlatform.iOS || defaultTargetPlatform == TargetPlatform.macOS);

  /// Real blur by the browser, when it knows `backdrop-filter`.
  static bool get browserBlur => kIsWeb && glassBackdropBlurs;

  /// How opaque the tint is. With a real blur the map shows through; the text (black by day, white at night) keeps more
  /// than 7:1 over the blurred grey map. Without blur the map would show sharp under the text: the tint stays dense.
  static double tintOpacity({required bool dark, required bool blurred}) =>
      blurred ? (dark ? 0.58 : 0.40) : 0.86;

  @override
  Widget build(BuildContext context) {
    final dark = Theme.of(context).brightness == Brightness.dark;
    final blur = fullBlur, browser = browserBlur;
    final alpha = tintOpacity(dark: dark, blurred: blur || browser);
    final fill = dark ? Color.fromRGBO(28, 28, 31, alpha) : Color.fromRGBO(255, 255, 255, alpha);
    final shape = BorderRadius.circular(radius);
    final surface = DecoratedBox(
      // Light caught by the glass: brighter at the top left, gone by the middle.
      decoration: BoxDecoration(
        borderRadius: shape,
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [fill.withValues(alpha: (alpha + (dark ? 0.10 : 0.42)).clamp(0, 1)), fill, fill.withValues(alpha: (alpha + (dark ? 0 : 0.08)).clamp(0, 1))],
          stops: const [0, 0.5, 1],
        ),
      ),
      position: DecorationPosition.background,
      child: CustomPaint(
        foregroundPainter: GlassRimPainter(radius: radius, dark: dark),
        child: Padding(padding: padding, child: child),
      ),
    );
    // The shadow outside the clip, or the clip would cut it away: a wide soft one that lifts the glass, a tight one
    // that sets its edge on the map.
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: shape,
        boxShadow: [
          BoxShadow(color: Color(dark ? 0x52000000 : 0x26000000), blurRadius: 28, offset: const Offset(0, 10)),
          BoxShadow(color: Color(dark ? 0x3D000000 : 0x1A000000), blurRadius: 2, offset: const Offset(0, 1)),
        ],
      ),
      child: ClipRRect(
        borderRadius: shape,
        clipBehavior: Clip.antiAlias,
        child: blur
            // Blurred, and the colours under it a little livelier, as through real glass (the browser does the same).
            ? BackdropFilter(filter: ui.ImageFilter.compose(outer: const ColorFilter.matrix(_livelier),
                inner: ui.ImageFilter.blur(sigmaX: 24, sigmaY: 24)), child: surface)
            // In a browser the blurred page element lies under the tint, and takes the taps away from the map
            // (the pointer interceptors kept around it also shield it in browsers too old for the blur).
            : kIsWeb ? Stack(children: [Positioned.fill(child: glassBackdrop(radius: radius)), surface]) : surface,
      ),
    );
  }
}

/// Saturation 1.8 (the browser's `saturate(185%)`), luminance kept (Rec. 709 weights).
const _livelier = <double>[
  1.6302, -0.5722, -0.0580, 0, 0,
  -0.1698, 1.2278, -0.0580, 0, 0,
  -0.1698, -0.5722, 1.7420, 0, 0,
  0, 0, 0, 1, 0,
];

/// The bright rim of the glass: a hairline lit at the top and the left, fading towards the bottom, where a faint darker
/// line closes the edge (as light passing through a thick pane).
class GlassRimPainter extends CustomPainter {
  const GlassRimPainter({required this.radius, required this.dark});
  final double radius;
  final bool dark;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.isEmpty) return;
    final rect = Offset.zero & size;
    final outer = RRect.fromRectAndRadius(rect.deflate(0.5), Radius.circular(radius));
    final lit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: dark
            ? const [Color(0x8CFFFFFF), Color(0x24FFFFFF), Color(0x14FFFFFF)]
            : const [Color(0xFFFFFFFF), Color(0xB3FFFFFF), Color(0x66FFFFFF)],
        stops: const [0, 0.4, 1],
      ).createShader(rect);
    canvas.drawRRect(outer, lit);
    // A faint inner shade along the bottom only: the thickness of the glass.
    final inner = RRect.fromRectAndRadius(rect.deflate(1.6), Radius.circular((radius - 1.1).clamp(0, radius)));
    final shade = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..shader = LinearGradient(
        begin: Alignment.topCenter,
        end: Alignment.bottomCenter,
        colors: dark
            ? const [Color(0x00000000), Color(0x00000000), Color(0x33000000)]
            : const [Color(0x00000000), Color(0x00000000), Color(0x1F000000)],
        stops: const [0, 0.6, 1],
      ).createShader(rect);
    canvas.drawRRect(inner, shade);
  }

  @override
  bool shouldRepaint(GlassRimPainter old) => old.radius != radius || old.dark != dark;
}
