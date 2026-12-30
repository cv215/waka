import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// Set by web/flutter_bootstrap.js before the app starts: true when the browser gives a WebGL canvas. An older page
/// without it (still in a browser's cache) keeps Google's map.
bool get drawsMapLibre {
  final drawn = globalContext['OUIMOON_WEBGL'];
  return drawn != null && drawn.isA<JSBoolean>() && (drawn as JSBoolean).toDart;
}
