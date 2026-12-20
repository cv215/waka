import 'package:web/web.dart' as web;

/// The sources of every MapLibre map of the page sit [pixels] above its bottom (web/index.html reads the value).
void liftMapSources(double pixels) {
  try {
    (web.document.documentElement as web.HTMLElement?)?.style.setProperty('--ouimoon-sources-carte', '${pixels.round()}px');
  } catch (_) {
    // An old browser without custom properties: the sources stay at the bottom of the map.
  }
}

/// How high the sources of the page's map stand now, 0 without a map: spread out, a strip as wide as the map.
double mapSourcesHeight() {
  try {
    return web.document.querySelector('.maplibregl-ctrl-attrib')?.getBoundingClientRect().height.toDouble() ?? 0;
  } catch (_) {
    return 0;
  }
}
