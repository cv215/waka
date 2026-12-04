import 'package:flutter/widgets.dart';
import 'package:web/web.dart' as web;

/// In a browser the map is a page element, which Flutter cannot blur. The browser can: a page element with
/// `backdrop-filter` placed under the glass blurs the map below it (founder, 4 December 2026: « liquid glass »).
/// It also takes the taps, as a pointer interceptor does, so the map underneath does not move.
bool? _supported;

/// Browsers too old for `backdrop-filter` keep the frosted, more opaque glass.
bool get _backdropSupported => _supported ??=
    web.CSS.supports('backdrop-filter', 'blur(2px)') || web.CSS.supports('-webkit-backdrop-filter', 'blur(2px)');

/// Browsers too old for it still get the element, without blur: it keeps taking the taps.
Widget glassBackdrop({required double radius}) {
  final blur = _backdropSupported;
  return HtmlElementView.fromTagName(
    tagName: 'div',
    isVisible: true,
    onElementCreated: (Object element) {
      final style = (element as web.HTMLElement).style;
      // Strong blur, more colour and a touch of light, the look of glass; the tint itself is drawn by Flutter above.
      const filter = 'blur(22px) saturate(185%) brightness(1.04)';
      if (blur) {
        style.setProperty('backdrop-filter', filter);
        style.setProperty('-webkit-backdrop-filter', filter);
      }
      style.setProperty('border-radius', '${radius}px');
      style.setProperty('width', '100%');
      style.setProperty('height', '100%');
      style.setProperty('pointer-events', 'auto');
    },
  );
}

/// Whether this browser really blurs (used to choose how opaque the tint must be).
bool get glassBackdropBlurs => _backdropSupported;
