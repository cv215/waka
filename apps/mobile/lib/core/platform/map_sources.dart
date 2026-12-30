// The map's sources (« © OpenStreetMap… », required by its licences) kept above the page's panel. On a phone MapLibre
// places them itself (attributionButtonMargins); in a browser it cannot, so the page lifts them.
export 'map_sources_io.dart' if (dart.library.js_interop) 'map_sources_web.dart';

/// How long a browser's map shows its sources spread out before they fold into their « i » button (founder, 20 December
/// 2026: « faut enlever cette écriture »): OpenStreetMap's rules allow five seconds, or the first touch of the map.
const mapSourcesShown = Duration(seconds: 5);
