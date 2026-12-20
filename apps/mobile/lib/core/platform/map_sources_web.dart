import 'package:web/web.dart' as web;

/// The sources of every MapLibre map of the page sit [pixels] above its bottom (web/index.html reads the value).
void liftMapSources(double pixels) {
  try {
    (web.document.documentElement as web.HTMLElement?)?.style.setProperty('--ouimoon-sources-carte', '${pixels.round()}px');
  } catch (_) {
    // An old browser without custom properties: the sources stay at the bottom of the map.
  }
}
