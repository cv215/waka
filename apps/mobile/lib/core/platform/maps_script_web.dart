import 'dart:js_interop';
import 'dart:js_interop_unsafe';

/// True once `google.maps` exists in the page.
bool get mapsScriptLoaded {
  final google = globalContext['google'];
  return google != null && google.isA<JSObject>() && (google as JSObject)['maps'] != null;
}

/// Starts the download of the script now, if the page still keeps it for later (end of the opening animation).
void startMapsScript() {
  final start = globalContext['ouimoonStartMaps'];
  if (start != null && start.isA<JSFunction>()) (start as JSFunction).callAsFunction();
}

/// Ends when the script has loaded or failed (web/flutter_bootstrap.js: `ouimoonMapsReady`), at once when it is
/// already there or when the page has no such promise (an older index.html). Asking starts the download at once if the
/// page had kept it for after the opening animation.
Future<void> mapsScriptReady() async {
  if (mapsScriptLoaded) return;
  startMapsScript();
  final ready = globalContext['ouimoonMapsReady'];
  if (ready == null || !ready.isA<JSPromise>()) return;
  await (ready as JSPromise).toDart;
}

/// The driver's map of this page, kept by web/flutter_bootstrap.js when it was created; null for any other map.
JSObject? _drivingMap(int mapId) {
  final kept = globalContext['ouimoonDrivingMaps'];
  if (kept == null || !kept.isA<JSObject>()) return null;
  final map = (kept as JSObject)['plugins.flutter.io/google_maps_$mapId'];
  return map != null && map.isA<JSObject>() ? map as JSObject : null;
}

/// Whether this map turns and tilts: only Google's vector map does, where the device draws it (WebGL).
bool turningMap(int mapId) =>
    (_drivingMap(mapId)?.callMethod<JSAny?>('getRenderingType'.toJS) as JSString?)?.toDart == 'VECTOR';

/// The centre, the zoom, the tilt and the direction in one go. The map plugin sets them one after the other and slides to
/// the centre on its own: several times a second, the map shook (why it used to turn only once, when navigation began).
/// False when this is not the driver's map: the plugin's controller then moves it.
bool moveDrivingMap(int mapId, {required double latitude, required double longitude, required double zoom,
    required double tilt, required double heading}) {
  final map = _drivingMap(mapId);
  if (map == null) return false;
  map.callMethod<JSAny?>('moveCamera'.toJS, {
    'center': {'lat': latitude, 'lng': longitude}, 'zoom': zoom, 'tilt': tilt, 'heading': heading,
  }.jsify());
  return true;
}
