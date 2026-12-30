// The map's sources (« © OpenStreetMap… », required by its licences) kept above the page's panel. On a phone MapLibre
// places them itself (attributionButtonMargins); in a browser it cannot, so the page lifts them.
import 'map_sources_io.dart' if (dart.library.js_interop) 'map_sources_web.dart';
export 'map_sources_io.dart' if (dart.library.js_interop) 'map_sources_web.dart' hide writeMapSourcesCovered;

/// How long a browser's map shows its sources spread out before they fold into their « i » button (founder, 20 December
/// 2026: « faut enlever cette écriture »): OpenStreetMap's rules allow five seconds, or the first touch of the map.
const mapSourcesShown = Duration(seconds: 5);

/// The maps on the pages, each with whether something stands over its page.
final _maps = <Object, bool>{};

/// No map is in front: a panel, a window or another page stands over every one of them.
bool get mapSourcesCovered => _maps.isNotEmpty && !_maps.containsValue(false);

/// Tells whether something stands over the page of [map] (null: the map is gone). While every map is covered, a browser
/// hides their sources and gives them no touch: a panel that rises from the bottom has no element of its own in the page,
/// so a touch on it went through to the « i », whose sources then opened over the panel (founder's iPhone, 30 December 2026).
void coverMapSources(Object map, bool? covered) {
  final before = mapSourcesCovered;
  if (covered == null) {
    _maps.remove(map);
  } else {
    _maps[map] = covered;
  }
  if (mapSourcesCovered != before) writeMapSourcesCovered(mapSourcesCovered);
}
