import 'dart:js_interop';

import 'package:web/web.dart' as web;

/// The sources of every MapLibre map of the page sit [pixels] above its bottom (web/index.html reads the value).
void liftMapSources(double pixels) {
  try {
    (web.document.documentElement as web.HTMLElement?)?.style.setProperty('--ouimoon-sources-carte', '${pixels.round()}px');
  } catch (_) {
    // An old browser without custom properties: the sources stay at the bottom of the map.
  }
}

/// Folds the spread-out sources of the page's maps into their « i » button, as MapLibre does at the first drag on a phone,
/// on a computer's wide map too: OpenStreetMap's rules let them go after five seconds or at the first touch, so long as the
/// button stays. False while no map has written its sources yet (they must first be seen spread out).
bool foldMapSources() {
  try {
    final found = web.document.querySelectorAll('.maplibregl-ctrl-attrib:not(.maplibregl-attrib-empty)');
    for (var i = 0; i < found.length; i++) {
      final sources = found.item(i) as web.Element?;
      if (sources == null) continue;
      sources.classList.add('maplibregl-compact');
      sources.classList.remove('maplibregl-compact-show');
      _keepFolded(sources);
    }
    return found.length > 0;
  } catch (_) {
    return true;
  }
}

/// On a map wider than 640 points MapLibre spreads its sources out again each time the map is resized or a source changes:
/// once folded, they stay behind their button, which still spreads them out at a touch.
void _keepFolded(web.Element sources) {
  if (sources.hasAttribute('data-ouimoon-replie')) return;
  sources.setAttribute('data-ouimoon-replie', '');
  web.MutationObserver(((JSArray<web.MutationRecord> _, web.MutationObserver _) {
    if (!sources.classList.contains('maplibregl-compact')) sources.classList.add('maplibregl-compact');
  }).toJS).observe(sources, web.MutationObserverInit(attributes: true, attributeFilter: ['class'.toJS].toJS));
}

/// How high the sources of the page's map stand now, 0 without a map: spread out, a strip as wide as the map.
double mapSourcesHeight() {
  try {
    return web.document.querySelector('.maplibregl-ctrl-attrib')?.getBoundingClientRect().height.toDouble() ?? 0;
  } catch (_) {
    return 0;
  }
}
