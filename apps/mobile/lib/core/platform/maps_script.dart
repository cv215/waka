// The Google Maps script of the browser, loaded after the app's first screen (web/flutter_bootstrap.js) so that it no
// longer shares the network with the app itself while it opens. The map waits for it; on a phone there is nothing to wait.
export 'maps_script_io.dart' if (dart.library.js_interop) 'maps_script_web.dart';
