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
